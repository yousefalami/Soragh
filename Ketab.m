// Author: Yousef Alami - https://github.com/yousefalami
#import "Ketab.h"
#import <Cocoa/Cocoa.h>
#import <CoreML/CoreML.h>
#import <CoreText/CoreText.h>
#import <Metal/Metal.h>
#include <poll.h>

enum { ROWS = 48 };

@implementation KetabLine {
    VQCut _cut;
    NSData *_columns;
    int _band[2], _width;
}
- (instancetype)initWithLetters:(NSMutableData *)letters confidence:(double)confidence cut:(VQCut)cut columns:(NSData *)columns width:(int)width band:(const int *)band {
    if ((self = [super init])) {
        _letters = letters;
        _confidence = confidence;
        _cut = cut;
        _columns = columns;
        _width = width;
        _band[0] = band[0];
        _band[1] = band[1];
    }
    return self;
}
- (void)getBox:(double[4])box from:(double)x0 to:(double)x1 {
    const VQColumn *column = _columns.bytes;
    for (int i = 0; i < 4; i++) {
        VQColumn c = column[(long)MIN(MAX(i & 1 ? x1 : x0, 0), _width - 1)];
        int y = _band[i >> 1];
        double p[2];
        vq_cut_point(_cut, c.x + y * c.dx, c.y + y * c.dy, p);
        box[0] = i ? MIN(box[0], p[0]) : p[0];
        box[1] = i ? MIN(box[1], p[1]) : p[1];
        box[2] = i ? MAX(box[2], p[0]) : p[0];
        box[3] = i ? MAX(box[3], p[1]) : p[1];
    }
}
@end

#pragma mark - Model

// The widths a line can be brought to, a model for each: with one model for all, macOS 26 crashes (see Ketab/fixed.py).
enum { WIDTHS = 8 };
static const int widths[WIDTHS] = { 128, 256, 384, 512, 768, 1024, 1280, 1600 };
static NSURL *ModelURL(int width) { return [[NSBundle mainBundle] URLForResource:[NSString stringWithFormat:@"Ketab-%d", width] withExtension:@"mlmodelc"]; }

static NSArray<NSString *> *Alphabet(void) {
    static NSArray *letters;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *u = [[NSBundle mainBundle] URLForResource:@"Ketab" withExtension:@"json"];
        NSData *d = u ? [NSData dataWithContentsOfURL:u] : nil;
        id a = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
        if ([a isKindOfClass:[NSArray class]]) letters = a;
    });
    return letters;
}

// Which processors work differs from Mac to Mac, so the self test tries them in this order. The first one is about as
// fast as the graphics processor, starts sooner and stays clear of Metal's compiler, which crashes now and then.
enum { MODES = 4 };
static NSString *const ModeNames[MODES] = { @"processor only", @"graphics processor", @"all processors", @"Neural Engine" };
static int mode;   // the one in use, also in the helper
static BOOL loud;  // show what the helper has to say

static MLModel *Model(int width) {   // only in the helper, one line at a time
    static MLModel *models[WIDTHS];
    int i = 0;
    while (i < WIDTHS && widths[i] != width) i++;
    if (i == WIDTHS) return nil;
    if (!models[i]) {
        if (@available(macOS 13.0, *)) {
            MLModelConfiguration *c = [[MLModelConfiguration alloc] init];
            static const MLComputeUnits units[MODES] = { MLComputeUnitsCPUOnly, MLComputeUnitsCPUAndGPU, MLComputeUnitsAll, MLComputeUnitsCPUAndNeuralEngine };
            c.computeUnits = units[mode];
            NSError *e = nil;
            models[i] = [MLModel modelWithContentsOfURL:ModelURL(width) configuration:c error:&e];
            if (!models[i]) fprintf(stderr, "Ketab, loading: %s\n", e.description.UTF8String);
        }
    }
    return models[i];
}

