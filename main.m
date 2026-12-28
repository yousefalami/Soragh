// Soragh - a small PDF reader for Persian/Arabic books on Intel (and Apple Silicon) Macs.
// Author: Yousef Alami - https://github.com/yousefalami
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#import <CommonCrypto/CommonDigest.h>
#import "OCR.h"
#import "Ketab.h"
#import "Update.h"

#pragma mark - Helpers

static NSString *Ask(NSString *title, NSString *info, NSString *value, BOOL secret) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = title;
    a.informativeText = info ?: @"";
    [a addButtonWithTitle:@"OK"];
    [a addButtonWithTitle:@"Cancel"];
    NSRect r = NSMakeRect(0, 0, 280, 24);
    NSTextField *f = secret ? [[NSSecureTextField alloc] initWithFrame:r] : [[NSTextField alloc] initWithFrame:r];
    f.stringValue = value ?: @"";
    a.accessoryView = f;
    [a layout];
    a.window.initialFirstResponder = f;
    return [a runModal] == NSAlertFirstButtonReturn ? f.stringValue : nil;
}

static void Tell(NSString *title, NSString *info) {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = title;
    a.informativeText = info ?: @"";
    [a runModal];
}

static NSDate *ModDate(NSURL *url) {
    return [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:NULL].fileModificationDate;
}

// Also true through links, or when only the case of the name differs.
static BOOL SameFile(NSURL *a, NSURL *b) {
    id x = nil, y = nil;
    [a.URLByResolvingSymlinksInPath getResourceValue:&x forKey:NSURLFileResourceIdentifierKey error:NULL];
    [b.URLByResolvingSymlinksInPath getResourceValue:&y forKey:NSURLFileResourceIdentifierKey error:NULL];
    return x && [x isEqual:y];
}

// Names a PDF after what is in it, so that it is known again under another name or in another folder. A big file is
// not read whole: its size and 16 pieces from the first to the last byte tell two books apart. nil when it can't be read.
static NSString *FileID(NSURL *url) {
    NSFileHandle *f = [NSFileHandle fileHandleForReadingFromURL:url error:NULL];
    if (!f) return nil;
    const uint64_t piece = 65536, pieces = 16;
    uint64_t size = 0;
    CC_SHA256_CTX c;
    CC_SHA256_Init(&c);
    @try {
        size = [f seekToEndOfFile];
        CC_SHA256_Update(&c, &size, sizeof size);
        for (uint64_t i = 0; i < pieces; i++) {
            uint64_t at = size <= piece * pieces ? i * piece : (size - piece) / (pieces - 1) * i;
            if (i == pieces - 1 && size > piece) at = MAX(at, size - piece);
            if (at >= size) break;
            [f seekToFileOffset:at];
            NSData *d = [f readDataOfLength:piece];
            CC_SHA256_Update(&c, d.bytes, (CC_LONG)d.length);
        }
    } @catch (NSException *e) { return nil; }
    uint8_t h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(h, &c);
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < 16; i++) [s appendFormat:@"%02x", h[i]];
    return s;
}

// What Soragh remembers about single PDFs: LastPage, Bookmarks, Turns, Views. Kept under the file's contents, and under
// its path too, for a PDF that another app changed.
static id Kept(NSString *what, NSURL *url, NSString *fileID) {
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:what];
    return (fileID ? all[fileID] : nil) ?: all[url.path];
}
static void Keep(NSString *what, NSURL *url, NSString *fileID, id value) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *all = [([d dictionaryForKey:what] ?: @{}) mutableCopy];
    if (fileID) all[fileID] = value;
    all[url.path] = value;
    [d setObject:all forKey:what];
}

// Everything the reader can change about Soragh itself. "Restore Default Settings" deletes these and nothing else.
static NSArray<NSString *> *SettingKeys(void) {
    return @[ @"TwoPages", @"RightToLeft", @"CoverAlone", @"HideSide", @"SideTab", @"SideWidth", @"WindowSize", @"Views",
              @"SearchMode", @"SearchWhole", @"SearchSimilar", @"SearchAll", @"OCRManual", @"OCREngine", @"OCRNoCorrection",
              @"OCRLanguages", @"TesseractLanguages", @"UpdateManual" ];
}
static CGFloat SideWidth(void) {
    double w = [[NSUserDefaults standardUserDefaults] doubleForKey:@"SideWidth"];
    return w > 0 ? MIN(MAX(w, 200), 420) : 260;
}
static NSSize WindowSize(void) {
    NSString *kept = [[NSUserDefaults standardUserDefaults] stringForKey:@"WindowSize"];
    NSSize z = kept ? NSSizeFromString(kept) : NSZeroSize, room = [NSScreen mainScreen].visibleFrame.size;
    if (!(z.width >= 600 && z.height >= 400)) z = NSMakeSize(1100, 800);
    return room.width >= 600 ? NSMakeSize(MIN(z.width, room.width), MIN(z.height, room.height - 28)) : z;   // 28: the title
}

// Folded text of one page: code points plus the UTF-16 range each one came from.
@interface Folded : NSObject {
@public
    NSMutableData *cps, *starts, *ends;
}
- (long)count;
- (instancetype)initWithString:(NSString *)s;
- (void)loosen;   // Persian letters to the Arabic ones an Arabic-only OCR model reads instead
@end

@implementation Folded
- (long)count { return (long)(cps.length / sizeof(uint32_t)); }
- (void)loosen {
    uint32_t *c = cps.mutableBytes;
    for (long i = 0, n = [self count]; i < n; i++) c[i] = vq_loose(c[i]);
}

- (void)add:(uint32_t)c from:(uint32_t)a to:(uint32_t)b {
    c = vq_fold(c);
    if (!c) return;
    long n = [self count];
    if (c == ' ' && (n == 0 || ((const uint32_t *)cps.bytes)[n - 1] == ' ')) return;
    [cps appendBytes:&c length:sizeof c];
    [starts appendBytes:&a length:sizeof a];
    [ends appendBytes:&b length:sizeof b];
}

static uint32_t CodePoint(NSString *s, NSUInteger i, uint32_t *len) {
    unichar h = [s characterAtIndex:i];
    *len = 1;
    if (CFStringIsSurrogateHighCharacter(h) && i + 1 < s.length) {
        unichar l = [s characterAtIndex:i + 1];
        if (CFStringIsSurrogateLowCharacter(l)) {
            *len = 2;
            return CFStringGetLongCharacterForSurrogatePair(h, l);
        }
    }
    return h;
}

- (instancetype)initWithString:(NSString *)s {
    if ((self = [super init])) {
        cps = [NSMutableData data];
        starts = [NSMutableData data];
        ends = [NSMutableData data];
        uint32_t len = 1;
        for (NSUInteger i = 0; i < s.length; i += len) {
            uint32_t c = CodePoint(s, i, &len), a = (uint32_t)i, b = (uint32_t)i + len;
            if (c < 0x80) {
                [self add:(c >= 'A' && c <= 'Z') ? c + 32 : c from:a to:b];
            } else if (c >= 0x0600 && c <= 0x06FF) {
                [self add:c from:a to:b];
            } else {
                // Presentation forms, ligatures, accents, full-width letters...
                NSString *p = [s substringWithRange:NSMakeRange(i, len)].precomposedStringWithCompatibilityMapping;
                p = [p stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch
                                           locale:nil];
                uint32_t l2 = 1;
                for (NSUInteger k = 0; k < p.length; k += l2) [self add:CodePoint(p, k, &l2) from:a to:b];
            }
        }
        if ([self count] && ((const uint32_t *)cps.bytes)[[self count] - 1] == ' ') {
            cps.length -= sizeof(uint32_t);
            starts.length -= sizeof(uint32_t);
            ends.length -= sizeof(uint32_t);
        }
    }
    return self;
}
@end

@class DocController;

@interface Hit : NSObject
@property (weak) DocController *owner;
@property NSInteger page;
@property NSRange range;
@property BOOL ocr;   // range is in the recognized text, not in the PDF's own
@property (copy) NSArray<NSValue *> *parts;   // the words that were found, same text as range
@property (copy) NSString *text;              // what stands around it
@property (copy) NSArray<NSValue *> *marks;   // parts, in text
@end
@implementation Hit
@end

typedef NS_ENUM(NSInteger, SearchMode) { SearchPhrase, SearchNear, SearchPage, SearchAny };   // order of the menu

