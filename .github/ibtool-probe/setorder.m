// Prints the enumeration order of an NSMutableSet after each insertion of the keys listed in
// the given file (one per line), to document how UIWriteArchiveToData orders a nib's key table.
#import <Foundation/Foundation.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *text = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:nil];
        NSMutableSet *set = [NSMutableSet set];
        for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
            if (line.length == 0 || [set containsObject:line]) continue;
            [set addObject:line];
            printf("%lu %s:", (unsigned long)set.count, line.UTF8String);
            for (NSString *k in set) printf(" %s", k.UTF8String);
            printf("\n");
        }
        printf("class %s\n", NSStringFromClass([set class]).UTF8String);
    }
    return 0;
}
