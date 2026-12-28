// Runs Apple's Metal compiler inside an app, which can't start programs on iOS.
//
// Converted programs (DeviceProgram in Sources/XcodeSDK) use this library in place of libSystem. It
// has everything of libSystem, except for what a program may only do in a process of its own:
// - It can't end the process: only its run ends.
// - The programs it starts run in here as well.
// - Its signal handlers would stay behind, so it doesn't get any.
// - It finds itself, and not the app, when it looks for its own path.

#include "XMetal.h"

#include <copyfile.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define EXPORTED __attribute__((visibility("default")))

typedef int (*tool_main)(int, char **, char **, char **);

struct run {
    const char *program;
    char *const *argv;
    int status;
    void *image;
    sigjmp_buf end;
};

/// The run that this thread belongs to. Only the first thread of a tool can end it.
static _Thread_local struct run *current;
/// For the other threads of a tool
static struct run *latest;

void __cxa_finalize(void *);
extern char **environ;

// MARK: - Running

static const struct mach_header_64 *find_header(const char *path) {
    char real[MAXPATHLEN];
    if (!realpath(path, real)) strlcpy(real, path, sizeof real);
    for (uint32_t index = _dyld_image_count(); index-- > 0;) {
        const char *name = _dyld_get_image_name(index);
        if (name && (!strcmp(name, path) || !strcmp(name, real)))
            return (const struct mach_header_64 *)_dyld_get_image_header(index);
    }
    return NULL;
}

static tool_main find_main(const struct mach_header_64 *header) {
    const char *command = (const char *)(header + 1);
    for (uint32_t index = 0; index < header->ncmds; index++) {
        const struct load_command *load = (const struct load_command *)command;
        if (load->cmd == LC_MAIN)
            return (tool_main)((const char *)header + ((const struct entry_point_command *)load)->entryoff);
        command += load->cmdsize;
    }
    return NULL;
}

/// Loads a new copy of the program, since a program expects its variables to be as in the file.
static const struct mach_header_64 *load(struct run *run) {
    static int count;
    const char *folder = getenv("TMPDIR"), *name = strrchr(run->program, '/');
    char copy[MAXPATHLEN];
    snprintf(copy, sizeof copy, "%s/xtool-%d-%d-%s", folder ? folder : "/tmp", getpid(), ++count,
             name ? name + 1 : run->program);
    unlink(copy);
    // Takes no space: the file system lets both have the same blocks.
    if (copyfile(run->program, copy, NULL, COPYFILE_DATA | COPYFILE_CLONE)) {
        fprintf(stderr, "error: can't copy %s: %s\n", run->program, strerror(errno));
        return NULL;
    }
    run->image = dlopen(copy, RTLD_NOW | RTLD_LOCAL);
    const struct mach_header_64 *header = run->image ? find_header(copy) : NULL;
    if (!header) fprintf(stderr, "error: can't load %s: %s\n", run->program, run->image ? "not found" : dlerror());
    unlink(copy);
    return header;
}

static int (*system_sigaltstack)(const stack_t *, stack_t *);
static int (*system_sigaction)(int, const struct sigaction *, struct sigaction *);
static size_t (*system_confstr)(int, char *, size_t);
static int (*system_access)(const char *, int);

static void *run_thread(void *context) {
    struct run *run = context;
    // A crash because of a full stack needs another one for its handler.
    static const size_t handler_stack_size = 128 << 10;
    stack_t handler_stack = {.ss_sp = malloc(handler_stack_size), .ss_size = handler_stack_size};
    if (handler_stack.ss_sp) system_sigaltstack(&handler_stack, NULL);

    run->status = 127;
    const struct mach_header_64 *header = load(run);
    tool_main tool = header ? find_main(header) : NULL;
    if (tool) {
        current = run;
        int argc = 0;
        while (run->argv[argc]) argc++;
        char *apple[] = {(char *)run->program, NULL};
        if (!sigsetjmp(run->end, 1)) run->status = tool(argc, (char **)run->argv, environ, apple);
        // What `exit` does: some output only gets written now.
        int status = run->status;
        if (!sigsetjmp(run->end, 1)) __cxa_finalize((void *)header);
        run->status = status;
        current = NULL;
    }
    fflush(NULL);
    if (handler_stack.ss_sp) {
        stack_t none = {.ss_flags = SS_DISABLE, .ss_size = handler_stack_size};
        system_sigaltstack(&none, NULL);
        free(handler_stack.ss_sp);
    }
    return NULL;
}

