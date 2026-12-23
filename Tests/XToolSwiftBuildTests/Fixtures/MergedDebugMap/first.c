int puts(const char *);
static int helper(int x) { return x + 1; }
static int counter;
__attribute__((weak)) int shared(void) { return 7; }
int first(int x) { counter += helper(x); return puts("first") + counter + shared(); }
