// The Ketab OCR line reader: a small Core ML model that knows Persian letters, digits and half-spaces.
// It reads one straight line at a time; Vision finds the lines. Model: github.com/iw4p/ketab-ocr, Apache 2.0.
#import <Foundation/Foundation.h>
#include "core.h"

@interface KetabLine : NSObject
@property (readonly) double confidence;                // mean over the letters, 0...1
@property (readonly) NSMutableData *letters;           // VQLetter, in reading order; x in the straightened picture
- (void)getBox:(double[4])box from:(double)x0 to:(double)x1;   // in the page picture, pixels, y down
@end

BOOL VQKetabWorks(void);        // slow the first time after a macOS or Soragh update: it tests the model
NSString *VQKetabStatus(void);  // for people
// Corners in pixels of a tightly packed gray picture, y down. nil when there is nothing to read.
KetabLine *VQKetabRead(const uint8_t *gray, int w, int h, const double topLeft[2], const double topRight[2], const double bottomLeft[2]);

// What the model gets to see: 48 rows of *stride numbers, ink 1, paper 0, of which *used are filled. For making training lines.
NSData *VQKetabPicture(const uint8_t *gray, int w, int h, const double topLeft[2], const double topRight[2], const double bottomLeft[2], int *used, int *stride);

int VQKetabFindMode(void (^report)(NSString *));       // self test: the first processors that read a drawn line well, or -1. With a report all are tried
int VQKetabServe(int in, int out, int processors);                     // the helper process that runs the model, see Ketab.m
long VQKetabLost(void);                                // lines not read so far because the helper failed: such a page is worth another try
BOOL VQKetabCompile(NSURL *package, NSURL *compiled, NSError **error);   // for build.sh
