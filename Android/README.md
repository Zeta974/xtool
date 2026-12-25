# Android (Termux) support

Scripts to build and run xtool on Android, natively inside Termux.
Install (or update) in one line, then run `xtool setup`:

```sh
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/main/Android/xtool-update | bash
xtool setup     # login, SDK, connecting the iPhone
xtool doctor    # check everything, any time
```

## With a Mac

`mac/xtool-mac` is the Mac side: it reaches the phone over SSH on the same Wi-Fi, so nothing
is copied by hand. It only uses what macOS has (ssh, tar, rsync, python3, Xcode's tools).

```sh
# on the Mac
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/main/Android/mac/xtool-mac \
  -o /usr/local/bin/xtool-mac && chmod +x /usr/local/bin/xtool-mac
xtool-mac link                 # prints `xtool link <address>`: run that in Termux (once)
xtool-mac sdk                  # the SDK of this Mac's Xcode, installed on the phone
xtool-mac sdk --xcode 26.2     # another Xcode on this Mac
xtool-mac sdk 27.2             # an Xcode this Mac lacks: the phone downloads it with your Apple ID
xtool-mac compare ~/MyApp ~/src/MyApp   # build on both, diff the apps
xtool-mac push file… / pull path… / run xtool doctor
```

`xtool-mac sdk` sends only the parts of Xcode.app the SDK is made from (a few GB), then runs
`xtool sdk install --slim` on the phone, so the phone builds with exactly the Mac's Xcode SDK.
Without a Mac, `xtool sdk get 26.3` on the phone downloads that Xcode with the Apple ID of
`xtool auth login` and installs its SDK (`--browser` downloads it in the browser instead).

## What is in this folder

- `cross-build.sh <xtool-dir> [outdir]`: cross-compile on Linux with the Swift SDK for Android (used by CI).
- `termux-build.sh`: build on the phone.
- `install-in-termux.sh`: install the CI tarball in Termux (also installs `xtool-update`).
- `xtool-update`: one-command update from the rolling `android-latest` release, which CI publishes for every push to `main`; `--pr <n>` / `--branch <name>` installs the test build of a PR or branch (CI publishes one per branch as `android-branch-<branch>`).
- `adopt-sdk.sh`: deprecated; `xtool sdk install darwin.xtoolsdk` now makes an SDK built on a PC usable from Termux.
- `prepare-rcodesign.sh`: add an Android slice to the swift-rcodesign artifact bundle.
- `build-idevice.sh <lib-dir>`: build libidevice_ffi.so (iOS 17+ CoreDevice tunnel, launch, developer disk image), loaded by xtool at runtime.
- `build-devicelink.sh`: build `libdevicelink.so` ([iOS/DeviceLink](../iOS/DeviceLink)), which pairs with iPhones
  without a cable and talks to them afterwards, loaded by xtool at runtime.
- `build-adi.sh <outdir>`: build `xtool-adi` (`adi/xtool-adi.cpp`), the anisette helper and server.
- `build-swb-helper.sh`: build `xtool-swb`, the Swift Build engine (used by CI).
- `build-usbmuxd.sh`: build `xtool-usbmuxd`, usbmuxd with an fd mode (`usbmuxd/fd-mode.patch`): it adopts a USB
  device fd (`USBMUXD_USB_FD`) instead of scanning USB, so it runs without root.
- `xtool-link` (run it as `xtool link`): phone side of `xtool-mac link` (SSH key from the Mac, sshd started with Termux).
- `mac/xtool-mac`: the Mac side (see above).
- `xtool-usb` (run it as `xtool usb`): Termux launcher that gets the iPhone's fd from `termux-usb` (Termux:API) and runs `xtool-usbmuxd` on it.

## Installing to an iPhone

- **Wi-Fi**: on a computer with the iPhone plugged in, `xtool wifi pair` writes `<udid>.plist`. Copy it to the
  phone, then `xtool wifi serve --pairing-file <udid>.plist --address <iPhone IP>` and use xtool in another session.
- **Wi-Fi without a cable (iOS 27 or later)**: `xtool wifi pair --wireless`, then on the iPhone open Settings ›
  Privacy & Security › Developer Mode, pick "xtool on Android", enter the iPhone's passcode, then type the code xtool shows. `xtool dev` and `xtool install`
  then find the iPhone by themselves.
- **USB (no root)**: `xtool-usb`, accept the Android prompt, and use xtool in another session.

## Anisette server

Apple asks for "anisette" data at every Apple ID login: proof that the request comes from a known
device. xtool makes it on the phone with `xtool-adi`, so it needs no public anisette server. On
Android this is the default, and there is nothing to set up.

`xtool-adi` can also be the anisette server for xtool on another machine:

```sh
xtool-adi serve                               # only for this phone, http://127.0.0.1:6969
xtool-adi serve --host 0.0.0.0 --port 6969    # for the devices on your Wi-Fi

# on the other machine
export XTL_ANISETTE_URL=http://<phone IP>:6969
xtool auth login
```

- It speaks the anisette v3 protocol that SideStore and other tools use. Only xtool has been tried with it.
- It keeps nothing: the client stores its own device data, and talks to Apple itself.
- It has no password or encryption, so only use `--host 0.0.0.0` on a network you trust.
- `XTL_ANISETTE=server` makes xtool use public anisette servers instead, `XTL_ANISETTE=local` goes
  back. xtool remembers the choice. To Apple each is another device, so switching logs you out.
- If Apple refuses the login with an error like -29004, start over as a new device:
  `xtool auth logout --reset-2fa`, then `xtool auth login`.

## Swift Build

`xtool dev --swiftbuild` (or `XTL_XCODE_BUILD=swiftbuild`) builds with the engine Xcode uses, which
runs in its own program, `xtool-swb`. xtool gives it stand-ins for the Mac tools it starts, and puts
the ones Run Script phases use (`xcrun`, `PlistBuddy`, `lipo`, `ditto`, `codesign`, `actool`) on
their path. Without the option, xtool turns the project into a Swift package and builds that.

## Metal shaders

xtool compiles `.metal` files into `default.metallib` like Xcode, with Apple's
"Metal Developer Tools for Windows" run under Wine (Hangover's FEX emulates the x86_64 compiler):

```sh
pkg install x11-repo && pkg install hangover-wine 7zip
xtool metal-toolchain install            # finds or downloads the installer (see below)
xtool metal-toolchain install <installer>.exe   # or give it yourself
xtool metal-toolchain status
```

- Without a path, `install` first tries your `xtool auth` Apple ID login to download Apple's installer
  (experimental: Apple may not accept Xcode's login token for downloads). Otherwise it uses a Metal
  installer already in your Download folder, or opens Apple's download page and waits for it there
  (run `termux-setup-storage` once so xtool can see that folder).
- The installer is unpacked with 7-Zip rather than run, because Hangover's 32-bit emulation fails on Android.
- Termux's `hangover-wine` 11.16 ships without Hangover's emulator DLLs (`libarm64ecfex.dll` etc.), so
  `install` fetches them from Hangover's GitHub release (about 2.3 MB via range requests, checksum-verified).
- Shaders of Xcode projects (Sources phase) are compiled with the target's `MTL_*` settings; in `xtool.yml`,
  list them under `metalSources` (and optionally `metalFlags`).
- The compiled shader code matches Xcode's, but the compiler version recorded in the file
  (Windows tools 32023.850 vs Xcode 26's 32023.864) differs; xtool warns about it.

## Build speed

A repeated build only redoes what changed: xtool keeps the files it generates, the compiled
asset catalogs (`xtool/.xtool-assets`), the compiled SDK modules (shared by all projects) and,
for a day, the provisioning profile. These variables help to measure it or to rule it out:

- `XTL_TIMINGS=1` prints how long each step of a build and install took.
- `XTL_SHARED_MODULE_CACHE=0` compiles the SDK modules separately for each project.
- `XTL_PROVISIONING_CACHE=0` asks Apple for a new provisioning profile on every install.
