#!/usr/bin/env bash
# Builds the Hello app with the libraries, inside an iPhone simulator. The simulator can run the
# iPhone's code once a library says that it's made for it.
#
# usage: run.sh <folder with XToolCompiler.xcframework and XToolMacros.xcframework>
set -euo pipefail
engine=$(cd "$1" && pwd)
cd "$(dirname "$0")"
work=$(cd "$(mktemp -d)" && pwd -P)

mkdir "$work/Frameworks"
cp -R "$engine"/XTool{Compiler,Macros}.xcframework/ios-arm64/*.framework \
    ../out/XToolBuild.xcframework/ios-arm64/*.framework "$work/Frameworks/"
for name in XToolCompiler XToolMacros XToolBuild; do
    framework=$work/Frameworks/$name.framework
    vtool -arch arm64 -set-build-version iossim 26.0 26.0 -replace -output "$work/library" "$framework/$name"
    mv "$work/library" "$framework/$name"
    codesign -f -s - "$framework"
done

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

device=$(xcrun simctl list devices available -j \
    | python3 -c 'import json,sys; print(next(d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" > /dev/null

cp -R Hello "$work/"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator -I ../include main.c -o "$work/test"
for configuration in debug release; do
    request=$(python3 - "$work" "$configuration" <<'P'
import json, sys
work, configuration = sys.argv[1:]
library = lambda name: f"{work}/Frameworks/{name}.framework/{name}"
print(json.dumps({
    "project": f"{work}/Hello/project.yml", "root": f"{work}/Hello", "configuration": configuration,
    "triple": "arm64-apple-ios", "output": f"{work}/{configuration}",
    "configurationDirectory": f"{work}/Support", "compiler": library("XToolCompiler"),
    "macros": library("XToolMacros"), "resources": f"{work}/Frameworks/XToolBuild.framework",
}))
P
)
    started=$SECONDS
    # The build has no way to start programs, as on an iPhone (see ToolRunner.canStartPrograms).
    xcrun simctl spawn "$device" "$work/test" "$work/Frameworks/XToolBuild.framework/XToolBuild" "$request" \
        | tr '\r' '\n'
    echo "The $configuration build took $((SECONDS - started)) seconds"
    find "$work/$configuration/Hello.app" -type f -exec ls -l {} +
    vtool -show-build "$work/$configuration/Hello.app/Hello"
done