@interface Query : NSObject {
@public
    SearchMode mode;
    BOOL whole, similar;
    // The words to look for. OCR writes a space, or nothing, where the page has a half-space, so there half-spaces count
    // as spaces. An Arabic-only model has no pe, che, zhe and gaf.
    NSArray<Folded *> *terms, *ocrTerms, *arabicTerms;
}
- (instancetype)initWithString:(NSString *)s mode:(SearchMode)m whole:(BOOL)w similar:(BOOL)l;   // nil without a letter
@end
@implementation Query
- (instancetype)initWithString:(NSString *)s mode:(SearchMode)m whole:(BOOL)w similar:(BOOL)l {
    if (!(self = [super init])) return nil;
    mode = m;
    whole = w;
    similar = l;
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    if (mode == SearchPhrase) {
        [words addObject:s];
    } else {   // "several words" in quotation marks stay together
        NSArray *pieces = [s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"\u201C\u201D\u201E\u00AB\u00BB"]];
        for (NSUInteger i = 0; i < pieces.count; i++) {
            if (i % 2) [words addObject:pieces[i]];
            else [words addObjectsFromArray:[pieces[i] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
        }
    }
    NSMutableArray *a = [NSMutableArray array], *b = [NSMutableArray array], *c = [NSMutableArray array];
    NSMutableSet<NSData *> *seen = [NSMutableSet set];
    for (NSString *word in words) {
        Folded *f = [[Folded alloc] initWithString:word];
        if (![f count] || a.count == 32 || [seen containsObject:f->cps]) continue;
        [seen addObject:f->cps];
        [a addObject:f];
        NSString *spaced = [word stringByReplacingOccurrencesOfString:@"\u200C" withString:@" "];
        [b addObject:[[Folded alloc] initWithString:spaced]];
        [c addObject:[[Folded alloc] initWithString:spaced]];
        if (similar) [c.lastObject loosen];   // vq_find_loose wants the Persian letters
    }
    terms = a;
    ocrTerms = b;
    arabicTerms = c;
    return a.count ? self : nil;
}
@end

typedef struct { double l, r, t, b; int ok; } Margins;

static int CompareDoubles(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

// A cautious common margin: small enough that most sampled pages keep all their text.
static double CommonMargin(double *v, int n) {
    qsort(v, (size_t)n, sizeof *v, CompareDoubles);
    double m = v[n * 15 / 100] - 0.02;
    return m > 0 ? m : 0;
}

@interface CancelToken : NSObject
@property (atomic) BOOL cancelled;
@end
@implementation CancelToken
@end

#pragma mark - Background reading

static BOOL IsWordChar(uint32_t c) {
    return CFCharacterSetIsLongCharacterMember(CFCharacterSetGetPredefined(kCFCharacterSetAlphaNumeric), c);
}

static BOOL PageMargins(PDFPage *page, Margins *out) {
    if (!page || page.rotation % 360) return NO;
    NSRect r = [page boundsForBox:kPDFDisplayBoxCropBox];
    if (r.size.width < 1 || r.size.height < 1) return NO;
    int w = 300, h = (int)lround(r.size.height * w / r.size.width);
    if (h < 16 || h > 3000) return NO;
    NSMutableData *buf = [NSMutableData dataWithLength:(NSUInteger)(w * h)];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(buf.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    if (!c) return NO;
    CGContextSetGrayFillColor(c, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGContextScaleCTM(c, w / r.size.width, h / r.size.height);
    [page drawWithBox:kPDFDisplayBoxCropBox toContext:c];
    CGContextRelease(c);
    int b[4];
    if (!vq_content_box(buf.bytes, w, h, b)) return NO;
    *out = (Margins){ b[0] / (double)w, (w - b[2]) / (double)w, b[1] / (double)h, (h - b[3]) / (double)h, 1 };
    return YES;
}

static Margins Combine(const Margins *m, int n) {
    Margins r = {0, 0, 0, 0, 0};
    if (!n) return r;
    double v[20];
    for (int i = 0; i < n; i++) v[i] = m[i].l;
    r.l = CommonMargin(v, n);
    for (int i = 0; i < n; i++) v[i] = m[i].r;
    r.r = CommonMargin(v, n);
    for (int i = 0; i < n; i++) v[i] = m[i].t;
    r.t = CommonMargin(v, n);
    for (int i = 0; i < n; i++) v[i] = m[i].b;
    r.b = CommonMargin(v, n);
    r.ok = 1;
    return r;
}

// Reads text and margins off the main thread, with its own PDFDocument so it never
// touches the one on screen. It holds no window or view, so it can be released anywhere.
@interface PageReader : NSObject
- (instancetype)initWithURL:(NSURL *)url password:(NSString *)password;
// On one page, or on all when page is -1. unread: pages without text that OCR has not read yet.
- (void)find:(Query *)query page:(NSInteger)page token:(CancelToken *)token
        done:(void (^)(NSArray<Hit *> *hits, NSIndexSet *unread))done;
- (void)margins:(void (^)(Margins even, Margins odd))done;

// OCR. Results are kept on disk, so a page is only ever read once. The text of a PDF that
// needed a password stays in memory only, because the saved files are not encrypted.
- (void)loadSaved:(void (^)(NSDictionary<NSNumber *, OCRPage *> *pages))done;
// Without `force`, a page that already has text is left alone and `result` is nil with no error.
- (void)recognize:(NSInteger)page engine:(OCREngine)engine force:(BOOL)force token:(CancelToken *)token
             done:(void (^)(OCRPage *result, NSError *error))done;
- (void)exportSearchable:(NSURL *)url done:(void (^)(BOOL ok))done;
- (void)exportText:(NSURL *)url done:(void (^)(BOOL ok))done;
- (void)fileWasSaved;   // same pages, new contents: keep the saved OCR
- (void)fileWasCopied:(NSURL *)copy;   // the same for a copy with annotations
- (void)forgetOCR;      // deletes this document's saved text
@end

static const NSUInteger MostHits = 5000;
static const long NearWords = 12;   // "close together": within so many words

static NSArray<Hit *> *FindOnPage(Query *q, Folded *f, NSString *s, NSInteger page, BOOL ocr, BOOL arabic) {
    long n = [f count];
    const uint32_t *t = f->cps.bytes, *a = f->starts.bytes, *b = f->ends.bytes;
    NSArray<Folded *> *terms = arabic ? q->arabicTerms : ocr ? q->ocrTerms : q->terms;
    NSMutableData *found = [NSMutableData data];
    for (NSUInteger k = 0; k < terms.count; k++) {
        const uint32_t *w = terms[k]->cps.bytes;
        long m = [terms[k] count], before = (long)found.length;
        for (long p = -1, e = 0;;) {
            if (q->similar) p = vq_find_similar(t, n, w, m, p + 1, &e);
            else if (arabic) p = vq_find_loose(t, n, w, m, p + 1, &e);
            else if (ocr) p = vq_find_spaced(t, n, w, m, p + 1, &e);
            else if ((p = vq_find(t, n, w, m, p + 1)) >= 0) e = p + m;
            if (p < 0) break;
            if (q->whole && ((p > 0 && IsWordChar(t[p - 1])) || (e < n && IsWordChar(t[e])))) continue;
            VQPlace place = { p, e, (int)k };
            [found appendBytes:&place length:sizeof place];
        }
        if ((long)found.length == before && q->mode != SearchAny) return @[];
    }
    VQPlace *place = found.mutableBytes;
    long count = (long)(found.length / sizeof *place);
    if (!count) return @[];

    NSMutableArray<Hit *> *hits = [NSMutableArray array];
    // One result from places x to y. It stands from the first letter to the last, or only at the first place.
    void (^add)(long, long, BOOL) = ^(long x, long y, BOOL all) {
        long p = place[x].from, e = place[x].to;
        for (long k = x; all && k <= y; k++) e = MAX(e, place[k].to);
        long from = p > 25 ? p - 25 : 0, to = e + 40 < n ? e + 40 : n;
        if (from) while (from < p && t[from - 1] != ' ') from++;   // whole words only
        if (to < n) while (to > e && t[to] != ' ') to--;
        NSRange around = NSMakeRange(a[from], b[to - 1] - a[from]);
        NSMutableArray *parts = [NSMutableArray array], *marks = [NSMutableArray array];
        for (long k = x; k <= y; k++) {
            NSRange r = NSMakeRange(a[place[k].from], b[place[k].to - 1] - a[place[k].from]);
            [parts addObject:[NSValue valueWithRange:r]];
            if (place[k].from >= from && place[k].to <= to) [marks addObject:[NSValue valueWithRange:NSMakeRange(r.location - around.location, r.length)]];
        }
        Hit *h = [[Hit alloc] init];
        h.page = page;
        h.ocr = ocr;
        h.range = NSMakeRange(a[p], b[e - 1] - a[p]);
        h.parts = parts;
        h.marks = marks;
        h.text = [[[s substringWithRange:around] componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
        [hits addObject:h];
    };
    NSMutableData *room = [NSMutableData dataWithLength:(NSUInteger)count * 2 * sizeof(long)];
    long (*passage)[2] = room.mutableBytes;
    long passages = vq_near(t, n, place, count, (int)terms.count, q->mode == SearchNear ? NearWords : LONG_MAX, passage, count);   // also sorts
    if (q->mode == SearchNear) {
        for (long k = 0; k < passages; k++) add(passage[k][0], passage[k][1], YES);
    } else if (q->mode == SearchPage) {
        add(0, count - 1, NO);
    } else {
        long end = 0;
        for (long k = 0; k < count; k++) {   // a word inside another one that was found is no result of its own
            if (k && place[k].to <= end) continue;
            add(k, k, YES);
            end = place[k].to;
        }
    }
    return hits;
}

@implementation PageReader {
    NSURL *_url;
    NSString *_password;
    dispatch_queue_t _queue;          // owns the ivars below
    PDFDocument *_textDoc;
    NSMutableDictionary<NSNumber *, Folded *> *_text;
    NSMutableDictionary<NSNumber *, OCRPage *> *_ocr;
    NSMutableDictionary<NSNumber *, NSNumber *> *_hasText;   // answers of hasText:
    NSURL *_store;                    // folder with one file per recognized page
}
- (instancetype)initWithURL:(NSURL *)url password:(NSString *)password {
    if ((self = [super init])) {
        _url = url;
        _password = password;
        _queue = dispatch_queue_create("soragh.reader", DISPATCH_QUEUE_SERIAL);
        _text = [NSMutableDictionary dictionary];
        _ocr = [NSMutableDictionary dictionary];
        _hasText = [NSMutableDictionary dictionary];
        _store = [self storeURL];
    }
    return self;
}

static NSURL *StoreFolder(NSString *name) {
    NSURL *base = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask appropriateForURL:nil create:YES error:NULL];
    return [base URLByAppendingPathComponent:[@"Soragh/OCR/" stringByAppendingString:name]];
}
// Named after what is in the file, so a changed file never gets old text and a moved one keeps its own.
- (NSURL *)storeURL { return StoreFolder(FileID(_url) ?: [self oldName]); }
// Until 0.3.4 the name came from the file's path, size and date.
- (NSString *)oldName {
    NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:_url.path error:NULL];
    NSString *id_ = [NSString stringWithFormat:@"%@|%llu|%.3f", _url.path, a.fileSize, a.fileModificationDate.timeIntervalSince1970];
    uint64_t hash = 14695981039346656037ULL;
    for (const char *c = id_.UTF8String; *c; c++) hash = (hash ^ (uint8_t)*c) * 1099511628211ULL;
    return [NSString stringWithFormat:@"%016llx", hash];
}
- (void)fileWasSaved {
    dispatch_async(_queue, ^{
        NSURL *now = [self storeURL];
        if ([now isEqual:self->_store]) return;
        [[NSFileManager defaultManager] moveItemAtURL:self->_store toURL:now error:NULL];
        self->_store = now;
    });
}
- (void)fileWasCopied:(NSURL *)copy {
    dispatch_async(_queue, ^{
        NSString *name = FileID(copy);
        if (name) [[NSFileManager defaultManager] copyItemAtURL:self->_store toURL:StoreFolder(name) error:NULL];
    });
}
- (void)forgetOCR {
    dispatch_async(_queue, ^{
        [self->_ocr removeAllObjects];
        [self->_text removeAllObjects];
        [[NSFileManager defaultManager] removeItemAtURL:self->_store error:NULL];
    });
}
- (void)loadSaved:(void (^)(NSDictionary<NSNumber *, OCRPage *> *))done {
    dispatch_async(_queue, ^{
        NSURL *old = StoreFolder([self oldName]);
        if (![old isEqual:self->_store]) [[NSFileManager defaultManager] moveItemAtURL:old toURL:self->_store error:NULL];   // not over newer text
        for (NSURL *f in [[NSFileManager defaultManager] contentsOfDirectoryAtURL:self->_store includingPropertiesForKeys:nil options:0 error:NULL]) {
            if (![f.pathExtension isEqualToString:@"plist"]) continue;
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:f error:NULL];
            OCRPage *o = d ? [[OCRPage alloc] initWithPlist:d] : nil;
            if (o) self->_ocr[@(f.lastPathComponent.integerValue)] = o;
        }
        NSDictionary *copy = [self->_ocr copy];
        dispatch_async(dispatch_get_main_queue(), ^{ done(copy); });
    });
}
- (void)recognize:(NSInteger)n engine:(OCREngine)engine force:(BOOL)force token:(CancelToken *)token
             done:(void (^)(OCRPage *, NSError *))done {
    dispatch_async(_queue, ^{
        OCRPage *o = nil;
        NSError *e = nil;
        @autoreleasepool {
            PDFPage *page = [[self textDocument] pageAtIndex:(NSUInteger)n];
            if (!force) o = self->_ocr[@(n)];   // read in the meantime
            BOOL fresh = !o;
            long lost = VQKetabLost();
            if (fresh && page && !token.cancelled && (force || ![self hasText:n])) {
                NSError *problem = nil;
                o = VQRecognize(page, engine, &problem);
                e = problem;
            }
            if (o && fresh) {
                self->_ocr[@(n)] = o;
                self->_text[@(n)] = nil;
            }
            if (o && fresh && !self->_password && lost == VQKetabLost()) {   // where Ketab failed, read again next time
                [[NSFileManager defaultManager] createDirectoryAtURL:self->_store withIntermediateDirectories:YES attributes:nil error:NULL];
                [[o plist] writeToURL:[self->_store URLByAppendingPathComponent:[NSString stringWithFormat:@"%ld.plist", (long)n]] error:NULL];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(o, e); });
    });
}
// Call on _queue only. A few stray characters (a scanner app's stamp) don't count as text, and neither does what
// two pages near this one say too: web sites print their address on every page of a scanned book.
- (BOOL)hasText:(NSInteger)n {
    if (!_hasText[@(n)]) _hasText[@(n)] = @([self findText:n]);
    return _hasText[@(n)].boolValue;
}
- (BOOL)findText:(NSInteger)n {
    PDFDocument *doc = [self textDocument];
    NSData *(^points)(NSInteger) = ^NSData *(NSInteger i) {
        return [[doc pageAtIndex:(NSUInteger)i].string dataUsingEncoding:NSUTF32LittleEndianStringEncoding] ?: [NSData data];
    };
    NSData *page = points(n);
    long letters = (long)(page.length / 4), own = vq_own_text(page.bytes, letters, NULL, NULL, 0, 1);
    if (own < 30 || own >= 400) return own >= 30;   // no stamp is that long
    NSMutableArray<NSData *> *texts __attribute__((objc_precise_lifetime)) = [NSMutableArray array];
    const uint32_t *near[4];
    long length[4];
    int pages = 0;
    for (NSInteger i = MAX(0, n - 2); i <= n + 2 && i < (NSInteger)doc.pageCount; i++) {
        if (i == n) continue;
        [texts addObject:points(i)];
        near[pages] = texts.lastObject.bytes;
        length[pages++] = (long)(texts.lastObject.length / 4);
    }
    // Twice, because a title may well be on two pages in a row.
    return vq_own_text(page.bytes, letters, near, length, pages, pages > 1 ? 2 : 1) >= 30;
}
- (void)exportSearchable:(NSURL *)url done:(void (^)(BOOL))done {
    dispatch_async(_queue, ^{
        PDFDocument *doc = [self textDocument];
        BOOL ok = doc && VQWriteSearchable(doc, url, ^OCRPage *(NSInteger i) { return self->_ocr[@(i)]; });
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok); });
    });
}
- (void)exportText:(NSURL *)url done:(void (^)(BOOL))done {
    dispatch_async(_queue, ^{
        PDFDocument *doc = [self textDocument];
        NSMutableString *s = [NSMutableString string];
        for (NSInteger i = 0; i < (NSInteger)doc.pageCount; i++) @autoreleasepool {
            NSString *t = self->_ocr[@(i)].text ?: [doc pageAtIndex:(NSUInteger)i].string ?: @"";
            [s appendFormat:@"--- %ld ---\n%@\n\n", (long)i + 1, t];
        }
        BOOL ok = [s writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{ done(ok); });
    });
}

// Call on _queue only.
- (PDFDocument *)textDocument {
    if (!_textDoc) {
        NSData *d = [NSData dataWithContentsOfURL:_url options:NSDataReadingMappedIfSafe error:NULL];
        _textDoc = d ? [[PDFDocument alloc] initWithData:d] : nil;
        if (_textDoc.isLocked && _password) [_textDoc unlockWithPassword:_password];
    }
    return _textDoc;
}

