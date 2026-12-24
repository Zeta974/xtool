// Stands in for libSystem: everything else is re-exported, but a tool can't end the app, sees its
// own path as the program's, and "starts" other tools by loading them into this process.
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
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

struct run { const char *path; char **argv; int status; jmp_buf done; };
static __thread struct run *current;
static struct run *latest;
static int statuses[4096], started;

static void *body(void *context) {
    struct run *run = context; current = run;
    char copy[4096]; static int number;
    snprintf(copy, sizeof copy, "%s.%d.%d", run->path, getpid(), ++number);  // fresh globals for each run
    char *data = 0; FILE *in = fopen(run->path, "rb"), *out = fopen(copy, "wb");
    if (!in || !out) { fprintf(stderr, "shim: can't copy %s\n", run->path); run->status = 127; return 0; }
    data = malloc(1 << 20); size_t n;
    while ((n = fread(data, 1, 1 << 20, in))) fwrite(data, 1, n, out);
    fclose(in); fclose(out); free(data);
    uint32_t before = _dyld_image_count(); (void)before;
    void *image = dlopen(copy, RTLD_NOW | RTLD_LOCAL);
    if (!image) { fprintf(stderr, "shim: %s\n", dlerror()); unlink(copy); run->status = 127; return 0; }
    const struct mach_header_64 *header = 0; char real[4096]; if (!realpath(copy, real)) strcpy(real, copy);
    for (uint32_t i = _dyld_image_count(); i-- > 0;) {
        const char *name = _dyld_get_image_name(i);
        if (!strcmp(name, copy) || !strcmp(name, real)) { header = (void *)_dyld_get_image_header(i); break; }
    }
    uint64_t entry = 0; const char *command = (const char *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *lc = (const void *)command;
        if (lc->cmd == LC_MAIN) entry = ((const struct entry_point_command *)lc)->entryoff;
        command += lc->cmdsize;
    }
    int argc = 0; while (run->argv[argc]) argc++;
    extern char **environ; char *apple[] = {(char *)run->path, 0};
    int (*tool)(int, char **, char **, char **) = (void *)((const char *)header + entry);
    if (!setjmp(run->done)) run->status = tool(argc, run->argv, environ, apple);
    fflush(0); dlclose(image); unlink(copy);
    return 0;
}

int metal_shim_run(const char *path, char **argv) {
    struct run run = {path, argv}, *outer = latest; latest = &run;
    pthread_t thread; pthread_attr_t attributes; pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 64 << 20);
    pthread_create(&thread, &attributes, body, &run); pthread_join(thread, 0);
    latest = outer;
    return run.status;
}

__attribute__((noreturn)) static void leave(int status, const char *how) {
    if (!current) { fprintf(stderr, "shim: %s(%d) outside a tool's main thread\n", how, status); pthread_exit(0); }
    current->status = status; longjmp(current->done, 1);
}
__attribute__((noreturn)) void exit(int status) { leave(status, "exit"); }
__attribute__((noreturn)) void _exit(int status) { leave(status, "_exit"); }
__attribute__((noreturn)) void abort(void) { leave(134, "abort"); }
int _NSGetExecutablePath(char *buffer, uint32_t *size) {
    const char *path = current ? current->path : latest ? latest->path : "/";
    size_t need = strlen(path) + 1; if (*size < need) { *size = (uint32_t)need; return -1; }
    memcpy(buffer, path, need); return 0;
}
int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions,
                const posix_spawnattr_t *attributes, char *const argv[], char *const envp[]) {
    fprintf(stderr, "shim: posix_spawn %s\n", path);
    int number = ++started; statuses[number] = metal_shim_run(path, (char **)argv);
    if (pid) *pid = 1000000 + number;
    return 0;
}
static pid_t finished(pid_t pid, int *status) {
    if (pid <= 1000000) { errno = ECHILD; return -1; }
    if (status) *status = (statuses[pid - 1000000] & 0xff) << 8;
    return pid;
}
pid_t waitpid(pid_t pid, int *status, int options) { return finished(pid, status); }
pid_t wait4(pid_t pid, int *status, int options, struct rusage *usage) {
    if (usage) memset(usage, 0, sizeof *usage);
    return finished(pid, status);
}
pid_t fork(void) { fprintf(stderr, "shim: fork\n"); errno = EPERM; return -1; }
int execve(const char *p, char *const a[], char *const e[]) { fprintf(stderr, "shim: execve %s\n", p); errno = EPERM; return -1; }
int execv(const char *p, char *const a[]) { fprintf(stderr, "shim: execv %s\n", p); errno = EPERM; return -1; }
