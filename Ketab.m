// Author: Yousef Alami - https://github.com/yousefalami
#import "Ketab.h"
#import <Cocoa/Cocoa.h>
#import <CoreML/CoreML.h>
#import <CoreText/CoreText.h>
#import <Metal/Metal.h>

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

static NSURL *ModelURL(void) { return [[NSBundle mainBundle] URLForResource:@"Ketab" withExtension:@"mlmodelc"]; }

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

static MLModel *Model(void) {
    static MLModel *model;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(macOS 13.0, *)) {
            if (!ModelURL() || !Alphabet().count) return;
            MLModelConfiguration *c = [[MLModelConfiguration alloc] init];
            // On an Intel Mac with macOS 26 the CPU-only mode of Core ML crashes with this model.
            c.computeUnits = MLComputeUnitsCPUAndGPU;
            model = [MLModel modelWithContentsOfURL:ModelURL() configuration:c error:NULL];
        }
    });
    return model;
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

    static const int widths[] = { 128, 256, 384, 512, 768, 1024, 1280, 1600 };   // the ones the model accepts
    int rows = MIN(cut.h, s->band[1] + margin) - MAX(0, s->band[0] - margin), need = (int)lround(s->length * (double)ROWS / rows);
    s->stride = 1600;
    for (int i = 7; i >= 0; i--) if (widths[i] >= need) s->stride = widths[i];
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

static KetabLine *Read(const uint8_t *gray, int w, int h, const double tl[2], const double tr[2], const double bl[2]) {
    MLModel *model = Model();
    Shape s;
    NSMutableData *columns = [NSMutableData data];
    NSData *picture = model ? Prepare(gray, w, h, tl, tr, bl, &s, columns) : nil;
    if (!picture) return nil;
    int used = s.used, length = s.length;
    MLMultiArray *image = [[MLMultiArray alloc] initWithShape:@[ @1, @1, @(ROWS), @(s.stride) ] dataType:MLMultiArrayDataTypeFloat32 error:NULL];
    MLMultiArray *width = [[MLMultiArray alloc] initWithShape:@[ @1 ]
                                                     dataType:model.modelDescription.inputDescriptionsByName[@"widths"].multiArrayConstraint.dataType error:NULL];
    if (!image || !width) return nil;
    memcpy(image.dataPointer, picture.bytes, picture.length);
    width[0] = @(used);
    NSDictionary *input = @{ @"image" : image, @"widths" : width };
    id<MLFeatureProvider> result = [model predictionFromFeatures:[[MLDictionaryFeatureProvider alloc] initWithDictionary:input error:NULL] error:NULL];
    MLMultiArray *p = [result featureValueForName:@"logprobs"].multiArrayValue;
    NSArray<NSString *> *alphabet = Alphabet();
    if (p.shape.count != 3 || p.dataType != MLMultiArrayDataTypeFloat32 || p.shape[2].unsignedIntegerValue != alphabet.count + 1) return nil;

    // One column of probabilities per 4 pixels; class 0 is "nothing new here".
    long steps = MIN((used + 3) / 4, p.shape[1].longValue), across = p.strides[1].longValue, next = p.strides[2].longValue;
    const float *log = p.dataPointer;
    NSMutableData *letters = [NSMutableData data];
    double sum = 0;
    int last = 0;
    for (long t = 0; t < steps; t++) {
        const float *q = log + t * across;
        int best = 0;
        for (int c = 1; c <= (int)alphabet.count; c++) if (q[c * next] > q[best * next]) best = c;
        float conf = expf(q[best * next]);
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
    @synchronized([KetabLine class]) { return Read(gray, w, h, tl, tr, bl); }   // a model reads one thing at a time
}

#pragma mark - Does it work here?

// Reads a line it has drawn itself: graphics processors differ, and a wrong one gives nonsense.
BOOL VQKetabSelfTest(void) {
    NSString *truth = @"پژوهش و چاپ گزارش ۱۳۴۵";
    enum { W = 900, H = 120 };
    NSMutableData *d = [NSMutableData dataWithLength:W * H];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(d.mutableBytes, W, H, 8, W, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!c) return NO;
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
    return vq_agreement(a.bytes, n, b.bytes, (long)b.length / 4) > .85;
}

static NSString *reason = @"not tested yet";

static BOOL Test(void) {
    if (@available(macOS 13.0, *)) {} else { reason = @"needs macOS 13 or later"; return NO; }
    if (!ModelURL() || !Alphabet().count) { reason = @"the model is not in this copy of Soragh"; return NO; }
    id<MTLDevice> gpu = MTLCreateSystemDefaultDevice();
    if (!gpu) { reason = @"needs a graphics processor"; return NO; }
    // One result per macOS, Soragh and graphics processor.
    NSDictionary *file = [[NSFileManager defaultManager] attributesOfItemAtPath:[NSBundle mainBundle].executablePath error:NULL];
    NSString *key = [NSString stringWithFormat:@"%@ | %.0f | %@", [NSProcessInfo processInfo].operatingSystemVersionString,
                     file.fileModificationDate.timeIntervalSince1970, gpu.name];
    NSDictionary *known = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"KetabTest"];
    NSNumber *works = [known[@"on"] isEqual:key] ? known[@"works"] : nil;
    if (![works isKindOfClass:[NSNumber class]]) {
        // In a process of its own: where Core ML crashes, Soragh must not.
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSBundle mainBundle].executableURL;
        task.arguments = @[ @"--ketab-test" ];
        task.standardOutput = task.standardError = [NSFileHandle fileHandleWithNullDevice];
        dispatch_semaphore_t finished = dispatch_semaphore_create(0);
        task.terminationHandler = ^(NSTask *t) { dispatch_semaphore_signal(finished); };
        if (![task launchAndReturnError:NULL]) { reason = @"the test did not start"; return NO; }
        if (dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC))) {
            [task terminate];
            reason = @"the test took too long";
            return NO;
        }
        works = @(task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0);
        [[NSUserDefaults standardUserDefaults] setObject:@{ @"on" : key, @"works" : works } forKey:@"KetabTest"];
    }
    reason = works.boolValue ? [@"works, on " stringByAppendingString:gpu.name] : @"failed its test on this Mac, so it is not used";
    return works.boolValue;
}

BOOL VQKetabWorks(void) {
    static BOOL works;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ works = Test(); });
    return works;
}
NSString *VQKetabStatus(void) { VQKetabWorks(); return reason; }