- (void)find:(Query *)q page:(NSInteger)only token:(CancelToken *)token done:(void (^)(NSArray<Hit *> *, NSIndexSet *))done {
    dispatch_async(_queue, ^{
        NSMutableArray<Hit *> *hits = [NSMutableArray array];
        NSMutableIndexSet *unread = [NSMutableIndexSet indexSet];
        PDFDocument *doc = [self textDocument];
        NSInteger pages = (NSInteger)doc.pageCount;
        for (NSInteger i = MAX(0, only); i < (only < 0 ? pages : MIN(pages, only + 1)); i++) @autoreleasepool {
            if (token.cancelled) return;
            OCRPage *ocr = self->_ocr[@(i)];
            BOOL arabic = ocr && ![ocr readsPersian];
            NSString *s = ocr ? ocr.text : [doc pageAtIndex:(NSUInteger)i].string ?: @"";
            Folded *f = self->_text[@(i)];
            if (!f) {
                self->_text[@(i)] = f = [[Folded alloc] initWithString:s];
                if (arabic) [f loosen];
            }
            if (!ocr && ![self hasText:i]) [unread addIndex:(NSUInteger)i];
            if (hits.count < MostHits) [hits addObjectsFromArray:FindOnPage(q, f, s, i, ocr != nil, arabic)];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(hits, unread); });
    });
}

- (void)margins:(void (^)(Margins, Margins))done {
    dispatch_async(_queue, ^{
        PDFDocument *doc = [self textDocument];
        NSInteger n = (NSInteger)doc.pageCount;
        // Skip covers and end matter in longer books, then sample 20 odd and 20 even pages.
        NSInteger from = n >= 12 ? n * 8 / 100 : 0, to = n >= 12 ? n * 95 / 100 : n;
        Margins side[2][20];
        int count[2] = {0, 0};
        for (NSInteger parity = 0; parity < 2; parity++) {
            NSInteger first = from + ((from % 2) != parity), total = (to - first + 1) / 2;
            NSInteger step = total > 20 ? total / 20 : 1;
            for (NSInteger k = 0; k < total && count[parity] < 20; k += step) @autoreleasepool {
                Margins m;
                if (PageMargins([doc pageAtIndex:(NSUInteger)(first + 2 * k)], &m)) side[parity][count[parity]++] = m;
            }
        }
        Margins even = Combine(side[0], count[0]), odd = Combine(side[1], count[1]);
        if (!even.ok) even = odd;
        if (!odd.ok) odd = even;
        dispatch_async(dispatch_get_main_queue(), ^{ done(even, odd); });
    });
}
@end

#pragma mark - Views

@interface ReaderView : PDFView
@property (weak) DocController *owner;
@property (strong) PDFAnnotation *clicked;
@end

// Draws the selection and search results on recognized text. Lets every click through.
@interface OverlayView : NSView
@property (weak) DocController *owner;
@end

@interface DocController : NSWindowController <NSWindowDelegate, NSSplitViewDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property (strong) NSURL *url;
- (instancetype)initWithURL:(NSURL *)url;
- (BOOL)confirmClose;
- (void)markDirty;
- (void)deleteAnnotation:(PDFAnnotation *)a;
- (void)goToHit:(Hit *)h;
- (void)rememberPage;   // and how the window looks
- (void)settingsWereReset;
- (BOOL)hasOCRSelection;
- (void)copyOCRSelection:(id)sender;
- (void)drawOverlay:(NSView *)overlay;
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property (strong) NSMutableArray<DocController *> *docs;
- (void)openURL:(NSURL *)url;
@end

static AppDelegate *App(void) { return (AppDelegate *)NSApp.delegate; }

@implementation OverlayView
- (NSView *)hitTest:(NSPoint)p { return nil; }
- (void)drawRect:(NSRect)r { [self.owner drawOverlay:self]; }
@end

@implementation ReaderView
- (void)copy:(id)sender {
    if ([self.owner hasOCRSelection]) [self.owner copyOCRSelection:sender];
    else [super copy:sender];
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *m = [super menuForEvent:event] ?: [[NSMenu alloc] init];
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    PDFPage *page = [self pageForPoint:p nearest:NO];
    if ([self.owner hasOCRSelection]) {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:@"Copy Recognized Text" action:@selector(copy:) keyEquivalent:@""];
        i.target = self;
        [m insertItem:i atIndex:0];
    }
    self.clicked = page ? [page annotationAtPoint:[self convertPoint:p toPage:page]] : nil;
    if (self.clicked && ![self.clicked.type isEqualToString:@"Link"]) {
        [m addItem:[NSMenuItem separatorItem]];
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:@"Delete Annotation" action:@selector(deleteClicked:) keyEquivalent:@""];
        i.target = self;
        [m addItem:i];
    }
    return m;
}
- (void)deleteClicked:(id)sender {
    if (self.clicked) [self.owner deleteAnnotation:self.clicked];
    self.clicked = nil;
}
@end

#pragma mark - Document window

@implementation DocController {
    PDFDocument *_doc;
    NSDate *_modDate;
    NSString *_id;                     // see FileID
    ReaderView *_view;
    NSSplitView *_split;
    NSView *_side;
    NSSegmentedControl *_tabs;
    NSTabView *_panes;
    NSSearchField *_search;
    NSPopUpButton *_mode;
    NSButton *_whole, *_similar, *_all, *_readAll;
    NSTextField *_info, *_notice, *_status;
    NSScrollView *_resultsBox;
    NSTableView *_results, *_marks;
    NSArray<Hit *> *_hits;
    Query *_query;                     // what _hits answers, nil without a search
    BOOL _searching;
    NSMutableIndexSet *_unread;        // this document's pages the search could not see
    NSMutableIndexSet *_justRead;      // pages recognized while the search was running
    NSInteger _unreadElsewhere;
    CancelToken *_token;
    BOOL _dirty, _cropOn, _cropBusy;
    NSArray<NSValue *> *_boxes;        // original crop boxes
    Margins _odd, _even;
    NSMutableDictionary<NSString *, NSNumber *> *_turns;   // page index to extra clockwise degrees, only for viewing

    // Recognized text
    OverlayView *_overlay;
    NSMutableDictionary<NSNumber *, OCRPage *> *_ocr;
    NSMutableIndexSet *_tried;         // pages already looked at automatically
    NSMutableDictionary<NSNumber *, CancelToken *> *_waiting;   // pages asked for automatically and not finished
    CancelToken *_ocrToken, *_allToken;   // pages asked for by hand, Recognize All Pages
    NSInteger _ocrRunning, _forgotten;    // _forgotten: how often the recognized text was deleted
    BOOL _ocrAll, _dragging, _dragged;
    NSString *_ocrNote;                // shown in the status bar
    NSInteger _selPage;                // -1 when nothing is selected
    long _selFrom, _selTo;             // word numbers, in the order they were touched
    id _monitor;
    PageReader *_reader;
}

- (instancetype)initWithURL:(NSURL *)url {
    NSError *err = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:&err];
    PDFDocument *doc = data ? [[PDFDocument alloc] initWithData:data] : nil;
    if (!doc) {
        Tell([NSString stringWithFormat:@"Couldn't open %@", url.lastPathComponent],
             err.localizedDescription ?: @"The file is not a PDF or is damaged.");
        return nil;
    }
    NSString *pw = nil;
    while (doc.isLocked) {
        pw = Ask([NSString stringWithFormat:@"%@ is password protected", url.lastPathComponent],
                 pw ? @"Incorrect password. Try again." : @"Enter the password.", @"", YES);
        if (!pw) return nil;
        [doc unlockWithPassword:pw];
    }
    if (doc.pageCount == 0) { Tell(@"This PDF has no pages", nil); return nil; }

    NSWindow *w = [[NSWindow alloc] initWithContentRect:(NSRect){ NSZeroPoint, WindowSize() }
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                       NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                               backing:NSBackingStoreBuffered defer:YES];
    if ((self = [super initWithWindow:w])) {
        _url = url;
        _doc = doc;
        _modDate = ModDate(url);
        _id = FileID(url);
        for (NSString *what in @[ @"LastPage", @"Bookmarks", @"Turns" ]) {   // under the new path, or the contents (since 0.3.5)
            id kept = Kept(what, url, _id);
            if (kept) Keep(what, url, _id, kept);
        }
        _hits = @[];
        _reader = [[PageReader alloc] initWithURL:url password:pw];
        _ocr = [NSMutableDictionary dictionary];
        _tried = [NSMutableIndexSet indexSet];
        _waiting = [NSMutableDictionary dictionary];
        _ocrToken = [[CancelToken alloc] init];
        _selPage = -1;
        w.delegate = self;
        w.releasedWhenClosed = NO;
        w.tabbingIdentifier = @"Soragh";
        w.tabbingMode = NSWindowTabbingModePreferred;
        w.minSize = NSMakeSize(600, 400);
        _turns = [(Kept(@"Turns", url, _id) ?: @{}) mutableCopy];
        [self applyTurns:1];
        [self buildUI];
        [self refreshTitle];
        [w center];
        [self startOCR];
        NSNumber *last = Kept(@"LastPage", url, _id);
        if (last && last.unsignedIntegerValue < doc.pageCount) {
            NSUInteger n = last.unsignedIntegerValue;
            dispatch_async(dispatch_get_main_queue(), ^{ [self goToIndex:n]; });
        }
        NSDictionary *view = Kept(@"Views", url, _id);
        double zoom = [view[@"zoom"] doubleValue];
        if (zoom >= 0.05 && zoom <= 20) {
            _view.autoScales = NO;
            _view.scaleFactor = zoom;
        }
        if ([view[@"crop"] boolValue]) [self crop:NO];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (NSScrollView *)tableIn:(NSRect)frame table:(NSTableView *__strong *)out action:(SEL)action {
    NSTableView *t = [[NSTableView alloc] initWithFrame:frame];
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"c"];
    c.width = frame.size.width - 20;
    c.resizingMask = NSTableColumnAutoresizingMask;
    [t addTableColumn:c];
    t.headerView = nil;
    t.rowHeight = 40;
    t.dataSource = self;
    t.delegate = self;
    t.target = self;
    t.action = action;
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:frame];
    s.documentView = t;
    s.hasVerticalScroller = YES;
    s.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    *out = t;
    return s;
}

- (void)addPane:(NSView *)v {
    NSTabViewItem *i = [[NSTabViewItem alloc] initWithIdentifier:nil];
    i.view = v;
    [_panes addTabViewItem:i];
}

