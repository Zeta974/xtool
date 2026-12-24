#!/usr/bin/env bash
# Builds two libraries for iPhones on a Mac with Xcode: out/XToolCompiler.xcframework.zip (Swift,
# Clang and LLD) and out/XToolMacros.xcframework.zip (Xcode's macros). A first build takes hours.
# Needs cmake and ninja; ccache makes later builds faster. XTOOL_COMPILER_VERSIONS=versions-6.4.env
# builds the compiler for the SDKs of Xcode 27.
#
#   build.sh configure | build | package     one step (default: all of them)
set -euo pipefail
cd "$(dirname "$0")"
here=$PWD
# shellcheck source=versions.env
source "${XTOOL_COMPILER_VERSIONS:-versions.env}"

work=${XTOOL_COMPILER_WORK:-$here/.work}
sources=$work/src
native=$work/native
build=$work/build
out=$here/out
tag=swift-$swift-RELEASE
target=arm64-apple-ios$ios
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
swiftc=$(xcrun --find swiftc)

launcher=()
if command -v ccache > /dev/null; then
    launcher=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache)
fi
compilers=(
    -G Ninja -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_C_COMPILER="$(xcrun --find clang)" -DCMAKE_CXX_COMPILER="$(xcrun --find clang++)"
    ${launcher[@]+"${launcher[@]}"}
)
# "Darwin" and not "iOS", like LLVM's own cmake/platforms/iOS.cmake: Swift and LLVM only know that.
iphone=(
    -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=arm64
    -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$ios"
    -DCMAKE_C_COMPILER_TARGET="$target" -DCMAKE_CXX_COMPILER_TARGET="$target"
)

fetch() { # <repository>
    [[ -d "$sources/$1" ]] && return
    git clone -q -c advice.detachedHead=false --depth 1 --branch "$tag" \
        "https://github.com/swiftlang/$1.git" "$sources/$1.tmp"
    # llvm-project-6.2.4.patch is for that version only, swift.patch for all of them.
    local patch
    for patch in "$here/patches/$1.patch" "$here/patches/$1-$swift.patch"; do
        if [[ -f "$patch" ]]; then git -C "$sources/$1.tmp" apply "$patch"; fi
    done
    mv "$sources/$1.tmp" "$sources/$1"
}

