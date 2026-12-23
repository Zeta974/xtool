#ifndef XTOOL_COMPILER_H
#define XTOOL_COMPILER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Runs a compiler tool inside this process, because iOS apps can't start others.
///
/// `argv[0]` picks the tool by its file name: `swift-frontend`, `clang`, `clang++`, `ld`,
/// `ld64.lld`, `libtool`, `llvm-libtool-darwin`, `strip` or `bitcode_strip`. Its folder is the
/// toolchain's `usr/bin`, which the compilers use to find their own files; the tool itself doesn't
/// have to exist.
///
/// What the tool prints goes to `output`, a file descriptor. While a tool runs, `directory` is the
/// whole process's current folder and `output` its stdout and stderr, so runs wait for each other.
///
/// Returns the tool's exit status: 127 for an unknown tool, 128 or more if it crashed.
int32_t xtool_compiler_run(
    int32_t argc, const char *const *argv, const char *directory, int32_t output
);

/// 0 once a crash left the linker unusable: linking needs a restart of the app then.
int32_t xtool_compiler_can_link(void);

/// The Swift release that the tools were built from, e.g. "6.2.4".
const char *xtool_compiler_version(void);

#ifdef __cplusplus
}
#endif

// The library also is Swift's `lib_InternalSwiftScan` (swift-c/DependencyScan/DependencyScan.h),
// which swift-driver loads by itself: SWIFT_DRIVER_SWIFTSCAN_LIB tells it where.

#endif
