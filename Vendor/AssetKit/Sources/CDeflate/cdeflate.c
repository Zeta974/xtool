#include "cdeflate.h"

#include <string.h>
#include <zlib.h>

// A small C shim, not a system module for zlib: other packages declare their own `zlib`
// module, and two of them clash on Android.

size_t assetkit_deflate_bound(size_t src_size) {
    // compressBound plus room for the sync flush marker.
    return compressBound(src_size) + 16;
}

size_t assetkit_deflate(const uint8_t *src, size_t src_size, uint8_t *dst, size_t dst_size, int finish) {
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (deflateInit2(&stream, 9, Z_DEFLATED, -15, 9, Z_FILTERED) != Z_OK) return 0;
    stream.next_in = (Bytef *)src;
    stream.avail_in = (uInt)src_size;
    stream.next_out = dst;
    stream.avail_out = (uInt)dst_size;
    int result = deflate(&stream, finish ? Z_FINISH : Z_SYNC_FLUSH);
    int ok = finish ? result == Z_STREAM_END : (result == Z_OK && stream.avail_in == 0 && stream.avail_out > 0);
    size_t written = dst_size - stream.avail_out;
    deflateEnd(&stream);
    return ok ? written : 0;
}

uint32_t assetkit_crc32(const uint8_t *bytes, size_t size) {
    return (uint32_t)crc32(crc32(0, NULL, 0), bytes, (uInt)size);
}
