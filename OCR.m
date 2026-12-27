// Author: Yousef Alami - https://github.com/yousefalami
#import "OCR.h"
#import "Ketab.h"
#import <CoreText/CoreText.h>
#import <Vision/Vision.h>

static NSError *Problem(NSString *text) {
    return [NSError errorWithDomain:@"Soragh" code:1 userInfo:@{ NSLocalizedDescriptionKey : text }];
}

#pragma mark - OCRPage

@interface Piece : NSObject   // one recognized word, before the page text is put together
@property (copy) NSString *text;
@property VQWord box;
@end
@implementation Piece
@end

@implementation OCRPage {
    NSData *_words;
}
// An Arabic-only model writes Persian with Arabic letters: give Persian text its own back.
static BOOL LooksArabic(NSString *s) {
    NSMutableData *folded = [NSMutableData dataWithLength:s.length * sizeof(uint32_t)];
    uint32_t *f = folded.mutableBytes;
    long m = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        uint32_t x = vq_fold([s characterAtIndex:i]);
        if (x) f[m++] = x;
    }
    return vq_looks_arabic(f, m);
}
static NSString *PersianSpelling(NSString *s) {
    if (LooksArabic(s)) return s;
    NSUInteger n = s.length;
    NSMutableData *text = [NSMutableData dataWithLength:n * sizeof(unichar)];
    unichar *c = text.mutableBytes;
    [s getCharacters:c range:NSMakeRange(0, n)];
    for (NSUInteger i = 0; i < n; i++) c[i] = (unichar)vq_persian(c[i]);
    return [NSString stringWithCharacters:c length:n];
}

- (instancetype)initWithPieces:(NSArray<Piece *> *)pieces engine:(NSString *)engine angle:(int)angle {
    if ((self = [super init])) {
        NSMutableString *t = [NSMutableString string];
        NSMutableData *d = [NSMutableData data];
        int32_t line = 0;
        for (Piece *p in pieces) {
            VQWord w = p.box;
            if (t.length) [t appendString:w.line == line ? @" " : @"\n"];
            line = w.line;
            w.start = (int32_t)t.length;
            w.len = (int32_t)p.text.length;
            [t appendString:p.text];
            [d appendBytes:&w length:sizeof w];
        }
        _words = [d copy];
        _engine = [engine copy];
        _angle = angle;
        _text = PersianSpelling(t);
    }
    return self;
}
- (long)count { return (long)(_words.length / sizeof(VQWord)); }
- (const VQWord *)words { return _words.bytes; }
- (BOOL)readsPersian { return [_engine containsString:@"fa"]; }   // Vision corrected by Tesseract still counts as Arabic-only
- (NSString *)textFrom:(long)a to:(long)b {
    if (a < 0 || b < a || b >= self.count) return @"";
    const VQWord *w = self.words;
    return [_text substringWithRange:NSMakeRange((NSUInteger)w[a].start, (NSUInteger)(w[b].start + w[b].len - w[a].start))];
}
- (NSDictionary *)plist { return @{ @"v" : @9, @"angle" : @(_angle), @"text" : _text, @"engine" : _engine, @"words" : _words }; }
- (instancetype)initWithPlist:(NSDictionary *)p {
    NSString *t = p[@"text"], *e = p[@"engine"];
    NSData *d = p[@"words"];
    // Pages saved before the last improvement are read again.
    if (![p[@"v"] isEqual:@9] || ![p[@"angle"] isKindOfClass:[NSNumber class]] || ![t isKindOfClass:[NSString class]] || ![e isKindOfClass:[NSString class]] ||
        ![d isKindOfClass:[NSData class]] || d.length % sizeof(VQWord)) return nil;
    const VQWord *w = d.bytes;
    for (NSUInteger i = 0; i < d.length / sizeof(VQWord); i++)
        if (w[i].start < 0 || w[i].len < 0 || (NSUInteger)w[i].start + (NSUInteger)w[i].len > t.length) return nil;
    if ((self = [super init])) {
        _text = [t copy];
        _engine = [e copy];
        _words = [d copy];
        _angle = [p[@"angle"] intValue];
    }
    return self;
}
@end

#pragma mark - Page picture

NSRect VQUprightCrop(PDFPage *page, int angle) {
    NSRect r = [page boundsForBox:kPDFDisplayBoxCropBox];
    double q[4] = { r.origin.x, r.origin.y, r.origin.x + r.size.width, r.origin.y + r.size.height };
    vq_to_upright(angle, q);
    return NSMakeRect(q[0], q[1], q[2] - q[0], q[3] - q[1]);
}

// Draws the page with its lower left corner at 0, 0, turned by `angle` instead of its own rotation.
static void DrawPage(PDFPage *page, int angle, CGContextRef c) {
    NSSize size = VQUprightCrop(page, angle).size;
    CGContextSaveGState(c);
    switch (((angle - (int)page.rotation) % 360 + 360) % 360) {
        case 90: CGContextTranslateCTM(c, 0, size.height); break;
        case 180: CGContextTranslateCTM(c, size.width, size.height); break;
        case 270: CGContextTranslateCTM(c, size.width, 0); break;
    }
    CGContextRotateCTM(c, -(angle - (int)page.rotation) * M_PI / 180);
    [page drawWithBox:kPDFDisplayBoxCropBox toContext:c];
    CGContextRestoreGState(c);
}

