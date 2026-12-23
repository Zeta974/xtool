#pragma once
// Replaces apple-auth's src/crypto/backend.hpp (Mbed TLS) with OpenSSL. Only what the ADI core
// uses; the mbedtls_ names are the ones its unchanged sources call.

#include <apple_auth/core.hpp>
#include <climits>
#include <cstddef>
#include <cstdint>
#include <span>

#include "crypto/openssl_headers.hpp"

enum mbedtls_md_type_t { MBEDTLS_MD_MD5, MBEDTLS_MD_SHA1, MBEDTLS_MD_SHA256 };

/// `capacity` counts the terminating NUL, `written` doesn't. Returns 0 on success.
inline int mbedtls_base64_encode(unsigned char* output, std::size_t capacity, std::size_t* written,
                                 const unsigned char* input, std::size_t size) {
    if (size > INT_MAX || capacity < 4 * ((size + 2) / 3) + 1) {
        return -1;
    }
    *written = static_cast<std::size_t>(EVP_EncodeBlock(output, input, static_cast<int>(size)));
    return 0;
}

namespace apple_auth::crypto {

inline void check(int status, const char* message) {
    if (status != 0) {
        throw Error(ErrorCode::internal, message);
    }
}

inline void wipe(void* data, std::size_t size) noexcept {
    if (size != 0) {
        OPENSSL_cleanse(data, size);
    }
}

inline bool equal(ByteView left, ByteView right) noexcept {
    return left.size() == right.size() &&
           (left.empty() || CRYPTO_memcmp(left.data(), right.data(), left.size()) == 0);
}

inline void random(std::span<std::uint8_t> output) {
    while (!output.empty()) {
        const auto count = output.size() < INT_MAX ? output.size() : std::size_t{INT_MAX};
        check(RAND_bytes(output.data(), static_cast<int>(count)) == 1 ? 0 : -1,
              "Secure random generation failed");
        output = output.subspan(count);
    }
}

inline Bytes digest(mbedtls_md_type_t algorithm, ByteView input) {
    const EVP_MD* type = nullptr;
    switch (algorithm) {
    case MBEDTLS_MD_MD5:
        type = EVP_md5();
        break;
    case MBEDTLS_MD_SHA1:
        type = EVP_sha1();
        break;
    case MBEDTLS_MD_SHA256:
        type = EVP_sha256();
        break;
    }
    Bytes output(EVP_MAX_MD_SIZE);
    unsigned int size = 0;
    check(EVP_Digest(input.data(), input.size(), output.data(), &size, type, nullptr) == 1 ? 0 : -1,
          "Digest computation failed");
    output.resize(size);
    return output;
}

} // namespace apple_auth::crypto
