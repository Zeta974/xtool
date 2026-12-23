#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Local Mac anisette, over apple-auth's ADI. The caller does the HTTP exchange with Apple.
// The hardware ID (20 bytes) binds adi.pb to one identity: always pass the same one.

/// Bytes to free with `adi_data_free`. `bytes` is NULL when the call failed.
typedef struct {
    uint8_t *_Nullable bytes;
    size_t count;
} adi_data;

void adi_data_free(adi_data data);

typedef struct adi_session adi_session;

/// Starts provisioning from Apple's spim. On success returns a session and sets `cpim`;
/// otherwise returns NULL and sets `error` (free it with free()).
adi_session *_Nullable adi_provisioning_start(
    const uint8_t *_Nonnull spim, size_t spim_count,
    const uint8_t *_Nonnull hardware_id,
    uint32_t unix_seconds,
    adi_data *_Nonnull cpim,
    char *_Nullable *_Nonnull error
);

/// Finishes with Apple's ptm and tk; returns adi.pb. The session stays valid.
adi_data adi_provisioning_finish(
    adi_session *_Nonnull session,
    const uint8_t *_Nonnull ptm, size_t ptm_count,
    const uint8_t *_Nonnull tk, size_t tk_count,
    char *_Nullable *_Nonnull error
);

void adi_session_free(adi_session *_Nullable session);

/// Makes the machine ID (X-Apple-I-MD-M) and one-time password (X-Apple-I-MD) from adi.pb.
/// Returns the machine ID, or no bytes and `error`.
adi_data adi_request_otp(
    const uint8_t *_Nonnull adi_pb, size_t adi_pb_count,
    const uint8_t *_Nonnull hardware_id,
    int64_t unix_seconds,
    adi_data *_Nonnull otp,
    char *_Nullable *_Nonnull error
);

#ifdef __cplusplus
}
#endif
