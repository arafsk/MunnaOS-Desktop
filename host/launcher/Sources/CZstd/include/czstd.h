#pragma once
#include <stddef.h>

/// Decompress one complete zstd frame. Returns the decompressed size, or -1 on any error
/// (corrupt input, or more than dst_capacity bytes of output).
long czstd_decompress(void *dst, size_t dst_capacity, const void *src, size_t src_size);

/// Streaming decoder (UbuntuImage): feed compressed bytes, receive at most one output block
/// per call. The caller owns both buffers, so a multi-GiB image never lives in memory.
typedef struct czstd_stream czstd_stream;

/// Open a streaming decoder. NULL when out of memory.
czstd_stream *czstd_stream_open(void);
void czstd_stream_close(czstd_stream *s);

/// Decompress as much of `src` as fits in `dst`. `*src_used` and `*dst_used` report the
/// consumed/produced bytes; `*finished` is set to 1 when the frame ended. Returns bytes
/// written (>= 0), or -1 on corrupt input.
long czstd_stream_feed(czstd_stream *s, const void *src, size_t src_size, size_t *src_used,
                       void *dst, size_t dst_capacity, size_t *dst_used, int *finished);

/// Reset for the next frame of a concatenated stream.
void czstd_stream_reset(czstd_stream *s);

/// Decompressed size declared in the frame header, or -1 when unknown.
long long czstd_frame_content_size(const void *src, size_t src_size);
