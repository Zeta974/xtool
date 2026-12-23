# Build engine

SwiftBuild, the build system in Xcode, with xtool's additions, as one library for the iPhone app:
see [XToolBuild.h](include/XToolBuild.h) and `Sources/XToolBuild`. It runs the compilers from
[the compiler engine](../CompilerEngine/README.md) in the app's process.

The app gets it ready-made, because compiling SwiftBuild takes long and rarely is necessary. The
*Build engine* workflow publishes it as release `build-engine-<version>`. To change it, raise
`version` in `version.env` and push; then put the new URL and the checksum from the release's notes
in `iOS/XToolKit/Package.swift`.

`./build.sh` does the same on a Mac with Xcode.
