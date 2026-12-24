// The other way: iOS's own compiler (MTLDevice), and whether its result can be saved.
#import <Metal/Metal.h>
#import <objc/runtime.h>
int main(int argc, char **argv) { @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice(); NSLog(@"device %@", device);
    NSString *source = [NSString stringWithContentsOfFile:@(argv[1]) encoding:4 error:0]; NSError *error = nil;
    for (int kind = 0; kind < 2; kind++) {
        MTLCompileOptions *options = [MTLCompileOptions new];
        if (kind) { options.libraryType = MTLLibraryTypeDynamic; options.installName = @"@executable_path/x.metallib"; }
        id<MTLLibrary> library = [device newLibraryWithSource:source options:options error:&error];
        NSLog(@"kind %d library %@ class %@ error %@", kind, library.functionNames, [library class], error);
        if (!library) continue;
        if (!kind) for (Class c = [(id)library class]; c && c != [NSObject class]; c = class_getSuperclass(c)) {
            unsigned n; Method *m = class_copyMethodList(c, &n); NSMutableArray *names = [NSMutableArray new];
            for (unsigned i = 0; i < n; i++) [names addObject:NSStringFromSelector(method_getName(m[i]))];
            NSLog(@"%@: %@", c, [names componentsJoinedByString:@" "]);
        }
        for (NSString *name in @[@"libraryDataContents", @"bitcodeData"]) if ([(id)library respondsToSelector:NSSelectorFromString(name)]) {
            NSData *data = [(id)library valueForKey:name]; NSLog(@"%@: %lu bytes, starts %@", name, (unsigned long)data.length, [data subdataWithRange:NSMakeRange(0, MIN(16, data.length))]);
            [data writeToFile:[NSString stringWithFormat:@"%s-%d-%@.metallib", argv[2], kind, name] atomically:YES];
        }
        SEL save = NSSelectorFromString(@"serializeToURL:error:"); id target = library;
        if (kind) target = [device newDynamicLibrary:library error:&error];
        if ([target respondsToSelector:save]) {
            NSURL *url = [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s-%d-serialized.metallib", argv[2], kind]];
            BOOL ok = ((BOOL (*)(id, SEL, NSURL *, NSError **))[target methodForSelector:save])(target, save, url, &error);
            NSLog(@"serializeToURL %d %@", ok, ok ? nil : error);
        }
    }
} }