// 3000 pixels on the long side is about 260 dpi for A4.
static CGImageRef CreatePicture(PDFPage *page, int angle, double pixels) CF_RETURNS_RETAINED;
static CGImageRef CreatePicture(PDFPage *page, int angle, double pixels) {
    NSRect r = VQUprightCrop(page, angle);
    if (r.size.width < 1 || r.size.height < 1) return NULL;
    double s = pixels / (r.size.width > r.size.height ? r.size.width : r.size.height);
    size_t w = (size_t)lround(r.size.width * s), h = (size_t)lround(r.size.height * s);
    if (w < 32 || h < 32) return NULL;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!c) return NULL;
    CGContextSetGrayFillColor(c, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGContextScaleCTM(c, s, s);
    CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
    DrawPage(page, angle, c);
    CGImageRef image = CGBitmapContextCreateImage(c);
    CGContextRelease(c);
    return image;
}

// One byte for each pixel, row by row, 0 is black.
static NSMutableData *GrayPixels(CGImageRef image) {
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    NSMutableData *gray = [NSMutableData dataWithLength:w * h];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(gray.mutableBytes, w, h, 8, w, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!c) return nil;
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGContextRelease(c);
    return gray;
}

#pragma mark - Apple Vision

static VNRecognizeTextRequest *VisionRequest(void) {
    VNRecognizeTextRequest *r = [[VNRecognizeTextRequest alloc] init];
    // Revision 3 (macOS 13) is the first one that can read Arabic script.
    if ([[VNRecognizeTextRequest supportedRevisions] containsIndex:3]) r.revision = 3;
    r.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    r.usesLanguageCorrection = ![[NSUserDefaults standardUserDefaults] boolForKey:@"OCRNoCorrection"];
    return r;
}

static NSArray<NSString *> *VisionSupported(void) {
    if (@available(macOS 12.0, *)) return [VisionRequest() supportedRecognitionLanguagesAndReturnError:NULL] ?: @[];
    return @[];
}

static BOOL IsArabicScript(NSString *language) {
    return [language hasPrefix:@"fa"] || [language hasPrefix:@"ar"] || [language hasPrefix:@"ur"];
}

// Persian first in case Apple adds it, then Arabic. Override:
//   defaults write io.github.yousefalami.soragh OCRLanguages -array ar-SA en-US
static NSArray<NSString *> *VisionLanguages(void) {
    NSArray<NSString *> *want = [[NSUserDefaults standardUserDefaults] stringArrayForKey:@"OCRLanguages"];
    if (!want.count) want = @[ @"fa-IR", @"fa", @"ar-SA", @"en-US" ];
    NSArray<NSString *> *have = VisionSupported();
    NSMutableArray<NSString *> *use = [NSMutableArray array];
    for (NSString *l in want) if ([have containsObject:l]) [use addObject:l];
    return use;
}

static BOOL VisionReadsArabic(void) {
    for (NSString *l in VisionLanguages()) if (IsArabicScript(l)) return YES;
    return NO;
}

static BOOL MostlyRTL(NSString *s) {
    long rtl = 0, ltr = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c >= 0x0620 && c <= 0x065F) || (c >= 0x066E && c <= 0x06EF) || (c >= 0xFB50 && c <= 0xFEFC)) rtl++;
        else if ((c | 32) >= 'a' && (c | 32) <= 'z') ltr++;
    }
    return rtl >= ltr;
}

// Which way the lines run in a picture: the clockwise turn that would make them upright.
static int TurnNeeded(NSArray<VNRecognizedTextObservation *> *lines, CGImageRef image) {
    double w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    long votes[4] = {0};
    for (VNRecognizedTextObservation *o in lines) {
        double dx = (o.topRight.x - o.topLeft.x) * w, dy = (o.topRight.y - o.topLeft.y) * h;
        int turn = fabs(dx) >= fabs(dy) ? (dx >= 0 ? 0 : 2) : (dy < 0 ? 3 : 1);
        votes[turn] += (long)[o topCandidates:1].firstObject.string.length;
    }
    int best = 0;
    for (int i = 1; i < 4; i++) if (votes[i] > votes[best]) best = i;
    return best * 90;
}

static NSArray<VNRecognizedTextObservation *> *VisionLines(CGImageRef image, NSError **error) {
    NSArray<NSString *> *languages = VisionLanguages();
    if (!languages.count) {
        if (error) *error = Problem(@"Apple Vision on this macOS has no suitable language.");
        return nil;
    }
    VNRecognizeTextRequest *request = VisionRequest();
    request.recognitionLanguages = languages;
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:image options:@{}];
    if (![handler performRequests:@[ request ] error:error]) return nil;
    return request.results ?: @[];
}