- (void)buildUI {
    NSView *root = self.window.contentView;
    CGFloat W = root.bounds.size.width, H = root.bounds.size.height, S = 260, B = 24;

    _status = [NSTextField labelWithString:@""];
    _status.frame = NSMakeRect(10, 3, W - 20, 17);
    _status.autoresizingMask = NSViewWidthSizable;
    _status.textColor = [NSColor secondaryLabelColor];
    [root addSubview:_status];

    _split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, B, W, H - B)];
    _split.vertical = YES;
    _split.dividerStyle = NSSplitViewDividerStyleThin;
    _split.delegate = self;
    _split.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:_split];

    CGFloat h = H - B;
    _side = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, S, h)];
    NSView *reading = [[NSView alloc] initWithFrame:NSMakeRect(S + 1, 0, W - S - 1, h)];
    _view = [[ReaderView alloc] initWithFrame:reading.bounds];
    _view.owner = self;
    _view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_split addSubview:_side];
    [reading addSubview:_view];
    _overlay = [[OverlayView alloc] initWithFrame:reading.bounds];
    _overlay.owner = self;
    _overlay.wantsLayer = YES;
    _overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [reading addSubview:_overlay positioned:NSWindowAbove relativeTo:_view];
    [_split addSubview:reading];

    _tabs = [NSSegmentedControl segmentedControlWithLabels:@[ @"Pages", @"Search", @"Bookmarks" ]
                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                    target:self action:@selector(tabChanged:)];
    _tabs.frame = NSMakeRect(8, h - 32, S - 16, 24);
    _tabs.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _tabs.selectedSegment = 0;
    [_side addSubview:_tabs];

    CGFloat ph = h - 38;
    _panes = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, S, ph)];
    _panes.tabViewType = NSNoTabsNoBorder;
    _panes.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [_side addSubview:_panes];

    PDFThumbnailView *thumbs = [[PDFThumbnailView alloc] initWithFrame:NSMakeRect(0, 0, S, ph)];
    thumbs.thumbnailSize = NSMakeSize(100, 140);
    thumbs.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self addPane:thumbs];

    NSView *sp = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, S, ph)];
    _search = [[NSSearchField alloc] initWithFrame:NSMakeRect(8, ph - 30, S - 16, 24)];
    _search.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _search.placeholderString = @"Type and press Return";
    _search.target = self;
    _search.action = @selector(runSearch:);
    ((NSSearchFieldCell *)_search.cell).sendsWholeSearchString = YES;
    [sp addSubview:_search];
    _search.toolTip = @"Put words in quotation marks to keep them together";
    _mode = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(6, ph - 59, S - 12, 25) pullsDown:NO];
    [_mode addItemsWithTitles:@[ @"Exact phrase", @"All words, close together", @"All words on one page", @"Any of the words" ]];
    _mode.itemArray[SearchNear].toolTip = [NSString stringWithFormat:@"All the words within %ld words of each other, in any order", NearWords];
    _mode.target = self;
    _mode.action = @selector(runSearch:);
    _mode.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [sp addSubview:_mode];
    _similar = [NSButton checkboxWithTitle:@"Similar spelling" target:self action:@selector(runSearch:)];
    _similar.frame = NSMakeRect(8, ph - 102, S - 16, 20);
    _similar.autoresizingMask = NSViewMinYMargin;
    _similar.toolTip = @"Also finds words that OCR read slightly wrong, such as other dots on a letter";
    [sp addSubview:_similar];
    _whole = [NSButton checkboxWithTitle:@"Whole words" target:self action:@selector(runSearch:)];
    _whole.frame = NSMakeRect(8, ph - 82, S - 16, 20);
    _whole.autoresizingMask = NSViewMinYMargin;
    [sp addSubview:_whole];
    _all = [NSButton checkboxWithTitle:@"All open documents" target:self action:@selector(runSearch:)];
    _all.frame = NSMakeRect(8, ph - 122, S - 16, 20);
    _all.autoresizingMask = NSViewMinYMargin;
    [sp addSubview:_all];
    _info = [NSTextField wrappingLabelWithString:@""];
    _info.frame = NSMakeRect(8, ph - 145, S - 16, 17);
    _info.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _info.textColor = [NSColor secondaryLabelColor];
    [sp addSubview:_info];
    _notice = [NSTextField wrappingLabelWithString:@""];
    _notice.frame = NSMakeRect(8, ph - 235, S - 16, 86);
    _notice.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _notice.font = [NSFont systemFontOfSize:11];
    _notice.selectable = NO;
    [sp addSubview:_notice];
    _readAll = [NSButton buttonWithTitle:@"" target:self action:@selector(recognizeAll:)];
    _readAll.frame = NSMakeRect(4, ph - 265, S - 8, 28);
    _readAll.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [sp addSubview:_readAll];
    NSTableView *t = nil;
    _resultsBox = [self tableIn:NSMakeRect(0, 0, S, ph - 149) table:&t action:@selector(resultClicked:)];
    [sp addSubview:_resultsBox];
    _results = t;
    _results.rowHeight = 54;
    [self addPane:sp];

    NSTableView *m = nil;
    [self addPane:[self tableIn:NSMakeRect(0, 0, S, ph) table:&m action:@selector(markClicked:)]];
    _marks = m;

    _view.document = _doc;
    _view.autoScales = YES;
    [self applySettings];
    thumbs.PDFView = _view;

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(viewChanged:) name:PDFViewPageChangedNotification object:_view];
    [nc addObserver:self selector:@selector(viewChanged:) name:PDFViewScaleChangedNotification object:_view];
    [nc addObserver:self selector:@selector(annotationHit:) name:PDFViewAnnotationHitNotification object:_view];
    NSView *page = _view.documentView;
    NSClipView *clip = page.enclosingScrollView.contentView;
    clip.postsBoundsChangedNotifications = YES;
    page.postsFrameChangedNotifications = YES;
    if (clip) [nc addObserver:self selector:@selector(refreshOverlay:) name:NSViewBoundsDidChangeNotification object:clip];
    if (page) [nc addObserver:self selector:@selector(refreshOverlay:) name:NSViewFrameDidChangeNotification object:page];
    [self viewChanged:nil];
    [self.window makeFirstResponder:_view];
}

// How the reader left things the last time.
- (void)applySettings {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSInteger (^among)(NSString *, NSInteger) = ^(NSString *key, NSInteger last) { return MIN(MAX([d integerForKey:key], 0), last); };
    [self layoutChanged:^{
        self->_view.displayMode = [d boolForKey:@"TwoPages"] ? kPDFDisplayTwoUpContinuous : kPDFDisplaySinglePageContinuous;
        self->_view.displaysRTL = [d boolForKey:@"RightToLeft"];
        self->_view.displaysAsBook = [d boolForKey:@"CoverAlone"];
    }];
    [_mode selectItemAtIndex:among(@"SearchMode", SearchAny)];
    _whole.state = [d boolForKey:@"SearchWhole"];
    _similar.state = [d boolForKey:@"SearchSimilar"];
    _all.state = [d boolForKey:@"SearchAll"];
    _tabs.selectedSegment = among(@"SideTab", 2);
    [_panes selectTabViewItemAtIndex:_tabs.selectedSegment];
    _side.hidden = [d boolForKey:@"HideSide"];
    [_split adjustSubviews];
    if (!_side.hidden) [_split setPosition:SideWidth() ofDividerAtIndex:0];
}
- (void)settingsWereReset {
    NSUInteger here = [self pageIndex];
    [self applySettings];
    if (_cropOn) [self applyCrop:NO];
    _view.autoScales = YES;
    if (!(self.window.styleMask & NSWindowStyleMaskFullScreen)) [self.window setContentSize:WindowSize()];
    if (_query) [self runSearch:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ [self goToIndex:here]; });   // once the pages have their new size
    [self recognizeSoon];
}

- (BOOL)splitView:(NSSplitView *)s shouldAdjustSizeOfSubview:(NSView *)v { return v != _side; }
- (BOOL)splitView:(NSSplitView *)s canCollapseSubview:(NSView *)v { return v == _side; }
- (CGFloat)splitView:(NSSplitView *)s constrainMinCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return 200; }
- (CGFloat)splitView:(NSSplitView *)s constrainMaxCoordinate:(CGFloat)p ofSubviewAt:(NSInteger)i { return 420; }

- (void)refreshTitle {
    self.window.title = self.url.lastPathComponent;
    self.window.representedURL = self.url;
    self.window.documentEdited = _dirty;
}
- (void)markDirty { _dirty = YES; [self refreshTitle]; }

- (NSUInteger)pageIndex {
    PDFPage *p = _view.currentPage;
    return p ? [_doc indexForPage:p] : 0;
}
- (void)goToIndex:(NSUInteger)i {
    PDFPage *p = i < _doc.pageCount ? [_doc pageAtIndex:i] : nil;
    if (p) [_view goToPage:p];
}
- (void)viewChanged:(NSNotification *)n {
    _status.stringValue = [NSString stringWithFormat:@"Page %lu of %lu    %.0f%%%@%@",
                           (unsigned long)[self pageIndex] + 1, (unsigned long)_doc.pageCount, _view.scaleFactor * 100,
                           _cropBusy ? @"    Finding the text block…" : _cropOn ? @"    Margins cropped" : @"",
                           _ocrNote ? [@"    " stringByAppendingString:_ocrNote] : @""];
    _overlay.needsDisplay = YES;
    [self refreshNotice];
    if (n) [self recognizeSoon];
}
- (void)refreshOverlay:(NSNotification *)n {
    _overlay.needsDisplay = YES;
    [self recognizeSoon];   // scrolling shows a new page before it becomes the current one
}
// PDFKit lets people edit a note in its own popup; treat a click on one as a possible edit.
- (void)annotationHit:(NSNotification *)n {
    PDFAnnotation *a = n.userInfo[@"PDFAnnotationHit"];
    if (a && ![a.type isEqualToString:@"Link"]) [self markDirty];
}

#pragma mark Sidebar

- (void)selectTab:(NSInteger)i {
    if ([_split isSubviewCollapsed:_side] || _side.hidden) {
        _side.hidden = NO;
        [_split setPosition:SideWidth() ofDividerAtIndex:0];
    }
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"HideSide"];
    [[NSUserDefaults standardUserDefaults] setInteger:i forKey:@"SideTab"];
    _tabs.selectedSegment = i;
    [_panes selectTabViewItemAtIndex:i];
    if (i == 1) [self.window makeFirstResponder:_search];
}
- (void)tabChanged:(id)sender { [self selectTab:_tabs.selectedSegment]; }
- (void)showPages:(id)sender { [self selectTab:0]; }
- (void)showSearch:(id)sender { [self selectTab:1]; }
- (void)showBookmarks:(id)sender { [self selectTab:2]; }
- (void)toggleSide:(id)sender {
    _side.hidden = !_side.hidden;
    [_split adjustSubviews];
    [[NSUserDefaults standardUserDefaults] setBool:_side.hidden forKey:@"HideSide"];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t {
    return (NSInteger)(t == _results ? _hits.count : [self marks].count);
}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)c row:(NSInteger)row {
    NSTextField *f = [t makeViewWithIdentifier:@"cell" owner:self];
    if (!f) {
        f = [NSTextField wrappingLabelWithString:@""];
        f.identifier = @"cell";
        f.selectable = NO;
        f.maximumNumberOfLines = t == _results ? 3 : 2;
        f.font = [NSFont systemFontOfSize:12];
    }
    if (t == _results) {
        Hit *h = _hits[(NSUInteger)row];
        NSString *name = h.owner == self ? @"" : [NSString stringWithFormat:@"%@, ", h.owner.url.lastPathComponent ?: @"closed"];
        NSString *head = [NSString stringWithFormat:@"%@p. %ld\n", name, (long)h.page + 1];
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:[head stringByAppendingString:h.text]
            attributes:@{ NSFontAttributeName : f.font, NSForegroundColorAttributeName : [NSColor labelColor] }];
        NSMutableParagraphStyle *side = [[NSMutableParagraphStyle alloc] init];
        BOOL persian = [h.text rangeOfString:@"[\\u0620-\\u06D3]{2}" options:NSRegularExpressionSearch].location != NSNotFound;
        side.alignment = persian ? NSTextAlignmentRight : NSTextAlignmentLeft;
        [text addAttribute:NSParagraphStyleAttributeName value:side range:NSMakeRange(head.length, h.text.length)];
        for (NSValue *m in h.marks)
            [text addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:12] range:NSMakeRange(head.length + m.rangeValue.location, m.rangeValue.length)];
        f.attributedStringValue = text;
    } else {
        NSDictionary *m = [self marks][(NSUInteger)row];
        f.stringValue = [NSString stringWithFormat:@"%@\np. %ld", m[@"name"], [m[@"page"] longValue] + 1];
    }
    return f;
}

#pragma mark Bookmarks (kept in the app's preferences, the PDF is not changed)

- (NSArray<NSDictionary *> *)marks {
    return Kept(@"Bookmarks", self.url, _id) ?: @[];
}
- (void)setMarks:(NSArray<NSDictionary *> *)marks {
    Keep(@"Bookmarks", self.url, _id, marks);
    [_marks reloadData];
}
- (void)toggleBookmark:(id)sender {
    NSUInteger page = [self pageIndex];
    NSMutableArray *m = [[self marks] mutableCopy];
    NSUInteger old = [m indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) {
        return [((NSDictionary *)o)[@"page"] unsignedIntegerValue] == page;
    }];
    if (old != NSNotFound) {
        [m removeObjectAtIndex:old];
    } else {
        NSString *fallback = [NSString stringWithFormat:@"Page %lu", (unsigned long)page + 1];
        NSString *name = Ask(@"Bookmark this page", @"Name (optional):", @"", NO);
        if (!name) return;
        [m addObject:@{ @"page" : @(page), @"name" : name.length ? name : fallback }];
        [m sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"page" ascending:YES] ]];
    }
    [self setMarks:m];
}
- (void)markClicked:(id)sender {
    NSInteger r = _marks.clickedRow;
    if (r >= 0 && r < (NSInteger)[self marks].count) [self goToIndex:[[self marks][(NSUInteger)r][@"page"] unsignedIntegerValue]];
}

#pragma mark Search

- (void)runSearch:(id)sender {
    if (sender) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        [d setInteger:_mode.indexOfSelectedItem forKey:@"SearchMode"];
        [d setBool:_whole.state == NSControlStateValueOn forKey:@"SearchWhole"];
        [d setBool:_similar.state == NSControlStateValueOn forKey:@"SearchSimilar"];
        [d setBool:_all.state == NSControlStateValueOn forKey:@"SearchAll"];
    }
    _token.cancelled = YES;
    CancelToken *token = _token = [[CancelToken alloc] init];
    Query *q = _query = [[Query alloc] initWithString:_search.stringValue mode:(SearchMode)_mode.indexOfSelectedItem
                                                whole:_whole.state == NSControlStateValueOn similar:_similar.state == NSControlStateValueOn];
    _hits = @[];
    _unread = [NSMutableIndexSet indexSet];
    _justRead = [NSMutableIndexSet indexSet];
    _unreadElsewhere = 0;
    _searching = q != nil;
    [self showHits];
    if (!q) return;

    NSArray<DocController *> *docs = _all.state == NSControlStateValueOn ? [App().docs copy] : @[ self ];
    __block NSInteger left = (NSInteger)docs.count;
    NSMutableArray<Hit *> *found = [NSMutableArray array];
    __weak DocController *weak = self;
    for (DocController *d in docs) {
        __weak DocController *owner = d;
        [d->_reader find:q page:-1 token:token done:^(NSArray<Hit *> *hits, NSIndexSet *unread) {
            DocController *me = weak;
            if (!me || token.cancelled) return;
            for (Hit *h in hits) h.owner = owner;
            [found addObjectsFromArray:hits];
            if (owner == me) [me->_unread addIndexes:unread];
            else me->_unreadElsewhere += (NSInteger)unread.count;
            if (--left > 0) return;
            me->_searching = NO;
            me->_hits = found;
            [me showHits];
            if (found.count) [me selectHit:0];
            [me->_justRead enumerateIndexesUsingBlock:^(NSUInteger n, BOOL *stop) { [me searchPage:(NSInteger)n]; }];
        }];
    }
}

