// Makes training lines for Ketab: Persian text on a page that bends into the spine, photographed, then cut out and
// straightened by the same code as in the app, so the model learns from exactly what it will see.
//   lines make  text.txt folder count seed [fonts]   pictures, labels.tsv (name, text) and how.tsv (name, settings)
//   lines pack  text.txt folder count seed [fonts]   the same with all pictures in one file, pictures.bin (sizes.txt: bytes of each)
//   lines check text.txt count seed [fonts]          reads them with the model in this program's folder instead: text, reading, settings
// text.txt: UTF-8, any line lengths. fonts: a folder of .ttf and .otf files, used next to the ones of the Mac.
#import <Cocoa/Cocoa.h>
#import <CoreText/CoreText.h>
#import "../Ketab.h"

static uint64_t state;
static double U(double a, double b) {   // the same numbers on every Mac
    uint64_t z = (state += 0x9E3779B97F4A7C15u);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9u;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBu;
    return a + (b - a) * (double)((z ^ (z >> 31)) >> 11) / 9007199254740992.0;
}
static int I(int n) { return (int)U(0, n); }

#pragma mark - Text and fonts

static NSString *Number(void) {
    NSString *latin = nil;
    switch (I(6)) {
        case 0: latin = [NSString stringWithFormat:@"%d/%d/%d", 1300 + I(100), 1 + I(12), 1 + I(31)]; break;
        case 1: latin = [NSString stringWithFormat:@"%d/%d/%d", 20 + I(30), 1 + I(12), 1 + I(31)]; break;
        case 2: latin = [NSString stringWithFormat:@"%d", 1300 + I(720)]; break;
        case 3: latin = [NSString stringWithFormat:@"%d", I(100000)]; break;
        default: latin = [NSString stringWithFormat:@"%d", I(1000)];
    }
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < latin.length; i++) {
        unichar c = [latin characterAtIndex:i];
        [s appendFormat:@"%C", (unichar)(c >= '0' && c <= '9' ? c - '0' + 0x06F0 : c)];
    }
    return s;
}
// A line of page numbers, as in an index.
static NSString *Pages(void) {
    NSMutableString *s = [NSMutableString string];
    int page = 1 + I(500);
    for (int i = 2 + I(9); i >= 0; i--) {
        NSString *one = [NSString stringWithFormat:@"%d", page];
        if (U(0, 1) < .15) {   // some books set the first page on the right, some on the left
            int last = page + 1 + I(8);
            one = U(0, 1) < .5 ? [NSString stringWithFormat:@"%d-%d", page, last] : [NSString stringWithFormat:@"%d-%d", last, page];
            page = last;
        }
        for (NSUInteger k = 0; k < one.length; k++) {
            unichar c = [one characterAtIndex:k];
            [s appendFormat:@"%C", (unichar)(c == '-' ? c : c - '0' + 0x06F0)];
        }
        if (i) [s appendString:@"، "];
        page += 1 + I(U(0, 1) < .7 ? 12 : 90);
    }
    return s;
}
static NSString *Text(NSArray<NSString *> *words) {
    if (U(0, 1) < .04) return Pages();
    NSUInteger n = (NSUInteger)(U(0, 1) < .2 ? 2 + I(4) : 9 + I(8)), at = (NSUInteger)I((int)(words.count - n));
    NSMutableArray *a = [[words subarrayWithRange:NSMakeRange(at, n)] mutableCopy];
    if (U(0, 1) < .25) a[(NSUInteger)I((int)n)] = Number();
    if (U(0, 1) < .04) a[0] = Number();
    return [a componentsJoinedByString:@" "];
}
static NSArray *Fonts(NSString *folder) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *name in @[ @"GeezaPro", @"GeezaPro-Bold", @"Damascus", @"DamascusBold", @"Baghdad", @"AlBayan", @"DecoTypeNaskh", @"Nadeem",
                              @"TimesNewRomanPSMT", @"TimesNewRomanPS-BoldMT", @"ArialMT", @"Tahoma", @"MicrosoftSansSerif" ]) {
        CTFontDescriptorRef d = CTFontDescriptorCreateWithNameAndSize((__bridge CFStringRef)name, 40);
        [a addObject:(__bridge_transfer id)d];
    }
    for (NSString *f in [[[NSFileManager defaultManager] enumeratorAtPath:folder ?: @""].allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        if (![@[ @"ttf", @"otf" ] containsObject:f.pathExtension.lowercaseString]) continue;
        NSArray *d = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:f]]));
        // The user's fonts are nearer to real books than the Mac's, so they count three times.
        for (int i = 0; i < 3; i++) [a addObjectsFromArray:d ?: @[]];
    }
    NSMutableArray *good = [NSMutableArray array];
    for (id d in a) {
        CTFontRef f = CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)d, 40, NULL);
        unichar need[] = { 0x067E, 0x0686, 0x0698, 0x06AF, 0x06A9, 0x06CC, 0x0654, 0x06F4, 0x06F5, 0x06F6 };
        CGGlyph glyphs[10];
        if (f && CTFontGetGlyphsForCharacters(f, need, glyphs, 10)) [good addObject:d];
        if (f) CFRelease(f);
    }
    return good;
}