configure() {
    mkdir -p "$sources"
    for repository in llvm-project swift swift-syntax swift-cmark swift-experimental-string-processing; do
        fetch "$repository"
    done

    # Swift's Markdown parser
    cmake -S "$sources/swift-cmark" -B "$work/cmark" "${compilers[@]}" "${iphone[@]}" \
        -DCMAKE_INSTALL_PREFIX="$work/cmark-installed" -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF
    cmake --build "$work/cmark" --target install

    # The generators that have to run on this Mac
    cmake -S "$sources/llvm-project/llvm" -B "$native" "${compilers[@]}" \
        -DLLVM_ENABLE_PROJECTS=clang -DLLVM_TARGETS_TO_BUILD=AArch64 \
        -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF

    # LLVM_ENABLE_PROJECTS and the external projects build in this order.
    cmake -S "$sources/llvm-project/llvm" -B "$build" "${compilers[@]}" "${iphone[@]}" \
        -DCMAKE_Swift_COMPILER="$swiftc" -DCMAKE_Swift_COMPILER_TARGET="$target" \
        -DBUILD_SHARED_LIBS=OFF \
        -DLLVM_ENABLE_PROJECTS="clang;lld" \
        -DLLVM_EXTERNAL_PROJECTS="swift;xtoolcompiler" \
        -DLLVM_EXTERNAL_SWIFT_SOURCE_DIR="$sources/swift" \
        -DLLVM_EXTERNAL_XTOOLCOMPILER_SOURCE_DIR="$here" \
        -DLLVM_TARGETS_TO_BUILD=AArch64 \
        -DLLVM_HOST_TRIPLE="$target" -DLLVM_DEFAULT_TARGET_TRIPLE="$target" \
        -DLLVM_NATIVE_TOOL_DIR="$native/bin" \
        -DLLVM_TABLEGEN="$native/bin/llvm-tblgen" -DCLANG_TABLEGEN="$native/bin/clang-tblgen" \
        -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF -DCLANG_BUILD_TOOLS=OFF \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
        -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_APPEND_VC_REV=OFF \
        -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
        -DLLVM_ENABLE_LIBEDIT=OFF \
        -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
        -DXTOOL_COMPILER_LIBRARY_ONLY=ON -DXTOOL_SWIFT_VERSION="$swift" \
        -DSWIFT_APPEND_VC_REV=OFF \
        -DSWIFT_HOST_VARIANT=iphoneos -DSWIFT_HOST_VARIANT_SDK=IOS -DSWIFT_HOST_VARIANT_ARCH=arm64 \
        -DSWIFT_PRIMARY_VARIANT_SDK=IOS -DSWIFT_PRIMARY_VARIANT_ARCH=arm64 -DSWIFT_SDKS=IOS \
        -DSWIFT_DARWIN_DEPLOYMENT_VERSION_IOS="$ios" \
        -DSWIFT_NATIVE_LLVM_TOOLS_PATH="$native/bin" -DSWIFT_NATIVE_CLANG_TOOLS_PATH="$native/bin" \
        -DSWIFT_NATIVE_SWIFT_TOOLS_PATH="$(dirname "$swiftc")" \
        -DBOOTSTRAPPING_MODE=HOSTTOOLS \
        -DSWIFT_BUILD_SWIFT_SYNTAX=ON \
        -DSWIFT_PATH_TO_SWIFT_SYNTAX_SOURCE="$sources/swift-syntax" \
        -DSWIFT_PATH_TO_STRING_PROCESSING_SOURCE="$sources/swift-experimental-string-processing" \
        -Dcmark-gfm_DIR="$work/cmark-installed/lib/cmake" \
        -DSWIFT_ENABLE_DISPATCH=OFF -DSWIFT_BUILD_SOURCEKIT=OFF \
        -DSWIFT_INCLUDE_TESTS=OFF -DSWIFT_INCLUDE_DOCS=OFF -DSWIFT_INCLUDE_APINOTES=OFF \
        -DSWIFT_BUILD_REMOTE_MIRROR=OFF -DSWIFT_BUILD_PERF_TESTSUITE=OFF \
        -DSWIFT_BUILD_DYNAMIC_STDLIB=OFF -DSWIFT_BUILD_STATIC_STDLIB=OFF \
        -DSWIFT_BUILD_DYNAMIC_SDK_OVERLAY=OFF -DSWIFT_BUILD_STATIC_SDK_OVERLAY=OFF \
        -DSWIFT_BUILD_STDLIB_EXTRA_TOOLCHAIN_CONTENT=OFF
}

build() {
    if [[ $macros = yes ]]; then build_macros; fi
    cmake --build "$native" --target llvm-tblgen clang-tblgen
    cmake --build "$build" --target XToolCompiler clang-resource-headers
}

build_macros() {
    # The macros first: mistakes there show up in minutes.
    # OpenAppleMacros doesn't say which iOS it needs, and the default is too old for swift-syntax.
    if [[ ! -d Macros/Packages/OpenAppleMacros ]]; then
        swift package --package-path Macros --scratch-path "$work/macros" edit OpenAppleMacros
        sed -i '' "s/^    platforms: \\[/&.iOS(\"$ios\"), /" Macros/Packages/OpenAppleMacros/Package.swift
    fi
    swift build --package-path Macros --scratch-path "$work/macros" -c release \
        --product XToolMacros --triple "$target" --sdk "$sdk"
}

package() {
    rm -rf "$out"
    mkdir -p "$out/XToolCompiler.framework"/{Headers,Modules}
    cp include/XToolCompiler.h "$out/XToolCompiler.framework/Headers/"
    cp include/module.modulemap "$out/XToolCompiler.framework/Modules/"
    # Clang's own headers (stdarg.h, arm_neon.h, ...) have to be of the same version as Clang.
    mkdir "$out/XToolCompiler.framework/clang"
    cp -R "$build"/lib/clang/*/include "$out/XToolCompiler.framework/clang/"
    framework XToolCompiler "$build/xtool/XToolCompiler"
    if [[ $macros = yes ]]; then framework XToolMacros "$work/macros/release/libXToolMacros.dylib"; fi
    shasum -a 256 "$out"/*.zip
}

framework() { # <name> <library>
    ../make-xcframework.sh "$out" "$1" "$2" "$version" "$ios" "$sources/swift/LICENSE.txt"
}

case ${1:-all} in
    configure | build | package) "$1" ;;
    all) configure; build; package ;;
    *) sed -n '2,8s/^# \{0,1\}//p' "$0" >&2; exit 2 ;;
esac
