// Replays a nib's object graph (graphs/*.json, made from an Xcode-compiled nib) through macOS's
// UINibEncoder (UIFoundation) and writes the resulting nib, to compare its key table with
// Xcode's. Usage: replay <graph.json> <out.nib> [conditional]
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <dlfcn.h>

@interface NSCoder (ReplayNibEncoder)
- (instancetype)initForWritingWithMutableData:(NSMutableData *)data;
- (void)finishEncoding;
@end

@interface ReplayObject : NSObject <NSCoding>
@property(nonatomic, copy) NSString *replayClassName;
@property(nonatomic, strong) NSArray *replayValues;
@end

static NSMutableArray *gObjects;
static BOOL gConditional;

static void EncodeValues(NSCoder *coder, NSArray *values) {
    for (NSArray *entry in values) {
        NSString *key = entry[0];
        int type = [entry[1] intValue];
        id v = entry[2];
        switch (type) {
        case 0: case 1: case 2: case 3: [coder encodeInteger:[v longLongValue] forKey:key]; break;
        case 4: [coder encodeBool:YES forKey:key]; break;
        case 5: [coder encodeBool:NO forKey:key]; break;
        case 6: [coder encodeFloat:[v floatValue] forKey:key]; break;
        case 7: [coder encodeDouble:[v doubleValue] forKey:key]; break;
        case 8: {
            NSData *d = [[NSData alloc] initWithBase64EncodedString:v options:0];
            [coder encodeBytes:d.bytes length:d.length forKey:key];
            break;
        }
        case 9: [coder encodeObject:nil forKey:key]; break;
        case 10: {
            id o = gObjects[[v intValue]];
            if (gConditional && [key isEqualToString:@"UISource"]) [coder encodeConditionalObject:o forKey:key];
            else [coder encodeObject:o forKey:key];
            break;
        }
        }
    }
}

@implementation ReplayObject
- (void)encodeWithCoder:(NSCoder *)coder { EncodeValues(coder, self.replayValues); }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
@end

static NSString *ClassNameFor(Class cls, NSString *fallback) {
    const char *n = class_getName(cls);
    if (strncmp(n, "Replay_", 7) == 0) return [NSString stringWithUTF8String:n + 7];
    return fallback;
}

static NSString *(*origEncodedClassName)(id, SEL, Class);
static NSString *ReplayEncodedClassName(id self, SEL _cmd, Class cls) {
    NSString *orig = origEncodedClassName ? origEncodedClassName(self, _cmd, cls) : NSStringFromClass(cls);
    return ClassNameFor(cls, orig);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (!dlopen("/System/Library/PrivateFrameworks/UIFoundation.framework/UIFoundation", RTLD_NOW)) {
            fprintf(stderr, "no UIFoundation\n");
            return 1;
        }
        Class enc = NSClassFromString(@"UINibEncoder");
        if (!enc) { fprintf(stderr, "no UINibEncoder\n"); return 1; }
        gConditional = argc > 3;
        NSArray *graph = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:nil];
        gObjects = [NSMutableArray array];
        for (NSUInteger i = 0; i < graph.count; i++) [gObjects addObject:[NSNull null]];
        // Mocks first (they can be shared), then strings, then collections (deepest first).
        for (NSUInteger i = 0; i < graph.count; i++) {
            NSString *cn = graph[i][@"class"];
            if ([cn isEqualToString:@"NSString"] || [cn hasSuffix:@"Array"] || [cn hasSuffix:@"Dictionary"] || i == 0) continue;
            NSString *mock = [@"Replay_" stringByAppendingString:cn];
            Class cls = NSClassFromString(mock);
            if (!cls) {
                cls = objc_allocateClassPair([ReplayObject class], mock.UTF8String, 0);
                objc_registerClassPair(cls);
            }
            ReplayObject *o = [cls new];
            o.replayClassName = cn;
            o.replayValues = graph[i][@"values"];
            gObjects[i] = o;
        }
        for (NSUInteger i = 0; i < graph.count; i++) {
            if (![graph[i][@"class"] isEqualToString:@"NSString"]) continue;
            NSData *d = [[NSData alloc] initWithBase64EncodedString:graph[i][@"values"][0][2] options:0];
            gObjects[i] = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        }
        BOOL changed = YES;
        while (changed) {
            changed = NO;
            for (NSUInteger i = 1; i < graph.count; i++) {
                NSString *cn = graph[i][@"class"];
                if (!([cn hasSuffix:@"Array"] || [cn hasSuffix:@"Dictionary"]) || gObjects[i] != [NSNull null]) continue;
                NSMutableArray *items = [NSMutableArray array];
                BOOL ready = YES;
                for (NSArray *e in graph[i][@"values"]) {
                    if ([e[1] intValue] != 10) continue;
                    id o = gObjects[[e[2] intValue]];
                    if (o == [NSNull null]) { ready = NO; break; }
                    [items addObject:o];
                }
                if (!ready) continue;
                if ([cn hasSuffix:@"Dictionary"]) gObjects[i] = [NSDictionary dictionary];
                else if ([cn isEqualToString:@"NSMutableArray"]) gObjects[i] = items;
                else gObjects[i] = [items copy];
                changed = YES;
            }
        }
        // Subclass UINibEncoder so mock classes keep the reference's class names.
        Class sub = objc_allocateClassPair(enc, "ReplayNibEncoder", 0);
        Method m = class_getInstanceMethod(enc, @selector(encodedClassNameForClass:));
        if (m) origEncodedClassName = (void *)method_getImplementation(m);
        class_addMethod(sub, @selector(encodedClassNameForClass:), (IMP)ReplayEncodedClassName, "@@:#");
        objc_registerClassPair(sub);
        NSMutableData *data = [NSMutableData data];
        NSCoder *coder = [[sub alloc] initForWritingWithMutableData:data];
        EncodeValues(coder, graph[0][@"values"]);
        // Record the encoder's own value order (its "values" ivar) before it writes the archive.
        Ivar valuesIvar = class_getInstanceVariable(enc, "values");
        NSArray *values = valuesIvar ? object_getIvar(coder, valuesIvar) : nil;
        Class valueClass = NSClassFromString(@"UINibCoderValue");
        Ivar keyIvar = class_getInstanceVariable(valueClass, "key");
        Ivar scopeIvar = class_getInstanceVariable(valueClass, "scope");
        Ivar typeIvar = class_getInstanceVariable(valueClass, "type");
        NSMutableString *log = [NSMutableString string];
        for (id v in values) {
            id key = keyIvar ? object_getIvar(v, keyIvar) : nil;
            int scope = scopeIvar ? *(int *)((char *)(__bridge void *)v + ivar_getOffset(scopeIvar)) : -1;
            unsigned char type = typeIvar ? *((unsigned char *)(__bridge void *)v + ivar_getOffset(typeIvar)) : 255;
            [log appendFormat:@"%d\t%u\t%@\n", scope, type, key];
        }
        [log writeToFile:[@(argv[2]) stringByAppendingString:@".values.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [coder finishEncoding];
        [data writeToFile:@(argv[2]) atomically:YES];
        printf("%s: %lu bytes, encodedClassNameForClass: %s\n", argv[2], (unsigned long)data.length, m ? "yes" : "no");
    }
    return 0;
}