// `sorted` gets the line each line number stands for.
static NSArray<Piece *> *VisionPieces(PDFPage *page, int angle, NSArray<VNRecognizedTextObservation *> *lines,
                                      NSMutableArray<VNRecognizedTextObservation *> *sorted) {
    NSRect up = VQUprightCrop(page, angle);
    NSMutableArray<VNRecognizedText *> *texts = [NSMutableArray array];
    NSMutableArray<VNRecognizedTextObservation *> *used = [NSMutableArray array];
    NSMutableData *boxes = [NSMutableData data];
    NSMutableString *all = [NSMutableString string];
    for (VNRecognizedTextObservation *o in lines) {
        VNRecognizedText *t = [o topCandidates:1].firstObject;
        if (!t.string.length) continue;
        CGRect b = o.boundingBox;
        double q[4] = { up.origin.x + b.origin.x * up.size.width, up.origin.y + b.origin.y * up.size.height,
                        up.origin.x + (b.origin.x + b.size.width) * up.size.width,
                        up.origin.y + (b.origin.y + b.size.height) * up.size.height };
        [texts addObject:t];
        [used addObject:o];
        [boxes appendBytes:q length:sizeof q];
        [all appendString:t.string];
    }
    int n = (int)texts.count;
    const double (*box)[4] = boxes.bytes;
    NSMutableData *orderData = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(int)];
    int *order = orderData.mutableBytes;
    vq_reading_order(box, n, MostlyRTL(all), order);

    NSMutableArray<Piece *> *pieces = [NSMutableArray array];
    NSCharacterSet *space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (int k = 0; k < n; k++) {
        VNRecognizedText *t = texts[(NSUInteger)order[k]];
        const double *line = box[order[k]];
        [sorted addObject:used[(NSUInteger)order[k]]];
        NSString *s = t.string;
        NSMutableArray<NSValue *> *ranges = [NSMutableArray array];
        for (NSUInteger i = 0; i < s.length;) {
            while (i < s.length && [space characterIsMember:[s characterAtIndex:i]]) i++;
            NSUInteger a = i;
            while (i < s.length && ![space characterIsMember:[s characterAtIndex:i]]) i++;
            if (i > a) [ranges addObject:[NSValue valueWithRange:NSMakeRange(a, i - a)]];
        }
        BOOL rtl = MostlyRTL(s);
        for (NSValue *v in ranges) {
            NSRange r = v.rangeValue;
            double q[4];
            VNRectangleObservation *part = [t boundingBoxForRange:r error:NULL];
            CGRect b = part ? part.boundingBox : CGRectMake(0, 0, 0, 0);
            double lineWidth = line[2] - line[0], width = b.size.width * up.size.width;
            if (width > 0 && (ranges.count == 1 || width < lineWidth * 0.97)) {
                q[0] = up.origin.x + b.origin.x * up.size.width;
                q[1] = up.origin.y + b.origin.y * up.size.height;
                q[2] = q[0] + width;
                q[3] = q[1] + b.size.height * up.size.height;
            } else {   // Vision only knows the whole line: estimate
                vq_slice(line, (long)s.length, (long)r.location, (long)r.length, rtl, q);
            }
            Piece *p = [[Piece alloc] init];
            p.text = [s substringWithRange:r];
            p.box = (VQWord){ q[0], q[1], q[2], q[3], 0, 0, k, (int32_t)lround(t.confidence * 100) };
            [pieces addObject:p];
        }
    }
    return pieces;
}

typedef NS_OPTIONS(NSUInteger, Helpers) { HelperTesseract = 1, HelperKetab = 2 };
static NSArray<Piece *> *Compare(NSArray<Piece *> *pieces, NSArray<VNRecognizedTextObservation *> *lines, PDFPage *page, int angle,
                                 CGImageRef image, Helpers helpers, NSString **engine);

// Vision reads sideways text too, but skips lines and misplaces words, so such a page is read
// again upright. Most pages of a book lie the same way: starting there saves the second reading.
static OCRPage *RecognizeWithVision(PDFPage *page, Helpers helpers, NSError **error) {
    static _Atomic int usual;   // extra turn of the last page
    int extra = usual;
    for (int attempt = 0;; attempt++) {
        int angle = (int)((page.rotation + extra) % 360 + 360) % 360;
        CGImageRef image = CreatePicture(page, angle, 3000);
        if (!image) {
            if (error) *error = Problem(@"Couldn't draw the page.");
            return nil;
        }
        NSArray<VNRecognizedTextObservation *> *lines = VisionLines(image, error);
        int turn = TurnNeeded(lines, image);
        if (lines && !attempt && (turn || (!lines.count && extra))) {
            extra = lines.count ? (extra + turn) % 360 : 0;
            CGImageRelease(image);
            continue;
        }
        OCRPage *result = nil;
        if (lines) {
            if (lines.count) usual = extra;
            NSString *engine = [@"vision:" stringByAppendingString:[VisionLanguages() componentsJoinedByString:@"+"]];
            NSMutableArray<VNRecognizedTextObservation *> *sorted = [NSMutableArray array];
            NSArray<Piece *> *pieces = VisionPieces(page, angle, lines, sorted);
            if (helpers) pieces = Compare(pieces, sorted, page, angle, image, helpers, &engine);
            result = [[OCRPage alloc] initWithPieces:pieces engine:engine angle:angle];
        }
        CGImageRelease(image);
        return result;
    }
}

