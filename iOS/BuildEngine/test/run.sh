#!/usr/bin/env bash
# Builds the Hello app, and PackageCheck with its Swift packages, inside an iPhone simulator. The simulator
# can run the iPhone's code once a library says that it's made for it.
#
# usage: run.sh <folder with XToolCompiler.xcframework and XToolMacros.xcframework>
set -euo pipefail
engine=$(cd "$1" && pwd)
cd "$(dirname "$0")"
work=$(cd "$(mktemp -d)" && pwd -P)

mkdir "$work/Frameworks"
cp -R "$engine"/XTool{Compiler,Macros}.xcframework/ios-arm64/*.framework \
    ../out/XTool{Build,Manifests}.xcframework/ios-arm64/*.framework "$work/Frameworks/"
for_simulator() {
    vtool -arch arm64 -set-build-version iossim 26.0 26.0 -replace -output "$work/library" "$1" \
        && mv "$work/library" "$1"
}
for name in XToolCompiler XToolMacros XToolBuild XToolManifests; do
    framework=$work/Frameworks/$name.framework
    for_simulator "$framework/$name"
    codesign -f -s - "$framework"
done

# XToolBuild uses it, and the app has it (iOS/XToolKit)
curl -fsSL -o "$work/OpenSSL.zip" \
    https://github.com/krzyzanowskim/OpenSSL/releases/download/3.3.2000/OpenSSL.xcframework.zip
echo "41d034ea1c075bfa74048e851358a550996c286de8230d1df39f137b06235c87  $work/OpenSSL.zip" | shasum -a 256 -c
unzip -q "$work/OpenSSL.zip" -d "$work"
cp -R "$work"/OpenSSL.xcframework/ios-arm64_*simulator/OpenSSL.framework "$work/Frameworks/"

# The SDK as the app unpacks it (Sources/XcodeSDK)
xcode=$(xcode-select -p)
sdk=$work/Support/swiftpm/swift-sdks/darwin.artifactbundle
toolchain=Toolchains/XcodeDefault.xctoolchain/usr/lib
platform=Platforms/iPhoneOS.platform
mkdir -p "$sdk/Developer/$toolchain" "$sdk/Developer/$platform/Developer/Library"
cp -Rc "$xcode/$toolchain"/{swift,clang} "$sdk/Developer/$toolchain/"
rm -rf "$sdk/Developer/$toolchain"/swift/*/prebuilt-modules
cp -c "$xcode/$platform/Info.plist" "$sdk/Developer/$platform/"
cp -Rc "$xcode/$platform/Developer"/{SDKs,usr} "$sdk/Developer/$platform/Developer/"
cp -Rc "$xcode/$platform/Developer/Library"/{Frameworks,PrivateFrameworks} \
    "$sdk/Developer/$platform/Developer/Library/"
chmod -R u+w "$sdk"
rm -rf "$sdk/Developer/$toolchain/swift/clang/include"
cp -R "$work/Frameworks/XToolCompiler.framework/clang/include" "$sdk/Developer/$toolchain/swift/clang/include"
info=$sdk/Developer/$platform/Info.plist
set_property() { plutil -replace "DefaultProperties.$1" -string "$2" "$info"; }
# shellcheck disable=SC2016
set_property SWIFT_RESOURCE_DIR '$(PLATFORM_DIR)/../../Toolchains/XcodeDefault.xctoolchain/usr/lib/swift'
# shellcheck disable=SC2016
set_property CLANG_RESOURCE_DIR '$(SWIFT_RESOURCE_DIR)/clang'
set_property ALTERNATE_LINKER lld
set_property CODESIGN true
echo test=1 > "$sdk/darwin-sdk-version.txt"
# Like DeviceToolchain, but not executable: iPhones say that about every file of an app.
mkdir -p "$sdk/Developer/${toolchain%lib}bin" "$sdk/toolset/bin"
for name in swift swiftc swift-frontend clang clang++ ld ld.lld libtool strip ar nm lipo metal; do
    echo '#!/bin/false' > "$sdk/Developer/${toolchain%lib}bin/$name"
