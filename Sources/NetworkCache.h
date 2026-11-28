#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
typedef struct NetworkCache NetworkCache;
NetworkCache *nc_create(const char *path, uint64_t limit, uint32_t rate_bytes);
uint64_t nc_length(NetworkCache *c);
uint64_t nc_cached(NetworkCache *c);
size_t nc_read(NetworkCache *c, void *data, size_t count);
bool nc_seek(NetworkCache *c, uint64_t offset);
void nc_start(NetworkCache *c);
void nc_cancel(NetworkCache *c);
void nc_destroy(NetworkCache *c);
