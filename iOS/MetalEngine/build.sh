#!/usr/bin/env bash
# Builds out/XMetal.xcframework.zip, which runs Apple's Metal compiler inside the iPhone app. Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=version.env
source version.env
framework=out/XMetal.framework

rm -rf out
mkdir -p "$framework"/{Headers,Modules}
cp include/XMetal.h "$framework/Headers/"
cp include/module.modulemap "$framework/Modules/"
./compile.sh iphoneos "arm64-apple-ios$ios" out/libXMetal.dylib
../make-xcframework.sh out XMetal out/libXMetal.dylib "$version" "$ios" ../../LICENSE.md
rm out/libXMetal.dylib
shasum -a 256 out/*.zip