BOOL VQKetabCompile(NSURL *package, NSURL *compiled, NSError **error) {
    if (@available(macOS 13.0, *)) {
        NSURL *u = [MLModel compileModelAtURL:package error:error];
        return u && [[NSFileManager defaultManager] moveItemAtURL:u toURL:compiled error:error];
    }
    if (error) *error = [NSError errorWithDomain:@"Soragh" code:1 userInfo:@{ NSLocalizedDescriptionKey : @"needs macOS 13 or later" }];
    return NO;
}

typedef struct { VQCut cut; int band[2], length, used, stride; } Shape;

// Cuts a line out of the page and straightens it: ROWS rows of s->stride numbers, ink 1, paper 0. columns gets VQColumns.
static NSData *Prepare(const uint8_t *gray, int w, int h, const double tl[2], const double tr[2], const double bl[2], Shape *s, NSMutableData *columns) {
    VQCut cut = s->cut = vq_cut(tl, tr, bl, .15, .4);
    if (cut.w < 8 || cut.h < 8) return nil;
    NSMutableData *raw = [NSMutableData dataWithLength:(NSUInteger)cut.w * (NSUInteger)cut.h];
    NSMutableData *straight = [NSMutableData dataWithLength:2 * raw.length];
    columns.length = 2 * (NSUInteger)cut.w * sizeof(VQColumn);
    vq_cut_pixels(gray, w, h, cut, raw.mutableBytes);
    s->length = vq_straighten(raw.bytes, cut.w, cut.h, straight.mutableBytes, columns.mutableBytes, s->band);
    if (!s->length) return nil;
    int margin = MAX(2, (s->band[1] - s->band[0]) / 5);   // as the lines the model learned from

    int rows = MIN(cut.h, s->band[1] + margin) - MAX(0, s->band[0] - margin), need = (int)lround(s->length * (double)ROWS / rows);
    s->stride = widths[WIDTHS - 1];
    for (int i = WIDTHS - 1; i >= 0; i--) if (widths[i] >= need) s->stride = widths[i];
    NSMutableData *picture = [NSMutableData dataWithLength:ROWS * (NSUInteger)s->stride * sizeof(float)];
    s->used = vq_line_input(straight.bytes, 2 * cut.w, s->length, cut.h, s->band[0] - margin, s->band[1] + margin, ROWS, s->stride, picture.mutableBytes);
    return s->used ? picture : nil;
}

NSData *VQKetabPicture(const uint8_t *gray, int w, int h, const double tl[2], const double tr[2], const double bl[2], int *used, int *stride) {
    Shape s;
    NSData *picture = Prepare(gray, w, h, tl, tr, bl, &s, [NSMutableData data]);
    if (picture) { *used = s.used; *stride = s.stride; }
    return picture;
}

#pragma mark - The helper process

// Core ML ends the whole process when something goes wrong inside it, now and then while it loads the model. So the
// model runs in a second Soragh (--ketab-serve), and when that one dies, a new one is started. It ends when its input does.
// Question: used, stride, ROWS * stride numbers. Answer: steps, classes, steps * classes numbers; 0 steps: could not read it.
enum { WAIT = 60, TRIES = 3, LOST = 3, REST = 600 };   // seconds for one line, tries for one line, lines lost in a row before a rest of so many seconds

static double Now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }   // stands still while the Mac sleeps

typedef enum { Done, Died, Stuck } Outcome;
static Outcome Move(int fd, void *data, size_t n, BOOL out, double until) {
    for (char *p = data; n;) {
        struct pollfd f = { fd, out ? POLLOUT : POLLIN, 0 };
        double left = until - Now();
        if (left <= 0) return Stuck;
        int ready = poll(&f, 1, (int)(MIN(left, 1000) * 1000) + 1);
        if (!ready) continue;
        ssize_t k = ready < 0 ? -1 : out ? write(fd, p, n) : read(fd, p, n);
        if (k < 0 && (errno == EINTR || errno == EAGAIN)) continue;
        if (k <= 0) return Died;
        p += k;
        n -= (size_t)k;
    }
    return Done;
}

