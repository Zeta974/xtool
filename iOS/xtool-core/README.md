# xtool-core for the iOS app

[xtool-core](https://github.com/xtool-org/xtool-core) 1.5.1 with one change: it always uses its
iOS frameworks (OpenSSL, libimobiledevice, ...).

The original picks the host's own libraries whenever the package is loaded on Linux or Android,
even when the build is for iOS, so an app that uses XKit couldn't be built from Termux.
`iOS/XToolApp/Package.swift` depends on this folder, and SwiftPM then uses it for the whole
app in place of the original. The `xtool` command itself keeps the original.
