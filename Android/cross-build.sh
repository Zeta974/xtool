#!/usr/bin/env bash
# Cross-compile xtool for Android aarch64 (Termux) on an x86_64 Linux host.
#
# Prereqs: Swift toolchain + the official Swift SDK for Android (same version),
# ANDROID_NDK_HOME set and the SDK's setup-android-sdk.sh already run, rustup,
# python3, dpkg-deb, and write access to /data/data/com.termux (sudo once).
#
# usage: cross-build.sh <xtool-checkout> [outdir]
#   XTL_ANDROID_PRODUCT=xtool-swb builds only the SwiftBuild helper, into <outdir>/xtool-swb
#   (android.yml builds it in a job of its own and reuses it across branches, see
#   build-swb-helper.sh); the default builds xtool and packs the tarball.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
xtool_dir="$(cd "${1:?usage: $0 <xtool-checkout> [outdir]}" && pwd)"
out_dir="$(mkdir -p "${2:-$PWD/dist}" && cd "${2:-$PWD/dist}" && pwd)"
api="${ANDROID_API:-28}"
prefix=/data/data/com.termux/files/usr
triple="aarch64-unknown-linux-android${api}"
product="${XTL_ANDROID_PRODUCT:-xtool}"

# 1. Termux libraries (libimobiledevice & co, OpenSSL, libxml2) at their on-device paths.
if [[ ! -f "$prefix/lib/pkgconfig/libimobiledevice-1.0.pc" ]]; then
    python3 "$here/fetch-termux-deps.py" --root / \
        libimobiledevice libimobiledevice-glue libplist libusbmuxd libusb openssl libxml2 zlib liblzma libc++
fi

# 2. Dependencies that need Android fixes (unxip, swift-rcodesign).
t0=$SECONDS
if [[ "$product" == xtool-swb ]]; then
    XTL_SKIP_RCODESIGN=1 "$here/prepare-deps.sh" "$xtool_dir"
else
    "$here/prepare-deps.sh" "$xtool_dir"