// steps * classes numbers, log probabilities
static NSData *Predict(const float *picture, int32_t used, int32_t stride, int32_t *steps, int32_t *classes) {
    MLModel *model = Model(stride);
    if (!model) return nil;
    MLMultiArray *image = [[MLMultiArray alloc] initWithShape:@[ @1, @1, @(ROWS), @(stride) ] dataType:MLMultiArrayDataTypeFloat32 error:NULL];
    MLMultiArray *width = [[MLMultiArray alloc] initWithShape:@[ @1 ]
                                                     dataType:model.modelDescription.inputDescriptionsByName[@"widths"].multiArrayConstraint.dataType error:NULL];
    if (!image || !width) return nil;
    memcpy(image.dataPointer, picture, ROWS * (size_t)stride * sizeof(float));
    width[0] = @(used);
    NSDictionary *input = @{ @"image" : image, @"widths" : width };
    NSError *e = nil;
    id<MLFeatureProvider> result = [model predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:input error:NULL] error:&e];
    if (!result) fprintf(stderr, "Ketab, reading: %s\n", e.description.UTF8String);
    MLMultiArray *p = [result featureValueForName:@"logprobs"].multiArrayValue;
    if (p.shape.count != 3 || p.dataType != MLMultiArrayDataTypeFloat32) return nil;
    *steps = (int32_t)MIN((used + 3) / 4, p.shape[1].longValue);
    *classes = p.shape[2].intValue;
    long across = p.strides[1].longValue, next = p.strides[2].longValue;
    const float *log = p.dataPointer;
    NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)*steps * (NSUInteger)*classes * sizeof(float)];
    float *to = d.mutableBytes;
    for (long t = 0; t < *steps; t++) for (long c = 0; c < *classes; c++) *to++ = log[t * across + c * next];
    return d;
}

int VQKetabServe(int in, int out, int processors) {
    mode = processors >= 0 && processors < MODES ? processors : 0;
    int32_t q[2];
    static float picture[ROWS * 1600];
    while (Move(in, q, sizeof q, NO, INFINITY) == Done) @autoreleasepool {
        if (q[0] < 1 || q[0] > q[1] || q[1] > 1600 || Move(in, picture, ROWS * (size_t)q[1] * sizeof(float), NO, INFINITY) != Done) return 1;
        int32_t size[2] = { 0, 0 };
        NSData *d = Predict(picture, q[0], q[1], size, size + 1);
        if (!d) size[0] = size[1] = 0;
        if (Move(out, size, sizeof size, YES, INFINITY) != Done || (d && Move(out, (void *)d.bytes, d.length, YES, INFINITY) != Done)) return 1;
    }
    return 0;
}

static NSTask *Start(void) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSBundle mainBundle].executableURL;
    task.arguments = @[ @"--ketab-serve", [NSString stringWithFormat:@"%d", mode] ];
    task.standardInput = [NSPipe pipe];
    task.standardOutput = [NSPipe pipe];
    task.standardError = loud ? [NSFileHandle fileHandleWithStandardError] : [NSFileHandle fileHandleWithNullDevice];
    task.qualityOfService = NSQualityOfServiceUserInitiated;
    int fd = [task.standardInput fileHandleForWriting].fileDescriptor;
    fcntl(fd, F_SETNOSIGPIPE, 1);   // a helper that died must not take Soragh with it
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    return [task launchAndReturnError:NULL] ? task : nil;
}

static long lost;
long VQKetabLost(void) { @synchronized([KetabLine class]) { return lost; } }

