#!/usr/bin/env bash
# Build xtool-adi (local macOS-style anisette, see adi/xtool-adi.cpp) against a pinned
# apple-auth (MIT, native Mac ADI) and a static Mbed TLS. For Android aarch64 (Termux) when
# ANDROID_NDK_HOME is set, otherwise for the host (handy for testing).
#
# usage: build-adi.sh <outdir>   → <outdir>/xtool-adi
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out_dir="$(mkdir -p "${1:?usage: $0 <outdir>}" && cd "$1" && pwd)"
api="${ANDROID_API:-28}"
apple_auth_rev=e262cd68a79be35258e85d859918bbdb5cdfe745 # apple-auth 0.1.5, 2026-12-11
mbedtls_tag=v3.6.5

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone -q https://github.com/apple-auth/apple-auth "$work/apple-auth"
git -C "$work/apple-auth" -c advice.detachedHead=false checkout -q "$apple_auth_rev"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$mbedtls_tag" --recurse-submodules --shallow-submodules \
    https://github.com/Mbed-TLS/mbedtls "$work/mbedtls"

cmake_args=()
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    bin="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
    CXX="$bin/aarch64-linux-android${api}-clang++"
    STRIP="$bin/llvm-strip"
    cmake_args=(-DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake"
        -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM="android-$api")
fi
CXX="${CXX:-c++}"
STRIP="${STRIP:-strip}"

cmake -S "$work/mbedtls" -B "$work/mbedtls-build" "${cmake_args[@]}" \
    -DCMAKE_BUILD_TYPE=Release -DENABLE_PROGRAMS=OFF -DENABLE_TESTING=OFF \
    -DUSE_SHARED_MBEDTLS_LIBRARY=OFF -DUSE_STATIC_MBEDTLS_LIBRARY=ON >/dev/null
cmake --build "$work/mbedtls-build" -j"$(nproc)" --target mbedcrypto >/dev/null

src="$work/apple-auth/src"
mkdir -p "$work/include/apple_auth"
# what CMake's generate_export_header would write for a static build
cat > "$work/include/apple_auth/export.h" <<'H'
#pragma once
#define APPLE_AUTH_EXPORT
#define APPLE_AUTH_NO_EXPORT
H
sources=(adi/core.cpp adi/key_derivation.cpp adi/file_key/mutation.cpp adi/state.cpp adi/otp.cpp
    adi/mac.cpp adi/android.cpp adi/parameters.cpp adi/provisioning.cpp adi/provisioning/mixer.cpp
    adi/provisioning/seed.cpp crypto/crypto.cpp)
"$CXX" -std=c++20 -O2 -DNDEBUG -DAPPLE_AUTH_STATIC_DEFINE \
    -I"$work/include" -I"$work/apple-auth/include" -I"$src" -I"$work/mbedtls/include" \
    "$here/adi/xtool-adi.cpp" "${sources[@]/#/$src/}" \
    "$work/mbedtls-build/library/libmbedcrypto.a" \
    -static-libstdc++ -o "$out_dir/xtool-adi"
"$STRIP" "$out_dir/xtool-adi"
"$out_dir/xtool-adi" version 2>/dev/null || true
file "$out_dir/xtool-adi" || true
