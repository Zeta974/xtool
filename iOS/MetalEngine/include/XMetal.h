#ifndef XMETAL_H
#define XMETAL_H

#include <stdint.h>

/// Runs one of Apple's Metal tools inside this process, as if it was started as a program.
///
/// The file has to be converted (DeviceProgram in Sources/XcodeSDK) and signed. One runs at a time.
/// Meanwhile the process's working directory, stdout and stderr belong to the tool.
///
/// - program: The path of the tool
/// - argv: The arguments, with the program's name first
/// - directory: The tool's working directory, or NULL for the current one
/// - output: A file descriptor that gets stdout and stderr
///
/// Returns the exit status.
__attribute__((visibility("default")))
int32_t xtool_metal_run(const char *program, int32_t argc, const char *const *argv,
                        const char *directory, int32_t output);

#endif
