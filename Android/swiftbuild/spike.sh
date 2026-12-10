#!/usr/bin/env bash
# Feasibility spike: cross-compile SwiftBuild (Apple's build engine, xtool-org fork used by
# upstream xtool 2.0) for Android aarch64, as the standalone `swbuild` CLI plus its build
# service. Nothing in xtool uses it yet; this only answers "does SwiftBuild build and start
# on Termux?". Called by ci.sh (XTL_CI_BUILD_SCRIPT) after the toolchain and SDK are set up.
#
# usage: spike.sh <xtool-checkout> [outdir]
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
git -C "$src" apply "$here/swift-build.patch"

cd "$src"
# Diagnostics for the C++ runtime the static Swift runtime expects (std::__ndk1::__hash_memory).
nm_tool="${ANDROID_NDK_HOME:+$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm}"
echo "::group::libc++ diagnostics"
for f in $(find "$HOME/.config/swiftpm/swift-sdks" "$HOME/.swiftpm/swift-sdks" -name "static-stdlib-args.lnk" -path "*android*" 2>/dev/null); do
    echo "== $f"; cat "$f"; echo
done
find "$HOME/.config/swiftpm/swift-sdks" "$HOME/.swiftpm/swift-sdks" "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android" "$prefix/lib" \
    -maxdepth 8 \( -name "libc++*" -o -name "libstdc++*" \) 2>/dev/null | while read -r f; do
    n="$("${nm_tool:-llvm-nm}" -D --defined-only "$f" 2>/dev/null | grep -c __hash_memory || true)"
    if [[ "$n" == 0 ]]; then n="$("${nm_tool:-llvm-nm}" --defined-only "$f" 2>/dev/null | grep -c __hash_memory || true)"; fi
    echo "$f hash_memory=$n"
done || true
ls -la "$prefix/lib" | grep -E "c\+\+|stdc" || true
echo "::endgroup::"
# Termux has ncurses, but the Swift SDK for Android doesn't: build llbuild without terminfo.
# Android has no system sqlite for the SDK either; llbuild then embeds its own (Package.swift).
export LLBUILD_NO_TERMINFO=1
t0=$SECONDS
for product in swbuild SWBBuildServiceBundle; do
    # Native build system like cross-build.sh. llbuild is C++: its objects need a libc++
    # newer than the NDK's stub (std::__ndk1::__hash_memory), so link Termux's libc++_shared,
    # which is on the phone anyway (install-in-termux.sh installs libc++).
    swift build -c release --product "$product" \
        --build-system native \
        --swift-sdk "$triple" \
        --static-swift-stdlib \
        -Xlinker -rpath -Xlinker "$prefix/lib" \
        -Xlinker -L"$prefix/lib" \
        -Xlinker "$prefix/lib/libc++_shared.so"
done
[[ -n "${GITHUB_ACTIONS:-}" ]] && echo "::notice title=timing::swift-build compile took $((SECONDS - t0))s"

bin_path="$(swift build -c release --build-system native --swift-sdk "$triple" --show-bin-path)"
pkg="$out_dir/swiftbuild-android-aarch64"
rm -rf "$pkg" && mkdir -p "$pkg/bin"
cp "$bin_path/swbuild" "$bin_path/SWBBuildServiceBundle" "$pkg/bin/"
# Specs (.xcspec) ship as SwiftPM resource bundles next to the executables.
find "$bin_path" -maxdepth 1 \( -name "*.resources" -o -name "*.bundle" \) -exec cp -R {} "$pkg/bin/" \;
strip_tool="${ANDROID_NDK_HOME:+$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip}"
"${strip_tool:-llvm-strip}" "$pkg/bin/swbuild" "$pkg/bin/SWBBuildServiceBundle" || echo "warning: strip failed" >&2
printf "swift-build %s + Android/swiftbuild/swift-build.patch (built %s)\n" "$swb_rev" "$(date -u +%FT%TZ)" > "$pkg/BUILD_INFO"
tar -C "$out_dir" -czf "$out_dir/swiftbuild-android-aarch64.tar.gz" swiftbuild-android-aarch64
ls -la "$pkg/bin"
file "$pkg/bin/swbuild" || true
