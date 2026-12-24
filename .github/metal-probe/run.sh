#!/bin/bash
# No -e: every section is worth having.
cd "$(dirname "$0")"; here=$PWD; root=$(cd ../..; pwd); out=$root/out; mkdir -p "$out"
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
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
metal=$(xcrun -f metal); echo "metal: $metal"; real=$(xcrun metal -### -c -x metal /dev/null -o /dev/null 2>&1 | grep InstalledDir | sed 's/.*: //'); echo "installed: $real"
bin=$real; ls -la "$bin"; top=$(cd "$bin/.."; pwd -P); du -sh "$top"; find "$top" -maxdepth 4 | head -60
section binaries
for t in metal metallib air-lld metal-ld metal-cc1; do [ -f "$bin/$t" ] || continue
  echo "--- $t"; lipo -info "$bin/$t"; otool -L "$bin/$t"; otool -l "$bin/$t" | grep -A6 -E 'LC_BUILD_VERSION|LC_RPATH|LC_MAIN|LC_ENCRYPT|LC_DYLD_CHAINED|LC_DYLD_INFO' | head -60
  codesign -dv --entitlements - "$bin/$t" 2>&1 | head -20
  nm -u -arch arm64 "$bin/$t" 2>/dev/null | grep -v '__Z' | tr '\n' ' '; echo; done
section invocations
cd "$here"
xcrun metal -c -target air64-apple-ios17.0 -isysroot "$sdk" -ffast-math "$here/Shaders.metal" -o "$out/Shaders.air"
xcrun metal -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/default.metallib" "$out/Shaders.air"
xcrun metal -c -target air64-apple-ios17.0 -isysroot "$sdk" -gline-tables-only -frecord-sources -ffast-math "$here/Shaders.metal" -o "$out/Debug.air"
xcrun metal -target air64-apple-ios17.0 -isysroot "$sdk" -frecord-sources -o "$out/Debug.metallib" "$out/Debug.air"
xcrun metal -### -target air64-apple-ios17.0 -isysroot "$sdk" -frecord-sources -o "$out/Debug.metallib" "$out/Debug.air"
xcrun metal -### -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/default.metallib" "$out/Shaders.air"
shasum -a 256 "$out"/*; ls -l "$out"

section "in one process"
arch=$(uname -m); cd "$here"; work=$root/work; mkdir -p "$work"

flags=(-c -target air64-apple-ios17.0 -isysroot "$sdk" -ffast-math "$here/Shaders.metal")
try() { # name, platform, sdk, target, runner...
  local name=$1 platform=$2 sdkname=$3 target=$4; shift 4
  local tree=$work/$name; cp -R "$top" "$tree"; chmod -R u+w "$tree"
  find "$tree/bin" -type f ! -name metal ! -name air-lld -delete; find "$tree/bin" -type l ! -name metallib ! -name metal-lld -delete; find "$tree/lib" -maxdepth 1 -mindepth 1 ! -name clang -exec rm -rf {} +; du -sh "$tree"/* "$tree"/lib/clang/*/*; ls -l "$tree/bin"
  python3 convert.py "$tree" "$arch" "$platform" > "$out/convert-$name.txt" 2>&1; cut -c1-400 "$out/convert-$name.txt" | head -40
  xcrun --sdk "$sdkname" clang -target "$target" -fno-builtin -dynamiclib -Wl,-reexport-lSystem -install_name @rpath/libMetalShim.dylib shim.c -o "$tree/libMetalShim.dylib" &&
  xcrun --sdk "$sdkname" clang -target "$target" host.c "$tree/libMetalShim.dylib" -Wl,-rpath,"$tree" -o "$tree/host" || return
  local b=$tree/bin; echo "--- $name compile"
  time limit 120 "$@" "$tree/host" "$b/metal" "${flags[@]}" -o "$out/$name.air"; echo "exit $?"
  echo "--- $name link"
  time limit 120 "$@" "$tree/host" "$b/metal" -target air64-apple-ios17.0 -isysroot "$sdk" -o "$out/$name.metallib" "$out/Shaders.air"; echo "exit $?"
  echo "--- $name debug"
  limit 120 "$@" "$tree/host" "$b/metal" "${flags[@]}" -gline-tables-only -frecord-sources -o "$out/$name-debug.air"
  limit 120 "$@" "$tree/host" "$b/metal" -target air64-apple-ios17.0 -isysroot "$sdk" -frecord-sources -o "$out/$name-debug.metallib" "$out/Debug.air"
  cmp "$out/$name-debug.air" "$out/Debug.air" && echo "$name: SAME DEBUG AIR as Xcode"
  cmp "$out/$name-debug.metallib" "$out/Debug.metallib" && echo "$name: SAME DEBUG METALLIB as Xcode"
  echo "--- $name error"; echo 'kernel void bad() { nonsense; }' > "$work/bad.metal"
  limit 60 "$@" "$tree/host" "$b/metal" -c -target air64-apple-ios17.0 -isysroot "$sdk" "$work/bad.metal" -o "$work/bad.air"
  cmp "$out/$name.air" "$out/Shaders.air" && echo "$name: SAME AIR as Xcode"
  cmp "$out/$name.metallib" "$out/default.metallib" && echo "$name: SAME METALLIB as Xcode"
  xcrun --sdk "$sdkname" clang -target "$target" -fobjc-arc -framework Metal -framework Foundation -framework CoreGraphics runtime.m -o "$tree/runtime" &&
  limit 90 "$@" "$tree/runtime" "$here/Shaders.metal" "$out/runtime-$name" 2>&1 | cut -c1-6000
}
section "symbols missing on iOS"
for t in metal air-lld; do nm -u -arch arm64 "$top/bin/$t" | tr -d ' ' | sort -u > "$work/$t.txt"
  { echo .data; sed 's/.*/.quad "&"/' "$work/$t.txt"; } > "$work/$t.s"
  echo "$t: $(wc -l < "$work/$t.txt") symbols"; xcrun --sdk iphoneos clang -target arm64-apple-ios17.0 -dynamiclib "$work/$t.s" -lc++ -lbz2 -framework CoreFoundation -o "$work/$t.dylib" 2>&1 | cut -c1-300 | head -60; done
ls "$sdk"/usr/lib | grep -i archive
section memory; /usr/bin/time -l "$top/bin/metal" "${flags[@]}" -o /dev/null 2>&1 | grep -E 'real|footprint|resident'
if [ "$PART" != simulator ]; then section macos; try macos 1 macosx "$arch-apple-macos15"
fi
if [ "$PART" != macos ]; then section simulator
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print([d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in l][-1])')
xcrun simctl boot "$device"; xcrun simctl bootstatus "$device" | tail -2
try simulator 7 iphonesimulator "$arch-apple-ios17.0-simulator" xcrun simctl spawn "$device"
fi
section crashes; for f in $(ls -t ~/Library/Logs/DiagnosticReports/{host,runtime}*.ips 2>/dev/null | head -2); do head -c 7000 "$f"; done
ls -l "$out"
