#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# runtime libraries the binary links against, plus swift for `xtool dev`
pkg install -y swift libimobiledevice libplist libusbmuxd openssl liblzma zlib libc++ zip unzip
install -m 755 "$here/bin/xtool" "$PREFIX/bin/xtool"
echo "Installed: $(command -v xtool)"
xtool --version || true
