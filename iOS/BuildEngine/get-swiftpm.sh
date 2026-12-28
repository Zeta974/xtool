#!/usr/bin/env bash
# Gets SwiftPM as a library for XTL_BUILD_ENGINE=1, with patches/swift-package-manager.patch: it asks
# xtool instead of starting programs, and a Package.swift can be a library.
set -euo pipefail
cd "$(dirname "$0")"
version=swift-6.4.3-RELEASE
folder=.work/swift-package-manager
patch=$PWD/patches/swift-package-manager.patch

if ! cmp -s "$patch" "$folder/.patch"; then
    rm -rf "$folder"
    git -c advice.detachedHead=false clone -q --depth 1 --branch "$version" \
        https://github.com/swiftlang/swift-package-manager "$folder"
    git -C "$folder" apply "$patch"
    cp "$patch" "$folder/.patch"
fi
