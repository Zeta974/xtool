// Prints how wide iOS draws characters, pairs of characters and lines of text, from inside a simulator: ibtool lays text views out there
// and stores the height of their content. Run by run.sh.
#import <UIKit/UIKit.h>

static double width(NSString *text, UIFont *font) {
    return [text sizeWithAttributes:@{NSFontAttributeName: font}].width;
}

static NSString *repeated(NSString *text, int count) {
    return [@"" stringByPaddingToLength:text.length * count withString:text startingAtIndex:0];
}

int main(void) {
    @autoreleasepool {
        NSMutableDictionary<NSString *, UIFont *> *fonts = [NSMutableDictionary dictionary];
        for (NSNumber *size in @[@8, @9, @10, @11, @12, @13, @14, @15, @16, @17, @18, @19, @20, @22, @24, @26, @28, @30, @34, @40, @60]) {
            fonts[[NSString stringWithFormat:@"system-%@", size]] = [UIFont systemFontOfSize:size.doubleValue];
            fonts[[NSString stringWithFormat:@"bold-%@", size]] = [UIFont boldSystemFontOfSize:size.doubleValue];
        }
        for (NSString *weight in @[@"-0.8", @"-0.6", @"-0.4", @"0.23", @"0.3", @"0.56", @"0.62"])
            for (NSNumber *size in @[@14, @17, @28])
                fonts[[NSString stringWithFormat:@"weight%@-%@", weight, size]] = [UIFont systemFontOfSize:size.doubleValue weight:weight.doubleValue];
        for (NSNumber *size in @[@14, @17]) {
            fonts[[NSString stringWithFormat:@"italic-%@", size]] = [UIFont italicSystemFontOfSize:size.doubleValue];
            for (NSString *name in @[@"Helvetica", @"HelveticaNeue", @"Arial", @"Georgia", @"Courier", @"Menlo-Regular", @"AvenirNext-Regular"])
                fonts[[NSString stringWithFormat:@"%@-%@", name, size]] = [UIFont fontWithName:name size:size.doubleValue];
        }
        NSMutableArray<NSString *> *characters = [NSMutableArray array];
        for (unichar c = 0x20; c < 0x17f; c++)
            if (c < 0x7f || c >= 0xa0) [characters addObject:[NSString stringWithCharacters:&c length:1]];
        for (unichar c = 0x2010; c < 0x2027; c++) [characters addObject:[NSString stringWithCharacters:&c length:1]];
        [characters addObjectsFromArray:@[@"€", @"™", @"→", @"中", @"あ", @"한", @"Ж", @"ж", @"Ω", @"ω"]];
        for (NSString *name in [fonts.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            UIFont *font = fonts[name];
            printf("font\t%s\t%s\t%.6f\t%.6f\t%.6f\t%.6f\n", name.UTF8String, font.fontName.UTF8String, font.lineHeight, font.ascender, font.descender, font.leading);
            for (NSString *c in characters)
                printf("char\t%s\t%04x\t%.6f\n", name.UTF8String, [c characterAtIndex:0], width(repeated(c, 64), font) / 64);
        }
        // Kerning: what a pair is narrower or wider than its characters.
        for (NSString *name in @[@"system-14", @"system-17", @"bold-17"]) {
            UIFont *font = fonts[name];
            NSMutableDictionary<NSString *, NSNumber *> *single = [NSMutableDictionary dictionary];
            for (NSString *c in characters) single[c] = @(width(c, font));
            for (NSString *a in characters) @autoreleasepool {
                if ([a characterAtIndex:0] > 0xff) break;
                for (NSString *b in characters) {
                    if ([b characterAtIndex:0] > 0xff) break;
                    double kern = width([a stringByAppendingString:b], font) - single[a].doubleValue - single[b].doubleValue;
                    if (fabs(kern) > 0.0005) printf("pair\t%s\t%04x\t%04x\t%.6f\n", name.UTF8String, [a characterAtIndex:0], [b characterAtIndex:0], kern);
                }
            }
        }
        // Where lines break, in both text systems.
        NSArray *texts = @[
            @"Lorem ipsum dolor sit er elit lamet, consectetaur cillium adipisicing pecu, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud "
             "exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur.",
            @"By continuing, you agree to our Terms of Service (updated 12/2025) and Privacy Policy. Questions? Write to help@example.com or see https://example.com/a/long/path?with=options&and=more.",
            @"En continuant, vous acceptez nos conditions d’utilisation : « tout est à vous » – même l’été, où l’on n’a rien à faire…", @"well-known and/or so-called state-of-the-art words/with/slashes and 1,234.56 numbers"];
        for (NSString *name in @[@"system-14", @"system-17", @"bold-17"])
            for (NSString *text in texts)
                for (int w = 60; w <= 380; w += 40) {
                    NSTextStorage *storage = [[NSTextStorage alloc] initWithString:text attributes:@{NSFontAttributeName: fonts[name]}];
                    NSLayoutManager *manager = [NSLayoutManager new];
                    NSTextContainer *container = [[NSTextContainer alloc] initWithSize:CGSizeMake(w, 1e7)];
                    [manager addTextContainer:container];
                    [storage addLayoutManager:manager];
                    printf("lines\t%s\t%lu\t%d", name.UTF8String, (unsigned long)[texts indexOfObject:text], w);
                    for (NSUInteger glyph = 0; glyph < manager.numberOfGlyphs;) {
                        NSRange range;
                        CGRect used = [manager lineFragmentUsedRectForGlyphAtIndex:glyph effectiveRange:&range];
                        printf("\t%lu:%.4f:%.4f", (unsigned long)range.length, used.size.width, used.size.height);
                        glyph = NSMaxRange(range);
                    }
                    UITextView *view = [[UITextView alloc] initWithFrame:CGRectMake(0, 0, w + 10, 40)];
                    view.font = fonts[name];
                    view.text = text;
                    [view layoutIfNeeded];
                    printf("\tview %.4f\n", view.contentSize.height);
                }
        fflush(stdout);
    }
    return 0;
}
