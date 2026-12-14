// zstd frame decoder for the launcher's squashfs reader (Squashfs.swift). Single translation
// unit built from the pinned zstd release sources (fetch-zstd.sh -> ./zstd, excluded from the
// target so they are compiled only through these includes), following zstd's own
// build/single_file_libs/zstddeclib-in.c.
#define DEBUGLEVEL 0
#define MEM_MODULE
#undef  XXH_NAMESPACE
#define XXH_NAMESPACE ZSTD_
#undef  XXH_PRIVATE_API
#define XXH_PRIVATE_API
#undef  XXH_INLINE_ALL
#define XXH_INLINE_ALL
#define ZSTD_LEGACY_SUPPORT 0
#define ZSTD_STRIP_ERROR_STRINGS
#define ZSTD_TRACE 0
#define ZSTD_DISABLE_ASM 1
#define ZSTD_DEPS_NEED_MALLOC
#include "zstd/common/zstd_deps.h"
#include "zstd/common/debug.c"
#include "zstd/common/entropy_common.c"
#include "zstd/common/error_private.c"
#include "zstd/common/fse_decompress.c"
#include "zstd/common/zstd_common.c"
#include "zstd/decompress/huf_decompress.c"
#include "zstd/decompress/zstd_ddict.c"
#include "zstd/decompress/zstd_decompress.c"
#include "zstd/decompress/zstd_decompress_block.c"

#include <stdlib.h>

#include "czstd.h"

long czstd_decompress(void *dst, size_t dst_capacity, const void *src, size_t src_size) {
    size_t n = ZSTD_decompress(dst, dst_capacity, src, src_size);
    return ZSTD_isError(n) ? -1 : (long)n;
}

// UbuntuImage streams a multi-GiB disk image through one 1 MiB block at a time; the decoder
// state is a ZSTD_DStream (created without a header ZSTD_DStream.h in the stripped build).
struct czstd_stream {
    ZSTD_DStream *ds;
};

czstd_stream *czstd_stream_open(void) {
    czstd_stream *s = malloc(sizeof(*s));
    if (!s) return NULL;
    s->ds = ZSTD_createDStream();
    if (!s->ds) {
        free(s);
        return NULL;
    }
    ZSTD_initDStream(s->ds);
    return s;
}

void czstd_stream_close(czstd_stream *s) {
    if (!s) return;
    ZSTD_freeDStream(s->ds);
    free(s);
}

void czstd_stream_reset(czstd_stream *s) {
    if (s) ZSTD_initDStream(s->ds);
}

long czstd_stream_feed(czstd_stream *s, const void *src, size_t src_size, size_t *src_used,
                       void *dst, size_t dst_capacity, size_t *dst_used, int *finished) {
    ZSTD_inBuffer in = {src, src_size, 0};
    ZSTD_outBuffer out = {dst, dst_capacity, 0};
    size_t r = ZSTD_decompressStream(s->ds, &out, &in);
    *src_used = in.pos;
    *dst_used = out.pos;
    *finished = (r == 0);
    return ZSTD_isError(r) ? -1 : (long)out.pos;
}

long long czstd_frame_content_size(const void *src, size_t src_size) {
    unsigned long long n = ZSTD_getFrameContentSize(src, src_size);
    if (n == ZSTD_CONTENTSIZE_ERROR || n == ZSTD_CONTENTSIZE_UNKNOWN) return -1;
    return (long long)n;
}
