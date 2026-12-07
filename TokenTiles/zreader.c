#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <zstd.h>

typedef struct {
    FILE *source;
    ZSTD_DStream *stream;
    ZSTD_inBuffer input;
    size_t pending;
    unsigned char bytes[131072];
} Reader;

static int read_zstd(void *cookie, char *out, int length) {
    Reader *r = cookie;
    ZSTD_outBuffer output = {out, (size_t)length, 0};
    while (!output.pos) {
        if (r->input.pos == r->input.size) {
            r->input.size = fread(r->bytes, 1, sizeof r->bytes, r->source);
            r->input.pos = 0;
            if (!r->input.size) {
                if (ferror(r->source) || r->pending) { errno = EIO; return -1; }
                return 0;
            }
        }
        r->pending = ZSTD_decompressStream(r->stream, &output, &r->input);
        if (ZSTD_isError(r->pending)) { errno = EIO; return -1; }
    }
    return (int)output.pos;
}
static int close_zstd(void *cookie) {
    Reader *r = cookie;
    ZSTD_freeDStream(r->stream);
    fclose(r->source);
    free(r);
    return 0;
}
FILE *tiles_open_zstd(const char *path) {
    Reader *r = calloc(1,sizeof *r);
    if (!r) return NULL;
    r->source = fopen(path,"rb");
    if (!r->source) { free(r); return NULL; }
    r->stream = ZSTD_createDStream();
    if (!r->stream || ZSTD_isError(ZSTD_initDStream(r->stream))) { close_zstd(r); return NULL; }
    r->input.src = r->bytes;
    FILE *file = funopen(r,read_zstd,NULL,NULL,close_zstd);
    if (!file) close_zstd(r);
    return file;
}

size_t tiles_decode_frame(const void *src, size_t size, void *dst, size_t capacity) {
    size_t frame = ZSTD_findFrameCompressedSize(src, size);
    if (ZSTD_isError(frame) || frame != size) return 0;
    size_t output = ZSTD_decompress(dst, capacity, src, size);
    return ZSTD_isError(output) ? 0 : output;
}
