// Links UIFoundation (macOS's UINibEncoder) so lldb can disassemble it from the shared cache.
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
    void *h = dlopen("/System/Library/PrivateFrameworks/UIFoundation.framework/UIFoundation", RTLD_NOW);
    printf("UIFoundation %p\n", h);
    return 0;
}
