#!/usr/bin/env bash
# Builds out/XToolBuild.xcframework.zip, SwiftBuild with xtool's additions for iPhones. Needs Xcode.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=version.env
source version.env
root=$(cd ../.. && pwd)
framework=out/XToolBuild.framework

../prepare-deps.sh "$root"
XTL_BUILD_ENGINE=1 swift build --package-path "$root" -c release --product XToolBuild \
    --triple "arm64-apple-ios$ios" --sdk "$(xcrun --sdk iphoneos --show-sdk-path)"

rm -rf out
mkdir -p "$framework"/{Headers,Modules}
cp include/XToolBuild.h "$framework/Headers/"
cp include/module.modulemap "$framework/Modules/"
products=$root/.build/release
# SwiftBuild reads its descriptions of tools and products from these.
cp -R "$products"/*.bundle "$framework/"
../make-xcframework.sh out XToolBuild "$products/libXToolBuild.dylib" "$version" "$ios" "$root/LICENSE.md"
shasum -a 256 out/*.zip
