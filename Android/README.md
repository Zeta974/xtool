# Android (Termux) support

Scripts to build and run xtool on Android, natively inside Termux.
Install (or update) in one line, then run `xtool setup`:

```sh
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/claude/project-thread-22r9zr/Android/xtool-update | bash
xtool setup     # login, SDK, connecting the iPhone
xtool doctor    # check everything, any time
```

Feasibility notes and the plan: https://github.com/Zeta974/xtool-android-port (docs/feasibility.md).

- `cross-build.sh <xtool-dir> [outdir]`: cross-compile on Linux with the Swift SDK for Android (used by CI).
- `termux-build.sh`: build on the phone.
- `install-in-termux.sh`: install the CI tarball in Termux (also installs `xtool-update`).
- `xtool-update`: one-command update from the rolling `android-latest` release.
- `adopt-sdk.sh`: deprecated; `xtool sdk install darwin.xtoolsdk` now makes an SDK built on a PC usable from Termux.
- `prepare-rcodesign.sh`: add an Android slice to the swift-rcodesign artifact bundle.
- `build-idevice.sh <lib-dir>`: build libidevice_ffi.so (iOS 17+ CoreDevice tunnel, launch, developer disk image), loaded by xtool at runtime.
- `build-usbmuxd.sh`: build `xtool-usbmuxd`, usbmuxd with an fd mode (`usbmuxd/fd-mode.patch`): it adopts a USB
  device fd (`USBMUXD_USB_FD`) instead of scanning USB, so it runs without root.
- `xtool-usb` (run it as `xtool usb`): Termux launcher that gets the iPhone's fd from `termux-usb` (Termux:API) and runs `xtool-usbmuxd` on it.

## Installing to an iPhone

- **Wi-Fi**: on a computer with the iPhone plugged in, `xtool wifi pair` writes `<udid>.plist`. Copy it to the
  phone, then `xtool wifi serve --pairing-file <udid>.plist --address <iPhone IP>` and use xtool in another session.
- **USB (no root)**: `xtool-usb`, accept the Android prompt, and use xtool in another session.