static int run_tool(const char *program, char *const *argv) {
    struct run run = {.program = program, .argv = argv, .status = 127}, *outer = latest;
    latest = &run;
    pthread_t thread;
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    // Compilers need far more than the 512 KB that iOS gives threads.
    pthread_attr_setstacksize(&attributes, 64 << 20);
    int error = pthread_create(&thread, &attributes, run_thread, &run);
    pthread_attr_destroy(&attributes);
    if (error) fprintf(stderr, "error: can't run %s: %s\n", program, strerror(error));
    else pthread_join(thread, NULL);
    // Not before the thread has ended, whose variables may belong to the program.
    if (run.image) dlclose(run.image);
    latest = outer;
    return run.status;
}

// MARK: - Crashes

static const int crash_signals[] = {SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGBUS, SIGSEGV};
enum { crash_signal_count = sizeof crash_signals / sizeof *crash_signals };
static struct sigaction previous_actions[crash_signal_count];

static void end_run(int status) __attribute__((noreturn));
static void end_run(int status) {
    current->status = status;
    siglongjmp(current->end, 1);
}

static void crashed(int signal) {
    if (current) end_run(128 + signal);
    // Not the tool's: it happens again when this returns, and then the app's own handler gets it.
    for (int index = 0; index < crash_signal_count; index++)
        if (crash_signals[index] == signal) system_sigaction(signal, &previous_actions[index], NULL);
}

static void find_system_functions(void) {
    void *system = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW);
    system_sigaction = dlsym(system, "sigaction");
    system_sigaltstack = dlsym(system, "sigaltstack");
    system_confstr = dlsym(system, "confstr");
    system_access = dlsym(system, "access");
}

EXPORTED int32_t xtool_metal_run(const char *program, int32_t argc, const char *const *argv,
                                 const char *directory, int32_t output) {
    static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
    static pthread_once_t once = PTHREAD_ONCE_INIT;
    if (!program || argc < 1 || !argv) return 127;
    char **arguments = calloc((size_t)argc + 1, sizeof *arguments);
    if (!arguments) return 127;
    memcpy(arguments, argv, (size_t)argc * sizeof *arguments);

    pthread_mutex_lock(&mutex);
    pthread_once(&once, find_system_functions);
    fflush(NULL);
    int saved[2];
    for (int descriptor = 1; descriptor <= 2; descriptor++) {
        saved[descriptor - 1] = dup(descriptor);
        dup2(output, descriptor);
    }
    int previous_directory = open(".", O_RDONLY);
    int status = 127;
    if (directory && chdir(directory)) {
        fprintf(stderr, "error: can't use the folder %s: %s\n", directory, strerror(errno));
    } else {
        struct sigaction action = {.sa_flags = SA_ONSTACK};
        action.sa_handler = crashed;
        sigemptyset(&action.sa_mask);
        for (int index = 0; index < crash_signal_count; index++)
            system_sigaction(crash_signals[index], &action, &previous_actions[index]);
        status = run_tool(program, arguments);
        for (int index = 0; index < crash_signal_count; index++)
            system_sigaction(crash_signals[index], &previous_actions[index], NULL);
        if (status > 128) fprintf(stderr, "error: %s crashed (%s)\n", argv[0], strsignal(status - 128));
    }
    if (previous_directory >= 0) {
        fchdir(previous_directory);
        close(previous_directory);
    }
    fflush(NULL);
    for (int descriptor = 1; descriptor <= 2; descriptor++) {
        int original = saved[descriptor - 1];
        if (original < 0) {
            close(descriptor);
        } else {
            dup2(original, descriptor);
            close(original);
        }
    }
    pthread_mutex_unlock(&mutex);
    free(arguments);
    return status;
}

// MARK: - What the tools get in place of libSystem's

