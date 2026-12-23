// Prints the lookup tables (rows of NSKnownKeysMappingStrategy1._table) that Core Data builds for
// lists of keys, and the class's methods. An .omo stores these tables.
#import <CoreData/CoreData.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <dlfcn.h>

static void describe(Class cls) {
    if (!cls) return;
    fprintf(stderr, "CLASS %s : %s\n", class_getName(cls), class_getName(class_getSuperclass(cls)));
    unsigned count = 0;
    Ivar *ivars = class_copyIvarList(cls, &count);
    for (unsigned i = 0; i < count; i++)
        fprintf(stderr, "  ivar %s %s @%td\n", ivar_getName(ivars[i]), ivar_getTypeEncoding(ivars[i]), ivar_getOffset(ivars[i]));
    for (int meta = 0; meta < 2; meta++) {
        Method *methods = class_copyMethodList(meta ? object_getClass(cls) : cls, &count);
        for (unsigned i = 0; i < count; i++) {
            Dl_info info = {0};
            dladdr(method_getImplementation(methods[i]), &info);
            fprintf(stderr, "  %c%s %s [%s]\n", meta ? '+' : '-', sel_getName(method_getName(methods[i])),
                    method_getTypeEncoding(methods[i]), info.dli_fname ?: "?");
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        (void)[NSManagedObjectModel class];
        for (NSString *name in @[@"NSKnownKeysMappingStrategy", @"NSKnownKeysMappingStrategy1", @"NSKnownKeysDictionary", @"NSKnownKeysDictionary1"])
            describe(NSClassFromString(name));
        Class cls = NSClassFromString(@"NSKnownKeysMappingStrategy1") ?: NSClassFromString(@"NSKnownKeysMappingStrategy");
        Ivar tableIvar = class_getInstanceVariable(cls, "_table");
        if (!tableIvar) { fprintf(stderr, "no _table\n"); return 1; }
        NSArray *sets = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:nil];
        printf("[\n");
        BOOL first = YES;
        for (NSArray *keys in sets) {
            @autoreleasepool {
                id strategy = [cls alloc];
                SEL counted = NSSelectorFromString(@"initForKeys:count:"), plain = NSSelectorFromString(@"initForKeys:");
                if ([strategy respondsToSelector:counted]) {
                    __unsafe_unretained id *objects = (__unsafe_unretained id *)calloc(keys.count + 1, sizeof(id));
                    [keys getObjects:objects range:NSMakeRange(0, keys.count)];
                    strategy = ((id (*)(id, SEL, __unsafe_unretained id *, NSUInteger))objc_msgSend)(strategy, counted, objects, keys.count);
                    free(objects);
                } else {
                    strategy = ((id (*)(id, SEL, id))objc_msgSend)(strategy, plain, keys);
                }
                uint8_t **table = *(uint8_t ***)((uint8_t *)(__bridge void *)strategy + ivar_getOffset(tableIvar));
                NSMutableArray *rows = [NSMutableArray array];
                for (int i = 0; table && table[i]; i++) {
                    uint16_t *half = (uint16_t *)table[i];
                    NSMutableArray *row = [@[@(*(uint32_t *)table[i]), @(half[2]), @(half[4]), @(half[5]), @(half[6]), @(half[7])] mutableCopy];
                    for (int j = 0; j <= (int)half[6] - (int)half[4]; j++) [row addObject:@(half[8 + j])];
                    [rows addObject:row];
                }
                NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"keys": keys, @"rows": rows} options:0 error:nil];
                printf("%s%.*s", first ? "" : ",\n", (int)json.length, (const char *)json.bytes);
                first = NO;
            }
        }
        printf("\n]\n");
    }
    return 0;
}
