#!/usr/bin/env bash
# Give xtool's signing library (swift-rcodesign, a Rust static library shipped as a
# SwiftPM artifact bundle) an Android slice.
#
# Upstream ships macOS/iOS/linux-gnu slices only, so SwiftPM finds no variant for
# *-linux-android. We put the package in "edit" mode, unpack the release bundle,
# build librcodesign_ffi.a for aarch64-linux-android and register it.
#
# usage: prepare-rcodesign.sh <xtool-checkout>
#   cross build: set ANDROID_NDK_HOME (and have rustup on PATH)
#   on-device (Termux): needs `pkg install rust`; nothing else
set -euo pipefail

xtool_dir="$(cd "${1:?usage: $0 <xtool-checkout>}" && pwd)"
api="${ANDROID_API:-28}"
rust_target=aarch64-linux-android
here="$(cd "$(dirname "$0")" && pwd)"

cd "$xtool_dir"
if [[ ! -d Packages/swift-rcodesign ]]; then
    swift package edit swift-rcodesign
fi
cd Packages/swift-rcodesign

# 1. Switch the remote binary target to a local bundle that we can add slices to.
url="$(sed -n 's/.*url: "\(https:[^"]*RCodesignBinary[^"]*\.zip\)".*/\1/p' Package.swift)"
if [[ -n "$url" ]]; then
    rm -rf out && mkdir -p out
    curl -fsSL "$url" -o out/bundle.zip
    (cd out && unzip -q bundle.zip && rm bundle.zip)
    bundle_path="$(cd out && find . -maxdepth 2 -name 'RCodesignBinary.artifactbundle' -type d | head -1)"
    bundle_path="out/${bundle_path#./}"
    python3 - "$bundle_path" <<'PY'
import re, sys
bundle = sys.argv[1]
s = open("Package.swift").read()
s = re.sub(r'url: "https:[^"]*RCodesignBinary[^"]*\.zip",\s*checksum: "[0-9a-f]+"',
           f'path: "{bundle}"', s)
# Rust's std on Android needs these from Bionic/NDK.
s = s.replace('.linkedLibrary("util", .when(platforms: [.linux]))',
              '.linkedLibrary("util", .when(platforms: [.linux])),\n'
              '                .linkedLibrary("dl", .when(platforms: [.android])),\n'
              '                .linkedLibrary("m", .when(platforms: [.android])),\n'
              '                .linkedLibrary("log", .when(platforms: [.android]))')
open("Package.swift", "w").write(s)
PY
fi
bundle_path="$(sed -n 's/.*path: "\(out\/[^"]*artifactbundle\)".*/\1/p' Package.swift | head -1)"
[[ -n "$bundle_path" ]] || { echo "could not find local artifact bundle path" >&2; exit 1; }

# 2. Build the Rust static library for Android.
if [[ -n "${ANDROID_NDK_HOME:-}" ]]; then
    tc="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
    export CC_aarch64_linux_android="$tc/aarch64-linux-android${api}-clang"
    export AR_aarch64_linux_android="$tc/llvm-ar"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
    strip="$tc/llvm-strip"
    rustup target add "$rust_target" >/dev/null
else
    strip="$(command -v llvm-strip || command -v strip)"
fi
slice="$bundle_path/aarch64-unknown-linux-android"
mkdir -p "$slice"
build_lib() {
    cargo build --locked --release --target "$rust_target"
    cp "${CARGO_TARGET_DIR:-target}/$rust_target/release/librcodesign_ffi.a" "$1/"
    "$strip" --strip-debug "$1/librcodesign_ffi.a" 2>/dev/null || true
}
if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    # CI: reuse the library from an earlier run of any branch (see prebuilt.sh).
    export -f build_lib
    export rust_target strip
    "$here/prebuilt.sh" rcodesign-android "$PWD/out/prebuilt" \
        --input Android/prepare-rcodesign.sh \
        --salt "rcodesign $(python3 -c 'import json,sys; print([p["state"].get("revision") for p in json.load(open(sys.argv[1]))["pins"] if p["identity"] == "swift-rcodesign"])' "$xtool_dir/Package.resolved")" \
        --salt "api $api" --salt "$(rustc --version 2>/dev/null)" \
        -- bash -c 'build_lib "$0"' "$PWD/out/prebuilt"
    cp out/prebuilt/librcodesign_ffi.a "$slice/"
else
    build_lib "$slice"
fi

python3 "$here/lib/add-android-variant.py" "$bundle_path"
echo "swift-rcodesign: Android slice ready in $slice"
