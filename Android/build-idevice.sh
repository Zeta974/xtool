#!/usr/bin/env bash
# Build libidevice_ffi.so, the CoreDevice library xtool loads at runtime for iOS 17+
# developer services (CoreDeviceProxy tunnel, RSD, DVT process control, personalized
# developer disk image mounting). See Sources/XKit/CoreDevice/IDeviceLibrary.swift.
#
# idevice (https://github.com/jkcoxson/idevice) is MIT licensed. The commit is pinned
# because its C API changes between releases and xtool binds it by hand.
#
# usage: build-idevice.sh <output-lib-dir>
#   cross build: set ANDROID_NDK_HOME (and have rustup on PATH)
#   on-device (Termux): needs `pkg install rust git`; nothing else
set -euo pipefail

out_dir="$(mkdir -p "${1:?usage: $0 <output-lib-dir>}" && cd "$1" && pwd)"
commit="${IDEVICE_COMMIT:-c8fff6d7fb2690eaeb591ce510754effa7b1e19b}"
api="${ANDROID_API:-28}"
rust_target=aarch64-linux-android
src="${IDEVICE_SRC:-${XDG_CACHE_HOME:-$HOME/.cache}/xtool-idevice-src}"
features="ring,core_device_proxy,tunnel_tcp_stack,rsd,dvt,mobile_image_mounter,tss,usbmuxd,tcp"

if [[ ! -d "$src/.git" ]]; then
    git clone --filter=blob:none https://github.com/jkcoxson/idevice "$src"
fi
if [[ "$(git -C "$src" rev-parse HEAD)" != "$commit" ]]; then
    git -C "$src" fetch --quiet origin "$commit" || git -C "$src" fetch --quiet origin
fi
git -C "$src" checkout --quiet --force "$commit"

# xtool's changes on top of the pinned commit (lockdown session handling and TLS options
# for services reached over Wi-Fi). See the comments inside the patch.
patch="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/idevice-xtool.patch"
git -C "$src" apply "$patch"

# -Bsymbolic: the library bundles a libplist-compatible plist_* API, and xtool also loads
# the real libplist. Bind the library's own calls to its own definitions.
export RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-Wl,-Bsymbolic"

cd "$src/ffi"
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    tc="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
    export CC_aarch64_linux_android="$tc/aarch64-linux-android${api}-clang"
    export AR_aarch64_linux_android="$tc/llvm-ar"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
    strip="$tc/llvm-strip"
    rustup target add "$rust_target" >/dev/null
    cargo build --release --lib --target "$rust_target" --no-default-features --features "$features"
    lib="${CARGO_TARGET_DIR:-$src/target}/$rust_target/release/libidevice_ffi.so"
else
    # native build (Termux on the phone, or Linux)
    strip="$(command -v llvm-strip || command -v strip)"
    cargo build --release --lib --no-default-features --features "$features"
    lib="${CARGO_TARGET_DIR:-$src/target}/release/libidevice_ffi.so"
fi

install -m 644 "$lib" "$out_dir/libidevice_ffi.so"
"$strip" "$out_dir/libidevice_ffi.so" || echo "warning: strip failed" >&2
echo "built $out_dir/libidevice_ffi.so (idevice ${commit::7})"
