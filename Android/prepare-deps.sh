#!/usr/bin/env bash
# Put dependencies that need Android fixes into `swift package edit` mode.
#
# - unxip: Android support landed upstream after the 3.3 tag (82db959, "Add support for
#   building on Android"). 3.3 declares its own `zlib`/`getopt` modules, which clash with
#   the Android NDK's module map. Use the fixed commit until unxip tags a release.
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
"$here/prepare-rcodesign.sh" "$xtool_dir"
