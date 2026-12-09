# Android (Termux) support

Scripts to build and run xtool on Android, natively inside Termux.
Feasibility notes and the plan: https://github.com/Zeta974/xtool-android-port (docs/feasibility.md).

- `cross-build.sh <xtool-dir> [outdir]`: cross-compile on Linux with the Swift SDK for Android (used by CI).
- `termux-build.sh`: build on the phone.
- `install-in-termux.sh`: install the CI tarball in Termux (also installs `xtool-update`).
- `xtool-update`: one-command update from the rolling `android-latest` release.
- `adopt-sdk.sh`: make a Darwin SDK built on a PC usable from Termux.
- `prepare-rcodesign.sh`: add an Android slice to the swift-rcodesign artifact bundle.
- `build-idevice.sh <lib-dir>`: build libidevice_ffi.so (iOS 17+ CoreDevice tunnel, launch, developer disk image), loaded by xtool at runtime.
- `build-usbmuxd.sh`: build `xtool-usbmuxd`, usbmuxd with an fd mode (`usbmuxd/fd-mode.patch`): it adopts a USB
  device fd (`USBMUXD_USB_FD`) instead of scanning USB, so it runs without root.
- `xtool-usb`: Termux launcher that gets the iPhone's fd from `termux-usb` (Termux:API) and runs `xtool-usbmuxd` on it.

## Installing to an iPhone

- **Wi-Fi**: on a computer with the iPhone plugged in, `xtool wifi pair` writes `<udid>.plist`. Copy it to the
  phone, then `xtool wifi serve --pairing-file <udid>.plist --address <iPhone IP>` and use xtool in another session.
- **USB (no root)**: `xtool-usb`, accept the Android prompt, and use xtool in another session.

## Metal shaders

xtool compiles `.metal` files into `default.metallib` like Xcode, with Apple's
"Metal Developer Tools for Windows" run under Wine (Hangover's FEX emulates the x86_64 compiler):

```sh
pkg install x11-repo && pkg install hangover-wine 7zip
# Installer: https://developer.apple.com/download/all/?q=metal%20developer%20tools%20for%20windows
xtool metal-toolchain install /sdcard/Download/<installer>.exe
xtool metal-toolchain status
```

- The installer is unpacked with 7-Zip rather than run, because Hangover's 32-bit emulation fails on Android.
- Termux's `hangover-wine` 11.16 ships without Hangover's emulator DLLs (`libarm64ecfex.dll` etc.), so
  `install` fetches them from Hangover's GitHub release (about 2.3 MB via range requests, checksum-verified).
- Shaders of Xcode projects (Sources phase) are compiled with the target's `MTL_*` settings; in `xtool.yml`,
  list them under `metalSources` (and optionally `metalFlags`).
- The compiled shader code matches Xcode's, but the compiler version recorded in the file
  (Windows tools 32023.850 vs Xcode 26's 32023.864) differs; xtool warns about it.
