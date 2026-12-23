#pragma once
// Replaces apple-auth's src/crypto/aes128.hpp (Mbed TLS) with OpenSSL.
#include "adi/internal.hpp"
#include "crypto/backend.hpp"

namespace apple_auth::detail {
class Aes128Cipher {
    EVP_CIPHER_CTX* context_ = EVP_CIPHER_CTX_new();

  public:
    Aes128Cipher(std::span<const std::uint8_t, 16> key, bool encrypt) {
        const bool ready = context_ &&
            EVP_CipherInit_ex(context_, EVP_aes_128_ecb(), nullptr, key.data(), nullptr, encrypt ? 1 : 0) == 1 &&
            EVP_CIPHER_CTX_set_padding(context_, 0) == 1;
        if (!ready) {
            EVP_CIPHER_CTX_free(context_);
            throw Error(ErrorCode::internal, "AES key setup failed");
        }
    }

    ~Aes128Cipher() {
        EVP_CIPHER_CTX_free(context_);
    }

    Aes128Cipher(const Aes128Cipher&) = delete;
    Aes128Cipher& operator=(const Aes128Cipher&) = delete;

    AesBlock process(AesBlock input) {
        AesBlock output{};
        int size = 0;
        crypto::check(EVP_CipherUpdate(context_, output.data(), &size, input.data(),
                                       static_cast<int>(input.size())) == 1 &&
                              size == static_cast<int>(output.size())
                          ? 0 : -1,
                      "AES block operation failed");
        return output;
    }
};
} // namespace apple_auth::detail
