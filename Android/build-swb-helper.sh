#!/usr/bin/env bash
# CI: the SwiftBuild helper (xtool-swb) for Android, reused from an earlier run of any branch
# when nothing it's built from changed (see prebuilt.sh). Run through ci.sh
# (XTL_CI_BUILD_SCRIPT), so the Swift toolchain, Swift SDK and Termux libraries are set up.
#
# usage: build-swb-helper.sh <xtool-checkout> <outdir>   → <outdir>/xtool-swb/
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
xtool_dir="$(cd "${1:?usage: $0 <xtool-checkout> <outdir>}" && pwd)"
out_dir="$(mkdir -p "${2:?}" && cd "$2" && pwd)"

cd "$xtool_dir"
inputs=()
while IFS= read -r path; do inputs+=(--input "$path"); done < <(
    swift package dump-package | python3 "$here/lib/target-inputs.py" xtool-swb "$xtool_dir"
)
(( ${#inputs[@]} > 2 )) || { echo "could not list xtool-swb's sources" >&2; exit 1; }

# Everything else the build depends on: package graph, Android patches and build scripts.
"$here/prebuilt.sh" xtool-swb-android "$out_dir/xtool-swb" "${inputs[@]}" \
    --input Package.swift --input Package.resolved \
    --input Android/patches --input Android/prepare-deps.sh --input Android/cross-build.sh \
    --input Android/ci.sh --input Android/fetch-termux-deps.py --input Android/build-swb-helper.sh \
    --salt "swift ${SWIFT_VERSION:-} sdk ${ANDROID_SDK_CHECKSUM:-} api ${ANDROID_API:-28}" \
    -- env XTL_ANDROID_PRODUCT=xtool-swb "$here/cross-build.sh" "$xtool_dir" "$out_dir"
ls -la "$out_dir/xtool-swb"
