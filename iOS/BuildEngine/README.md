# Build engine

SwiftBuild, the build system in Xcode, with xtool's additions, as one library for the iPhone app:
see [XToolBuild.h](include/XToolBuild.h) and `Sources/XToolBuild`. It runs the compilers from
[the compiler engine](../CompilerEngine/README.md) in the app's process.

For Swift packages it has SwiftPM as a library too (`Sources/XToolPackages`, and
[our patch](patches/swift-package-manager.patch) for it). An app can't start programs, so:

- each `Package.swift` is compiled to a library, which the app signs and loads. It links with
  `XToolManifests`, SwiftPM's PackageDescription for iPhones.
- packages are downloaded over HTTPS without `git`.

The app gets it ready-made, because compiling SwiftBuild takes long and rarely is necessary. The
*Build engine* workflow publishes both as release `build-engine-<version>`. To change it, raise
`version` in `version.env` and push; then put the new URLs and the checksums from the release's notes
in `iOS/XToolKit/Package.swift`.

`./build.sh` does the same on a Mac with an Xcode that has Swift 6.3 or later.

The library also builds on Linux, which is faster for trying changes to `Sources/XToolBuild`:
run `./get-swiftpm.sh`, then `XTL_BUILD_ENGINE=1 swift build --build-system native --product XToolBuild`.
`test/main.c` runs a build with it, given a compiler library for Linux and an SDK. There, swift-driver looks for
`lib_InternalSwiftScan.so` instead of `.dylib` in the toolchain's `usr/lib/swift/host`.
