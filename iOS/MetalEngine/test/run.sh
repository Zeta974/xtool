#!/usr/bin/env bash
# Gets Apple's Metal toolchain with the app's code, and compares what it makes with Xcode's. For a
# Mac with an Intel processor. Apple's programs stay on this Mac.
#
# usage: run.sh [<how often to compile>]
set -euo pipefail
cd "$(dirname "$0")"
times=${1:-40}
work=$(mktemp -d)
sources=../../../Sources/XcodeSDK
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
build=$(xcodebuild -version | sed -n 's/Build version //p')

# shellcheck disable=SC2046
xcrun swiftc -swift-version 6 -O -target x86_64-apple-macos15 $(find "$sources" -name '*.swift') main.swift \
    -o "$work/get-toolchain"
"$work/get-toolchain" "$build" "$work/toolchain.aar" "$work/iPhone" "$work/Mac"
du -sh "$work/iPhone"

echo "--- For iPhones"
for tool in metal air-lld; do
    codesign -f -s - "$work/iPhone/bin/$tool" "$work/Mac/bin/$tool"
    codesign -v "$work/iPhone/bin/$tool"
    file "$work/iPhone/bin/$tool"
    xcrun vtool -show-build "$work/iPhone/bin/$tool"
    otool -L "$work/iPhone/bin/$tool"
done

mkdir -p "$work/XMetal.framework"
../compile.sh macosx x86_64-apple-macos15 "$work/XMetal.framework/XMetal"
xcrun clang -target x86_64-apple-macos15 -I../include main.c "$work/XMetal.framework/XMetal" -Wl,-rpath,"$work" -o "$work/test"
mkdir -p "$work/like-iOS/XMetal.framework"
../compile.sh macosx x86_64-apple-macos15 "$work/like-iOS/XMetal.framework/XMetal" -DTEST_WITHOUT_CACHE_FOLDER

xcrun metal --version > /dev/null 2>&1 || xcodebuild -downloadComponent MetalToolchain
cp Shaders.metal "$work/"
echo 'kernel void broken() { nonsense; }' > "$work/Broken.metal"
compile=(-c -target air64-apple-ios17.0 -isysroot "$sdk" -gline-tables-only -frecord-sources -ffast-math
    -serialize-diagnostics Shaders.dia -MMD -MT dependencies -MF Shaders.dat Shaders.metal -o)
link=(-target air64-apple-ios17.0 -isysroot "$sdk" -frecord-sources -o default.metallib Shaders.air)
release=(-c -target air64-apple-ios17.0 -isysroot "$sdk" -ffast-math Shaders.metal -o Release.air)
release_link=(-target air64-apple-ios17.0 -isysroot "$sdk" -o Release.metallib Release.air)

cd "$work"
mkdir xcode
xcrun metal "${compile[@]}" Shaders.air
xcrun metal "${link[@]}"
xcrun metal "${release[@]}"
xcrun metal "${release_link[@]}"
mv Shaders.air Shaders.dat default.metallib Release.air Release.metallib xcode/

echo "--- Compile"
time ./test "$times" . 0 Mac/bin/metal "${compile[@]}" Shaders.air
echo "--- Link"
time ./test "$times" . 0 Mac/bin/metal "${link[@]}"
./test 1 . 0 Mac/bin/metal "${release[@]}"
./test 1 . 0 Mac/bin/metal "${release_link[@]}"
echo "--- Without a cache folder from the system, as on iOS"
mv Release.air Before.air
HOME=$work/home DYLD_FRAMEWORK_PATH=$work/like-iOS ./test 2 . 0 Mac/bin/metal "${release[@]}"
cmp Release.air Before.air
find home -name '*.pcm' | grep '^home/Library/Caches/clang/ModuleCache/.*/metal_stdlib-'
[[ ! -e home/.cache ]]
echo "--- With programs that the system doesn't start, as on iOS"
mv Release.metallib Before.metallib
chmod a-x Mac/bin/air-lld
[[ ! -x Mac/bin/air-lld ]]
./test 2 . 0 Mac/bin/metal "${release_link[@]}"
cmp Release.metallib Before.metallib
echo "--- With an error"
./test 2 . 1 Mac/bin/metal -c -target air64-apple-ios17.0 -isysroot "$sdk" Broken.metal -o Broken.air 2>&1 | tee errors.txt
grep -q "Broken.metal:1:24: error: use of undeclared identifier 'nonsense'" errors.txt
[[ -z $(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'xtool-*' 2> /dev/null) ]]

echo "--- Like Xcode's?"
cmp Release.air xcode/Release.air
cmp Release.metallib xcode/Release.metallib
# These name the compiler's folder, which also decides where their lines end.
dependencies() { tr -s ' \\\n' '\n' < "$1" | sed 's|^/.*/lib/clang/|lib/clang/|'; }
diff <(dependencies Shaders.dat) <(dependencies xcode/Shaders.dat)
dependencies Shaders.dat | grep -q '^lib/clang/'
echo "Release files and dependencies are the same."
for file in Shaders.air default.metallib; do
    cmp "$file" "xcode/$file" || diff <(strings - "$file") <(strings - "xcode/$file") | head -n 20 || true
done
