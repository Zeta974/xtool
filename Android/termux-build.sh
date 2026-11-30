#!/data/data/com.termux/files/usr/bin/bash
# Build xtool natively on the phone, inside Termux (no PC needed).
# Expect 30-90 minutes on a recent phone. See docs/feasibility.md for the
# phantom-process-killer settings to apply first.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="${XTOOL_SRC:-$HOME/xtool}"
branch="${XTOOL_BRANCH:-claude/project-thread-22r9zr}"

pkg install -y swift rust git curl unzip python pkg-config \
    libimobiledevice libplist libusbmuxd openssl libxml2 zip

if [[ ! -d "$src" ]]; then
    git clone --branch "$branch" https://github.com/Zeta974/xtool "$src"
fi

"$here/prepare-rcodesign.sh" "$src"

cd "$src"
# Fewer parallel jobs = fewer child processes for Android's phantom process killer.
swift build -c release --product xtool -j "${JOBS:-2}"
install -m 755 "$(swift build -c release --show-bin-path)/xtool" "$PREFIX/bin/xtool"
xtool --version
