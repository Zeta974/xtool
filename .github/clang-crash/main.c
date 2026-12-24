// Runs a compiler tool from the library and prints where it crashes: test <library> <folder> <tool> [arguments...]
#include <dlfcn.h>
#include <execinfo.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>

typedef int32_t (*run_function)(int32_t, const char *const *, const char *, int32_t);
static const int signals[] = {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP};
static void (*original[32])(int);

static void report(int number) {
  void *frames[96];
  int count = backtrace(frames, 96);
  dprintf(2, "signal %d\n", number);
  for (int i = 0; i < count; i++) {
    Dl_info info = {0};
    dladdr(frames[i], &info);
    dprintf(2, "  %s 0x%lx %s\n", info.dli_fname ? info.dli_fname : "?",
            (long)((char *)frames[i] - (char *)info.dli_fbase), info.dli_sname ? info.dli_sname : "");
  }
  original[number](number);
}

// The library sets its own handlers when it starts a tool.
static void *watch(void *unused) {
  for (;;) {
    for (unsigned i = 0; i < sizeof signals / sizeof *signals; i++) {
      struct sigaction action;
      sigaction(signals[i], NULL, &action);
      if (action.sa_handler == SIG_DFL || action.sa_handler == SIG_IGN || action.sa_handler == report) continue;
      original[signals[i]] = action.sa_handler;
      action.sa_handler = report;
      sigaction(signals[i], &action, NULL);
    }
    usleep(50);
  }
}

int main(int argc, char **argv) {
  void *library = dlopen(argv[1], RTLD_NOW);
  if (!library) return fprintf(stderr, "%s\n", dlerror()), 1;
  run_function run = (run_function)dlsym(library, "xtool_compiler_run");
  pthread_t thread;
  pthread_create(&thread, NULL, watch, NULL);
  int32_t status = run(argc - 3, (const char *const *)argv + 3, argv[2], 2);
  fprintf(stderr, "status %d\n", status);
  return status != 0;
}