// A page was recognized: its results join the list, and what the reader looks at stays where it is.
- (void)searchPage:(NSInteger)n {
    if (!_query) return;
    if (_searching) { [_justRead addIndex:(NSUInteger)n]; return; }
    CancelToken *token = _token;
    __weak DocController *weak = self;
    [_reader find:_query page:n token:token done:^(NSArray<Hit *> *hits, NSIndexSet *unread) {
        DocController *me = weak;
        if (!me || token.cancelled) return;
        if (!unread.count) [me->_unread removeIndex:(NSUInteger)n];
        NSInteger row = me->_results.selectedRow;
        Hit *selected = row >= 0 && row < (NSInteger)me->_hits.count ? me->_hits[(NSUInteger)row] : nil;
        NSMutableArray<Hit *> *all = [NSMutableArray array];
        NSUInteger at = NSNotFound, own = NSNotFound;
        for (Hit *h in me->_hits) {
            if (h.owner == me && h.page == n) continue;
            if (h.owner == me && h.page > n && at == NSNotFound) at = all.count;
            [all addObject:h];
            if (h.owner == me) own = all.count;
        }
        if (at == NSNotFound) at = own == NSNotFound ? all.count : own;
        for (Hit *h in hits) h.owner = me;
        if (!hits.count && all.count == me->_hits.count) { [me refreshNotice]; return; }
        if (all.count + hits.count <= MostHits) [all insertObjects:hits atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(at, hits.count)]];
        me->_hits = all;
        [me showHits];
        NSUInteger again = selected ? [all indexOfObjectIdenticalTo:selected] : NSNotFound;
        if (again != NSNotFound) [me->_results selectRowIndexes:[NSIndexSet indexSetWithIndex:again] byExtendingSelection:NO];
    }];
}

- (void)showHits {
    NSUInteger n = _hits.count;
    _info.stringValue = !_query ? @"" : _searching ? @"Searching…" : !n ? @"No results" : n == 1 ? @"1 result"
                      : [NSString stringWithFormat:n < MostHits ? @"%lu results" : @"The first %lu results", (unsigned long)n];
    [_results reloadData];
    NSMutableArray<PDFSelection *> *sel = [NSMutableArray array];
    for (Hit *h in _hits) {
        if (h.owner != self || h.ocr) continue;
        if (sel.count >= 300) break;
        for (NSValue *r in h.parts) {
            PDFSelection *x = [[_doc pageAtIndex:(NSUInteger)h.page] selectionForRange:r.rangeValue];
            if (!x) continue;
            x.color = [[NSColor systemYellowColor] colorWithAlphaComponent:0.5];
            [sel addObject:x];
        }
    }
    _view.highlightedSelections = sel.count ? sel : nil;
    _overlay.needsDisplay = YES;
    [self refreshNotice];
}

// Says when the search could not see every page, and what to do about it.
- (void)refreshNotice {
    NSString *text = @"";
    NSUInteger n = _query && !_searching ? _unread.count : 0;
    if (n && _ocrAll) {
        text = [NSString stringWithFormat:@"%@. Results on new pages join the list as they are read. You can stop at any time; finished pages are kept.", _ocrNote];
    } else if (n) {
        text = [NSString stringWithFormat:@"%lu of %lu pages have not been read yet, so results may be missing. Recognize all of them now (a long book takes hours)%@",
                (unsigned long)n, (unsigned long)_doc.pageCount,
                AutoOCR() ? @", or just scroll: a page is read when you stop on it, and its results join the list." : @"."];
    } else if (_query && !_searching && _unreadElsewhere) {
        text = [NSString stringWithFormat:@"%ld pages of other open documents have not been read yet. Recognize them in their own window.", (long)_unreadElsewhere];
    }
    NSRect box = _notice.superview.bounds;
    CGFloat top = box.size.height - 149, height = 0;
    if (text.length) {
        _notice.stringValue = text;
        height = ceil([_notice.cell cellSizeForBounds:NSMakeRect(0, 0, box.size.width - 16, 1000)].height) + 4;
        _notice.frame = NSMakeRect(8, top - height, box.size.width - 16, height);
        _readAll.title = _ocrAll ? @"Stop Recognizing" : @"Recognize All Pages";
        _readAll.frame = NSMakeRect(4, top - height - 30, box.size.width - 8, 28);
        height += n ? 34 : 4;
    }
    _notice.hidden = !text.length;
    _readAll.hidden = !n;
    NSRect list = NSMakeRect(0, 0, box.size.width, MAX(0, top - height));
    if (!NSEqualRects(_resultsBox.frame, list)) _resultsBox.frame = list;
}

- (void)selectHit:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)_hits.count) return;
    [_results selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)i] byExtendingSelection:NO];
    [_results scrollRowToVisible:i];
    Hit *h = _hits[(NSUInteger)i];
    [h.owner goToHit:h];
}
- (void)goToHit:(Hit *)h {
    if (h.ocr) {
        long a, b;
        OCRPage *o = _ocr[@(h.page)];
        if (o && [self words:o in:h.range from:&a to:&b]) {
            _selPage = h.page;
            _selFrom = a;
            _selTo = b;
            [_view clearSelection];
            NSRect r = [self rectsOnPage:h.page from:a to:b].firstObject.rectValue;
            [_view goToRect:NSInsetRect(r, -40, -60) onPage:[_doc pageAtIndex:(NSUInteger)h.page]];
            _overlay.needsDisplay = YES;
        } else {
            [self goToIndex:(NSUInteger)h.page];
        }
        if (!self.window.isKeyWindow) [self.window makeKeyAndOrderFront:nil];
        return;
    }
    PDFSelection *s = [[_doc pageAtIndex:(NSUInteger)h.page] selectionForRange:h.range];
    if (s) {
        [_view setCurrentSelection:s animate:YES];
        [_view goToSelection:s];
    } else {
        [self goToIndex:(NSUInteger)h.page];
    }
    if (!self.window.isKeyWindow) [self.window makeKeyAndOrderFront:nil];
}
- (void)resultClicked:(id)sender { [self selectHit:_results.clickedRow]; }
- (void)nextResult:(id)sender {
    if (_hits.count) [self selectHit:(_results.selectedRow + 1) % (NSInteger)_hits.count];
}
- (void)previousResult:(id)sender {
    NSInteger n = (NSInteger)_hits.count;
    if (n) [self selectHit:_results.selectedRow <= 0 ? n - 1 : _results.selectedRow - 1];
}

#pragma mark Annotations

- (void)highlightWithNote:(NSString *)note {
    BOOL first = YES;
    if ([self hasOCRSelection]) {
        PDFPage *p = [_doc pageAtIndex:(NSUInteger)_selPage];
        for (NSValue *r in [self rectsOnPage:_selPage from:MIN(_selFrom, _selTo) to:MAX(_selFrom, _selTo)]) {
            [self addHighlight:r.rectValue on:p note:first ? note : nil];
            first = NO;
        }
        [self clearOCRSelection];
        [self markDirty];
        return;
    }
    PDFSelection *sel = _view.currentSelection;
    if (!sel.pages.count) { NSBeep(); return; }
    for (PDFSelection *line in sel.selectionsByLine) {
        for (PDFPage *p in line.pages) {
            NSRect r = [line boundsForPage:p];
            if (NSIsEmptyRect(r)) continue;
            [self addHighlight:r on:p note:first ? note : nil];
            first = NO;
        }
    }
    [_view clearSelection];
    [self markDirty];
}
- (void)addHighlight:(NSRect)r on:(PDFPage *)p note:(NSString *)note {
    PDFAnnotation *a = [[PDFAnnotation alloc] initWithBounds:r forType:PDFAnnotationSubtypeHighlight withProperties:nil];
    a.color = [[NSColor systemYellowColor] colorWithAlphaComponent:0.5];
    a.userName = NSFullUserName();
    if (note.length) a.contents = note;
    [p addAnnotation:a];
}
- (void)highlight:(id)sender { [self highlightWithNote:nil]; }
- (void)highlightNote:(id)sender {
    if (![self hasOCRSelection] && !_view.currentSelection.pages.count) { NSBeep(); return; }
    NSString *n = Ask(@"Highlight with note", nil, @"", NO);
    if (n) [self highlightWithNote:n];
}
- (void)deleteAnnotation:(PDFAnnotation *)a {
    [a.page removeAnnotation:a];
    [self markDirty];
}

#pragma mark Recognized text

static BOOL AutoOCR(void) { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"OCRManual"]; }
static OCREngine ChosenEngine(void) { return (OCREngine)[[NSUserDefaults standardUserDefaults] integerForKey:@"OCREngine"]; }

- (void)startOCR {
    __weak DocController *weak = self;
    [_reader loadSaved:^(NSDictionary<NSNumber *, OCRPage *> *pages) {
        DocController *me = weak;
        if (!me) return;
        [me->_ocr addEntriesFromDictionary:pages];
        [me recognizeSoon];
        [me viewChanged:nil];
    }];
    // PDFKit's inner views see mouse events before PDFView does, so watch them at the window.
    _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged |
                                                             NSEventMaskLeftMouseUp | NSEventMaskKeyDown
                                                     handler:^NSEvent *(NSEvent *e) {
        DocController *me = weak;
        return me && e.window == me.window ? [me filter:e] : e;
    }];
}

static NSString *const Reading = @"Reading text…", *const Ahead = @"Reading the next pages…";
static const NSUInteger AheadPages = 5;   // enough to turn pages without waiting, without keeping the Mac busy

// Like Preview: read a page only once the reader stops on it.
- (void)recognizeSoon {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(recognizeVisible) object:nil];
    if (AutoOCR()) [self performSelector:@selector(recognizeVisible) withObject:nil afterDelay:0.4];
}
- (void)recognizeVisible {
    static BOOL ready;   // checked once: it may have to start Tesseract
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ready = VQOCRAvailable(); });
    if (!ready && ChosenEngine() == OCREngineAuto) {
        if (!_ocrNote && !_view.currentPage.string.length) {
            _ocrNote = @"This Mac can't read Persian yet: see OCR > OCR Status";
            [self viewChanged:nil];
        }
        return;
    }
    NSMutableIndexSet *shown = [NSMutableIndexSet indexSet];
    for (PDFPage *p in _view.visiblePages) {
        NSUInteger n = [_doc indexForPage:p];
        if (n < _doc.pageCount) [shown addIndex:n];
    }
    // Pages the reader has left again must not keep this one waiting.
    NSUInteger last = shown.count ? shown.lastIndex : 0;
    for (NSNumber *n in _waiting.allKeys) {
        if ([shown containsIndex:n.unsignedIntegerValue]) continue;
        if (n.unsignedIntegerValue > last && n.unsignedIntegerValue <= last + AheadPages) continue;
        _waiting[n].cancelled = YES;
        _waiting[n] = nil;
        [_tried removeIndex:n.unsignedIntegerValue];
    }
    __block BOOL busy = NO;
    [shown enumerateIndexesUsingBlock:^(NSUInteger n, BOOL *stop) {
        [self readSoon:n];
        busy |= self->_waiting[@(n)] != nil;
    }];
    if (busy) {   // perhaps it was begun as a next page
        if (!_ocrAll) _ocrNote = Reading;
        [self viewChanged:nil];
        return;
    }
    // Then the next pages, one at a time, so that a page the reader jumps to waits for at most one other.
    if (!shown.count || _waiting.count || _ocrAll) return;
    if (@available(macOS 12.0, *)) if (NSProcessInfo.processInfo.lowPowerModeEnabled) return;
    for (NSUInteger n = last + 1; n <= last + AheadPages && n < _doc.pageCount && !_waiting.count; n++) {
        if (![self readSoon:n]) continue;
        _ocrNote = Ahead;
        [self viewChanged:nil];
    }
}
// A page for automatic OCR. NO when it was looked at already.
- (BOOL)readSoon:(NSUInteger)n {
    if (_ocr[@(n)] || [_tried containsIndex:n]) return NO;
    [_tried addIndex:n];
    CancelToken *token = _waiting[@(n)] = [[CancelToken alloc] init];
    __weak DocController *weak = self;
    [self recognize:(NSInteger)n force:NO token:token then:^{ [weak recognizeSoon]; }];
    return YES;
}
- (void)recognize:(NSInteger)n force:(BOOL)force token:(CancelToken *)token then:(void (^)(void))then {
    _ocrRunning++;
    __weak DocController *weak = self;
    NSInteger forgotten = _forgotten;
    [_reader recognize:n engine:ChosenEngine() force:force token:token done:^(OCRPage *o, NSError *e) {
        DocController *me = weak;
        if (!me) return;
        me->_ocrRunning--;
        if (me->_waiting[@(n)] == token) me->_waiting[@(n)] = nil;
        if (forgotten != me->_forgotten) return;
        if (o) {   // also when it was stopped: the page is finished, so keep it
            if (me->_selPage == n) [me clearOCRSelection];
            me->_ocr[@(n)] = o;
            [me searchPage:n];
        }
        if (e && !token.cancelled) me->_ocrNote = [@"OCR: " stringByAppendingString:e.localizedDescription];
        else if (!me->_ocrRunning && (me->_ocrNote == Reading || me->_ocrNote == Ahead)) me->_ocrNote = nil;
        [me viewChanged:nil];
        if (then && !token.cancelled) then();
    }];
    if (!_ocrAll) _ocrNote = Reading;
    [self viewChanged:nil];
}
- (void)recognizePage:(id)sender { [self recognize:(NSInteger)[self pageIndex] force:YES token:_ocrToken then:nil]; }

