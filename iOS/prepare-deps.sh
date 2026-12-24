#!/usr/bin/env bash
# Put dependencies that need iOS fixes into `swift package edit` mode and patch them.
#
# - swift-build: iOS SDKs have no Darwin.ar module, so SWBUtil can't see the archive
#   header layout (ar_hdr, SARMAG). SWBCSupport provides it on iOS too.
#
# Patches are iOS/patches/<package-identity>.patch, as for Android (Android/prepare-deps.sh).
#
# usage: prepare-deps.sh <xtool-checkout>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
xtool_dir="$(cd "${1:?usage: $0 <xtool-checkout>}" && pwd)"

cd "$xtool_dir"
# Resolve first: `swift package edit` on a fresh machine can trip over a half-filled cache.
swift package resolve
for patch in "$here"/patches/*.patch; do
    [[ -e "$patch" ]] || continue
    name="$(basename "$patch" .patch)"
    dir="$(ls Packages 2>/dev/null | grep -ix "$name" | head -1 || true)"
    if [[ -z "$dir" ]]; then
        swift package edit "$name"
        dir="$(ls Packages | grep -ix "$name" | head -1)"
    fi
    if git -C "Packages/$dir" apply --check "$patch" 2>/dev/null; then
        git -C "Packages/$dir" apply "$patch"
        echo "patched $dir"
    else
        echo "$name: patch already applied or does not apply" >&2
    fi
done
