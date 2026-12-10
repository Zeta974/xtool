# Android (Termux) support

Scripts to build and run xtool on Android, natively inside Termux.
Install (or update) in one line, then run `xtool setup`:

```sh
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/claude/project-thread-22r9zr/Android/xtool-update | bash
xtool setup     # login, SDK, connecting the iPhone
xtool doctor    # check everything, any time
```

## With a Mac

`mac/xtool-mac` is the Mac side: it reaches the phone over SSH on the same Wi-Fi, so nothing
is copied by hand. It only uses what macOS has (ssh, tar, rsync, python3, Xcode's tools).

```sh
# on the Mac
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/claude/project-thread-22r9zr/Android/mac/xtool-mac \
  -o /usr/local/bin/xtool-mac && chmod +x /usr/local/bin/xtool-mac
xtool-mac link                 # prints `xtool link <address>`: run that in Termux (once)
xtool-mac sdk                  # the SDK of this Mac's Xcode, installed on the phone
xtool-mac sdk --xcode 26.2     # another Xcode on this Mac; `xtool-mac sdk 27.2` downloads one
xtool-mac compare ~/Convoy-swift ~/src/Convoy-swift   # build on both, diff the apps
xtool-mac push file… / pull path… / run xtool doctor
```

`xtool-mac sdk` sends only the parts of Xcode.app the SDK is made from (a few GB), then runs
`xtool sdk install --slim` on the phone, so the phone builds with exactly the Mac's Xcode SDK.

Feasibility notes and the plan: https://github.com/Zeta974/xtool-android-port (docs/feasibility.md).

- `cross-build.sh <xtool-dir> [outdir]`: cross-compile on Linux with the Swift SDK for Android (used by CI).
- `termux-build.sh`: build on the phone.
- `install-in-termux.sh`: install the CI tarball in Termux (also installs `xtool-update`).
- `xtool-update`: one-command update from the rolling `android-latest` release; `--pr <n>` / `--branch <name>` installs the test build of a PR or branch (CI publishes one per branch as `android-branch-<branch>`).
- `adopt-sdk.sh`: deprecated; `xtool sdk install darwin.xtoolsdk` now makes an SDK built on a PC usable from Termux.
- `prepare-rcodesign.sh`: add an Android slice to the swift-rcodesign artifact bundle.
- `build-idevice.sh <lib-dir>`: build libidevice_ffi.so (iOS 17+ CoreDevice tunnel, launch, developer disk image), loaded by xtool at runtime.
- `build-usbmuxd.sh`: build `xtool-usbmuxd`, usbmuxd with an fd mode (`usbmuxd/fd-mode.patch`): it adopts a USB
  device fd (`USBMUXD_USB_FD`) instead of scanning USB, so it runs without root.
- `xtool-link` (run it as `xtool link`): phone side of `xtool-mac link` (SSH key from the Mac, sshd started with Termux).
- `mac/xtool-mac`: the Mac side (see above).
- `xtool-usb` (run it as `xtool usb`): Termux launcher that gets the iPhone's fd from `termux-usb` (Termux:API) and runs `xtool-usbmuxd` on it.

## Installing to an iPhone

- **Wi-Fi**: on a computer with the iPhone plugged in, `xtool wifi pair` writes `<udid>.plist`. Copy it to the
  phone, then `xtool wifi serve --pairing-file <udid>.plist --address <iPhone IP>` and use xtool in another session.
- **USB (no root)**: `xtool-usb`, accept the Android prompt, and use xtool in another session.
