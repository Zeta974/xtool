// Stands in for the app: runs a tool in this process, then says it's still alive.
#include <stdio.h>
#include <time.h>
#include <unistd.h>
int metal_shim_run(const char *path, char **argv);
int main(int argc, char **argv) {
    for (int i = 0; i < 2; i++) {  // twice, as builds have many shaders
        struct timespec a, b; clock_gettime(CLOCK_MONOTONIC, &a);
        int status = metal_shim_run(argv[1], argv + 1);
        clock_gettime(CLOCK_MONOTONIC, &b);
        printf("host pid %d alive, run %d: status %d, %.2f s\n", getpid(), i, status,
               (b.tv_sec - a.tv_sec) + (b.tv_nsec - a.tv_nsec) / 1e9);
    }
}
