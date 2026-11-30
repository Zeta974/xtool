#!/usr/bin/env bash
# CI driver: install Swift + Swift SDK for Android, fetch Termux libs, cross-build.
# Runs on GitHub's ubuntu-24.04 image (which provides $ANDROID_NDK_LATEST_HOME and rustup).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
v="${SWIFT_VERSION:?}"

echo "::group::Install Swift $v"
sudo apt-get update -qq
sudo apt-get install -y -qq --no-install-recommends \
    binutils git gnupg2 libc6-dev libcurl4-openssl-dev libedit2 libgcc-13-dev \
    libncurses-dev libpython3-dev libsqlite3-0 libstdc++-13-dev libxml2-dev \
    libz3-dev pkg-config tzdata unzip zlib1g-dev file autoconf automake libtool
if [[ ! -x "/opt/swift-$v-RELEASE-ubuntu24.04/usr/bin/swift" ]]; then
    curl -fsSL "https://download.swift.org/swift-$v-release/ubuntu2404/swift-$v-RELEASE/swift-$v-RELEASE-ubuntu24.04.tar.gz" \
        | sudo tar xz -C /opt
fi
export PATH="/opt/swift-$v-RELEASE-ubuntu24.04/usr/bin:$PATH"
swift --version
echo "::endgroup::"

echo "::group::Install Swift SDK for Android"
if ! swift sdk list | grep -qi android; then
    swift sdk install \
        "https://download.swift.org/swift-$v-release/android-sdk/swift-$v-RELEASE/swift-$v-RELEASE_android.artifactbundle.tar.gz" \
        --checksum "${ANDROID_SDK_CHECKSUM:?}"
fi
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:?}}"
echo "NDK: $ANDROID_NDK_HOME"
setup="$(find "$HOME/.swiftpm" "$HOME/.config/swiftpm" -name setup-android-sdk.sh 2>/dev/null | head -1 || true)"
echo "setup script: ${setup:-<none>}"
[[ -n "$setup" ]] && bash "$setup"
swift sdk list
echo "::endgroup::"

echo "::group::Termux libraries"
sudo mkdir -p /data/data/com.termux/files
sudo chown -R "$USER" /data
python3 "$here/fetch-termux-deps.py" --root / \
    libimobiledevice libimobiledevice-glue libplist libusbmuxd libusb openssl libxml2 zlib liblzma libc++
echo "::endgroup::"

"$here/cross-build.sh" "$root" "$root/dist"
