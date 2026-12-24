// Runs a compiler tool from the library: test <library> <folder> <tool> [arguments...]
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef int32_t (*run_function)(int32_t, const char *const *, const char *, int32_t);

int main(int argc, char **argv) {
  if (argc < 4) return 2;
  void *library = dlopen(argv[1], RTLD_NOW);
  if (!library) {
    fprintf(stderr, "%s\n", dlerror());
    return 1;
  }
  run_function run = (run_function)dlsym(library, "xtool_compiler_run");
  // Everything between two "--" is one command, all run by this one process like in the app.
  int start = 3;
  for (int i = 3; i <= argc; i++) {
    if (i < argc && strcmp(argv[i], "--") != 0) continue;
    int32_t status = run(i - start, (const char *const *)argv + start, argv[2], 2);
    fprintf(stderr, "%s: %d\n", argv[start], status);
    if (status != 0) return 1;
    start = i + 1;
  }
  return 0;
}
