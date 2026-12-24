# Build Xcode projects

Build, sign and install an existing Xcode project without Xcode.

## Overview

`xtool dev build` and `xtool dev run` also work in a directory with an Xcode project, on Linux and Android too:

```bash
cd MyApp          # contains MyApp.xcodeproj
xtool dev run     # build, sign and install on a connected device
```

xtool looks for, in this order:

1. A Swift package with an `xtool.yml`: built as before.
2. An XcodeGen spec (`project.yml`). Projects that don't commit their `.xcodeproj` build without running XcodeGen.
3. An `.xcworkspace`, then an `.xcodeproj`.

Pick one explicitly with `--project path/to/App.xcodeproj` (or `.xcworkspace`, or `project.yml`). If the project has several apps, pick one with `--scheme` or `--target`. `-c release` uses the project's `Release` configuration; the default is `Debug`.

## How it works

xtool reads the app target, the app extensions it embeds and the frameworks it links, and generates a Swift package for them in `xtool/.xtool-xcode` (don't edit it: it's rewritten on every build). That package is then built like any xtool project, so signing, provisioning and installing are the same.

From the project, xtool takes:

- The Swift files of each target, from its Sources build phase or its synchronized folders (Xcode 16 and later), minus excluded files.
- Resources: asset catalogs, string catalogs, localized `.lproj` files and other files are copied into the app. Catalogs are compiled as described in <doc:Control>.
- Names of assets in code: `Image(.logo)`, `Color(.brand)` and, if the target sets `ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS`, `Color.brand`. xtool generates the same `GeneratedAssetSymbols.swift` and `.h` as Xcode.
- Build settings for the configuration, merged like Xcode does: project, `.xcconfig` files (with `#include` and conditions), target, and `$(inherited)`.
- `Info.plist`: the file at `INFOPLIST_FILE`, plus the keys Xcode generates from `INFOPLIST_KEY_*` settings, `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, with `$(SETTING)` references expanded.
- Entitlements from `CODE_SIGN_ENTITLEMENTS`.
- Swift packages (remote and local), with the versions pinned in the project's `Package.resolved`.
- Swift settings: `SWIFT_VERSION`, `SWIFT_ACTIVE_COMPILATION_CONDITIONS`, default `MainActor` isolation, approachable concurrency, upcoming features, `OTHER_SWIFT_FLAGS` and a bridging header.

## Teams and capabilities

As in Xcode's Signing & Capabilities tab, you pick the team that signs the app and the capabilities it has. This works for Xcode projects and for xtool.yml packages.

The team is chosen in this order:

1. `--team <ID or name>` on `xtool dev build --sign`, `xtool dev run` or `xtool install`.
2. The project's team: `DEVELOPMENT_TEAM` in an Xcode project, or `teamID` in xtool.yml. If you aren't a member of that team, xtool warns and uses your default team.
3. Your default team, chosen at login. Change it with `xtool auth team` (it lists your teams and asks), or `xtool auth team "Team name"`. `xtool auth team --list` shows your teams and which ones are free.

Capabilities are entitlements:

```sh
xtool dev capabilities                       # what the app has, and what you can add
xtool dev capabilities add push-notifications
xtool dev capabilities add app-groups group.com.example.shared
xtool dev capabilities add associated-domains applinks:example.com --target MyApp
xtool dev capabilities remove app-groups
```

`add` and `remove` edit the target's entitlements file (`CODE_SIGN_ENTITLEMENTS`, or `entitlementsPath` in xtool.yml). When there isn't one yet, xtool creates `<Target>/<Target>.entitlements` and sets `CODE_SIGN_ENTITLEMENTS` on the target, like Xcode does. An XcodeGen target that lists its entitlements under `entitlements: properties:` is edited in `project.yml` instead.

A free team (a "Personal Team") can't sign with every capability. Push notifications, Sign in with Apple, associated domains, Siri and the other capabilities marked *paid team only* are left out of the app when it's signed with a free team, and xtool says so before installing.

## Matching your Xcode version

iOS decides parts of an app's look from the SDK version recorded in the app. For example, an app
built with the iOS 27 SDK can draw a search tab inside the tab bar, where an iOS 26 build draws it
as its own button. To get the same app as your Xcode, xtool records the iOS SDK version that your
Xcode ships, even when the installed SDK is newer. It takes the Xcode version from, in order:

- `--xcode-version 26.3` (or `--sdk-version 26.2` to name the SDK itself)
- `xcodeVersion` or `sdkVersion` in `xtool.yml`
- the `XTOOL_XCODE_VERSION` environment variable
- an `.xcode-version` file in the project folder
- XcodeGen's `options.xcodeVersion`, or the `.xcodeproj`'s last upgrade check

xtool can keep several SDKs: `xtool sdk install Xcode_26.3.xip` adds that Xcode's SDK next to the
ones already installed (`--replace` replaces the active one instead). On each build, xtool uses the
installed SDK that matches the project's Xcode version. `xtool sdk list` shows the installed SDKs,
`xtool sdk use 26.3` makes one the default, and `xtool sdk remove 26.3` deletes one. Each SDK takes
several GB.

When no installed SDK matches, xtool builds with the active SDK, records the version of the
project's SDK in the app, and prints a warning with the commands to fix it. When the project names
no Xcode version, xtool builds with the newest installed SDK and prints a warning.

## C, Objective-C and C++

Targets can mix Swift with C, Objective-C, C++ and Objective-C++ files, or have no Swift at all.
SwiftPM can't build several languages in one target, so xtool splits each Xcode target into a Swift
target and C-family targets that are linked into the same app. Code sees the other language the same
way it does in Xcode: Swift through the bridging header (`SWIFT_OBJC_BRIDGING_HEADER`), Objective-C
through the generated `<Module>-Swift.h` (or `SWIFT_OBJC_INTERFACE_HEADER_NAME`).

The target's C settings are passed to clang as Xcode passes them: ARC, modules, optimization level,
preprocessor macros, header search paths (including `/**`), the C and C++ language standards, the
prefix header, `OTHER_CFLAGS` and per-file compiler flags such as `-fno-objc-arc`. Like Xcode, xtool
writes a header map, so `#import "Header.h"` finds a header anywhere in the project.

xtool compiles with the clang of your toolchain, not Apple's, so object files aren't byte-identical
to Xcode's. Warning settings (`CLANG_WARN_*`, `GCC_TREAT_WARNINGS_AS_ERRORS`) are not applied.

## Limitations

xtool warns about what it skips:

- Storyboards and XIBs that use something xtool can't compile yet, such as Adobe RGB colors. A launch storyboard it can't compile is replaced by a plain launch screen.
- Core Data mapping models.
- Sprite atlases, texture sets, AR resource groups and sticker packs in asset catalogs.
- Embedded targets other than app extensions and frameworks, such as watch apps.
- Objective-C headers of framework targets (`#import <Framework/Header.h>`) and the framework's
  `-Swift.h` for other targets.
- Swift code also sees `SWIFT_PACKAGE`, which SwiftPM defines and Xcode doesn't.
- CocoaPods and Carthage dependencies, unless you build with `--swiftbuild`.

Metal shaders need Apple's compiler: run `xtool metal-toolchain install` once. Run Script phases run
with the tools of your device, and stand-ins for a few macOS ones such as `PlistBuddy`, `xcrun` and
`ditto`, so a script that needs other macOS tools fails.