#pragma mark - Tesseract

// The one inside Soragh (Tesseract/make.sh): Persian only, reads BMP pictures only.
static NSString *OwnTesseract(void) {
    NSString *p = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"Contents/Helpers/tesseract"];
    return [[NSFileManager defaultManager] isExecutableFileAtPath:p] ? p : nil;
}
static NSString *InstalledTesseract(void) {
    for (NSString *p in @[ @"/usr/local/bin/tesseract", @"/opt/homebrew/bin/tesseract", @"/opt/local/bin/tesseract" ])
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:p]) return p;
    return nil;
}

static NSData *Run(NSString *path, NSArray<NSString *> *arguments) {
    if (!path) return nil;
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:path];
    task.arguments = arguments;
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = [NSFileHandle fileHandleWithNullDevice];
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    if (![task launchAndReturnError:NULL]) return nil;
    NSData *data = [output.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    return task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0 ? data : nil;
}

static NSArray<NSString *> *InstalledLanguages(void) {
    NSData *d = Run(InstalledTesseract(), @[ @"--list-langs" ]);
    NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    return [s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] ?: @[];
}
static BOOL TesseractReadsPersian(void) { return OwnTesseract() || [InstalledLanguages() containsObject:@"fas"]; }

// Persian. Other languages need an installed Tesseract:
//   defaults write io.github.yousefalami.soragh TesseractLanguages fas+eng
static NSString *TesseractLanguages(void) {
    NSString *want = [[NSUserDefaults standardUserDefaults] stringForKey:@"TesseractLanguages"];
    if (want.length && ([want isEqual:@"fas"] || InstalledTesseract())) return want;
    if (OwnTesseract()) return @"fas";
    NSArray<NSString *> *have = InstalledLanguages();
    if ([have containsObject:@"fas"]) return @"fas";
    return [have containsObject:@"ara"] ? @"ara" : nil;
}

