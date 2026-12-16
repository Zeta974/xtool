# Vendored XcodeGen

[yonaskolb/XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.49.1 (9a5e725), MIT (LICENSE):
the `ProjectSpec`, `XcodeGenCore` and `XcodeGenKit` library targets. xtool uses it to turn an
XcodeGen `project.yml` into the `.xcodeproj` that `xtool dev build --swiftbuild` builds, the way
developers using XcodeGen generate it on a Mac before building with Xcode.

Vendored rather than depended on because upstream pins Yams 5 (xtool uses Yams 6) and an exact
XcodeProj version. Package.swift here lists only the library targets, on xtool's versions.

Local changes: `Sources/XcodeGenKit/SettingPresets` is a copy of the top-level `SettingPresets`
folder (a symlink upstream). Android fixes are marked `xtool:` (XcodeGenCore/Glob.swift: Bionic glob).

Local change: `Package.swift` declares iOS 17 (as xtool does), so the iOS build of xtool can
link it; its XcodeProj dependency needs iOS 17.
