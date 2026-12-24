// Stands in for the app: runs a tool many times in this process, and says how it went.
//
// usage: test <times> <folder> <expected status> <tool> [arguments...]
#include "XMetal.h"

#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static void report(int run, int status, double seconds) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    printf("run %d: status %d, %.2f s, %llu MB used, %llu MB reserved, %u libraries\n", run, status,
           seconds, info.phys_footprint >> 20, info.virtual_size >> 20, _dyld_image_count());
}

int main(int argc, char **argv) {
    if (argc < 5) return 64;
    int times = atoi(argv[1]), expected = atoi(argv[3]);
    report(0, 0, 0);
    for (int run = 1; run <= times; run++) {
        struct timespec start, end;
        clock_gettime(CLOCK_MONOTONIC, &start);
        int status = xtool_metal_run(argv[4], argc - 4, (const char *const *)argv + 4, argv[2], STDERR_FILENO);
        clock_gettime(CLOCK_MONOTONIC, &end);
        if (run <= 3 || run % 10 == 0 || status != expected)
            report(run, status, (double)(end.tv_sec - start.tv_sec) + (double)(end.tv_nsec - start.tv_nsec) / 1e9);
        if (status != expected) return 1;
    }
    return 0;
}
