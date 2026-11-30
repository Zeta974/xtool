#!/usr/bin/env bash
# Cross-compile usbmuxd for Android aarch64 (Termux) with "fd mode": instead of scanning USB
# (which needs root on Android), it adopts a device fd handed over by `termux-usb -e`.
# See usbmuxd/fd-mode.patch and xtool-usb.
#
# Prereqs: ANDROID_NDK_HOME, autotools, and Termux's libusb, libplist and libimobiledevice-glue
# unpacked at /data/data/com.termux/files/usr (fetch-termux-deps.py).
#
# usage: build-usbmuxd.sh <outdir>   → <outdir>/xtool-usbmuxd
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out_dir="$(mkdir -p "${1:?usage: $0 <outdir>}" && cd "$1" && pwd)"
api="${ANDROID_API:-28}"
prefix=/data/data/com.termux/files/usr
# same commit as Termux's usbmuxd package (1.1.1-p20250201)
rev=523f7004dce885fe38b4f80e34a8f76dc8ea98b5

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone -q https://github.com/libimobiledevice/usbmuxd "$work/usbmuxd"
cd "$work/usbmuxd"
git checkout -q "$rev"
git apply "$here/usbmuxd/fd-mode.patch"
# Termux paths, as in Termux's own usbmuxd package
sed -i "s|\"/var/run/usbmuxd|\"$prefix/var/run/usbmuxd|g" src/main.c src/usbmuxd-proto.h
sed -i "s|strdup(\"/var/lib\")|strdup(\"$prefix/var/lib\")|; s|strdup(\"/var/db\")|strdup(\"$prefix/var/db\")|" src/conf.c
grep -q "$prefix/var/lib" src/conf.c

bin="${ANDROID_NDK_HOME:?}/toolchains/llvm/prebuilt/linux-x86_64/bin"
export CC="$bin/aarch64-linux-android${api}-clang"
export AR="$bin/llvm-ar" RANLIB="$bin/llvm-ranlib" STRIP="$bin/llvm-strip"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig" PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export LDFLAGS="-L$prefix/lib -Wl,-rpath,$prefix/lib"
NOCONFIGURE=1 ./autogen.sh
./configure --host=aarch64-linux-android --prefix="$prefix" \
    --without-preflight --without-systemd
make -j"$(nproc)"
"$STRIP" src/usbmuxd
cp src/usbmuxd "$out_dir/xtool-usbmuxd"
file "$out_dir/xtool-usbmuxd" || true
