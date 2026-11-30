#!/usr/bin/env bash
# Put dependencies that need Android fixes into `swift package edit` mode.
#
# - unxip: Android support landed upstream after the 3.3 tag (82db959, "Add support for
#   building on Android"). 3.3 declares its own `zlib`/`getopt` modules, which clash with
#   the Android NDK's module map. Use the fixed commit until unxip tags a release.
# - PathKit (via XcodeProj): unmaintained; picks Darwin unless os(Linux). patches/PathKit.patch
#   adds an os(Android) branch (Bionic has glob() since API 28).
# - swift-rcodesign: no Android slice in the prebuilt bundle; see prepare-rcodesign.sh.
#
# usage: prepare-deps.sh <xtool-checkout>
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
xtool_dir="$(cd "${1:?usage: $0 <xtool-checkout>}" && pwd)"
unxip_rev=82db95977781389688980ba494cf1dfb8c0e63c9

cd "$xtool_dir"
if [[ ! -d Packages/unxip ]]; then
    swift package edit unxip --revision "$unxip_rev"
fi
# Patched dependencies: Android/patches/<package-identity>.patch
for patch in "$here"/patches/*.patch; do
    [[ -e "$patch" ]] || continue
    name="$(basename "$patch" .patch)"
    if [[ ! -d "Packages/$name" ]]; then
        swift package edit "$name"
    fi
    if git -C "Packages/$name" apply --check "$patch" 2>/dev/null; then
        git -C "Packages/$name" apply "$patch"
        echo "patched $name"
    fi
done

"$here/prepare-rcodesign.sh" "$xtool_dir"
