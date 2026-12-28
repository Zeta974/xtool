// Runs compiler tools from the library: test <library> <folder> <tool> [arguments...]
// With "together" in front, every library runs the tool at the same time, "%" being its number:
// test together <folder> <library>... -- <tool> [arguments...]
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef int32_t (*run_function)(int32_t, const char *const *, const char *, int32_t);

struct job {
  const char *library;
  int number, argc;
  char **argv;
  int32_t status;
};

static void *run_copy(void *context) {
  struct job *job = context;
  const char **arguments = calloc(job->argc + 1, sizeof(char *));
  for (int i = 0; i < job->argc; i++) {
    char *argument = strdup(job->argv[i]), *place = strstr(argument, "%");
    if (place) *place = '0' + job->number;
    arguments[i] = argument;
  }
  void *library = dlopen(job->library, RTLD_NOW | RTLD_LOCAL);
  run_function run = library ? (run_function)dlsym(library, "xtool_compiler_run") : NULL;
  if (!run) fprintf(stderr, "%s\n", dlerror());
  for (int i = 0; run && i < 3 && job->status == 0; i++) job->status = run(job->argc, arguments, NULL, 2);
  if (!run) job->status = 1;
  return NULL;
}

static int run_together(int argc, char **argv) {
  struct job jobs[8] = {0};
  pthread_t threads[8];
  int count = 0, tool = 3;
  while (tool < argc && strcmp(argv[tool], "--") != 0) tool++;
  if (tool - 3 > 8 || chdir(argv[2]) != 0) return 2;
  for (; count < tool - 3; count++) {
    jobs[count] = (struct job){argv[3 + count], count, argc - tool - 1, argv + tool + 1, 0};
    pthread_create(&threads[count], NULL, run_copy, &jobs[count]);
  }
  int failed = 0;
  for (int i = 0; i < count; i++) {
    pthread_join(threads[i], NULL);
    fprintf(stderr, "copy %d: %d\n", i, jobs[i].status);
    failed |= jobs[i].status != 0;
  }
  return failed;
}

int main(int argc, char **argv) {
  if (argc < 4) return 2;
  if (strcmp(argv[1], "together") == 0) return run_together(argc, argv);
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