- (void)recognizeAll:(id)sender {
    if (_ocrAll) {
        _ocrAll = NO;
        _allToken.cancelled = YES;
        _ocrNote = @"OCR stopped. Finished pages are kept.";
        [self viewChanged:nil];
        return;
    }
    if (!VQOCRAvailable()) {
        Tell(@"This Mac can't read Persian or Arabic text yet",
             [@"Something in this copy of Soragh is missing. Please download it again.\n\n" stringByAppendingString:VQOCRReport()]);
        return;
    }
    _ocrAll = YES;
    _allToken = [[CancelToken alloc] init];
    [self recognizeFrom:0];
}
- (void)recognizeFrom:(NSInteger)n {
    if (!_ocrAll) return;
    while (n < (NSInteger)_doc.pageCount && _ocr[@(n)]) n++;
    if (n >= (NSInteger)_doc.pageCount) {
        _ocrAll = NO;
        _ocrNote = @"OCR finished";
        [self viewChanged:nil];
        return;
    }
    _ocrNote = [NSString stringWithFormat:@"OCR: page %ld of %lu", (long)n + 1, (unsigned long)_doc.pageCount];
    __weak DocController *weak = self;
    [self recognize:n force:NO token:_allToken then:^{ [weak recognizeFrom:n + 1]; }];
}

- (void)cancelOCR {
    _ocrToken.cancelled = _allToken.cancelled = YES;
    for (NSNumber *n in _waiting) _waiting[n].cancelled = YES;
    [_waiting removeAllObjects];
}
- (void)forgetOCR:(id)sender {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Delete the recognized text of this PDF?";
    a.informativeText = @"The PDF itself is not changed. The text has to be recognized again to select or search it.";
    [a addButtonWithTitle:@"Delete"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] != NSAlertFirstButtonReturn) return;
    _ocrAll = NO;
    _forgotten++;
    [self cancelOCR];
    _ocrToken = [[CancelToken alloc] init];
    [_reader forgetOCR];
    [_ocr removeAllObjects];
    // Otherwise automatic OCR would bring the text straight back.
    [_tried addIndexesInRange:NSMakeRange(0, _doc.pageCount)];
    _ocrNote = @"Recognized text deleted";
    [self clearOCRSelection];
    if (_query) [self runSearch:nil];
    [self viewChanged:nil];
}
- (void)toggleAutoOCR:(id)sender {
    [[NSUserDefaults standardUserDefaults] setBool:AutoOCR() forKey:@"OCRManual"];
    [self recognizeSoon];
}
- (void)chooseEngine:(NSMenuItem *)i {
    [[NSUserDefaults standardUserDefaults] setInteger:i.tag forKey:@"OCREngine"];
}

- (void)copyPageText:(id)sender {
    NSString *t = _ocr[@([self pageIndex])].text ?: _view.currentPage.string;
    if (t.length) [self copyString:t]; else NSBeep();
}
- (void)copyString:(NSString *)s {
    NSPasteboard *p = [NSPasteboard generalPasteboard];
    [p clearContents];
    [p setString:s forType:NSPasteboardTypeString];
}
- (NSURL *)askWhere:(NSString *)suffix {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.allowedFileTypes = @[ suffix.pathExtension ];
    p.nameFieldStringValue = [self.url.lastPathComponent.stringByDeletingPathExtension stringByAppendingString:suffix];
    if ([p runModal] != NSModalResponseOK) return nil;
    if (SameFile(p.URL, self.url)) { Tell(@"Choose another name", @"The original file is kept as it is."); return nil; }
    return p.URL;
}
- (void)exported:(BOOL)ok to:(NSURL *)url {
    _ocrNote = nil;
    [self viewChanged:nil];
    if (ok) [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[ url ]];
    else Tell(@"Couldn't write the file", nil);
}
- (void)exportSearchable:(id)sender {
    if (_ocr.count < _doc.pageCount)
        Tell(@"Only recognized pages get new text", [NSString stringWithFormat:@"%lu of %lu pages were recognized. Use Recognize All Pages first to cover the whole document.",
                                                     (unsigned long)_ocr.count, (unsigned long)_doc.pageCount]);
    NSURL *u = [self askWhere:@" (searchable).pdf"];
    if (!u) return;
    _ocrNote = @"Writing…";
    [self viewChanged:nil];
    __weak DocController *weak = self;
    [_reader exportSearchable:u done:^(BOOL ok) { [weak exported:ok to:u]; }];
}
- (void)exportText:(id)sender {
    NSURL *u = [self askWhere:@".txt"];
    if (!u) return;
    __weak DocController *weak = self;
    [_reader exportText:u done:^(BOOL ok) { [weak exported:ok to:u]; }];
}

#pragma mark Selecting recognized text

- (BOOL)hasOCRSelection { return _selPage >= 0; }
- (void)clearOCRSelection {
    _selPage = -1;
    _overlay.needsDisplay = YES;
}
- (void)copyOCRSelection:(id)sender {
    if (_selPage < 0) return;
    [self copyString:[_ocr[@(_selPage)] textFrom:MIN(_selFrom, _selTo) to:MAX(_selFrom, _selTo)]];
}

- (BOOL)words:(OCRPage *)o in:(NSRange)r from:(long *)a to:(long *)b {
    const VQWord *w = o.words;
    *a = -1;
    for (long i = 0; i < o.count; i++) {
        if ((NSUInteger)(w[i].start + w[i].len) <= r.location) continue;
        if ((NSUInteger)w[i].start >= NSMaxRange(r)) break;
        if (*a < 0) *a = i;
        *b = i;
    }
    return *a >= 0;
}

// One rectangle per line, in page coordinates.
- (NSArray<NSValue *> *)rectsOnPage:(NSInteger)n from:(long)a to:(long)b {
    OCRPage *o = _ocr[@(n)];
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    if (a < 0 || b >= o.count) return out;
    const VQWord *w = o.words;
    for (long i = a; i <= b;) {
        double q[4] = { w[i].x0, w[i].y0, w[i].x1, w[i].y1 };
        int32_t line = w[i].line;
        for (i++; i <= b && w[i].line == line; i++) {
            q[0] = MIN(q[0], w[i].x0);
            q[1] = MIN(q[1], w[i].y0);
            q[2] = MAX(q[2], w[i].x1);
            q[3] = MAX(q[3], w[i].y1);
        }
        vq_from_upright(o.angle, q);
        [out addObject:[NSValue valueWithRect:NSMakeRect(q[0], q[1], q[2] - q[0], q[3] - q[1])]];
    }
    return out;
}

- (void)drawOverlay:(NSView *)overlay {
    NSMutableIndexSet *visible = [NSMutableIndexSet indexSet];
    for (PDFPage *p in _view.visiblePages) [visible addIndex:[_doc indexForPage:p]];
    [[[NSColor systemYellowColor] colorWithAlphaComponent:0.35] setFill];
    for (Hit *h in _hits) {
        long a, b;
        if (!h.ocr || h.owner != self || ![visible containsIndex:(NSUInteger)h.page]) continue;
        OCRPage *o = _ocr[@(h.page)];
        for (NSValue *r in o ? h.parts : nil)
            if ([self words:o in:r.rangeValue from:&a to:&b]) [self fill:[self rectsOnPage:h.page from:a to:b] page:h.page in:overlay];
    }
    if (_selPage >= 0 && [visible containsIndex:(NSUInteger)_selPage]) {
        [[[NSColor selectedTextBackgroundColor] colorWithAlphaComponent:0.5] setFill];
        [self fill:[self rectsOnPage:_selPage from:MIN(_selFrom, _selTo) to:MAX(_selFrom, _selTo)] page:_selPage in:overlay];
    }
}
- (void)fill:(NSArray<NSValue *> *)rects page:(NSInteger)n in:(NSView *)overlay {
    PDFPage *page = [_doc pageAtIndex:(NSUInteger)n];
    for (NSValue *v in rects)
        NSRectFillUsingOperation([overlay convertRect:[_view convertRect:v.rectValue fromPage:page] fromView:_view], NSCompositingOperationSourceOver);
}

- (long)wordAt:(NSEvent *)e page:(NSInteger)n distance:(double *)d {
    PDFPage *page = [_doc pageAtIndex:(NSUInteger)n];
    NSPoint p = [_view convertPoint:[_view convertPoint:e.locationInWindow fromView:nil] toPage:page];
    double q[4] = { p.x, p.y, p.x, p.y };
    OCRPage *o = _ocr[@(n)];
    vq_to_upright(o.angle, q);
    return vq_nearest_word(o.words, o.count, q[0], q[1], d);
}

// Returns nil when the event was used for selecting recognized text.
- (NSEvent *)filter:(NSEvent *)e {
    if (e.type == NSEventTypeKeyDown) {
        NSEventModifierFlags f = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
        BOOL c = e.keyCode == 8 || [e.charactersIgnoringModifiers isEqualToString:@"c"];
        if (_selPage < 0 || f != NSEventModifierFlagCommand || !c || [self.window.firstResponder isKindOfClass:[NSText class]]) return e;
        [self copyOCRSelection:nil];
        return nil;
    }
    if (e.type == NSEventTypeLeftMouseDragged) {
        if (!_dragging) return e;
        [_view.documentView autoscroll:e];
        long w = [self wordAt:e page:_selPage distance:NULL];
        if (w >= 0 && w != _selTo) { _selTo = w; _dragged = YES; }
        _overlay.needsDisplay = YES;
        return nil;
    }
    if (e.type == NSEventTypeLeftMouseUp) {
        if (!_dragging) return e;
        _dragging = NO;
        if (!_dragged && e.clickCount < 2) [self clearOCRSelection];
        return nil;
    }
    // Mouse down: only on the page itself, near a recognized word, and not on a link or note.
    NSView *content = self.window.contentView;
    NSView *hit = [content hitTest:[content.superview convertPoint:e.locationInWindow fromView:nil]];
    if (![hit isDescendantOf:_view] || [hit isKindOfClass:[NSScroller class]]) return e;
    [self clearOCRSelection];
    if (e.modifierFlags & NSEventModifierFlagControl) return e;
    NSPoint p = [_view convertPoint:e.locationInWindow fromView:nil];
    PDFPage *page = [_view pageForPoint:p nearest:NO];
    if (!page) return e;
    NSInteger n = (NSInteger)[_doc indexForPage:page];
    double d = 0;
    if (!_ocr[@(n)] || [page annotationAtPoint:[_view convertPoint:p toPage:page]]) return e;
    long w = [self wordAt:e page:n distance:&d];
    if (w < 0 || d * _view.scaleFactor > 15) return e;
    _selPage = n;
    _selFrom = _selTo = w;
    _dragging = YES;
    _dragged = NO;
    if (e.clickCount >= 3) {   // whole line
        OCRPage *o = _ocr[@(n)];
        const VQWord *all = o.words;
        while (_selFrom > 0 && all[_selFrom - 1].line == all[w].line) _selFrom--;
        while (_selTo + 1 < o.count && all[_selTo + 1].line == all[w].line) _selTo++;
    }
    [_view clearSelection];
    [self.window makeFirstResponder:_view];
    _overlay.needsDisplay = YES;
    return nil;
}

#pragma mark Margins

- (void)toggleCrop:(id)sender { [self crop:YES]; }
- (void)crop:(BOOL)asked {   // not asked: cropped the last time, too
    if (_cropBusy) return;
    if (_cropOn) { [self applyCrop:NO]; return; }
    if (_odd.ok || _even.ok) { [self applyCrop:YES]; return; }
    _cropBusy = YES;
    [self viewChanged:nil];
    __weak DocController *weak = self;
    [_reader margins:^(Margins even, Margins odd) {
        DocController *me = weak;
        if (!me) return;
        me->_cropBusy = NO;
        me->_even = even;
        me->_odd = odd;
        if (even.ok) [me applyCrop:YES];
        else if (asked) Tell(@"No text block found to crop to", nil);
        [me viewChanged:nil];
    }];
}

