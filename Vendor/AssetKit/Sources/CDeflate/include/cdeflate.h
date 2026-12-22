#ifndef ASSETKIT_CDEFLATE_H
#define ASSETKIT_CDEFLATE_H

#include <stddef.h>
#include <stdint.h>

/// Raw deflate (no zlib header or checksum) with the settings Apple's PNG writer uses:
/// level 9, Z_FILTERED. `finish` ends the stream; otherwise it is sync-flushed, so that
/// another independently compressed part can follow. Returns the size written, or 0 on failure.
size_t assetkit_deflate(const uint8_t *src, size_t src_size, uint8_t *dst, size_t dst_size, int finish);

/// Largest size `assetkit_deflate` can write for `src_size` bytes.
size_t assetkit_deflate_bound(size_t src_size);

uint32_t assetkit_crc32(const uint8_t *bytes, size_t size);

#endif