// Predict, in the helper. Call it with the lock held.
static NSData *Ask(NSData *picture, int32_t used, int32_t stride, int32_t *steps, int32_t *classes) {
    static NSTask *helper;
    static int row;        // lines lost in a row
    static double rest;    // no more tries before this time
    static int running;    // the helper's mode
    if (running != mode) {
        if (helper.running) kill(helper.processIdentifier, SIGKILL);
        helper = nil;
        row = 0;
        rest = 0;
        running = mode;
    }
    if (Now() < rest) { lost++; return nil; }
    Outcome o = Died;
    for (int try = 0; try < TRIES && o == Died; try++) {
        if (!helper && !(helper = Start())) break;
        int in = [helper.standardInput fileHandleForWriting].fileDescriptor, out = [helper.standardOutput fileHandleForReading].fileDescriptor;
        double until = Now() + WAIT;
        int32_t q[2] = { used, stride }, size[2];
        NSMutableData *d = nil;
        o = Move(in, q, sizeof q, YES, until);
        if (o == Done) o = Move(in, (void *)picture.bytes, picture.length, YES, until);
        if (o == Done) o = Move(out, size, sizeof size, NO, until);
        if (o == Done && (size[0] < 0 || size[0] > 1600 || size[1] < 0 || size[1] > 10000)) o = Died;
        if (o == Done) {
            d = [NSMutableData dataWithLength:(NSUInteger)size[0] * (NSUInteger)size[1] * sizeof(float)];
            o = Move(out, d.mutableBytes, d.length, NO, until);
        }
        if (o == Done) {
            row = 0;
            *steps = size[0];
            *classes = size[1];
            return size[0] ? d : nil;
        }
        if (helper.running) kill(helper.processIdentifier, SIGKILL);
        helper = nil;
    }
    lost++;
    if (++row >= LOST || o == Stuck) { row = 0; rest = Now() + REST; }
    return nil;
}

static KetabLine *Read(const uint8_t *gray, int w, int h, const double tl[2], const double tr[2], const double bl[2]) {
    Shape s;
    NSMutableData *columns = [NSMutableData data];
    NSArray<NSString *> *alphabet = Alphabet();
    NSData *picture = alphabet.count ? Prepare(gray, w, h, tl, tr, bl, &s, columns) : nil;
    if (!picture) return nil;
    int used = s.used, length = s.length;
    int32_t steps = 0, classes = 0;
    NSData *p = Ask(picture, used, s.stride, &steps, &classes);
    if (!p || classes != (int32_t)alphabet.count + 1) return nil;

    // One column of probabilities per 4 pixels; class 0 is "nothing new here".
    const float *log = p.bytes;
    NSMutableData *letters = [NSMutableData data];
    double sum = 0;
    int last = 0;
    for (long t = 0; t < steps; t++) {
        const float *q = log + t * classes;
        int best = 0;
        for (int c = 1; c < classes; c++) if (q[c] > q[best]) best = c;
        float conf = expf(q[best]);
        if (!isfinite(conf)) return nil;
        if (best && best != last) {
            VQLetter l = { [alphabet[(NSUInteger)best - 1] characterAtIndex:0], conf, (float)((t + .5) * 4 * length / used) };
            [letters appendBytes:&l length:sizeof l];
        } else if (best) {
            VQLetter *l = (VQLetter *)letters.mutableBytes + letters.length / sizeof(VQLetter) - 1;
            l->conf = MAX(l->conf, conf);
        }
        last = best;
    }
    long n = (long)(letters.length / sizeof(VQLetter));
    if (!n) return nil;
    VQLetter *l = letters.mutableBytes;
    for (long i = 0; i < n; i++) sum += l[i].conf;
    vq_reading_letters(l, n);
    return [[KetabLine alloc] initWithLetters:letters confidence:sum / n cut:s.cut columns:columns width:length band:s.band];
}

KetabLine *VQKetabRead(const uint8_t *gray, int w, int h, const double tl[2], const double tr[2], const double bl[2]) {
    @synchronized([KetabLine class]) { return Read(gray, w, h, tl, tr, bl); }   // one line at a time
}

#pragma mark - Does it work here?

