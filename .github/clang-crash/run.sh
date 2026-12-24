#!/usr/bin/env bash
# Finds which part of a C file makes the iPhone's clang crash.
set -uo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
clang=$(xcrun --find clang)
git clone -q --depth 1 https://github.com/apple/swift-atomics "$work/atomics"
shims=$work/atomics/Sources/_AtomicsShims
xcrun --sdk iphonesimulator clang -target arm64-apple-ios26.0-simulator main.c -o "$work/test"
for version in 1.0.1 1.0.0; do
    mkdir "$work/$version"
    curl -fsSL -o "$work/$version.zip" \
        "https://github.com/Zeta974/xtool/releases/download/compiler-engine-$version/XToolCompiler.xcframework.zip"
    unzip -q "$work/$version.zip" -d "$work/$version"
    vtool -arch arm64 -set-build-version iossim 26.0 26.0 -replace -output "$work/XToolCompiler-$version" \
        "$work/$version/XToolCompiler.xcframework/ios-arm64/XToolCompiler.framework/XToolCompiler"
    codesign -f -s - "$work/XToolCompiler-$version"
done
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
print(next(d["udid"] for r, l in json.load(sys.stdin)["devices"].items() if "iOS-26" in r for d in l))')
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" > /dev/null

echo 'int number(void) { return 42; }' > "$work/plain.c"
echo '__asm__(".linker_option \"-lswiftCore\"\n"); int number(void) { return 42; }' > "$work/option.c"
echo '__asm__(".globl _other\n_other:\n ret\n"); int number(void) { return 42; }' > "$work/asm.c"
printf '#include <stdbool.h>\n#include <stdint.h>\n#include <assert.h>\nint number(void) { return 42; }\n' > "$work/headers.c"
grep -v linker_option "$shims/src/_AtomicsShims.c" > "$work/noasm.c"
cp "$shims/src/_AtomicsShims.c" "$work/atomics.c"
touch "$work/session"

export SIMCTL_CHILD_MallocDebugReport=stderr
try() {
    local version=$1 name=$2 file=$3; shift 3
    rm -rf "$work/modules"
    local output status
    output=$(xcrun simctl spawn "$device" "$work/test" "$work/XToolCompiler-$version" "$work" "$clang" \
        -target arm64-apple-ios15.0 -isysroot "$sdk" -I "$shims/include" -c "$file" -o out.o "$@" 2>&1)
    status=$?
    echo "RESULT $version $name: $status"
    [ $status = 0 ] || { echo "$output" | head -n 120; }
}
modules=(-fmodules -fmodules-cache-path="$work/modules")
for version in 1.0.1 1.0.0; do
    for file in plain option asm headers noasm atomics; do
        try $version "$file" $file.c
        try $version "$file -g -fmodules" $file.c -g "${modules[@]}"
        try $version "$file -gmodules" $file.c -g -gmodules "${modules[@]}"
    done
    try $version "all options" atomics.c -g -gmodules "${modules[@]}" -fmodule-name=_AtomicsShims \
        -fmodules-prune-interval=86400 -fmodules-prune-after=345600 -fbuild-session-file="$work/session" \
        -fmodules-validate-once-per-build-session -fpascal-strings -O0 -w -fstrict-aliasing \
        -MMD -MT dependencies -MF "$work/a.d" --serialize-diagnostics "$work/a.dia"
done
