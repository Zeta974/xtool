#import "Legacy.h"
#import "Demo-Swift.h"

@implementation Legacy
+ (NSString *)greeting {
    return [[[NSString alloc] initWithString:@"Hello from Objective-C"] autorelease];
}
@end
