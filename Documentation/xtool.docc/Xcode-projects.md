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
- Build settings for the configuration, merged like Xcode does: project, `.xcconfig` files (with `#include` and conditions), target, and `$(inherited)`.
- `Info.plist`: the file at `INFOPLIST_FILE`, plus the keys Xcode generates from `INFOPLIST_KEY_*` settings, `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, with `$(SETTING)` references expanded.
- Entitlements from `CODE_SIGN_ENTITLEMENTS`.
- Swift packages (remote and local), with the versions pinned in the project's `Package.resolved`.
- Swift settings: `SWIFT_VERSION`, `SWIFT_ACTIVE_COMPILATION_CONDITIONS`, default `MainActor` isolation, approachable concurrency, upcoming features, `OTHER_SWIFT_FLAGS` and a bridging header.

## Limitations

xtool warns about what it skips:

- Storyboards and XIBs, Core Data models, Metal shaders and other files that need Apple's closed compilers. A launch storyboard is replaced by a plain launch screen.
- Objective-C and C files in app targets.
- Run Script build phases.
- Resources of frameworks (their code is linked into the app).
- CocoaPods and Carthage dependencies.
