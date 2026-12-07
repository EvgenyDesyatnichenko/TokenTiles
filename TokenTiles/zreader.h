#include <stdio.h>
FILE *tiles_open_zstd(const char *path);
size_t tiles_decode_frame(const void *src, size_t size, void *dst, size_t capacity);