fi
[[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::notice title=timing::prepare-deps (incl. Rust signing library) took $((SECONDS - t0))s"
t0=$SECONDS

# 3. Build.
# -lz: the SDK's static FoundationNetworking (libcurl) needs zlib. xtool gets it through its
# other dependencies; xtool-swb, which has none of them, must ask for it.
# The Swift SDK for Android ships a BoringSSL-flavoured libcrypto that lacks some OpenSSL
# APIs, so link Termux's OpenSSL explicitly. Functions both have still come from BoringSSL,
# and the two can't read each other's objects: don't use OpenSSL's API in xtool itself.
cd "$xtool_dir"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
# SwiftBuild's llbuild: the Swift SDK for Android has no ncurses.
export LLBUILD_NO_TERMINFO=1
# Swift exports every symbol of the executable. SwiftBuild dlopens the toolchain's
# libclang.so, whose LLVM calls then bind to llbuild's older LLVM copy in xtool
# (crash in llvm::raw_ostream::write from clang_getClangVersion). Keep C++ symbols local.
version_script="$xtool_dir/.build/xtool-android.map"
mkdir -p "$xtool_dir/.build"
printf '{ global: *; local: _Z*; };\n' > "$version_script"
# Release C/C++ like the toolchain's own llbuild (CMake defines NDEBUG): SwiftPM doesn't,
# and llbuild's LLVM asserts abort `dev build --swiftbuild` on the phone (raw_ostream.cpp:99).
swift build -c release --product "$product" \
    --swift-sdk "$triple" \
    --static-swift-stdlib \
    -Xlinker -rpath -Xlinker "$prefix/lib" \
    -Xlinker -L"$prefix/lib" \
    -Xlinker "$prefix/lib/libssl.so" -Xlinker "$prefix/lib/libcrypto.so" \
    -Xlinker "$prefix/lib/libc++_shared.so" \
    -Xlinker -lz \
    -Xlinker --version-script="$version_script" \
    -Xcc -idirafter -Xcc "$prefix/include" \
    -Xcc -DNDEBUG -Xcxx -DNDEBUG \
    ${XTOOL_EXTRA_BUILD_FLAGS:-}

[[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::notice title=timing::swift build took $((SECONDS - t0))s"
bin_dir="$(swift build -c release --swift-sdk "$triple" --show-bin-path)"
strip_tool="${ANDROID_NDK_HOME:+$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip}"
if [[ "$product" == xtool-swb ]]; then
    # The helper with SwiftBuild's resource bundles (.xcspec files), which must sit next to it.
    rm -rf "$out_dir/xtool-swb" && mkdir -p "$out_dir/xtool-swb"
    cp "$bin_dir/xtool-swb" "$out_dir/xtool-swb/"
    find "$bin_dir" -maxdepth 1 \( -name "*.resources" -o -name "*.bundle" \) -exec cp -R {} "$out_dir/xtool-swb/" \;
    "${strip_tool:-llvm-strip}" "$out_dir/xtool-swb/xtool-swb" || echo "warning: strip failed" >&2
    gzip -1 -c "$bin_dir/xtool-swb" > "$out_dir/xtool-swb/xtool-swb-unstripped.gz"
    file "$out_dir/xtool-swb/xtool-swb" || true
    exit 0
fi
bin="$bin_dir/xtool"
mkdir -p "$out_dir/xtool-android-aarch64/bin"
cp "$bin" "$out_dir/xtool-android-aarch64/bin/xtool"
# Resource bundles must sit next to the binary: .bundle when built with SwiftBuild,
# .resources with the native build system.
find "$(dirname "$bin")" -maxdepth 1 \( -name "*.resources" -o -name "*.bundle" \) -exec cp -R {} "$out_dir/xtool-android-aarch64/bin/" \;
# ~245 MB with debug info; strip for the phone (keep the unstripped binary in .build).
"${strip_tool:-llvm-strip}" "$out_dir/xtool-android-aarch64/bin/xtool" || echo "warning: strip failed" >&2
# Unstripped copy, to symbolize phone backtraces (published beside branch builds, not shipped).
gzip -1 -c "$bin" > "$out_dir/xtool-android-aarch64-unstripped.gz"
# usbmuxd for USB without root (see build-usbmuxd.sh); optional
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    "$here/prebuilt.sh" usbmuxd-android "$out_dir/prebuilt-usbmuxd" \
        --input Android/build-usbmuxd.sh --input Android/usbmuxd --salt "api $api" \
        -- "$here/build-usbmuxd.sh" "$out_dir/prebuilt-usbmuxd" \
        && cp "$out_dir/prebuilt-usbmuxd/xtool-usbmuxd" "$out_dir/xtool-android-aarch64/bin/" \
        || echo "warning: building xtool-usbmuxd failed; USB support left out" >&2
fi
# Local Mac anisette helper (XTL_ANISETTE=local, see build-adi.sh); optional
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    "$here/prebuilt.sh" xtool-adi-android "$out_dir/prebuilt-adi" \
        --input Android/build-adi.sh --input Android/adi --salt "api $api" \
        -- "$here/build-adi.sh" "$out_dir/prebuilt-adi" \
        && cp "$out_dir/prebuilt-adi/xtool-adi" "$out_dir/xtool-android-aarch64/bin/" \
        || echo "warning: building xtool-adi failed; local anisette left out" >&2
fi
# CoreDevice library for iOS 17+ launch/debug (see build-idevice.sh); optional
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    "$here/prebuilt.sh" idevice-android "$out_dir/prebuilt-idevice" \
        --input Android/build-idevice.sh --input Android/idevice-xtool.patch \
        --salt "api $api" --salt "$(rustc --version 2>/dev/null)" \
        -- "$here/build-idevice.sh" "$out_dir/prebuilt-idevice" \
        && mkdir -p "$out_dir/xtool-android-aarch64/lib" \
        && cp "$out_dir/prebuilt-idevice/libidevice_ffi.so" "$out_dir/xtool-android-aarch64/lib/" \
        || echo "warning: building libidevice_ffi failed; iOS 17+ launch left out" >&2
fi
# Cable-free pairing (iOS 27) and the devices paired that way (see build-devicelink.sh); optional
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    "$here/prebuilt.sh" devicelink-android "$out_dir/prebuilt-devicelink" \
        --input Android/build-devicelink.sh --input iOS/DeviceLink/Cargo.toml --input iOS/DeviceLink/Cargo.lock \
        --input iOS/DeviceLink/rust-toolchain.toml --input iOS/DeviceLink/src --salt "api $api" \
        -- "$here/build-devicelink.sh" "$out_dir/prebuilt-devicelink" \
        && mkdir -p "$out_dir/xtool-android-aarch64/lib" \
        && cp "$out_dir/prebuilt-devicelink/libdevicelink.so" "$out_dir/xtool-android-aarch64/lib/" \
        || echo "warning: building libdevicelink failed; pairing without a cable left out" >&2
fi
cp "$here/install-in-termux.sh" "$here/adopt-sdk.sh" "$here/xtool-update" "$here/xtool-usb" "$here/xtool-link" "$here/xtool-coredevice-test" "$out_dir/xtool-android-aarch64/"
printf "xtool %s (commit %s, built %s)\n" "${XTOOL_VERSION:-dev}" "$(git -C "$xtool_dir" rev-parse --short HEAD 2>/dev/null)" "$(date -u +%FT%TZ)" > "$out_dir/xtool-android-aarch64/BUILD_INFO"
# The SwiftBuild helper: CI adds it in a later job (android.yml); local builds build it here.
if [[ -z "${GITHUB_ACTIONS:-}" ]]; then
    XTL_ANDROID_PRODUCT=xtool-swb "$0" "$xtool_dir" "$out_dir"
    cp -R "$out_dir/xtool-swb/." "$out_dir/xtool-android-aarch64/bin/"
    rm -f "$out_dir/xtool-android-aarch64/bin/xtool-swb-unstripped.gz"
fi
tar -C "$out_dir" -czf "$out_dir/xtool-android-aarch64.tar.gz" xtool-android-aarch64
echo "built $out_dir/xtool-android-aarch64.tar.gz"
file "$bin" || true
