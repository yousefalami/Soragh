// Text recognition for scanned pages: Apple Vision, the Ketab line reader, and Tesseract when it is installed.
#import <Cocoa/Cocoa.h>
#import <PDFKit/PDFKit.h>
#include "core.h"

typedef NS_ENUM(NSInteger, OCREngine) { OCREngineAuto = 0, OCREngineVision = 1, OCREngineTesseract = 2, OCREngineKetab = 3 };

// Recognized text of one page. Immutable, so it can be passed between threads.
@interface OCRPage : NSObject
@property (readonly, copy) NSString *text;     // lines joined with \n, words with a space, logical order
@property (readonly, copy) NSString *engine;   // for example "vision:ar-SA" or "ketab:fa with vision:ar-SA and tesseract"
@property (readonly) long count;
- (const VQWord *)words;                       // in reading order, page space turned by `angle`
@property (readonly) int angle;                 // clockwise turn that makes this page's text upright
- (BOOL)readsPersian;                          // NO when an Arabic-only model produced the text
- (NSString *)textFrom:(long)a to:(long)b;     // words a...b, inclusive
- (instancetype)initWithPlist:(NSDictionary *)p;
- (NSDictionary *)plist;
@end

// All of these may be called from any thread, one call at a time per PDFPage.
OCRPage *VQRecognize(PDFPage *page, OCREngine engine, NSError **error);
BOOL VQOCRAvailable(void);     // can Persian/Arabic text be read on this Mac?
NSString *VQOCRReport(void);   // what is installed, for people and for bug reports
NSRect VQUprightCrop(PDFPage *page, int angle);   // the visible part of the page, in that space

// Writes a copy of the document with invisible, selectable text over the recognized pages.
// Pages that were scanned sideways come out upright.
BOOL VQWriteSearchable(PDFDocument *doc, NSURL *url, OCRPage * (^ocr)(NSInteger page));
