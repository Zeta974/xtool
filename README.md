# xtool for Android

Build, sign and install iPhone apps from an Android phone or tablet. No Mac, no root.

This is a fork of [xtool](https://github.com/xtool-org/xtool), the cross-platform Xcode replacement by Kabir Oberai and contributors. It adds:

- **Android**: xtool runs natively in [Termux](https://termux.dev).
- **Xcode projects**: `.xcodeproj`, `.xcworkspace` and XcodeGen's `project.yml` build without Xcode.
- **An iPhone app** (in progress): xtool itself on iOS, in [iOS/XToolApp](iOS/XToolApp).

The goal is that an app built here is identical to the one Xcode builds. Any difference is a bug.

> [!NOTE]
> This is a work in progress, and most of it was written with AI. Builds are published from the `main` branch as they pass, not as numbered releases. For Linux, Windows or macOS, use [upstream xtool](https://xtool.sh).

## Install on Android

You need a 64-bit ARM device, a USB cable to pair the iPhone once (not needed with iOS 27 or later), Termux from [F-Droid](https://f-droid.org/packages/com.termux/) or [GitHub](https://github.com/termux/termux-app/releases) (not the Play Store), and an Apple ID. A free one works. In Termux:

```sh
curl -fsSL https://raw.githubusercontent.com/Zeta974/xtool/main/Android/xtool-update | bash
xtool setup     # Apple ID, iOS SDK, connecting the iPhone
xtool doctor    # shows what is still missing
```

Then, in the folder of an Xcode project or of an app made with `xtool new Hello`:

```sh
xtool dev                 # build, sign, install and launch on the iPhone
xtool dev build --ipa     # only build an .ipa
```

Run `xtool-update` to get the latest build. [Android/README.md](Android/README.md) has the details: connecting the iPhone, using a Mac's SDK, Metal shaders, and problems you may run into.

## What works

| Area | What xtool handles |
|---|---|
| Projects | Swift packages, Xcode projects and workspaces, XcodeGen, app extensions and widgets, frameworks, Swift packages as dependencies |
| Code | Swift, Objective-C, C, C++, Metal shaders, Swift macros including SwiftData's |
| Resources | Asset catalogs, app icons, storyboards and XIBs, Core Data models, string catalogs, App Intents |
| Signing | Free and paid teams, capabilities, certificates shared between devices |
| iPhone | Install and launch over Wi-Fi or USB, live logs, crash logs |

`--swiftbuild` (experimental) builds with [Swift Build](https://github.com/swiftlang/swift-build), the engine Xcode itself uses. CocoaPods and Carthage projects need it.

[Build Xcode projects](Documentation/xtool.docc/Xcode-projects.md) explains how projects are read and what isn't supported yet.

## Tools brought to Termux

Building an iPhone app takes much more than a Swift compiler, and most of these tools never ran on Android. This is the harder part of the project. `xtool-update` installs all of it except Metal and the PDF and HEIC tools, and nothing needs root.

| Tool | What it does | How it runs on Android | Use it |
|---|---|---|---|
| **Anisette** (`xtool-adi`) | Makes the device data Apple asks for at every Apple ID login | [apple-auth](https://github.com/apple-auth/apple-auth)'s rewrite of Apple's Mac code, built for Android: no public anisette server, no emulator. It can also be a [server](Android/README.md#anisette-server) for your other devices | Automatic |
| **Swift Build** (`xtool-swb`) | The build engine of Xcode itself | Cross-compiled with [Android fixes](Android/patches/swift-build.patch). xtool answers in place of the Mac tools it calls | `xtool dev --swiftbuild` |
| **Metal compiler** | Compiles `.metal` shaders | Apple's own compiler for Windows, run with Wine and the FEX emulator | [`xtool metal-toolchain install`](Android/README.md#metal-shaders) |
| **Stand-ins for Xcode's tools** | `actool`, `ibtool`, `momc`, App Intents metadata, `xcstringstool`, `xcrun`, `PlistBuddy`, `lipo`, `ditto` | Written in Swift. The files they make are checked against Xcode's | Automatic |
| **Linker and iOS SDK** | Links iPhone apps against Apple's SDK | xtool's [LLVM tools](https://github.com/xtool-org/darwin-tools-linux-llvm) and SDK, adapted to Termux. Xcode is downloaded and unpacked on the phone | `xtool sdk get 26.3` |
| **PDF images and HEIC photos** | Draws the bitmaps Xcode puts next to them in asset catalogs | Termux's own `pdftocairo` (poppler) and `dec265` (libde265), called by xtool | `pkg install poppler libde265` |
| **Code signing** | Signs apps without `codesign` | [rcodesign](https://github.com/indygreg/apple-platform-rs), built for Android | Automatic |
| **USB without root** (`xtool-usbmuxd`) | Talks to an iPhone on a cable | `usbmuxd` [changed](Android/usbmuxd/fd-mode.patch) to take the USB connection Android hands to Termux:API | `xtool usb` |
| **Wi-Fi connection** | Finds the iPhone and connects to it over Wi-Fi | A small `usbmuxd` replacement written in Swift | Automatic once paired |
| **Pairing without a cable** | Pairs from the iPhone's Developer Mode settings (iOS 27 or later) | [DeviceLink](iOS/DeviceLink), a small library on top of [idevice](https://github.com/jkcoxson/idevice) | `xtool wifi pair --wireless` |
| **App launch on iOS 17 and later** | Opens Apple's developer tunnel to start apps | [idevice](https://github.com/jkcoxson/idevice), built for Android | Automatic with `xtool dev` |

All of them have been used on a real Android device with a real iPhone. [Android/README.md](Android/README.md) explains each tool's setup.

## In this repository

| Folder | What |
|---|---|
| [Sources](Sources), [Tests](Tests) | The `xtool` command and its libraries |
| [Android](Android) | Install and update scripts, the cross-build for Termux, and `xtool-mac` for a Mac on the same Wi-Fi |
| [iOS](iOS) | The iPhone app and the parts of xtool it uses |
| [Vendor](Vendor) | Changed copies of other projects, each with a `VENDORED.md` |
| [Documentation](Documentation) | xtool's documentation |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). `main` is the branch to start from and to open pull requests against.

## Credits and licences

xtool is [MIT licensed](LICENSE.md), and so are the changes in this fork. The copied parts keep their own licences, found next to them:

- [AssetKit](Vendor/AssetKit/LICENSE) (with [LZFSE](Vendor/AssetKit/Sources/CLZFSE/LICENSE)), [XcodeGen](Vendor/XcodeGen/LICENSE), [apple-auth](Vendor/AppleADI/LICENSE) and [XPIF](Sources/XPIF/LICENSE.txt)
- xtool-core and SwiftyMobileDevice, in [iOS/XToolKit/Vendor](iOS/XToolKit/Vendor)

The Android build also contains [idevice](https://github.com/jkcoxson/idevice) (MIT) and a changed [usbmuxd](https://github.com/libimobiledevice/usbmuxd) (GPL). Its source is the commit named in [build-usbmuxd.sh](Android/build-usbmuxd.sh) plus [fd-mode.patch](Android/usbmuxd/fd-mode.patch).

This project isn't affiliated with Apple. Xcode, its SDKs and the Metal compiler aren't included: xtool downloads them from Apple with your own account, or takes them from your Mac.
