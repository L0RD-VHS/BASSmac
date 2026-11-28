#include "NetworkCache.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
#include <time.h>
static void verify(NetworkCache *c, const unsigned char *expected, size_t pos, size_t length) {
    unsigned char *buf = malloc(length); assert(buf);
    assert(nc_seek(c,pos)); assert(nc_read(c,buf,length) == length);
    assert(memcmp(buf,expected+pos,length) == 0); free(buf);
}
int main(void) {
    const size_t size = 768 * 1024, cap = 300 * 1024;
    unsigned char *data = malloc(size); assert(data);
    for (size_t i=0;i<size;++i) data[i] = (unsigned char)((i*13 + i/257) % 251);
    char path[] = "/tmp/bassmac-test-XXXXXX"; int fd = mkstemp(path); assert(fd >= 0);
    size_t written = 0; while(written<size) { ssize_t n=write(fd,data+written,size-written); assert(n>0); written+=(size_t)n; } close(fd);
    assert(nc_create(path,0,1) == NULL);
    NetworkCache *c = nc_create(path,cap,128*1024*1024); assert(c); assert(nc_length(c)==size);
    verify(c,data,42,2048); assert(nc_cached(c)==0); nc_start(c);
    for(int i=0;i<200 && nc_cached(c)<cap;++i) { struct timespec d={0,10000000}; nanosleep(&d,NULL); }
    assert(nc_cached(c)==cap);
    verify(c,data,1024,8192); verify(c,data,cap-8192,16384); verify(c,data,cap+1,32768); verify(c,data,size-10,10);
    unsigned char dummy[16]; assert(nc_read(c,dummy,sizeof(dummy))==0); assert(!nc_seek(c,size+1));
    nc_destroy(c);
    c=nc_create(path,size,1024*1024); assert(c); nc_start(c); nc_cancel(c); nc_destroy(c);
    unlink(path); free(data); puts("PASS: network cache read-through, boundary crossing, bounded prefix, EOF, invalid seek, and cancellation");
    return 0;
}
