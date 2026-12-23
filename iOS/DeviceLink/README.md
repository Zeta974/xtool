# DeviceLink

The part of xtool that pairs with devices without a cable, and talks to them
afterwards. A thin C interface ([devicelink.h](include/devicelink.h)) over
[idevice](https://github.com/jkcoxson/idevice) (MIT), which speaks Apple's protocols.

- **Pairing** (iOS 27 and later): Settings › Privacy & Security › Developer Mode lists
  "computers" on the Wi-Fi. xtool shows up there, the person picks it and types a code. The
  result is a *remote pairing file*, which isn't the pairing file `xtool wifi pair` makes over USB.
- **Tunnel**: with that file, the device's remote pairing service opens an encrypted tunnel to
  its services. `Sources/XWiFi/DeviceTunnel*.swift` puts it behind xtool's usbmuxd stand-in, so
  the rest of xtool uses such a device like any other.

The iPhone app links it. Termux and Linux load it at runtime
(`Sources/XWiFi/DeviceLinkLibrary.swift`); `Android/build-devicelink.sh` builds it for them.

`XToolKit` downloads the built library from this repository's releases. To change it:

1. Edit the code, run `cargo test`, and raise `version` in `Cargo.toml`.
2. Push. The *DeviceLink* workflow publishes it as release `devicelink-<version>`.
3. Put the new URL and the checksum from the release's notes in `iOS/XToolKit/Package.swift`.

To try a local build, run `./build-xcframework.sh` and use
`.binaryTarget(name: "DeviceLink", path: "…/out/DeviceLink.xcframework")`.