done
for name in llvm-lib ld64.lld; do echo '#!/bin/false' > "$sdk/toolset/bin/$name"; done

device=$(xcrun simctl list devices available -j \
    | python3 -c 'import json,sys; print(next(d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" > /dev/null

# Does what the app's `sign` does on an iPhone, for the libraries that a build makes: see main.c.
mkfifo "$work/request" "$work/reply"
while :; do
    IFS= read -r file < "$work/request" || continue
    if for_simulator "$file" && codesign -f -s - "$file"; then answer=signed; else answer="can't sign $file"; fi
    echo "$answer" > "$work/reply"
done > "$work/sign.log" 2>&1 &
signer=$!
trap 'kill $signer' EXIT
export SIMCTL_CHILD_XTL_SIGN_REQUEST=$work/request SIMCTL_CHILD_XTL_SIGN_REPLY=$work/reply

cp -R Hello PackageCheck "$work/"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -I ../include main.c \
    -Wl,-rpath,"$work/Frameworks" -o "$work/test"
for build in "Hello debug" "Hello release" "PackageCheck debug"; do
    read -r project configuration <<< "$build"
    output=$work/$project-$configuration
    request=$(python3 - "$work" "$project" "$configuration" "$output" <<'P'
import json, sys
work, project, configuration, output = sys.argv[1:]
library = lambda name: f"{work}/Frameworks/{name}.framework/{name}"
print(json.dumps({
    "project": f"{work}/{project}/project.yml", "root": f"{work}/{project}", "configuration": configuration,
    "triple": "arm64-apple-ios", "output": output,
    "configurationDirectory": f"{work}/Support", "compiler": library("XToolCompiler"),
    "macros": library("XToolMacros"),
    "manifests": library("XToolManifests"), "cache": f"{work}/Cache",
    "resources": f"{work}/Frameworks/XToolBuild.framework",
}))
P
)
    started=$SECONDS
    # The build has no way to start programs, as on an iPhone (see ToolRunner.startsPrograms).
    # Nor does it have programs to find in PATH.
    SIMCTL_CHILD_PATH=/nowhere xcrun simctl spawn "$device" "$work/test" "$work/Frameworks/XToolBuild.framework/XToolBuild" "$request" \
        | tr '\r' '\n'
    echo "The $configuration build of $project took $((SECONDS - started)) seconds"
    find "$output"/*.app -type f -exec ls -l {} +
    for app in "$output"/*.app; do vtool -show-build "$app/$(basename "$app" .app)"; done
done

# What Settings › Update does first: xtool's own packages, with several compilers and nothing to use again.
app=$(cd ../../XToolApp && pwd)
request=$(python3 - "$work" "$app" <<'P'
import json, sys
work, app = sys.argv[1:]
library = lambda name: f"{work}/Frameworks/{name}.framework/{name}"
print(json.dumps({
    "project": f"{app}/Package.swift", "root": app, "configuration": "debug",
    "triple": "arm64-apple-ios", "output": f"{work}/XToolApp", "jobs": 4,
    "configurationDirectory": f"{work}/Support", "compiler": library("XToolCompiler"),
    "macros": library("XToolMacros"),
    "manifests": library("XToolManifests"), "cache": f"{work}/UpdateCache",
    "resources": f"{work}/Frameworks/XToolBuild.framework",
}))
P
)
echo "Reading the packages of the xtool app..."
# The rest of that build would take too long here.
SIMCTL_CHILD_PATH=/nowhere xcrun simctl spawn "$device" "$work/test" "$work/Frameworks/XToolBuild.framework/XToolBuild" "$request" 2>&1 \
    | tr '\r' '\n' > "$work/update.log" &
for ((second = 0; second < 900; second++)); do
    if grep -qE "^(Packages|error):" "$work/update.log"; then break; fi
    sleep 1
done
cat "$work/update.log"
xcrun simctl shutdown "$device" || true
grep "^Packages:" "$work/update.log"
if grep "^error:" "$work/update.log"; then exit 1; fi
