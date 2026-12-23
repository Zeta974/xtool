// Runs one build with the library: test <library> <request as JSON>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#include "XToolBuild.h"

static void log_output(void *context, const uint8_t *text, intptr_t size) {
  fwrite(text, 1, size, stdout);
  fflush(stdout);
}

static void finished(void *context, const char *result, const char *error) {
  printf("\n%s\n", result ? result : error ? error : "Cancelled");
  fflush(stdout);
  _exit(result ? 0 : 1);
}

int main(int argc, char **argv) {
  if (argc != 3) return 2;
  void *library = dlopen(argv[1], RTLD_NOW);
  __typeof__(&xtool_build_start) start = library ? dlsym(library, "xtool_build_start") : NULL;
  if (!start) {
    fprintf(stderr, "%s\n", dlerror());
    return 1;
  }
  start(argv[2], NULL, log_output, finished);
  for (;;) pause();
}
