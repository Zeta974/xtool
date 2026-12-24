#!/data/data/com.termux/files/usr/bin/bash
# Install a prebuilt xtool (from the CI tarball) into Termux. Also used by `xtool-update`.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
# runtime libraries the binary links against, plus swift for `xtool dev` and what the build
# scripts of CocoaPods projects use (rsync, file, rev)
# Only install what is missing: `pkg install` would also upgrade installed packages, and an
# xtool update shouldn't pull a new 130 MB swift (run `pkg upgrade` for that).
missing=()
for p in swift libimobiledevice libplist libusbmuxd openssl liblzma zlib libc++ zip unzip curl \
    libusb libimobiledevice-glue termux-api rsync file util-linux; do
    dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p")
done
(( ${#missing[@]} == 0 )) || pkg install -y "${missing[@]}"
# The binary lives in libexec/xtool with its resource bundles (SwiftBuild's specs), which
# Foundation looks up next to the real executable; bin/xtool links to it.
rm -rf "$PREFIX/libexec/xtool"
mkdir -p "$PREFIX/libexec/xtool"
install -m 755 "$here/bin/xtool" "$PREFIX/libexec/xtool/xtool"
# SwiftBuild helper (`xtool dev build --swiftbuild`), found next to the real xtool binary
[[ -f "$here/bin/xtool-swb" ]] && install -m 755 "$here/bin/xtool-swb" "$PREFIX/libexec/xtool/xtool-swb"
for res in "$here"/bin/*.resources "$here"/bin/*.bundle; do
    [[ -d "$res" ]] && cp -R "$res" "$PREFIX/libexec/xtool/"
done
rm -f "$PREFIX/bin/xtool"
ln -s ../libexec/xtool/xtool "$PREFIX/bin/xtool"
for tool in xtool-update adopt-sdk.sh xtool-usb xtool-link xtool-coredevice-test; do
    [[ -f "$here/$tool" ]] && install -m 755 "$here/$tool" "$PREFIX/bin/${tool%.sh}"
done
# USB without root: usbmuxd that adopts the fd from termux-usb (run via xtool-usb)
[[ -f "$here/bin/xtool-usbmuxd" ]] && install -m 755 "$here/bin/xtool-usbmuxd" "$PREFIX/bin/xtool-usbmuxd"
# Local Mac anisette without a server (XTL_ANISETTE=local)
[[ -f "$here/bin/xtool-adi" ]] && install -m 755 "$here/bin/xtool-adi" "$PREFIX/bin/xtool-adi"
# CoreDevice library for iOS 17+ launch and developer disk image mounting (loaded at runtime)
[[ -f "$here/lib/libidevice_ffi.so" ]] && install -m 644 "$here/lib/libidevice_ffi.so" "$PREFIX/lib/libidevice_ffi.so"
# Pairing with iPhones without a cable (`xtool wifi pair --wireless`, loaded at runtime)
[[ -f "$here/lib/libdevicelink.so" ]] && install -m 644 "$here/lib/libdevicelink.so" "$PREFIX/lib/libdevicelink.so"
[[ -f "$here/BUILD_INFO" ]] && cat "$here/BUILD_INFO"
echo "Installed: $(command -v xtool)"
xtool --version || true
echo "Update later with: xtool-update"
echo "Next: run \`xtool setup\` (login, SDK, device), and \`xtool doctor\` any time to check everything."
