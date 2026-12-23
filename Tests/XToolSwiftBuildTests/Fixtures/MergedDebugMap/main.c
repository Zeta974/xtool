int first(int); int second(int);
__attribute__((weak)) int shared(void) { return 7; }
int main(void) { return first(1) + second(2) + shared(); }
