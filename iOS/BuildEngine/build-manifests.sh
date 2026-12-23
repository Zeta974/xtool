#!/usr/bin/env bash
# Builds out/XToolManifests.xcframework.zip: SwiftPM's PackageDescription for iPhones, which every
# Package.swift imports. Its modules are text, for the compiler engine to read.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=version.env
source version.env
export DEVELOPER_DIR=${MANIFESTS_DEVELOPER_DIR:-${DEVELOPER_DIR:-$(xcode-select -p)}}
sources=.work/swift-package-manager/Sources/Runtimes
work=.work/manifests
framework=out/XToolManifests.framework
target=arm64-apple-ios$ios

rm -rf "$work"
mkdir -p "$work" "$framework"
compile() {
    local module=$1 interface=$framework/Manifests/$1.swiftmodule
    mkdir -p "$interface"
    xcrun --sdk iphoneos swiftc -c -wmo -O -parse-as-library -swift-version 5 -target "$target" \
        -module-name "$module" -package-description-version 999.0 -I "$work" \
        -enable-library-evolution -emit-module-path "$work/$module.swiftmodule" \
        -emit-module-interface-path "$interface/arm64-apple-ios.swiftinterface" \
        "$sources/$module"/*.swift -o "$work/$module.o"
}
compile PackageDescription
compile CompilerPluginSupport
xcrun --sdk iphoneos swiftc -emit-library -target "$target" "$work"/*.o -o "$work/library.dylib"
../make-xcframework.sh out XToolManifests "$work/library.dylib" "$version" "$ios" \
    .work/swift-package-manager/LICENSE.txt
