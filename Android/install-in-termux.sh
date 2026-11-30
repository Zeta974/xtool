#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
pkg install -y swift libimobiledevice openssl libxml2 zip unzip
install -m 755 "$here/bin/xtool" "$PREFIX/bin/xtool"
echo "Installed: $(command -v xtool)"
xtool --version || true