- (void)applyCrop:(BOOL)on {
    if (on == _cropOn) return;
    NSUInteger here = [self pageIndex];
    if (!_boxes) {
        NSMutableArray *b = [NSMutableArray array];
        for (NSUInteger i = 0; i < _doc.pageCount; i++)
            [b addObject:[NSValue valueWithRect:[[_doc pageAtIndex:i] boundsForBox:kPDFDisplayBoxCropBox]]];
        _boxes = b;
    }
    for (NSUInteger i = 0; i < _doc.pageCount; i++) {
        PDFPage *p = [_doc pageAtIndex:i];
        if ((p.rotation - [self turnOf:i]) % 360) continue;
        NSRect r = _boxes[i].rectValue;
        Margins m = i % 2 ? _odd : _even;
        if (on) r = NSMakeRect(r.origin.x + m.l * r.size.width, r.origin.y + m.b * r.size.height,
                               r.size.width * (1 - m.l - m.r), r.size.height * (1 - m.t - m.b));
        [p setBounds:r forBox:kPDFDisplayBoxCropBox];
    }
    _cropOn = on;
    [_view layoutDocumentView];
    [self goToIndex:here];
    [self viewChanged:nil];
}

#pragma mark Turning pages (kept in the app's preferences, the PDF is not changed)

- (int)turnOf:(NSUInteger)i { return _turns[@(i).stringValue].intValue; }
- (void)applyTurns:(int)sign {
    for (NSString *k in _turns) {
        PDFPage *p = (NSUInteger)k.integerValue < _doc.pageCount ? [_doc pageAtIndex:(NSUInteger)k.integerValue] : nil;
        p.rotation = ((p.rotation + sign * _turns[k].intValue) % 360 + 360) % 360;
    }
}
- (void)turnPages:(NSIndexSet *)pages to:(int (^)(NSUInteger page))turn {
    NSUInteger here = [self pageIndex];
    [self applyTurns:-1];
    [pages enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
        int t = (turn(i) % 360 + 360) % 360;
        self->_turns[@(i).stringValue] = t ? @(t) : nil;
    }];
    [self applyTurns:1];
    Keep(@"Turns", self.url, _id, [_turns copy]);
    [_view layoutDocumentView];
    [self goToIndex:here];
    [self viewChanged:nil];
}
- (void)turnPage:(NSMenuItem *)i {   // the tag is the angle
    [self turnPages:[NSIndexSet indexSetWithIndex:[self pageIndex]] to:^int(NSUInteger n) { return [self turnOf:n] + (int)i.tag; }];
}
- (void)turnAll:(NSMenuItem *)i {
    [self turnPages:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _doc.pageCount)]
                 to:^int(NSUInteger n) { return [self turnOf:n] + (int)i.tag; }];
}
// Text recognition knows which way up a page is.
- (void)turnUpright:(id)sender {
    NSMutableIndexSet *known = [NSMutableIndexSet indexSet];
    for (NSNumber *n in _ocr) if (_ocr[n].count) [known addIndex:n.unsignedIntegerValue];
    [self turnPages:known to:^int(NSUInteger n) {
        return self->_ocr[@(n)].angle - (int)([self->_doc pageAtIndex:n].rotation);   // called without any turns applied
    }];
}

#pragma mark View menu

- (void)zoomInDoc:(id)sender { [_view zoomIn:sender]; }
- (void)zoomOutDoc:(id)sender { [_view zoomOut:sender]; }
- (void)zoomFit:(id)sender { _view.autoScales = YES; }
- (void)layoutChanged:(void (^)(void))change {
    NSUInteger here = [self pageIndex];
    change();
    [self goToIndex:here];
}
- (void)set:(BOOL)on forKey:(NSString *)key {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:key];
    [self layoutChanged:^{
        if ([key isEqualToString:@"TwoPages"]) self->_view.displayMode = on ? kPDFDisplayTwoUpContinuous : kPDFDisplaySinglePageContinuous;
        if ([key isEqualToString:@"RightToLeft"]) self->_view.displaysRTL = on;
        if ([key isEqualToString:@"CoverAlone"]) self->_view.displaysAsBook = on;
    }];
}
- (void)singlePage:(id)sender { [self set:NO forKey:@"TwoPages"]; }
- (void)twoPages:(id)sender { [self set:YES forKey:@"TwoPages"]; }
- (void)toggleRTL:(id)sender { [self set:!_view.displaysRTL forKey:@"RightToLeft"]; }
- (void)toggleCover:(id)sender { [self set:!_view.displaysAsBook forKey:@"CoverAlone"]; }
- (void)goToPageNumber:(id)sender {
    NSString *s = Ask(@"Go to page", [NSString stringWithFormat:@"1 to %lu", (unsigned long)_doc.pageCount], @"", NO);
    if (!s) return;
    Folded *f = [[Folded alloc] initWithString:s];   // accepts Persian digits
    NSInteger n = 0;
    const uint32_t *c = f->cps.bytes;
    for (long i = 0; i < [f count] && i < 9; i++) if (c[i] >= '0' && c[i] <= '9') n = n * 10 + (NSInteger)(c[i] - '0');
    if (n >= 1 && n <= (NSInteger)_doc.pageCount) [self goToIndex:(NSUInteger)n - 1];
    else NSBeep();
}
- (BOOL)validateMenuItem:(NSMenuItem *)i {
    SEL a = i.action;
    BOOL two = _view.displayMode == kPDFDisplayTwoUpContinuous;
    if (a == @selector(toggleCrop:)) { i.state = _cropOn; return !_cropBusy; }
    if (a == @selector(singlePage:)) i.state = !two;
    if (a == @selector(twoPages:)) i.state = two;
    if (a == @selector(toggleRTL:)) { i.state = _view.displaysRTL; return two; }
    if (a == @selector(toggleCover:)) { i.state = _view.displaysAsBook; return two; }
    if (a == @selector(saveDoc:)) return _dirty;
    if (a == @selector(toggleAutoOCR:)) i.state = AutoOCR();
    if (a == @selector(chooseEngine:)) i.state = i.tag == ChosenEngine();
    if (a == @selector(recognizeAll:)) i.title = _ocrAll ? @"Stop Recognizing" : @"Recognize All Pages";
    if (a == @selector(copyPageText:)) return _ocr[@([self pageIndex])] || _view.currentPage.string.length;
    if (a == @selector(exportSearchable:) || a == @selector(forgetOCR:) || a == @selector(turnUpright:)) return _ocr.count > 0;
    if (a == @selector(nextResult:) || a == @selector(previousResult:)) return _hits.count > 0;
    return YES;
}

#pragma mark Saving and closing

- (BOOL)writeTo:(NSURL *)target {
    BOOL crop = _cropOn;
    [self applyCrop:NO];   // cropping and turning are only ways of viewing, never saved
    [self applyTurns:-1];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *e = nil;
    NSURL *dir = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask appropriateForURL:target create:YES error:&e];
    NSURL *tmp = [dir URLByAppendingPathComponent:target.lastPathComponent];
    BOOL ok = tmp && [_doc writeToURL:tmp];
    if (ok) {
        if ([fm fileExistsAtPath:target.path])
            ok = [fm replaceItemAtURL:target withItemAtURL:tmp backupItemName:nil options:0 resultingItemURL:NULL error:&e];
        else
            ok = [fm moveItemAtURL:tmp toURL:target error:&e];
    }
    if (dir) [fm removeItemAtURL:dir error:NULL];
    [self applyTurns:1];
    if (crop) [self applyCrop:YES];
    if (_turns.count) [_view layoutDocumentView];
    if (!ok) Tell(@"Couldn't save the file", e.localizedDescription ?: @"Write error (disk full or read-only?).");
    return ok;
}
// The file has new contents now: what is kept about it has to follow.
- (void)wasSaved {
    [_reader fileWasSaved];
    NSArray *marks = [self marks];
    _id = FileID(self.url);
    if (marks.count) [self setMarks:marks];
    if (_turns.count) Keep(@"Turns", self.url, _id, [_turns copy]);
    _modDate = ModDate(self.url);
}
- (BOOL)saveAsCopy {
    NSSavePanel *p = [NSSavePanel savePanel];
    p.allowedFileTypes = @[ @"pdf" ];
    p.nameFieldStringValue = [self.url.lastPathComponent.stringByDeletingPathExtension stringByAppendingString:@" (copy).pdf"];
    if ([p runModal] != NSModalResponseOK || !p.URL) return NO;
    if (![self writeTo:p.URL]) return NO;
    if ([p.URL.path isEqualToString:self.url.path]) [self wasSaved];
    else [_reader fileWasCopied:p.URL];
    _dirty = NO;
    [self refreshTitle];
    return YES;
}
- (BOOL)save {
    if (_doc.isEncrypted) {
        Tell(@"This PDF is protected", @"Soragh keeps the original as it is. Save your annotations in a copy. The copy may not be password protected.");
        return [self saveAsCopy];
    }
    NSDate *now = ModDate(self.url);
    if (!now || ![now isEqualToDate:_modDate]) {
        Tell(@"The file was changed or moved by another app", @"To avoid overwriting it, save your version as a copy.");
        return [self saveAsCopy];
    }
    if (![self writeTo:self.url]) return NO;
    [self wasSaved];
    _dirty = NO;
    [self refreshTitle];
    return YES;
}
- (void)saveDoc:(id)sender { [self save]; }
- (void)saveDocAs:(id)sender { [self saveAsCopy]; }

- (BOOL)confirmClose {
    if (!_dirty) return YES;
    [self.window makeKeyAndOrderFront:nil];
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = [NSString stringWithFormat:@"Save annotations in %@?", self.url.lastPathComponent];
    a.informativeText = @"Your highlights and notes will be lost if you don't save them.";
    [a addButtonWithTitle:@"Save"];
    [a addButtonWithTitle:@"Cancel"];
    [a addButtonWithTitle:@"Don't Save"];
    NSModalResponse r = [a runModal];
    if (r == NSAlertFirstButtonReturn) return [self save];
    return r == NSAlertThirdButtonReturn;
}
- (void)rememberPage {
    Keep(@"LastPage", self.url, _id, @([self pageIndex]));
    NSMutableDictionary *view = [NSMutableDictionary dictionary];
    if (!_view.autoScales) view[@"zoom"] = @(_view.scaleFactor);
    if (_cropOn) view[@"crop"] = @YES;
    if (view.count || Kept(@"Views", self.url, _id)) Keep(@"Views", self.url, _id, view);
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    BOOL hidden = _side.hidden || [_split isSubviewCollapsed:_side];
    [d setBool:hidden forKey:@"HideSide"];
    if (!hidden) [d setDouble:_side.frame.size.width forKey:@"SideWidth"];
    if (!(self.window.styleMask & NSWindowStyleMaskFullScreen)) [d setObject:NSStringFromSize(self.window.contentView.frame.size) forKey:@"WindowSize"];
}
- (BOOL)windowShouldClose:(NSWindow *)w { return [self confirmClose]; }
- (void)windowWillClose:(NSNotification *)n {
    _token.cancelled = YES;
    [self cancelOCR];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    if (_monitor) [NSEvent removeMonitor:_monitor];
    _monitor = nil;
    [self rememberPage];
    dispatch_async(dispatch_get_main_queue(), ^{ [App().docs removeObject:self]; });
}
@end

#pragma mark - App

@implementation AppDelegate {
    NSMenu *_recent;
}

- (void)openURL:(NSURL *)url {
    url = url.URLByResolvingSymlinksInPath;
    for (DocController *d in self.docs)
        if ([d.url.path isEqualToString:url.path]) { [d.window makeKeyAndOrderFront:nil]; return; }
    DocController *d = [[DocController alloc] initWithURL:url];
    if (!d) return;
    [self.docs addObject:d];
    [d.window makeKeyAndOrderFront:nil];
    [[NSDocumentController sharedDocumentController] noteNewRecentDocumentURL:url];
}
- (void)openPDF:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.allowedFileTypes = @[ @"pdf" ];
    p.allowsMultipleSelection = YES;
    if ([p runModal] == NSModalResponseOK) for (NSURL *u in p.URLs) [self openURL:u];
}
- (void)showAbout:(id)sender {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    NSMutableParagraphStyle *middle = [[NSMutableParagraphStyle alloc] init];
    middle.alignment = NSTextAlignmentCenter;
    NSDictionary *plain = @{ NSFontAttributeName : [NSFont systemFontOfSize:11], NSForegroundColorAttributeName : [NSColor labelColor], NSParagraphStyleAttributeName : middle };
    void (^add)(NSString *, NSString *) = ^(NSString *text, NSString *link) {
        NSMutableDictionary *a = [plain mutableCopy];
        if (link) a[NSLinkAttributeName] = [NSURL URLWithString:link];
        [s appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:a]];
    };
    add(@"Reads scanned Persian and Arabic books on your Mac.\n\nMade by ", nil);
    add(@"Yousef Alami", VQAuthorPage);
    add(@"\nFree and open source, ", nil);
    add(@"on GitHub", VQProjectPage);
    add(@"\n\nPersian model: ", nil);
    add(@"Ketab OCR", @"https://github.com/iw4p/ketab-ocr");
    add(@" by Nima Akbarzadeh, Apache License 2.0", nil);
    [NSApp orderFrontStandardAboutPanelWithOptions:@{ NSAboutPanelOptionCredits : s }];
}
- (void)openProjectPage:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:VQProjectPage]]; }
- (void)openAuthorPage:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:VQAuthorPage]]; }
- (void)openReleases:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:[VQProjectPage stringByAppendingString:@"/releases"]]]; }
- (void)reportProblem:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:[VQProjectPage stringByAppendingString:@"/issues/new"]]]; }
- (void)checkForUpdates:(id)sender { VQUpdateCheckNow(); }
- (void)toggleUpdates:(id)sender { VQUpdateSetAutomatic(!VQUpdateAutomatic()); }
- (void)restoreDefaults:(id)sender {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"Restore all settings to their defaults?";
    a.informativeText = @"This covers how pages and the window look, search, text recognition and automatic updates.\n\n"
                         "Your bookmarks, highlights, turned pages and recognized text stay.";
    [a addButtonWithTitle:@"Restore Defaults"];
    [a addButtonWithTitle:@"Cancel"];
    if ([a runModal] == NSAlertFirstButtonReturn) [self restoreDefaults];
}
- (void)restoreDefaults {
    for (NSString *key in SettingKeys()) [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
    for (DocController *d in self.docs) [d settingsWereReset];
}
- (BOOL)validateMenuItem:(NSMenuItem *)i {
    if (i.action == @selector(toggleUpdates:)) i.state = VQUpdateAutomatic();
    return YES;
}
- (void)showOCRStatus:(id)sender { Tell(@"OCR on this Mac", VQOCRReport()); }
- (void)openRecent:(NSMenuItem *)i { [self openURL:i.representedObject]; }
- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems];
    for (NSURL *u in [NSDocumentController sharedDocumentController].recentDocumentURLs) {
        NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:u.lastPathComponent action:@selector(openRecent:) keyEquivalent:@""];
        i.target = self;
        i.representedObject = u;
        [m addItem:i];
    }
    if (!m.numberOfItems) [m addItemWithTitle:@"No Recent Documents" action:NULL keyEquivalent:@""];
}

- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls { for (NSURL *u in urls) if (u.isFileURL) [self openURL:u]; }
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [NSApp activateIgnoringOtherApps:YES];
    VQUpdateStart();
    if (!self.docs.count) [self openPDF:nil];
}
- (void)applicationWillTerminate:(NSNotification *)n { VQUpdateWillQuit(); }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    if (!visible && !self.docs.count) [self openPDF:nil];
    return YES;
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    for (DocController *d in [self.docs copy]) {
        if (![d confirmClose]) return NSTerminateCancel;
        [d rememberPage];
    }
    return NSTerminateNow;
}
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app { return YES; }

static NSMenu *AddMenu(NSMenu *bar, NSString *title) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
    NSMenu *m = [[NSMenu alloc] initWithTitle:title];
    i.submenu = m;
    [bar addItem:i];
    return m;
}
static NSMenuItem *Add(NSMenu *m, NSString *title, SEL action, NSString *key, NSEventModifierFlags extra) {
    NSMenuItem *i = [m addItemWithTitle:title action:action keyEquivalent:key];
    if (key.length) i.keyEquivalentModifierMask = NSEventModifierFlagCommand | extra;
    return i;
}

- (void)buildMenu {
    const NSEventModifierFlags Shift = NSEventModifierFlagShift;
    NSMenu *bar = [[NSMenu alloc] init], *m;
    m = AddMenu(bar, @"Soragh");
    Add(m, @"About Soragh", @selector(showAbout:), @"", 0).target = self;
    Add(m, @"Check for Updates…", @selector(checkForUpdates:), @"", 0).target = self;
    Add(m, @"Check for Updates Automatically", @selector(toggleUpdates:), @"", 0).target = self;
    Add(m, @"Restore Default Settings…", @selector(restoreDefaults:), @"", 0).target = self;
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Hide Soragh", @selector(hide:), @"h", 0);
    Add(m, @"Quit Soragh", @selector(terminate:), @"q", 0);

    m = AddMenu(bar, @"File");
    Add(m, @"Open…", @selector(openPDF:), @"o", 0);
    _recent = AddMenu(m, @"Open Recent");
    _recent.delegate = self;
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Save Annotations", @selector(saveDoc:), @"s", 0);
    Add(m, @"Save a Copy…", @selector(saveDocAs:), @"s", Shift);
    Add(m, @"Close", @selector(performClose:), @"w", 0);

    m = AddMenu(bar, @"Edit");
    Add(m, @"Cut", @selector(cut:), @"x", 0);
    Add(m, @"Copy", @selector(copy:), @"c", 0);
    Add(m, @"Paste", @selector(paste:), @"v", 0);
    Add(m, @"Select All", @selector(selectAll:), @"a", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Find…", @selector(showSearch:), @"f", 0);
    Add(m, @"Next Result", @selector(nextResult:), @"g", 0);
    Add(m, @"Previous Result", @selector(previousResult:), @"g", Shift);

    m = AddMenu(bar, @"View");
    Add(m, @"Pages", @selector(showPages:), @"1", 0);
    Add(m, @"Search", @selector(showSearch:), @"2", 0);
    Add(m, @"Bookmarks", @selector(showBookmarks:), @"3", 0);
    Add(m, @"Show or Hide Side Column", @selector(toggleSide:), @"\\", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Zoom In", @selector(zoomInDoc:), @"=", 0);
    Add(m, @"Zoom Out", @selector(zoomOutDoc:), @"-", 0);
    Add(m, @"Zoom to Fit", @selector(zoomFit:), @"0", 0);
    Add(m, @"Crop Margins", @selector(toggleCrop:), @"k", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Turn Page Left", @selector(turnPage:), @"[", 0).tag = 270;
    Add(m, @"Turn Page Right", @selector(turnPage:), @"]", 0).tag = 90;
    Add(m, @"Turn All Pages Left", @selector(turnAll:), @"", 0).tag = 270;
    Add(m, @"Turn All Pages Right", @selector(turnAll:), @"", 0).tag = 90;
    Add(m, @"Turn Recognized Pages Upright", @selector(turnUpright:), @"u", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Single Page", @selector(singlePage:), @"", 0);
    Add(m, @"Two Pages", @selector(twoPages:), @"", 0);
    Add(m, @"Right to Left", @selector(toggleRTL:), @"", 0);
    Add(m, @"Show Cover Page Alone", @selector(toggleCover:), @"", 0);

    m = AddMenu(bar, @"Go");
    Add(m, @"Go to Page…", @selector(goToPageNumber:), @"l", 0);
    Add(m, @"Bookmark This Page", @selector(toggleBookmark:), @"d", 0);

    m = AddMenu(bar, @"Annotate");
    Add(m, @"Highlight Selection", @selector(highlight:), @"h", Shift);
    Add(m, @"Highlight with Note…", @selector(highlightNote:), @"n", Shift);

    m = AddMenu(bar, @"OCR");
    Add(m, @"Recognize This Page", @selector(recognizePage:), @"r", 0);
    Add(m, @"Recognize All Pages", @selector(recognizeAll:), @"r", Shift);
    Add(m, @"Recognize Automatically", @selector(toggleAutoOCR:), @"", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Copy Page Text", @selector(copyPageText:), @"c", Shift);
    Add(m, @"Export Searchable PDF…", @selector(exportSearchable:), @"e", 0);
    Add(m, @"Export Text…", @selector(exportText:), @"e", Shift);
    Add(m, @"Delete Recognized Text…", @selector(forgetOCR:), @"", 0);
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Engine: Automatic", @selector(chooseEngine:), @"", 0).tag = OCREngineAuto;
    Add(m, @"Engine: Apple Vision", @selector(chooseEngine:), @"", 0).tag = OCREngineVision;
    Add(m, @"Engine: Ketab", @selector(chooseEngine:), @"", 0).tag = OCREngineKetab;
    Add(m, @"Engine: Tesseract", @selector(chooseEngine:), @"", 0).tag = OCREngineTesseract;
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"OCR Status…", @selector(showOCRStatus:), @"", 0).target = self;

    m = AddMenu(bar, @"Window");
    Add(m, @"Minimize", @selector(performMiniaturize:), @"m", 0);
    NSApp.windowsMenu = m;

    m = AddMenu(bar, @"Help");
    Add(m, @"Soragh on GitHub", @selector(openProjectPage:), @"", 0).target = self;
    Add(m, @"What's New", @selector(openReleases:), @"", 0).target = self;
    Add(m, @"Report a Problem…", @selector(reportProblem:), @"", 0).target = self;
    [m addItem:[NSMenuItem separatorItem]];
    Add(m, @"Yousef Alami on GitHub", @selector(openAuthorPage:), @"", 0).target = self;
    NSApp.helpMenu = m;
    NSApp.mainMenu = bar;
}
@end

#pragma mark - Command line (for testing without the window)

// Core ML and Metal print notes of their own to the standard output, so those go to the errors and only our text goes out.
static FILE *results;
static void Print(NSString *s) { fputs(s.UTF8String, results); fflush(results); }

// Soragh --ocr-info
// Soragh --ocr   file.pdf page [vision|ketab|tesseract]             print one page's text
// Soragh --embed in.pdf out.pdf [first last] [vision|ketab|tesseract]  write a searchable copy
static int CommandLine(NSArray<NSString *> *a) {
    int out = dup(STDOUT_FILENO);
    results = out < 0 ? stdout : fdopen(out, "w");
    if (out >= 0) dup2(STDERR_FILENO, STDOUT_FILENO);
    NSString *c = a[1], *last = a.lastObject;
    OCREngine engine = [last isEqualToString:@"vision"] ? OCREngineVision
                     : [last isEqualToString:@"ketab"] ? OCREngineKetab
                     : [last isEqualToString:@"tesseract"] ? OCREngineTesseract : OCREngineAuto;
    if ([c isEqualToString:@"--version"]) { Print([[NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"] stringByAppendingString:@"\n"]); return 0; }
    if ([c isEqualToString:@"--ketab-serve"]) return VQKetabServe(STDIN_FILENO, out, a.count > 2 ? a[2].intValue : 0);
    if ([c isEqualToString:@"--ketab-test"]) return VQKetabFindMode(^(NSString *s) { Print([s stringByAppendingString:@"\n"]); }) < 0;
    if ([c isEqualToString:@"--compile-model"] && a.count == 4) {   // for build.sh: Xcode's compiler isn't in the command line tools
        NSError *e = nil;
        if (VQKetabCompile([NSURL fileURLWithPath:a[2]], [NSURL fileURLWithPath:a[3]], &e)) return 0;
        Print([NSString stringWithFormat:@"%@\n", e.localizedDescription]);
        return 1;
    }
    if ([c isEqualToString:@"--ocr-info"]) { Print(VQOCRReport()); return 0; }
    if (a.count < 4) { Print(@"usage: Soragh --ocr-info | --ocr file.pdf page [engine] | --embed in.pdf out.pdf [first last] [engine]\n"); return 2; }
    PDFDocument *doc = [[PDFDocument alloc] initWithURL:[NSURL fileURLWithPath:a[2]]];
    if (!doc || doc.isLocked) { Print(@"can't open the PDF\n"); return 1; }
    if ([c isEqualToString:@"--ocr"]) {
        NSInteger n = a[3].integerValue;
        if (n < 1 || n > (NSInteger)doc.pageCount) { Print(@"no such page\n"); return 1; }
        NSError *e = nil;
        NSDate *t = [NSDate date];
        OCRPage *o = VQRecognize([doc pageAtIndex:(NSUInteger)n - 1], engine, &e);
        if (!o) { Print([NSString stringWithFormat:@"%@\n", e.localizedDescription]); return 1; }
        Print([NSString stringWithFormat:@"%@\n[%@, %ld words, %.1f s]\n", o.text, o.engine, o.count, -t.timeIntervalSinceNow]);
        return 0;
    }
    if ([c isEqualToString:@"--embed"]) {
        if (SameFile([NSURL fileURLWithPath:a[2]], [NSURL fileURLWithPath:a[3]])) {
            Print(@"the output must be a different file: the original is never changed\n");
            return 2;
        }
        NSInteger from = 1, to = (NSInteger)doc.pageCount;
        if (a.count >= 6) { from = a[4].integerValue; to = a[5].integerValue; }
        BOOL ok = VQWriteSearchable(doc, [NSURL fileURLWithPath:a[3]], ^OCRPage *(NSInteger i) {
            if (i + 1 < from || i + 1 > to) return nil;
            fprintf(stderr, "page %ld\n", (long)i + 1);
            return VQRecognize([doc pageAtIndex:(NSUInteger)i], engine, NULL);
        });
        return ok ? 0 : 1;
    }
    Print(@"unknown command\n");
    return 2;
}

int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *arguments = [NSProcessInfo processInfo].arguments;
        if (arguments.count > 1 && [arguments[1] hasPrefix:@"--"]) return CommandLine(arguments);
        NSApplication *app = [NSApplication sharedApplication];
        static AppDelegate *d;
        d = [[AppDelegate alloc] init];
        d.docs = [NSMutableArray array];
        app.delegate = d;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [d buildMenu];
        [app run];
    }
    return 0;
}
