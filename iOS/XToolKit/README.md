# XToolKit

The parts of xtool that the iPhone app (`../XToolApp`) uses, as a package of their own: XKit (sign
and install), XWiFi (reach devices over Wi-Fi) and AppParity (compare with an Xcode build).

The code is the same as xtool's: `Sources` links to the folders at the root of the repository.
The app doesn't depend on xtool's own package because:

- That one brings in SwiftBuild and everything else the command-line tool needs: a lot to download
  on a phone, and some of it is pinned to branches, which `xtool dev` couldn't build.
- xtool-core, which it uses, picks the host's OpenSSL and libimobiledevice whenever it's loaded on
  Linux or Android, even when the build is for iOS. This package always uses the iOS frameworks.

`Vendor` has the small Swift packages that depend on xtool-core, unchanged:
[xtool-core](https://github.com/xtool-org/xtool-core) 1.5.1 (ProtoCodable and Superutils) and
[SwiftyMobileDevice](https://github.com/xtool-org/SwiftyMobileDevice) 1.7.0.

When a target here gets a new dependency in xtool's `Package.swift`, add it to this one too.
