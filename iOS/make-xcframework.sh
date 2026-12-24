#!/usr/bin/env bash
# Packs an iPhone library as <folder>/<name>.xcframework.zip. Needs Xcode.
#
# usage: make-xcframework.sh <folder> <name> <library> <version> <oldest iOS> <license>
#
# Files that are in <folder>/<name>.framework already, such as headers, become part of it.
set -euo pipefail
out=$1 name=$2 library=$3 version=$4 ios=$5 license=$6
framework=$out/$name.framework
info=$framework/Info.plist

mkdir -p "$framework"
cp "$library" "$framework/$name"
chmod u+w "$framework/$name"
strip -x "$framework/$name"
install_name_tool -id "@rpath/$name.framework/$name" "$framework/$name"
cp "$license" "$framework/LICENSE.txt"

plutil -create xml1 "$info"
add() { plutil -insert "$1" "-$2" "$3" "$info"; }
add CFBundleExecutable string "$name"
add CFBundleIdentifier string "sh.xtool.$name"
add CFBundleInfoDictionaryVersion string 6.0
add CFBundleName string "$name"
add CFBundlePackageType string FMWK
add CFBundleShortVersionString string "$version"
add CFBundleSupportedPlatforms json '["iPhoneOS"]'
add CFBundleVersion string 1
add MinimumOSVersion string "$ios"

codesign -f -s - "$framework"
rm -rf "$out/$name.xcframework" "$out/$name.xcframework.zip"
xcodebuild -create-xcframework -framework "$framework" -output "$out/$name.xcframework"
(cd "$out" && zip -qry -X "$name.xcframework.zip" "$name.xcframework")
du -h "$framework/$name" "$out/$name.xcframework.zip"
