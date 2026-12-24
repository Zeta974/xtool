#!/usr/bin/env bash
# Put dependencies that need Android fixes into `swift package edit` mode.
#
# - unxip: Android support landed upstream after the 3.3 tag (82db959, "Add support for
#   building on Android"). 3.3 declares its own `zlib`/`getopt` modules, which clash with
#   the Android NDK's module map. Use the fixed commit until unxip tags a release.
# - PathKit and XcodeProj: glob() code assumes Darwin/Glibc/Musl. patches/*.patch add
#   os(Android) branches (Bionic has glob() since API 28).
# - swift-subprocess: on kernels that have pidfd_open but not waitid(P_PIDFD) (Android
#   4.19 kernels), child monitoring mixed pidfds and pids and failed with ECHILD.
#   Also always fork/exec on Android: Bionic's posix_spawn hides setup failures as exit 127.
#   Never call clone3/close_range there: the app seccomp filter kills with SIGSYS.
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

# The SwiftBuild helper (xtool-swb) doesn't link the signing library.
[[ -n "${XTL_SKIP_RCODESIGN:-}" ]] || "$here/prepare-rcodesign.sh" "$xtool_dir"