// Reads a line it has drawn itself: graphics processors differ, and a wrong one gives nonsense.
static double SelfTest(void) {
    NSString *truth = @"پژوهش و چاپ گزارش ۱۳۴۵";
    enum { W = 900, H = 120 };
    NSMutableData *d = [NSMutableData dataWithLength:W * H];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(d.mutableBytes, W, H, 8, W, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!c) return 0;
    CGContextSetGrayFillColor(c, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, W, H));
    CGContextSetGrayFillColor(c, 0, 1);
    CTFontRef font = CTFontCreateWithName(CFSTR("Geeza Pro"), 56, NULL);
    NSDictionary *attributes = @{ (__bridge id)kCTFontAttributeName : (__bridge id)font };
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:truth attributes:attributes]);
    double width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CGContextSetTextPosition(c, 40, 45);
    CTLineDraw(line, c);
    CFRelease(line);
    CFRelease(font);
    CGContextRelease(c);
    double tl[2] = { 35, 15 }, tr[2] = { 45 + width, 15 }, bl[2] = { 35, 105 };
    KetabLine *read = VQKetabRead(d.bytes, W, H, tl, tr, bl);
    long n = (long)(read.letters.length / sizeof(VQLetter));
    NSMutableData *a = [NSMutableData data];
    for (long i = 0; i < n; i++) [a appendBytes:&((const VQLetter *)read.letters.bytes)[i].c length:4];
    NSData *b = [truth dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    return vq_agreement(a.bytes, n, b.bytes, (long)b.length / 4);
}

int VQKetabFindMode(void (^report)(NSString *)) {
    int found = -1;
    loud = report != nil;
    for (int m = 0; m < MODES && (found < 0 || report); m++) {
        @synchronized([KetabLine class]) { mode = m; }
        double t = Now(), same = SelfTest();
        if (report) report([NSString stringWithFormat:@"%@: %.0f%% of the test line right, %.1f s", ModeNames[m], 100 * same, Now() - t]);
        if (found < 0 && same > .85) found = m;
    }
    @synchronized([KetabLine class]) { mode = MAX(found, 0); }
    return found;
}

static NSString *reason = @"not tested yet";

static BOOL Test(void) {
    if (@available(macOS 13.0, *)) {} else { reason = @"needs macOS 13 or later"; return NO; }
    if (!ModelURL(widths[0]) || !Alphabet().count) { reason = @"the model is not in this copy of Soragh"; return NO; }
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    // One result per macOS, Soragh and graphics processor.
    NSDictionary *file = [[NSFileManager defaultManager] attributesOfItemAtPath:[NSBundle mainBundle].executablePath error:NULL];
    NSString *key = [NSString stringWithFormat:@"%@ | %.0f | %@", [NSProcessInfo processInfo].operatingSystemVersionString,
                     file.fileModificationDate.timeIntervalSince1970, gpu.name ?: @"-"];
    NSDictionary *known = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"KetabTest"];
    NSNumber *works = [known[@"on"] isEqual:key] ? known[@"works"] : nil;
    // The model may fail now and then where it works a moment later: a failure counts for a day only.
    NSDate *when = [known[@"when"] isKindOfClass:[NSDate class]] ? known[@"when"] : [NSDate distantPast];
    if (![works isKindOfClass:[NSNumber class]] || (!works.boolValue && fabs(when.timeIntervalSinceNow) > 86400)) {
        int m = VQKetabFindMode(nil);
        works = @(m >= 0);
        known = @{ @"on" : key, @"works" : works, @"mode" : @(MAX(m, 0)), @"when" : [NSDate date] };
        [[NSUserDefaults standardUserDefaults] setObject:known forKey:@"KetabTest"];
    }
    int m = [known[@"mode"] isKindOfClass:[NSNumber class]] ? [known[@"mode"] intValue] : 0;
    @synchronized([KetabLine class]) { mode = m >= 0 && m < MODES ? m : 0; }
    reason = works.boolValue ? [NSString stringWithFormat:@"works, on %@ (%@)", ModeNames[mode], gpu.name ?: @"-"] : @"failed its test on this Mac, so it is not used";
    return works.boolValue;
}

BOOL VQKetabWorks(void) {
    static BOOL works;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ works = Test(); });
    return works;
}
NSString *VQKetabStatus(void) { VQKetabWorks(); return reason; }
