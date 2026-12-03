#pragma once

#include <signal.h>
#include <string.h>

/// Restores the default SIGCHLD disposition.
///
/// If a process starts with SIGCHLD ignored (or with SA_NOCLDWAIT), the kernel reaps
/// children automatically and waitid() fails with ECHILD, so swift-subprocess can't
/// observe exit statuses. Dispositions of ignored signals survive exec, so this can be
/// inherited from whatever launched us (seen on Android/Termux).
///
/// Returns 1 if SIGCHLD was ignored, 2 if SA_NOCLDWAIT was set, 0 otherwise, -1 on error.
static inline int xtool_reset_sigchld(void) {
    struct sigaction old;
    memset(&old, 0, sizeof(old));
    if (sigaction(SIGCHLD, NULL, &old) != 0) return -1;
    int was = 0;
    if (old.sa_handler == SIG_IGN) {
        was = 1;
    } else if (old.sa_flags & SA_NOCLDWAIT) {
        was = 2;
    } else {
        return 0;
    }
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = SIG_DFL;
    sigemptyset(&sa.sa_mask);
    if (sigaction(SIGCHLD, &sa, NULL) != 0) return -1;
    return was;
}
