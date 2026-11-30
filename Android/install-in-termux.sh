#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux. Also used by `xtool-update`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# runtime libraries the binary links against, plus swift for `xtool dev`
pkg install -y swift libimobiledevice libplist libusbmuxd openssl liblzma zlib libc++ zip unzip curl
install -m 755 "$here/bin/xtool" "$PREFIX/bin/xtool"
for tool in xtool-update adopt-sdk.sh; do
    [[ -f "$here/$tool" ]] && install -m 755 "$here/$tool" "$PREFIX/bin/${tool%.sh}"
done
[[ -f "$here/BUILD_INFO" ]] && cat "$here/BUILD_INFO"
echo "Installed: $(command -v xtool)"
xtool --version || true
echo "Update later with: xtool-update"
