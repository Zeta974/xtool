#!/usr/bin/env bash
# Build libdevicelink.so (iOS/DeviceLink), which xtool loads at runtime to pair with iPhones
# from their Developer Mode settings (iOS 27) and to talk to them afterwards. The iPhone app
# links the same code. See Sources/XWiFi/DeviceLinkLibrary.swift.
#
# usage: build-devicelink.sh <output-lib-dir>
#   cross build: set ANDROID_NDK_HOME (and have rustup on PATH)
#   on-device (Termux) or on Linux: needs only Rust
set -euo pipefail

out_dir="$(mkdir -p "${1:?usage: $0 <output-lib-dir>}" && cd "$1" && pwd)"
here="$(cd "$(dirname "$0")" && pwd)"
api="${ANDROID_API:-28}"
rust_target=aarch64-linux-android

# rust-toolchain.toml there picks the Rust version.
cd "$here/../iOS/DeviceLink"
target_dir="${CARGO_TARGET_DIR:-$PWD/target}"
# Don't put this machine's folders into the panic messages.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=~ --remap-path-prefix=$PWD=."
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    tc="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
    export CC_aarch64_linux_android="$tc/aarch64-linux-android${api}-clang"
    export AR_aarch64_linux_android="$tc/llvm-ar"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
    strip="$tc/llvm-strip"
    rustup target add "$rust_target" >/dev/null
    cargo rustc --locked --release --lib --crate-type cdylib --target "$rust_target"
    lib="$target_dir/$rust_target/release/libdevicelink.so"
else
    strip="$(command -v llvm-strip || command -v strip)"
    cargo rustc --locked --release --lib --crate-type cdylib
    lib="$target_dir/release/libdevicelink.so"
fi

install -m 644 "$lib" "$out_dir/libdevicelink.so"
"$strip" "$out_dir/libdevicelink.so" || echo "warning: strip failed" >&2
echo "built $out_dir/libdevicelink.so"
