#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# runtime libraries the binary links against, plus swift for `xtool dev`
pkg install -y swift libimobiledevice libplist libusbmuxd openssl liblzma zlib libc++ zip unzip \
    libusb libimobiledevice-glue termux-api
install -m 755 "$here/bin/xtool" "$PREFIX/bin/xtool"
# USB without root: usbmuxd that adopts the fd from termux-usb, and its launcher
if [[ -f "$here/bin/xtool-usbmuxd" ]]; then
    install -m 755 "$here/bin/xtool-usbmuxd" "$PREFIX/bin/xtool-usbmuxd"
    install -m 755 "$here/xtool-usb" "$PREFIX/bin/xtool-usb"
fi
echo "Installed: $(command -v xtool)"
xtool --version || true