static NSData *RunTesseract(NSString *picture, NSString *languages) {
    NSArray<NSString *> *a = @[ picture, @"stdout", @"-l", languages, @"--psm", @"3", @"--dpi", @"300", @"-c", @"tessedit_create_tsv=1" ];
    if (OwnTesseract() && [languages isEqual:@"fas"])
        return Run(OwnTesseract(), [a arrayByAddingObjectsFromArray:@[ @"--tessdata-dir", [[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"tessdata"] ]]);
    return Run(InstalledTesseract(), a);
}

// Tesseract needs upright text. Vision tells the direction, even from a small picture.
static int TextAngle(PDFPage *page) {
    int own = (int)(page.rotation % 360 + 360) % 360;
    CGImageRef image = VisionReadsArabic() ? CreatePicture(page, own, 1200) : NULL;
    if (!image) return own;
    int turn = TurnNeeded(VisionLines(image, NULL), image);
    CGImageRelease(image);
    return (own + turn) % 360;
}

static NSArray<Piece *> *TesseractPieces(PDFPage *page, int angle, CGImageRef image, NSString *languages, NSError **error) {
    // PGM: every Tesseract reads it. The size in the header of macOS's BMP is wrong unless the width is a multiple of 4.
    NSString *name = [NSString stringWithFormat:@"soragh-%@.pgm", [NSUUID UUID].UUIDString];
    NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    NSMutableData *picture = [[[NSString stringWithFormat:@"P5\n%zu %zu\n255\n", CGImageGetWidth(image), CGImageGetHeight(image)]
                               dataUsingEncoding:NSASCIIStringEncoding] mutableCopy];
    NSData *gray = GrayPixels(image);
    if (gray) [picture appendData:gray];
    if (!gray || ![picture writeToFile:file atomically:NO]) {
        if (error) *error = Problem(@"Couldn't write a temporary picture.");
        return nil;
    }
    NSData *tsv = RunTesseract(file, languages);
    [[NSFileManager defaultManager] removeItemAtPath:file error:NULL];
    if (!tsv) {
        if (error) *error = Problem(@"Tesseract failed on this page.");
        return nil;
    }
    NSRect up = VQUprightCrop(page, angle);
    double sx = up.size.width / CGImageGetWidth(image), sy = up.size.height / CGImageGetHeight(image);
    double top = up.origin.y + up.size.height;
    NSMutableArray<Piece *> *pieces = [NSMutableArray array];
    VQTsv w = {0};
    long pos = 0;
    while (vq_next_tsv(tsv.bytes, (long)tsv.length, &pos, &w)) {
        NSString *s = [[NSString alloc] initWithBytes:w.text length:(NSUInteger)w.len encoding:NSUTF8StringEncoding];
        if (!s.length) continue;
        Piece *p = [[Piece alloc] init];
        p.text = s;
        p.box = (VQWord){ up.origin.x + w.left * sx, top - (w.top + w.height) * sy, up.origin.x + (w.left + w.width) * sx,
                          top - w.top * sy, 0, 0, w.line, w.conf };
        [pieces addObject:p];
    }
    return pieces;
}

static OCRPage *RecognizeWithTesseract(PDFPage *page, NSError **error) {
    NSString *languages = TesseractLanguages();
    if (!languages) {
        if (error) *error = Problem(@"This copy of Soragh was built without Tesseract. In Terminal: brew install tesseract tesseract-lang");
        return nil;
    }
    int angle = TextAngle(page);
    CGImageRef image = CreatePicture(page, angle, 3000);
    if (!image) {
        if (error) *error = Problem(@"Couldn't draw the page.");
        return nil;
    }
    NSArray<Piece *> *pieces = TesseractPieces(page, angle, image, languages, error);
    CGImageRelease(image);
    return pieces ? [[OCRPage alloc] initWithPieces:pieces engine:[@"tesseract:" stringByAppendingString:languages] angle:angle] : nil;
}

#pragma mark - Comparing the readings

static NSMutableData *CodePoints(NSString *s) { return [[s dataUsingEncoding:NSUTF32LittleEndianStringEncoding] mutableCopy]; }
static NSString *Joined(NSArray<Piece *> *words) { return [[words valueForKey:@"text"] componentsJoinedByString:@" "]; }

// Tesseract's words, by the line of the Vision word each one lies on.
static NSDictionary<NSNumber *, NSString *> *TesseractByLine(NSArray<Piece *> *pieces, NSArray<Piece *> *second) {
    NSMutableData *boxes = [NSMutableData data];
    for (Piece *p in pieces) { VQWord w = p.box; [boxes appendBytes:&w length:sizeof w]; }
    NSMutableDictionary<NSNumber *, NSMutableArray<Piece *> *> *lines = [NSMutableDictionary dictionary];
    for (Piece *p in second) {
        double away = 0;
        VQWord b = p.box;
        long n = vq_nearest_word(boxes.bytes, (long)pieces.count, (b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2, &away);
        if (away > b.y1 - b.y0) continue;
        BOOL number = [p.text rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].length > 0;
        if (b.conf < 10 && !number) continue;   // Tesseract is guessing
        NSNumber *line = @(pieces[(NSUInteger)n].box.line);
        if (!lines[line]) lines[line] = [NSMutableArray array];
        [lines[line] addObject:p];
    }
    NSMutableDictionary<NSNumber *, NSString *> *result = [NSMutableDictionary dictionary];
    for (NSNumber *line in lines) {
        [lines[line] sortUsingComparator:^NSComparisonResult(Piece *x, Piece *y) {   // right to left
            return x.box.x1 > y.box.x1 ? NSOrderedAscending : x.box.x1 < y.box.x1 ? NSOrderedDescending : NSOrderedSame;
        }];
        result[line] = Joined(lines[line]);
    }
    return result;
}

// Ketab's reading of a line as words with boxes in upright space.
static NSArray<Piece *> *KetabPieces(KetabLine *read, NSRect up, CGImageRef image, int32_t line) {
    const VQLetter *l = read.letters.bytes;
    long n = (long)(read.letters.length / sizeof *l);
    double sx = up.size.width / CGImageGetWidth(image), sy = up.size.height / CGImageGetHeight(image);
    NSMutableArray<Piece *> *pieces = [NSMutableArray array];
    for (long i = 0; i < n;) {
        while (i < n && vq_fold(l[i].c) == ' ') i++;
        long a = i;
        double x0 = 1e9, x1 = -1e9, conf = 0;
        NSMutableString *s = [NSMutableString string];
        for (; i < n && vq_fold(l[i].c) != ' '; i++) {
            x0 = MIN(x0, l[i].x);
            x1 = MAX(x1, l[i].x);
            conf += l[i].conf;
            unichar c = (unichar)l[i].c;   // the model has nothing outside the basic plane
            [s appendString:[NSString stringWithCharacters:&c length:1]];
        }
        if (i == a) break;
        // Letters are seen at their middle: the word reaches to the space next to it, or half a letter further.
        double left = -1e9, right = 1e9, half = i - a > 1 ? (x1 - x0) / (i - a - 1) / 2 : 6;
        for (long k = 0; k < n; k++) {
            if (l[k].x < x0) left = MAX(left, l[k].x);
            if (l[k].x > x1) right = MIN(right, l[k].x);
        }
        double q[4];
        [read getBox:q from:MAX(left, x0 - half - 4) to:MIN(right, x1 + half + 4)];
        Piece *p = [[Piece alloc] init];
        p.text = s;
        p.box = (VQWord){ up.origin.x + q[0] * sx, up.origin.y + up.size.height - q[3] * sy, up.origin.x + q[2] * sx,
                          up.origin.y + up.size.height - q[1] * sy, 0, 0, line, (int32_t)lround(100 * conf / (i - a)) };
        [pieces addObject:p];
    }
    return pieces;
}

static NSData *Letters(KetabLine *read) {
    NSMutableData *d = [NSMutableData data];
    const VQLetter *l = read.letters.bytes;
    for (NSUInteger i = 0; i < read.letters.length / sizeof *l; i++) [d appendBytes:&l[i].c length:4];
    return d;
}

static int BySize(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

// How high most lines are.
static double UsualHeight(const double (*box)[6], int n) {
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)(n + 1) * sizeof(double)];
    double *height = d.mutableBytes;
    for (int i = 0; i < n; i++) height[i] = hypot(box[i][4] - box[i][0], box[i][5] - box[i][1]);
    qsort(height, (size_t)n, sizeof *height, BySize);
    return height[n / 2];
}

// Two lines that Vision took for one, when Ketab can read both.
static NSArray<KetabLine *> *BothLines(const double box[6], double usual, double half[2][6], const uint8_t *gray, int w, int h) {
    if (!vq_split_line(gray, w, h, box, usual, half)) return nil;
    NSMutableArray *both = [NSMutableArray array];
    for (int k = 0; k < 2; k++) {
        KetabLine *read = VQKetabRead(gray, w, h, half[k], half[k] + 2, half[k] + 4);
        if (!read.letters.length || read.confidence < .8) return nil;
        [both addObject:read];
    }
    return both;
}

// Vision skips a line now and then. Ketab looks into the gaps; result: number of the line before -> the lines there.
// line[i] is the number of box i: both halves of a line that was taken apart have the same.
static NSDictionary<NSNumber *, NSArray<KetabLine *> *> *MissedLines(const double (*box)[6], const int *line, int n, const uint8_t *gray, int w, int h) {
    enum { ROOM = 40 };
    double place[ROOM][6];
    int after[ROOM], found = vq_missing_lines(box, n, place, after, ROOM);
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    for (int k = 0; k < found; k++) @autoreleasepool {
        if (!vq_trim_line(gray, w, h, box[after[k]], place[k])) continue;
        KetabLine *read = VQKetabRead(gray, w, h, place[k], place[k] + 2, place[k] + 4);
        NSData *own = Letters(read);
        long letters = 0;
        for (NSUInteger i = 0; i < own.length / 4; i++) letters += vq_fold(((const uint32_t *)own.bytes)[i]) > '@';
        if (!letters || read.confidence < (letters < 4 ? .9 : .8)) continue;
        NSNumber *before = @(line[after[k]]);
        result[before] = [result[before] ?: @[] arrayByAddingObject:read];
    }
    return result;
}

// Vision finds the lines and gets most letters, but has no pe, che, zhe and gaf. Ketab reads each line again and
// knows them all. Tesseract is weaker than either, but makes other mistakes. So Ketab's reading counts, except
// where the other two agree against it; a line Ketab can't make out keeps Vision's text, corrected by Tesseract.
static NSArray<Piece *> *Compare(NSArray<Piece *> *pieces, NSArray<VNRecognizedTextObservation *> *lines, PDFPage *page, int angle,
                                 CGImageRef image, Helpers helpers, NSString **engine) {
    if (!pieces.count || LooksArabic(Joined(pieces))) return pieces;
    BOOL ketab = (helpers & HelperKetab) && VQKetabWorks();
    __block NSArray<Piece *> *second = nil;
    dispatch_group_t group = dispatch_group_create();
    NSRect up = VQUprightCrop(page, angle);
    if (helpers & HelperTesseract)   // meanwhile this thread leaves the page alone
        dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (TesseractReadsPersian()) second = TesseractPieces(page, angle, image, @"fas", NULL);
        });

    NSMutableDictionary<NSNumber *, KetabLine *> *reads = [NSMutableDictionary dictionary];
    NSDictionary<NSNumber *, NSArray<KetabLine *> *> *missed = nil;
    NSMutableDictionary<NSNumber *, NSArray<KetabLine *> *> *apart = [NSMutableDictionary dictionary];   // lines that were two
    if (ketab) {
        int w = (int)CGImageGetWidth(image), h = (int)CGImageGetHeight(image);
        NSData *gray = GrayPixels(image);
        NSMutableData *boxes = [NSMutableData dataWithLength:lines.count * 2 * 6 * sizeof(double)];   // room to take each one apart
        NSMutableData *numbers = [NSMutableData dataWithLength:lines.count * 2 * sizeof(int)];
        double (*box)[6] = boxes.mutableBytes;
        int *number = numbers.mutableBytes, count = (int)lines.count;
        for (NSUInteger i = 0; gray && i < lines.count; i++) @autoreleasepool {
            VNRecognizedTextObservation *o = lines[i];
            double q[6] = { o.topLeft.x * w, (1 - o.topLeft.y) * h, o.topRight.x * w, (1 - o.topRight.y) * h, o.bottomLeft.x * w, (1 - o.bottomLeft.y) * h };
            memcpy(box[i], q, sizeof q);
            number[i] = (int)i;
        }
        double usual = UsualHeight(box, count);
        for (NSUInteger i = 0; gray && i < lines.count; i++) @autoreleasepool {
            VNRecognizedTextObservation *o = lines[i];
            if (!MostlyRTL([o topCandidates:1].firstObject.string)) continue;
            double half[2][6];
            NSArray<KetabLine *> *both = BothLines(box[i], usual, half, gray.bytes, w, h);
            if (both) {
                apart[@(i)] = both;
                memcpy(box[i], half[0], sizeof half[0]);
                memcpy(box[count], half[1], sizeof half[1]);
                number[count++] = (int)i;
                continue;
            }
            KetabLine *read = VQKetabRead(gray.bytes, w, h, box[i], box[i] + 2, box[i] + 4);
            if (read) reads[@(i)] = read;
        }
        if (gray) missed = MissedLines(box, number, count, gray.bytes, w, h);
    }
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    NSDictionary<NSNumber *, NSString *> *others = second.count ? TesseractByLine(pieces, second) : @{};

    NSMutableArray<Piece *> *result = [NSMutableArray array];
    int32_t extra = (int32_t)lines.count;
    for (NSUInteger a = 0, b = 0;; a = b) {
        if (a) for (KetabLine *read in missed[@(pieces[a - 1].box.line)]) [result addObjectsFromArray:KetabPieces(read, up, image, extra++)];
        if (a == pieces.count) break;
        int32_t line = pieces[a].box.line;
        for (b = a; b < pieces.count && pieces[b].box.line == line;) b++;
        if (apart[@(line)]) {   // Vision's text for the two is of no use
            for (KetabLine *read in apart[@(line)]) [result addObjectsFromArray:KetabPieces(read, up, image, extra++)];
            continue;
        }
        NSArray<Piece *> *words = [pieces subarrayWithRange:NSMakeRange(a, b - a)];
        NSString *first = Joined(words);
        NSMutableData *vision = CodePoints(first), *other = CodePoints(others[@(line)] ?: @"");
        long nv = (long)(vision.length / 4), no = (long)(other.length / 4);
        KetabLine *read = reads[@(line)];
        if (read) {
            NSData *own = Letters(read);
            const VQLetter *l = read.letters.bytes;
            long n = (long)(read.letters.length / sizeof *l);
            // Numbers: Ketab is less sure of them than of words, but Vision is much worse (68 against 31 of 90 right).
            if (read.confidence >= (vq_mostly_digits(own.bytes, n) ? .5 : .8) || vq_agreement(own.bytes, n, vision.bytes, nv) >= .6) {
                long room = n + 100;
                [read.letters setLength:(NSUInteger)room * sizeof *l];
                vq_vote(read.letters.mutableBytes, &n, room, vision.bytes, nv, other.bytes, no);
                if (no) vq_repair(vision.mutableBytes, nv, other.bytes, no);
                vq_replace_doubtful(read.letters.mutableBytes, &n, room, vision.bytes, nv);
                [read.letters setLength:(NSUInteger)n * sizeof *l];
                NSArray<Piece *> *better = KetabPieces(read, up, image, line);
                if (better.count) { [result addObjectsFromArray:better]; continue; }
            }
        }
        [result addObjectsFromArray:words];
        if (!no || !MostlyRTL(first) || !vq_repair(vision.mutableBytes, nv, other.bytes, no)) continue;
        // No word contains a space, so the words can be taken apart again.
        NSArray<NSString *> *parts = [[[NSString alloc] initWithData:vision encoding:NSUTF32LittleEndianStringEncoding] componentsSeparatedByString:@" "];
        if (parts.count == words.count) for (NSUInteger i = 0; i < words.count; i++) words[i].text = parts[i];
    }
    int32_t number = -1, last = -1;   // the lines that were added are in their place now: count again
    for (Piece *p in result) {
        VQWord q = p.box;
        number += q.line != last;
        last = q.line;
        q.line = number;
        p.box = q;
    }
    if (reads.count || apart.count) *engine = [@"ketab:fa with " stringByAppendingString:*engine];
    if (second.count) *engine = [*engine stringByAppendingString:reads.count || apart.count ? @" and tesseract" : @" with tesseract"];
    return result;
}