#pragma mark - A line on a page

typedef struct { int w, h; NSMutableData *gray; double tl[2], tr[2], bl[2]; NSString *how; } Photo;

static CTLineRef CreateLine(NSString *s, CTFontRef font) {
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    p.baseWritingDirection = NSWritingDirectionRightToLeft;
    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:s
        attributes:@{ (__bridge id)kCTFontAttributeName : (__bridge id)font, (__bridge id)kCTForegroundColorFromContextAttributeName : @YES, NSParagraphStyleAttributeName : p }]);
}
static void Blur(uint8_t *g, int w, int h, const double *radius) {   // per column: near the spine the page is out of focus
    NSMutableData *copy = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    for (int pass = 0; pass < 4; pass++) {
        uint8_t *s = copy.mutableBytes;
        memcpy(s, g, (size_t)(w * h));
        int dx = pass & 1, dy = !dx;
        for (int y = 1; y < h - 1; y++) for (int x = 1; x < w - 1; x++) {
            double r = radius[x] / 2, side = s[(y - dy) * w + x - dx] + s[(y + dy) * w + x + dx];   // 3 wide, twice each way
            g[y * w + x] = (uint8_t)((s[y * w + x] + r * side) / (1 + 2 * r) + .5);
        }
    }
}
static BOOL Shoot(NSString *text, NSArray<NSString *> *words, NSArray *fonts, Photo *out) {
    CTFontDescriptorRef d = (__bridge CTFontDescriptorRef)fonts[(NSUInteger)I((int)fonts.count)];
    double size = U(0, 1) < .15 ? U(26, 34) : U(36, 54), spacing = size * U(1.45, 1.9);
    CTFontRef font = CTFontCreateWithFontDescriptor(d, size, NULL);
    CTLineRef line = CreateLine(text, font);
    double wide = CTLineGetTypographicBounds(line, NULL, NULL, NULL), side = 170;
    int w = (int)(wide + 2 * side), h = (int)(spacing * 5 + 160);
    if (wide < 60 || wide > 2600) { CFRelease(line); CFRelease(font); return NO; }

    // The flat page: our line in the middle, two lines above and below.
    NSMutableData *flat = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(flat.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    double paper = U(235, 253), ink = U(0, 1) < .7 ? U(10, 60) : U(60, 110), base = h / 2.0;
    CGContextSetGrayFillColor(c, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGContextSetGrayFillColor(c, 0, 1);
    BOOL left = U(0, 1) < .65;   // a left page: the lines start at the spine
    for (int k = -2; k <= 2; k++) {
        CTLineRef l = k ? CreateLine(Text(words), font) : (CTLineRef)CFRetain(line);
        double x = left || U(0, 1) < .5 ? side + wide - CTLineGetTypographicBounds(l, NULL, NULL, NULL) : side;
        CGContextSetTextPosition(c, x, base - k * spacing);
        CTLineDraw(l, c);
        CFRelease(l);
    }
    CGContextRelease(c);

    // The photo. e: distance from the end of the line at the spine; the page sinks and turns away there.
    BOOL bent = U(0, 1) < .85;
    double sag = bent ? U(0, 1) < .8 ? U(0, size * 2) : -U(0, size * .8) : 0, reach = U(110, 280);
    double squeeze = bent ? U(.15, .7) : 0, reach2 = U(60, 200), tilt = U(-.012, .012), arch = U(-1, 1) * size * .25;
    NSMutableData *place = [NSMutableData dataWithLength:(NSUInteger)(w + 1) * sizeof(double)];
    double *px = place.mutableBytes;   // where column x of the flat page (counted from the spine) lands, also from the spine
    for (int x = 0; x < w; x++) {
        double e = MAX(0, x - side);
        px[x + 1] = px[x] + 1 - squeeze * exp(-e / reach2);
    }
    int W = (int)px[w];
    out->w = W;
    out->h = h;
    out->gray = [NSMutableData dataWithLength:(NSUInteger)(W * h)];
    uint8_t *g = out->gray.mutableBytes;
    const uint8_t *f = flat.bytes;
    double zone = side + U(-70, 40), tone = U(.8, .97), bar = side * U(.25, .8), barTone = U(.1, .5), barWide = U(3, 14), start = px[(int)side], end = px[(int)(side + wide)];
    BOOL hasBar = bent && U(0, 1) < .5;
    NSMutableData *blur = [NSMutableData dataWithLength:(NSUInteger)W * sizeof(double)];
    double soft = U(.3, 1.2), softer = bent ? U(0, 1.6) : 0, sx = 0, sy = 0, sxx = 0, sxy = 0, lo = 1e9, hi = -1e9;
    int at = 0, n = 0;
    double *sink = calloc((size_t)W, sizeof *sink);
    for (int X = 0; X < W; X++) {
        while (at < w - 2 && px[at + 1] <= X) at++;
        double s = at + (X - px[at]) / (px[at + 1] - px[at]), e = MAX(0, s - side), u = 2 * (s - side) / wide - 1;
        sink[X] = sag * exp(-e / reach) + tilt * X + arch * u * u;   // down
        double light = s < zone ? tone : 1 - (1 - tone) * .6 * exp(-(s - zone) / 60);
        if (hasBar && fabs(s - bar) < barWide) light = barTone;
        int column = left ? W - 1 - X : X, i = (int)s;
        double part = s - i;
        i = left ? w - 1 - i : i;
        int next = MIN(MAX(left ? i - 1 : i + 1, 0), w - 1);
        for (int y = 0; y < h; y++) {
            double v = 255, fy = y - sink[X];
            int iy = (int)floor(fy);
            if (iy >= 0 && iy + 1 < h) {
                fy -= iy;
                v = (f[iy * w + i] * (1 - part) + f[iy * w + next] * part) * (1 - fy) + (f[(iy + 1) * w + i] * (1 - part) + f[(iy + 1) * w + next] * part) * fy;
            }
            g[y * W + column] = (uint8_t)MIN(255, MAX(0, (ink + (paper - ink) * v / 255) * light + U(-3, 3)));
        }
        ((double *)blur.mutableBytes)[column] = soft + softer * exp(-e / 90);
        if (X >= start && X <= end) { sx += X; sy += sink[X]; sxx += (double)X * X; sxy += X * sink[X]; n++; }
    }
    Blur(g, W, h, blur.bytes);

    // The box Vision would give: a straight one around the bent line, not quite exact.
    double slope = (n * sxy - sx * sy) / (n * sxx - sx * sx), zero = (sy - slope * sx) / n;
    for (int X = (int)start; X <= end && X < W; X++) { double q = sink[X] - zero - slope * X; lo = MIN(lo, q); hi = MAX(hi, q); }
    free(sink);
    double top = h - base - size * U(.75, 1.05) + lo * U(.4, 1), low = h - base + size * U(.3, .55) + hi * U(.4, 1), a = start + U(-10, 14), b = end + U(-14, 10);
    double X0 = left ? W - 1 - b : a, X1 = left ? W - 1 - a : b, S = left ? -slope : slope, Z = left ? zero + slope * (W - 1) : zero;
    out->tl[0] = out->bl[0] = X0;
    out->tr[0] = X1;
    out->tl[1] = top + Z + S * X0;
    out->tr[1] = top + Z + S * X1;
    out->bl[1] = low + Z + S * X0;
    NSString *name = CFBridgingRelease(CTFontCopyPostScriptName(font));
    out->how = [NSString stringWithFormat:@"%@\t%@\t%.0f\t%.0f\t%.2f", name, left ? @"left" : @"right", size, sag, squeeze];
    CFRelease(line);
    CFRelease(font);
    return YES;
}

static NSData *PNG(NSData *picture, int used, int stride) {
    NSBitmapImageRep *r = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:used pixelsHigh:48 bitsPerSample:8 samplesPerPixel:1
        hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceWhiteColorSpace bytesPerRow:used bitsPerPixel:8];
    const float *q = picture.bytes;
    for (int y = 0; y < 48; y++) for (int x = 0; x < used; x++) r.bitmapData[y * used + x] = (uint8_t)(255 - MIN(255, ((int)(q[y * stride + x] * 255 + .5f) + 4) / 8 * 8));   // in steps of 8: less than half the size
    return [r representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *a = [NSProcessInfo processInfo].arguments;
        BOOL pack = a.count >= 6 && [a[1] isEqualToString:@"pack"], make = pack || (a.count >= 6 && [a[1] isEqualToString:@"make"]), check = a.count >= 5 && [a[1] isEqualToString:@"check"];
        if (!make && !check) { fputs("lines make|pack text.txt folder count seed [fonts] | lines check text.txt count seed [fonts]\n", stderr); return 2; }
        NSUInteger k = make ? 4 : 3;
        NSString *all = [NSString stringWithContentsOfFile:a[2] encoding:NSUTF8StringEncoding error:NULL];
        NSMutableArray *words = [NSMutableArray array];
        for (NSString *w in [all componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n"]]) if (w.length) [words addObject:w];
        NSArray *fonts = Fonts(a.count > k + 2 ? a[k + 2] : nil);
        if (words.count < 100 || !fonts.count) { fputs("not enough text, or no font with all Persian letters\n", stderr); return 1; }
        state = (uint64_t)a[k + 1].longLongValue * 1000003u;
        long count = a[k].integerValue, made = 0;
        if (make) [[NSFileManager defaultManager] createDirectoryAtPath:a[3] withIntermediateDirectories:YES attributes:nil error:NULL];
        NSMutableString *labels = [NSMutableString string], *how = [NSMutableString string], *sizes = [NSMutableString string];
        FILE *all_pictures = pack ? fopen([a[3] stringByAppendingPathComponent:@"pictures.bin"].fileSystemRepresentation, "wb") : NULL;
        if (pack && !all_pictures) { fputs("can't write there\n", stderr); return 1; }
        while (made < count) @autoreleasepool {
            NSString *text = Text(words);
            Photo p;
            if (!Shoot(text, words, fonts, &p)) continue;
            made++;
            if (check) {
                KetabLine *r = VQKetabRead(p.gray.bytes, p.w, p.h, p.tl, p.tr, p.bl);
                const VQLetter *l = r.letters.bytes;
                NSMutableString *s = [NSMutableString string];
                for (NSUInteger i = 0; i < r.letters.length / sizeof *l; i++) [s appendFormat:@"%C", (unichar)l[i].c];
                fprintf(stderr, "%s\t%s\t%s\n", text.UTF8String, s.UTF8String, p.how.UTF8String);   // Core ML writes to the standard output
                continue;
            }
            int used, stride;
            NSData *picture = VQKetabPicture(p.gray.bytes, p.w, p.h, p.tl, p.tr, p.bl, &used, &stride);
            NSString *name = [NSString stringWithFormat:@"%06ld.png", made];
            NSData *png = picture ? PNG(picture, used, stride) : nil;
            if (!png) continue;
            if (pack ? fwrite(png.bytes, 1, png.length, all_pictures) != png.length : ![png writeToFile:[a[3] stringByAppendingPathComponent:name] atomically:NO]) { fputs("disk full?\n", stderr); return 1; }
            [sizes appendFormat:@"%lu\n", png.length];
            [labels appendFormat:@"%@\t%@\n", name, text];
            [how appendFormat:@"%@\t%@\n", name, p.how];
        }
        if (pack && (fclose(all_pictures) || ![sizes writeToFile:[a[3] stringByAppendingPathComponent:@"sizes.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL])) return 1;
        if (make && !([labels writeToFile:[a[3] stringByAppendingPathComponent:@"labels.tsv"] atomically:YES encoding:NSUTF8StringEncoding error:NULL]
                      && [how writeToFile:[a[3] stringByAppendingPathComponent:@"how.tsv"] atomically:YES encoding:NSUTF8StringEncoding error:NULL])) return 1;
        if (make) printf("%ld lines, %lu fonts\n", made, fonts.count);
    }
    return 0;
}