__attribute__((noreturn)) static void leave(int status) {
    if (current) end_run(status);
    // A thread that the tool started: the run goes on without it.
    fprintf(stderr, "error: a thread of the Metal compiler stopped (%d)\n", status);
    pthread_exit(NULL);
}

EXPORTED __attribute__((noreturn)) void exit(int status) { leave(status & 0xFF); }
EXPORTED __attribute__((noreturn)) void _exit(int status) { leave(status & 0xFF); }
EXPORTED __attribute__((noreturn)) void abort(void) { leave(128 + SIGABRT); }

EXPORTED int _NSGetExecutablePath(char *buffer, uint32_t *size) {
    const struct run *run = current ? current : latest;
    const char *path = run ? run->program : "/";
    uint32_t needed = (uint32_t)strlen(path) + 1;
    if (*size < needed) {
        *size = needed;
        return -1;
    }
    memcpy(buffer, path, needed);
    return 0;
}

EXPORTED int sigaction(int signal, const struct sigaction *restrict new, struct sigaction *restrict old) {
    (void)signal, (void)new;
    if (old) memset(old, 0, sizeof *old);
    return 0;
}

EXPORTED void (*signal(int number, void (*handler)(int)))(int) {
    (void)number, (void)handler;
    return SIG_DFL;
}

EXPORTED int sigaltstack(const stack_t *restrict new, stack_t *restrict old) {
    (void)new;
    if (old) memset(old, 0, sizeof *old);
    return 0;
}

/// Compilers keep Metal's own headers, once compiled, in the user's cache folder. iOS doesn't say where
/// that is, and then they try `~/.cache`, where apps may not write.
EXPORTED size_t confstr(int name, char *buffer, size_t size) {
#ifndef TEST_WITHOUT_CACHE_FOLDER
    size_t length = system_confstr(name, buffer, size);
    if (length || name != _CS_DARWIN_USER_CACHE_DIR) return length;
#else
    if (name != _CS_DARWIN_USER_CACHE_DIR) return system_confstr(name, buffer, size);
#endif
    const char *home = getenv("HOME");
    return home ? (size_t)snprintf(buffer, size, "%s/Library/Caches/", home) + 1 : 0;
}

/// The compiler looks for a linker that it may start, which iOS never allows. Here, it only has to be readable.
EXPORTED int access(const char *path, int mode) {
    if (!system_access(path, mode)) return 0;
    int error = errno;
    struct stat file;
    if ((mode & X_OK) && !system_access(path, (mode & ~X_OK) | R_OK) && !stat(path, &file) && S_ISREG(file.st_mode))
        return 0;
    errno = error;
    return -1;
}

// Tools have ended when posix_spawn returns. Their numbers aren't any that iOS gives to processes.
enum { first_process = 1 << 24, remembered_processes = 64 };
static int statuses[remembered_processes];

EXPORTED int posix_spawn(pid_t *restrict process, const char *restrict path,
                         const posix_spawn_file_actions_t *actions, const posix_spawnattr_t *restrict attributes,
                         char *const argv[restrict], char *const environment[restrict]) {
    static int count;
    (void)attributes, (void)environment;
    if (actions && *actions) return ENOTSUP;
    if (access(path, R_OK)) return errno;
    int number = __sync_fetch_and_add(&count, 1);
    int status = run_tool(path, argv);
    statuses[number % remembered_processes] = status > 128 ? status - 128 : status << 8;
    if (process) *process = first_process + number;
    return 0;
}

EXPORTED pid_t wait4(pid_t process, int *status, int options, struct rusage *usage) {
    (void)options;
    if (process < first_process) {
        errno = ECHILD;
        return -1;
    }
    if (status) *status = statuses[(process - first_process) % remembered_processes];
    if (usage) memset(usage, 0, sizeof *usage);
    return process;
}

EXPORTED pid_t waitpid(pid_t process, int *status, int options) { return wait4(process, status, options, NULL); }

EXPORTED pid_t fork(void) {
    errno = EPERM;
    return -1;
}

EXPORTED int execve(const char *path, char *const argv[], char *const environment[]) {
    (void)path, (void)argv, (void)environment;
    errno = EPERM;
    return -1;
}

EXPORTED int execv(const char *path, char *const argv[]) { return execve(path, argv, NULL); }
