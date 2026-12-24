# Vendored apple-auth (ADI core)

Mac-style anisette without a server: the ADI part of
[apple-auth](https://github.com/apple-auth/apple-auth) (MIT, `LICENSE`), a native implementation
of Apple's Mac ADI. No Apple binaries, no emulation. The iOS app uses it in its own process;
on Android and Linux the `xtool-adi` helper (`Android/build-adi.sh`) builds the same sources.

Base: e262cd68a79be35258e85d859918bbdb5cdfe745 (0.1.5), the revision `Android/build-adi.sh` pins.
Keep the two in step.

- `Sources/CAppleADI/apple-auth`: files copied unchanged, only those ADI needs.
- `Sources/CAppleADI/shim`: ours. `crypto/backend.hpp` and `crypto/aes128.hpp` replace apple-auth's
  Mbed TLS versions with the OpenSSL that xtool links anyway.
- `Sources/CAppleADI/{CAppleADI.cpp,include}`: ours, a small C API for Swift.
