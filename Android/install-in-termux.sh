#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux. Also used by `xtool-update`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# runtime libraries the binary links against, plus swift for `xtool dev`
pkg install -y swift libimobiledevice libplist libusbmuxd openssl liblzma zlib libc++ zip unzip curl \
    libusb libimobiledevice-glue termux-api
install -m 755 "$here/bin/xtool" "$PREFIX/bin/xtool"
for tool in xtool-update adopt-sdk.sh xtool-usb xtool-link xtool-coredevice-test; do
    [[ -f "$here/$tool" ]] && install -m 755 "$here/$tool" "$PREFIX/bin/${tool%.sh}"
done
# USB without root: usbmuxd that adopts the fd from termux-usb (run via xtool-usb)
[[ -f "$here/bin/xtool-usbmuxd" ]] && install -m 755 "$here/bin/xtool-usbmuxd" "$PREFIX/bin/xtool-usbmuxd"
# Local Mac anisette without a server (XTL_ANISETTE=local)
[[ -f "$here/bin/xtool-adi" ]] && install -m 755 "$here/bin/xtool-adi" "$PREFIX/bin/xtool-adi"
# CoreDevice library for iOS 17+ launch and developer disk image mounting (loaded at runtime)
[[ -f "$here/lib/libidevice_ffi.so" ]] && install -m 644 "$here/lib/libidevice_ffi.so" "$PREFIX/lib/libidevice_ffi.so"
[[ -f "$here/BUILD_INFO" ]] && cat "$here/BUILD_INFO"
echo "Installed: $(command -v xtool)"
xtool --version || true
echo "Update later with: xtool-update"
echo "Next: run \`xtool setup\` (login, SDK, device), and \`xtool doctor\` any time to check everything."
