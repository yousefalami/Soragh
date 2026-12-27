// Author: Yousef Alami - https://github.com/yousefalami
// Draws Soragh's icon: a lens over a page of text that finds the letter sin. Used by icon/make.sh.
#import <Cocoa/Cocoa.h>

static NSColor *Hex(unsigned v, double a) { return [NSColor colorWithSRGBRed:(v >> 16) / 255. green:(v >> 8 & 255) / 255. blue:(v & 255) / 255. alpha:a]; }
static NSBezierPath *Round(double x, double y, double w, double h, double r) { return [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, y, w, h) xRadius:r yRadius:r]; }
static NSBezierPath *Circle(double x, double y, double r) { return [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - r, y - r, 2 * r, 2 * r)]; }
static void Shadow(double y, double blur, double a) {
    NSShadow *s = [[NSShadow alloc] init];
    s.shadowOffset = NSMakeSize(0, y);
    s.shadowBlurRadius = blur;
    s.shadowColor = [NSColor colorWithWhite:0 alpha:a];
    [s set];
}

// On a 1024 x 1024 canvas, y up. Small sizes leave out what would only be noise.
static void Draw(double scale, BOOL small) {
    // the tile, in the turquoise of Persian tiles
    [NSGraphicsContext saveGraphicsState];
    Shadow(-10 * scale, 24 * scale, .3);
    NSBezierPath *tile = Round(100, 100, 824, 824, 186);
    [Hex(0x0B6E78, 1) setFill];
    [tile fill];
    [NSGraphicsContext restoreGraphicsState];
    [[[NSGradient alloc] initWithStartingColor:Hex(0x17A2A0, 1) endingColor:Hex(0x07475A, 1)] drawInBezierPath:tile angle:-90];

    // the page
    [NSGraphicsContext saveGraphicsState];
    Shadow(-14 * scale, 30 * scale, .35);
    [Hex(0xFBF5E6, 1) setFill];
    [Round(262, 196, 500, 632, 34) fill];
    [NSGraphicsContext restoreGraphicsState];
    int rows = small ? 4 : 7;
    double step = small ? 136 : 78, high = small ? 50 : 26;
    for (int i = 0; i < rows; i++) {
        double shorter = i == rows - 1 ? 170 : i == 2 ? 60 : 0;   // right to left: lines end on the left
        [Hex(0x0B4C5C, .3) setFill];
        [Round(318 + shorter, 748 - i * step - high / 2, 388 - shorter, high, high / 2) fill];
    }

    // the lens
    double x = 476, y = 486, r = 212, ring = small ? 58 : 44;
    NSBezierPath *handle = [NSBezierPath bezierPath];
    [handle moveToPoint:NSMakePoint(x + (r + 14) * cos(-M_PI / 4), y + (r + 14) * sin(-M_PI / 4))];
    [handle lineToPoint:NSMakePoint(x + (r + 178) * cos(-M_PI / 4), y + (r + 178) * sin(-M_PI / 4))];
    handle.lineWidth = small ? 92 : 78;
    handle.lineCapStyle = NSLineCapStyleRound;
    [NSGraphicsContext saveGraphicsState];
    Shadow(-12 * scale, 26 * scale, .4);
    [Hex(0xD9861A, 1) setStroke];
    [handle stroke];
    [Hex(0xF5B53D, 1) setFill];
    [Circle(x, y, r + ring / 2) fill];
    [NSGraphicsContext restoreGraphicsState];
    [Hex(0xFFFDF7, 1) setFill];
    [Circle(x, y, r - ring / 2) fill];

    // the letter: three teeth on the right, the bowl to the left
    NSBezierPath *sin_ = [NSBezierPath bezierPath];
    double b = y - 8;   // base line
    [sin_ moveToPoint:NSMakePoint(x + 128, b + 62)];
    [sin_ curveToPoint:NSMakePoint(x + 92, b) controlPoint1:NSMakePoint(x + 134, b + 18) controlPoint2:NSMakePoint(x + 118, b)];
    [sin_ curveToPoint:NSMakePoint(x + 62, b + 48) controlPoint1:NSMakePoint(x + 68, b) controlPoint2:NSMakePoint(x + 62, b + 18)];
    [sin_ curveToPoint:NSMakePoint(x + 26, b) controlPoint1:NSMakePoint(x + 64, b + 14) controlPoint2:NSMakePoint(x + 50, b)];
    [sin_ curveToPoint:NSMakePoint(x - 4, b + 48) controlPoint1:NSMakePoint(x + 2, b) controlPoint2:NSMakePoint(x - 4, b + 18)];
    [sin_ curveToPoint:NSMakePoint(x - 68, b - 82) controlPoint1:NSMakePoint(x + 6, b - 30) controlPoint2:NSMakePoint(x - 18, b - 82)];
    [sin_ curveToPoint:NSMakePoint(x - 122, b + 22) controlPoint1:NSMakePoint(x - 122, b - 82) controlPoint2:NSMakePoint(x - 140, b - 30)];
    sin_.lineWidth = small ? 48 : 38;
    sin_.lineCapStyle = NSLineCapStyleRound;
    sin_.lineJoinStyle = NSLineJoinStyleRound;
    [Hex(0x07394A, 1) setStroke];
    [sin_ stroke];
}

int main(int c, char **v) {
    @autoreleasepool {
        for (int i = 2; i + 1 < c; i += 2) {   // icon folder, then pairs: pixels name
            int n = atoi(v[i]);
            NSBitmapImageRep *b = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                                                                            isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            b = [b bitmapImageRepByRetaggingWithColorSpace:[NSColorSpace sRGBColorSpace]];
            NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:b];
            CGContextScaleCTM(NSGraphicsContext.currentContext.CGContext, n / 1024., n / 1024.);
            Draw(n / 1024., n <= 64);
            NSString *path = [NSString stringWithFormat:@"%s/%s", v[1], v[i + 1]];
            if (![[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]) return 1;
        }
    }
    return 0;
}
