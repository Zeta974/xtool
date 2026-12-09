#!/usr/bin/env bash
# Feasibility spike: cross-compile SwiftBuild (Apple's build engine, xtool-org fork used by
# upstream xtool 2.0) for Android aarch64, as the standalone `swbuild` CLI plus its build
# service. Nothing in xtool uses it yet; this only answers "does SwiftBuild build and start
# on Termux?". Called by ci.sh (XTL_CI_BUILD_SCRIPT) after the toolchain and SDK are set up.
#
# usage: swiftbuild-spike.sh <xtool-checkout> [outdir]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out_dir="$(mkdir -p "${2:-$PWD/dist}" && cd "${2:-$PWD/dist}" && pwd)"
api="${ANDROID_API:-28}"
triple="aarch64-unknown-linux-android${api}"
prefix=/data/data/com.termux/files/usr
# xtool-org/swift-build, branch release/6.4.x (what upstream xtool 2.0 pins).
swb_repo=https://github.com/xtool-org/swift-build
swb_rev="${SWB_REV:-99791cd680907523337e4b8477e5867764d2cb24}"
src="${SWB_SRC:-$HOME/.cache/swift-build-src}"

if [[ ! -d "$src/.git" ]]; then
    git clone --filter=blob:none "$swb_repo" "$src"
fi
git -C "$src" fetch -q origin "$swb_rev" || true
git -C "$src" checkout -q --force "$swb_rev"
git -C "$src" clean -qfdx -e .build
git -C "$src" apply "$here/patches/swift-build.patch"

cd "$src"
# Termux has ncurses, but the Swift SDK for Android doesn't: build llbuild without terminfo.
# Android has no system sqlite for the SDK either; llbuild then embeds its own (Package.swift).
export LLBUILD_NO_TERMINFO=1
t0=$SECONDS
for product in swbuild SWBBuildServiceBundle; do
    swift build -c release --product "$product" \
        --swift-sdk "$triple" \
        --static-swift-stdlib \
        -Xlinker -rpath -Xlinker "$prefix/lib"
done
[[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::notice title=timing::swift-build compile took $((SECONDS - t0))s"

bin_path="$(swift build -c release --swift-sdk "$triple" --show-bin-path)"
pkg="$out_dir/swiftbuild-android-aarch64"
rm -rf "$pkg" && mkdir -p "$pkg/bin"
cp "$bin_path/swbuild" "$bin_path/SWBBuildServiceBundle" "$pkg/bin/"
# Specs (.xcspec) ship as SwiftPM resource bundles next to the executables.
find "$bin_path" -maxdepth 1 \( -name "*.resources" -o -name "*.bundle" \) -exec cp -R {} "$pkg/bin/" \;
strip_tool="${ANDROID_NDK_HOME:+$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip}"
"${strip_tool:-llvm-strip}" "$pkg/bin/swbuild" "$pkg/bin/SWBBuildServiceBundle" || echo "warning: strip failed" >&2
printf "swift-build %s + Android/patches/swift-build.patch (built %s)\n" "$swb_rev" "$(date -u +%FT%TZ)" > "$pkg/BUILD_INFO"
tar -C "$out_dir" -czf "$out_dir/swiftbuild-android-aarch64.tar.gz" swiftbuild-android-aarch64
ls -la "$pkg/bin"
file "$pkg/bin/swbuild" || true