#pragma mark - Choosing

BOOL VQOCRAvailable(void) { return VisionReadsArabic() || TesseractLanguages() != nil; }

OCRPage *VQRecognize(PDFPage *page, OCREngine engine, NSError **error) {
    Helpers helpers = engine == OCREngineAuto ? HelperTesseract | HelperKetab : engine == OCREngineKetab ? HelperKetab : 0;
    if (engine == OCREngineKetab && !(VisionReadsArabic() && VQKetabWorks())) {
        if (error) *error = Problem([@"Ketab can't be used here: " stringByAppendingString:VisionReadsArabic() ? VQKetabStatus() : @"Vision has no Arabic to find the lines with."]);
        return nil;
    }
    if (engine == OCREngineAuto && !VisionReadsArabic()) {
        if (!TesseractLanguages()) {   // English-only Vision would turn Persian into Latin gibberish
            if (error) *error = Problem(@"nothing on this Mac reads Persian or Arabic yet. See OCR > OCR Status.");
            return nil;
        }
        engine = OCREngineTesseract;
    }
    return engine == OCREngineTesseract ? RecognizeWithTesseract(page, error) : RecognizeWithVision(page, helpers, error);
}

NSString *VQOCRReport(void) {
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"macOS: %@\n", [NSProcessInfo processInfo].operatingSystemVersionString];
#if defined(__x86_64__)
    [s appendString:@"Built for: Intel (x86_64)\n"];
