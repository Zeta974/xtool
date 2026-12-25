#!/usr/bin/env bash
# Compiles and links a small app with the library, inside an iPhone simulator. The simulator can run
# the iPhone's code once the library says that it's made for it.
set -euo pipefail
cd "$(dirname "$0")"
out=$PWD/../out
tools=$(dirname "$(xcrun --find swiftc)")
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
target=arm64-apple-ios26.0
work=$(mktemp -d)

for library in XToolCompiler XToolMacros; do
    vtool -arch arm64 -set-build-version iossim 26.0 26.0 -replace \
        -output "$work/$library" "$out/$library.xcframework/ios-arm64/$library.framework/$library"
    codesign -f -s - "$work/$library"
done
modules=ObservationMacros,SwiftMacros,FoundationMacros,FoundationModelsMacros,PreviewsMacros,SwiftDataMacros,SwiftUIMacros
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator main.c -o "$work/test"

cat > "$work/hello.swift" <<'SWIFT'
import SwiftData
import SwiftUI

@Observable final class Counter { var value = Int(number()) }
@Model final class Item { var name = ""; init() {} }
extension EnvironmentValues { @Entry var title = "Hello" }

struct ContentView: View {
    @State private var counter = Counter()
    @Query(filter: #Predicate<Item> { $0.name != "" }) private var items: [Item]
    @Environment(\.title) private var title
    var body: some View { Text("\(title) \(counter.value) \(items.count)") }
}

#Preview { ContentView() }

@main
struct HelloApp: App {
    var body: some Scene { WindowGroup { ContentView() }.modelContainer(for: Item.self) }
}
SWIFT
echo 'int number(void) { return 42; }' > "$work/number.c"
echo 'int number(void);' > "$work/number.h"

device=$(xcrun simctl list devices available -j \
    | python3 -c 'import json,sys; print(next(d["udid"] for r,l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" > /dev/null

started=$SECONDS
xcrun simctl spawn "$device" "$work/test" "$work/XToolCompiler" "$work" \
    "$tools/clang" -target $target -isysroot "$sdk" -c number.c -o number.o -- \
    "$tools/swift-frontend" -frontend -c -primary-file hello.swift -target $target -sdk "$sdk" \
        -import-objc-header number.h -module-name Hello -parse-as-library \
        -in-process-plugin-server-path "$work/XToolMacros" \
        -load-resolved-plugin "$work/XToolMacros##$modules" \
        -module-cache-path "$work/modules" -o hello.o -- \
    "$tools/clang" -target $target -isysroot "$sdk" hello.o number.o -o Hello \
        -L"$sdk/usr/lib/swift" -L"$tools/../lib/swift/iphoneos" -- \
    "$tools/libtool" -static -o libnumber.a number.o -- \
    "$tools/strip" -S -x -T Hello -o Stripped
echo "Took $((SECONDS - started)) seconds"

# The app runs copies of the library at the same time.
copies=()
for number in 0 1 2; do
    cp "$work/XToolCompiler" "$work/copy$number"
    copies+=("$work/copy$number")
done
started=$SECONDS
xcrun simctl spawn "$device" "$work/test" together "$work" "${copies[@]}" -- \
    "$tools/swift-frontend" -frontend -c -primary-file hello.swift -target $target -sdk "$sdk" \
        -import-objc-header number.h -module-name Hello -parse-as-library \
        -in-process-plugin-server-path "$work/XToolMacros" \
        -load-resolved-plugin "$work/XToolMacros##$modules" \
        -module-cache-path "$work/modules" -o together%.o
echo "Three at the same time, three times: $((SECONDS - started)) seconds"
for number in 0 1 2; do cmp "$work/hello.o" "$work/together$number.o"; done

xcrun vtool -show-build "$work/Hello"
xcrun nm "$work/Hello" | grep ' _number$'
xcrun nm -gU "$out/XToolCompiler.xcframework/ios-arm64/XToolCompiler.framework/XToolCompiler" | grep -c " _swiftscan_"
