#include "NetworkCache.h"
#include <stdatomic.h>
#include <pthread.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <errno.h>
#include <string.h>

// A single playing-file cache, not a persistent media library. tmpfile is
// automatically removed on close/process exit. Only completely written bytes
// are advertised to the decoder; uncached positions use the source directly.
struct NetworkCache {
    int source;
    FILE *disk;
    uint64_t length, limit, offset;
    uint32_t rate;
    _Atomic uint64_t prefix;
    _Atomic bool cancelled;
    pthread_mutex_t position;
    pthread_t thread;
    bool started;
};
static ssize_t read_at(int fd, void *buf, size_t size, uint64_t offset) {
    ssize_t n;
    do { n = pread(fd, buf, size, (off_t)offset); } while (n < 0 && errno == EINTR);
    return n;
}
static bool write_at(int fd, const unsigned char *buf, size_t size, uint64_t offset) {
    size_t written = 0;
    while (written < size) {
        ssize_t n = pwrite(fd, buf + written, size - written, (off_t)(offset + written));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        written += (size_t)n;
    }
    return true;
}
NetworkCache *nc_create(const char *path, uint64_t limit, uint32_t rate_bytes) {
    if (!limit || !rate_bytes) return NULL;
    int source = open(path, O_RDONLY);
    if (source < 0) return NULL;
    struct stat s;
    if (fstat(source, &s) || !S_ISREG(s.st_mode) || s.st_size <= 0) { close(source); return NULL; }
    FILE *disk = tmpfile();
    if (!disk) { close(source); return NULL; }
    NetworkCache *c = calloc(1, sizeof(*c));
    if (!c) { fclose(disk); close(source); return NULL; }
    c->source = source; c->disk = disk; c->length = (uint64_t)s.st_size;
    c->limit = limit < c->length ? limit : c->length; c->rate = rate_bytes;
    atomic_init(&c->prefix, 0); atomic_init(&c->cancelled, false);
    if (pthread_mutex_init(&c->position, NULL)) { fclose(disk); close(source); free(c); return NULL; }
    return c;
}
uint64_t nc_length(NetworkCache *c) { return c->length; }
uint64_t nc_cached(NetworkCache *c) { return atomic_load_explicit(&c->prefix, memory_order_acquire); }
static void *prefetch(void *ptr) {
    NetworkCache *c = ptr;
    const size_t chunk = 256 * 1024;
    unsigned char *buf = malloc(chunk);
    if (!buf) return NULL;
    uint64_t pos = 0;
    while (pos < c->limit && !atomic_load(&c->cancelled)) {
        size_t count = (size_t)(c->limit - pos < chunk ? c->limit - pos : chunk);
        ssize_t n = read_at(c->source, buf, count, pos);
        if (n <= 0 || !write_at(fileno(c->disk), buf, (size_t)n, pos)) break;
        pos += (uint64_t)n;
        atomic_store_explicit(&c->prefix, pos, memory_order_release);
        // Throttle the additional network traffic. Sleep in cancellable slices.
        uint64_t wait = (uint64_t)n * 1000000000ULL / c->rate;
        while (wait && !atomic_load(&c->cancelled)) {
            uint64_t step = wait < 25000000 ? wait : 25000000;
            struct timespec delay = { .tv_sec = 0, .tv_nsec = (long)step };
            nanosleep(&delay, NULL); wait -= step;
        }
    }
    free(buf); return NULL;
}
void nc_start(NetworkCache *c) {
    if (c && !c->started && !atomic_load(&c->cancelled)) c->started = pthread_create(&c->thread, NULL, prefetch, c) == 0;
}
size_t nc_read(NetworkCache *c, void *data, size_t count) {
    pthread_mutex_lock(&c->position);
    if (c->offset >= c->length || atomic_load(&c->cancelled)) { pthread_mutex_unlock(&c->position); return 0; }
    if (count > c->length - c->offset) count = (size_t)(c->length - c->offset);
    size_t done = 0;
    while (done < count && !atomic_load(&c->cancelled)) {
        uint64_t offset = c->offset;
        uint64_t prefix = nc_cached(c);
        size_t want = count - done;
        bool cached = offset < prefix;
        if (cached && want > prefix - offset) want = (size_t)(prefix - offset);
        ssize_t n = read_at(cached ? fileno(c->disk) : c->source, (unsigned char *)data + done, want, offset);
        if (n <= 0 && cached) n = read_at(c->source, (unsigned char *)data + done, want, offset);
        if (n <= 0) break;
        c->offset += (uint64_t)n; done += (size_t)n;
    }
    pthread_mutex_unlock(&c->position); return done;
}
bool nc_seek(NetworkCache *c, uint64_t offset) {
    if (offset > c->length || atomic_load(&c->cancelled)) return false;
    pthread_mutex_lock(&c->position); c->offset = offset; pthread_mutex_unlock(&c->position); return true;
}
void nc_cancel(NetworkCache *c) { if (c) atomic_store(&c->cancelled, true); }
void nc_destroy(NetworkCache *c) {
    if (!c) return;
    nc_cancel(c);
    if (c->started) pthread_join(c->thread, NULL);
    close(c->source); fclose(c->disk); pthread_mutex_destroy(&c->position); free(c);
}
