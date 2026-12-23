#!/usr/bin/env bash
# Compiles and links a small app with the library, inside an iPhone simulator. The simulator can run
# the iPhone's code once the library says that it's made for it.
set -euo pipefail
cd "$(dirname "$0")"
library=../out/XToolCompiler.framework/XToolCompiler
tools=$(dirname "$(xcrun --find swiftc)")
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
target=arm64-apple-ios26.0
work=$(mktemp -d)

vtool -arch arm64 -set-build-version iossim 26.0 26.0 -replace -output "$work/compiler" "$library"
codesign -f -s - "$work/compiler"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator main.c -o "$work/test"

cat > "$work/hello.swift" <<'SWIFT'
import SwiftUI

@main
struct HelloApp: App {
    var body: some Scene { WindowGroup { Text("Hello \(number())") } }
}
SWIFT
echo 'int number(void) { return 42; }' > "$work/number.c"
echo 'int number(void);' > "$work/number.h"

device=$(xcrun simctl list devices available -j \
    | python3 -c 'import json,sys; print(next(d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" > /dev/null

started=$SECONDS
xcrun simctl spawn "$device" "$work/test" "$work/compiler" "$work" \
    "$tools/clang" -target $target -isysroot "$sdk" -c number.c -o number.o -- \
    "$tools/swift-frontend" -frontend -c -primary-file hello.swift -target $target -sdk "$sdk" \
        -import-objc-header number.h -module-name Hello -parse-as-library \
        -module-cache-path "$work/modules" -o hello.o -- \
    "$tools/clang" -target $target -isysroot "$sdk" hello.o number.o -o Hello \
        -L"$sdk/usr/lib/swift" -L"$tools/../lib/swift/iphoneos" -- \
    "$tools/libtool" -static -o libnumber.a number.o
echo "Took $((SECONDS - started)) seconds"

xcrun vtool -show-build "$work/Hello"
xcrun nm "$work/Hello" | grep ' _number$'
