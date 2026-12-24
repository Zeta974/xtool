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

section "in one process"
arch=$(uname -m); cd "$here"; work=$root/work; mkdir -p "$work"

flags=(-c -target air64-apple-ios17.0 -isysroot "$sdk" -ffast-math Shaders.metal)
try() { # name, platform, sdk, target, runner...
  local name=$1 platform=$2 sdkname=$3 target=$4; shift 4
  local tree=$work/$name; cp -R "$top" "$tree"; chmod -R u+w "$tree"
  python3 convert.py "$tree" "$arch" "$platform" > "$out/convert-$name.txt" 2>&1; cut -c1-400 "$out/convert-$name.txt" | head -40
  xcrun --sdk "$sdkname" clang -target "$target" -fno-builtin -dynamiclib -Wl,-reexport-lSystem -install_name @rpath/libMetalShim.dylib shim.c -o "$tree/libMetalShim.dylib" &&
  xcrun --sdk "$sdkname" clang -target "$target" host.c "$tree/libMetalShim.dylib" -Wl,-rpath,"$tree" -o "$tree/host" || return
  local b=$tree/bin; echo "--- $name compile"
  time "$@" "$tree/host" "$b/metal" "${flags[@]}" -o "$out/$name.air"; echo "exit $?"
  echo "--- $name link"
  time "$@" "$tree/host" "$b/metal" -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/$name.metallib" "$out/Shaders.air"; echo "exit $?"
  cmp "$out/$name.air" "$out/Shaders.air" && echo "$name: SAME AIR as Xcode"
  cmp "$out/$name.metallib" "$out/default.metallib" && echo "$name: SAME METALLIB as Xcode"
  xcrun --sdk "$sdkname" clang -target "$target" -fobjc-arc -framework Metal -framework Foundation -framework CoreGraphics runtime.m -o "$tree/runtime" &&
  "$@" "$tree/runtime" "$here/Shaders.metal" "$out/runtime-$name" 2>&1 | cut -c1-6000
}
section macos; try macos 1 macosx "$arch-apple-macos15"
section simulator
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print([d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in l][-1])')
xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" | tail -2
try simulator 7 iphonesimulator "$arch-apple-ios17.0-simulator" xcrun simctl spawn "$device"
section crashes; ls -t ~/Library/Logs/DiagnosticReports | head; f=$(ls -t ~/Library/Logs/DiagnosticReports/*.ips 2>/dev/null | head -1); [ -n "$f" ] && head -c 9000 "$f"
ls -l "$out"