#else
    [s appendString:@"Built for: Apple Silicon (arm64)\n"];
#endif
    [s appendFormat:@"System languages: %@\n", [[NSLocale preferredLanguages] componentsJoinedByString:@", "]];
    NSMutableArray *rev = [NSMutableArray array];
    [[VNRecognizeTextRequest supportedRevisions] enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        [rev addObject:[NSString stringWithFormat:@"%lu", (unsigned long)i]];
    }];
    [s appendFormat:@"Vision text revisions: %@\n", [rev componentsJoinedByString:@", "]];
    [s appendFormat:@"Vision languages: %@\n", [VisionSupported() componentsJoinedByString:@", "]];
    [s appendFormat:@"Vision reads Arabic script: %@\n", VisionReadsArabic() ? @"yes" : @"NO"];
    NSString *languages = TesseractLanguages();
    BOOL own = OwnTesseract() && [languages isEqual:@"fas"];
    [s appendFormat:@"Tesseract: %@\n", own ? @"comes with Soragh" : InstalledTesseract() ?: @"none"];
    if (own || InstalledTesseract()) [s appendFormat:@"Tesseract language in use: %@\n", languages ?: @"none (fas is missing)"];
    [s appendFormat:@"Ketab: %@\n", VQKetabStatus()];
    BOOL tesseract = TesseractReadsPersian();
    NSString *automatic = !VisionReadsArabic() ? (TesseractLanguages() ? @"Tesseract" : @"none")
        : VQKetabWorks() ? (tesseract ? @"Ketab, checked against Vision and Tesseract" : @"Ketab, on the lines Vision finds")
        : tesseract ? @"Vision, Persian letters corrected with Tesseract" : @"Vision";
    [s appendFormat:@"Automatic engine: %@\n", automatic];
    return s;
}

