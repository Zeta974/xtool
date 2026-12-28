// Runs one build with the library: test <library> <request as JSON>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "XToolBuild.h"

// The simulator only loads libraries that say they're made for it. run.sh changes them, because
// nothing here can start programs: the file's name goes into one pipe, the answer comes from another.
static char *sign(void *context, const char *file) {
  static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
  char answer[256] = "no answer";
  pthread_mutex_lock(&mutex);
  FILE *request = fopen(getenv("XTL_SIGN_REQUEST"), "w");
  if (request) {
    fprintf(request, "%s\n", file);
    fclose(request);
    FILE *reply = fopen(getenv("XTL_SIGN_REPLY"), "r");
    if (reply) {
      if (fgets(answer, sizeof answer, reply)) answer[strcspn(answer, "\n")] = 0;
      fclose(reply);
    }
  }
  pthread_mutex_unlock(&mutex);
  return strcmp(answer, "signed") ? strdup(answer) : NULL;
}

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
  start(argv[2], NULL, sign, log_output, finished);
  dispatch_main();
}
