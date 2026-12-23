#ifndef XTOOL_BUILD_H
#define XTOOL_BUILD_H

#include <stddef.h>
#include <stdint.h>

/// Starts building an app. `request` is a DeviceBuild (Sources/XToolBuild) as JSON.
///
/// `log` gets each piece of output. `finished` is called once: with the result as JSON, with an
/// error message, or with neither if the build was cancelled. Both are called on any thread.
void *_Nonnull xtool_build_start(
    const char *_Nonnull request, void *_Nullable context,
    void (*_Nonnull log)(void *_Nullable context, const uint8_t *_Nonnull text, intptr_t size),
    void (*_Nonnull finished)(
        void *_Nullable context, const char *_Nullable result, const char *_Nullable error)
);

/// Stops a build. `finished` still gets called.
void xtool_build_cancel(void *_Nonnull build);

/// Has to be the last use of what xtool_build_start returned.
void xtool_build_release(void *_Nonnull build);

#endif