#pragma mark - Searchable copy

BOOL VQWriteSearchable(PDFDocument *doc, NSURL *url, OCRPage * (^ocr)(NSInteger)) {
    CGContextRef c = CGPDFContextCreateWithURL((__bridge CFURLRef)url, NULL, NULL);
    if (!c) return NO;
    CTFontRef font = CTFontCreateWithName(CFSTR("Geeza Pro"), 10, NULL);
    for (NSInteger i = 0; i < (NSInteger)doc.pageCount; i++) @autoreleasepool {
        PDFPage *page = [doc pageAtIndex:(NSUInteger)i];
        OCRPage *text = ocr(i);
        int angle = text.count ? text.angle : (int)page.rotation;
        NSRect up = VQUprightCrop(page, angle);
        CGRect media = CGRectMake(0, 0, up.size.width, up.size.height);
        CGContextBeginPage(c, &media);
        DrawPage(page, angle, c);
        // Whole lines, stretched to fit: readers put words drawn one by one in the wrong order.
        const VQWord *w = text.words;
        for (long a = 0, b; a < text.count; a = b) {
            double q[4] = { w[a].x0, w[a].y0, w[a].x1, w[a].y1 };
            for (b = a + 1; b < text.count && w[b].line == w[a].line; b++) {
                q[0] = MIN(q[0], w[b].x0);
                q[1] = MIN(q[1], w[b].y0);
                q[2] = MAX(q[2], w[b].x1);
                q[3] = MAX(q[3], w[b].y1);
            }
            NSString *s = [text textFrom:a to:b - 1];
            NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
            style.baseWritingDirection = MostlyRTL(s) ? NSWritingDirectionRightToLeft : NSWritingDirectionLeftToRight;
            NSDictionary *attributes = @{ (__bridge id)kCTFontAttributeName : (__bridge id)font, NSParagraphStyleAttributeName : style };
            CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:s attributes:attributes]);
            CGFloat ascent = 0, descent = 0;
            double width = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
            double sx = (q[2] - q[0]) / width, sy = (q[3] - q[1]) / (ascent + descent);
            if (width > 0 && sx > 0 && sy > 0) {
                CGContextSaveGState(c);
                CGContextTranslateCTM(c, q[0] - up.origin.x, q[1] - up.origin.y + descent * sy);
                CGContextScaleCTM(c, sx, sy);
                CGContextSetTextDrawingMode(c, kCGTextInvisible);
                CGContextSetTextMatrix(c, CGAffineTransformIdentity);
                CGContextSetTextPosition(c, 0, 0);
                CTLineDraw(line, c);
                CGContextRestoreGState(c);
            }
            CFRelease(line);
        }
        CGContextEndPage(c);
    }
    CFRelease(font);
    CGPDFContextClose(c);
    CGContextRelease(c);
    return [[NSFileManager defaultManager] fileExistsAtPath:url.path];
}
