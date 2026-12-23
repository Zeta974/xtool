#!/usr/bin/env bash
# Builds out/DeviceLink.xcframework.zip. Works on Linux too: it's all Rust, so no iOS SDK.
set -euo pipefail
cd "$(dirname "$0")"

version=$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml | head -n1)
tools=$(dirname "$(find "$(rustc --print sysroot)" -name llvm-objcopy -type f | head -n1)")
export IPHONEOS_DEPLOYMENT_TARGET=17.0
# Don't put this machine's folders into the panic messages.
export RUSTFLAGS="--remap-path-prefix=$HOME=~ --remap-path-prefix=$PWD=."

out="$PWD/out"
framework="$out/DeviceLink.xcframework"
mkdir -p "$out"
rm -rf "$out/DeviceLink.xcframework" "$out/DeviceLink.xcframework.zip"

build() { # <rust target> <library identifier> <platform name>
    local target=$1 slice="$framework/$2/DeviceLink.framework" work
    cargo rustc --locked --release --lib --crate-type staticlib --target "$target"
    work=$(mktemp -d)
    (
        cd "$work"
        "$tools/llvm-ar" x "$OLDPWD/target/$target/release/libdevicelink.a"
        # Link-time optimization leaves one object. The rest is compiler support code, which
        # Apple's libraries have too.
        mv devicelink-*.o devicelink.o
        # rcodesign has Rust's runtime in it as well, so these names would exist twice.
        "$tools/llvm-nm" --defined-only --extern-only --format=just-symbols devicelink.o \
            | grep -v '^_xdl_' | sed 's/.*/& _xdl_private&/' > renames
        "$tools/llvm-objcopy" --redefine-syms=renames devicelink.o
        rm -f lib.a
        "$tools/llvm-ar" rcs --format=darwin lib.a devicelink.o
    )
    mkdir -p "$slice/Headers" "$slice/Modules"
    cp "$work/lib.a" "$slice/DeviceLink"
    cp include/devicelink.h "$slice/Headers/"
    cp include/module.modulemap "$slice/Modules/"
    cat > "$slice/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>DeviceLink</string>
	<key>CFBundleIdentifier</key>
	<string>sh.xtool.DeviceLink</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>DeviceLink</string>
	<key>CFBundlePackageType</key>
	<string>FMWK</string>
	<key>CFBundleShortVersionString</key>
	<string>$version</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>$3</string>
	</array>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>MinimumOSVersion</key>
	<string>$IPHONEOS_DEPLOYMENT_TARGET</string>
</dict>
</plist>
EOF
    rm -rf "$work"
}

build aarch64-apple-ios ios-arm64 iPhoneOS
build aarch64-apple-ios-sim ios-arm64-simulator iPhoneSimulator

library() { # <library identifier> [variant]
    cat <<EOF
		<dict>
			<key>BinaryPath</key>
			<string>DeviceLink.framework/DeviceLink</string>
			<key>LibraryIdentifier</key>
			<string>$1</string>
			<key>LibraryPath</key>
			<string>DeviceLink.framework</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>arm64</string>
			</array>
			<key>SupportedPlatform</key>
			<string>ios</string>
EOF
    if [[ -n "${2:-}" ]]; then
        printf '\t\t\t<key>SupportedPlatformVariant</key>\n\t\t\t<string>%s</string>\n' "$2"
    fi
    printf '\t\t</dict>\n'
}
{
    cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
EOF
    library ios-arm64
    library ios-arm64-simulator simulator
    cat <<EOF
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
EOF
} > "$framework/Info.plist"

(cd "$out" && zip -qr -X DeviceLink.xcframework.zip DeviceLink.xcframework)
sha256sum "$out/DeviceLink.xcframework.zip"
