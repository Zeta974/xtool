#!/bin/bash
# No -e: every section is worth having.
cd "$(dirname "$0")"; here=$PWD; root=$(cd ../..; pwd); out=$root/out; mkdir -p "$out"
section() { echo; echo "=== $*"; }
section machine; uname -m; sw_vers; ls -d /Applications/Xcode_26*.app
export DEVELOPER_DIR=/Applications/Xcode_26.3.app/Contents/Developer
[ -d "$DEVELOPER_DIR" ] || export DEVELOPER_DIR=$(xcode-select -p)
xcodebuild -version
section toolchain
xcodebuild -showComponent metalToolchain
xcrun metal --version || xcodebuild -downloadComponent MetalToolchain
xcodebuild -showComponent metalToolchain
xcrun metal --version
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
find /System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain* -maxdepth 4 -exec ls -ld {} + 2>&1 | head -40
for f in $(find /System/Library/AssetsV2/com_apple_MobileAsset_MetalToolchain* -name 'Info.plist' -o -path '*MetalToolchain*' -name '*.xml' 2>/dev/null | head -5); do echo "-- $f"; plutil -p "$f"; done
xcodebuild -downloadComponent MetalToolchain -exportPath "$out/../export" ; find "$root/export" -maxdepth 3 -exec ls -ld {} +
for f in $(find "$root/export" -name '*.plist'); do echo "-- $f"; plutil -p "$f"; done
metal=$(xcrun -f metal); echo "metal: $metal"; real=$(xcrun metal -### -c -x metal /dev/null -o /dev/null 2>&1 | grep InstalledDir | sed 's/.*: //'); echo "installed: $real"
bin=$real; ls -la "$bin"; top=$(cd "$bin/.."; pwd); du -sh "$top"; find "$top" -maxdepth 4 | head -60
section binaries
for t in "$bin"/*; do [ -f "$t" ] || continue; file "$t" | head -3; done
for t in metal metallib air-lld metal-ld metal-cc1; do [ -f "$bin/$t" ] || continue
  echo "--- $t"; lipo -info "$bin/$t"; otool -L "$bin/$t"; otool -l "$bin/$t" | grep -A6 -E 'LC_BUILD_VERSION|LC_RPATH|LC_MAIN|LC_ENCRYPT|LC_DYLD_CHAINED|LC_DYLD_INFO' | head -60
  codesign -dv --entitlements - "$bin/$t" 2>&1 | head -20
  nm -u -arch arm64 "$bin/$t" 2>/dev/null | grep -v '__Z' | tr '\n' ' '; echo; done
section invocations
cd "$here"
xcrun metal -v -c -target air64-apple-ios17.0 -isysroot "$sdk" -ffast-math Shaders.metal -o "$out/Shaders.air"
xcrun metal -v -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/default.metallib" "$out/Shaders.air"
xcrun metal -### -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/default.metallib" "$out/Shaders.air"
shasum -a 256 "$out"/*; ls -l "$out"
