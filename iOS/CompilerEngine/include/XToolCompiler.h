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
/// whole process's current folder. NULL leaves the folder as it is.
///
/// Runs wait for each other. To run several tools at once, load copies of the library's file with
/// RTLD_LOCAL: each has its own compilers and output, but they share the current folder.
///
/// Returns the tool's exit status: 127 for an unknown tool, 128 or more if it crashed. This copy of
/// the library can be in any state after a crash, so use another one if there is one.
int32_t xtool_compiler_run(
    int32_t argc, const char *const *argv, const char *directory, int32_t output
);

/// 2 if copies of the library can run at the same time. Version 1 doesn't have this function.
int32_t xtool_compiler_interface(void);

/// 0 once a crash left the linker unusable: linking needs a restart of the app then.
int32_t xtool_compiler_can_link(void);

/// The Swift release that the tools were built from, e.g. "6.2.4".
const char *xtool_compiler_version(void);

#ifdef __cplusplus
}
#endif

// The library also is Swift's `lib_InternalSwiftScan` (swift-c/DependencyScan/DependencyScan.h),
// which swift-driver loads by itself from the toolchain's usr/lib/swift/host.

#endif
