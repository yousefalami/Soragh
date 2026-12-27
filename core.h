// Soragh core: plain C, no Apple headers, so it can be tested anywhere.
#ifndef SORAGH_CORE_H
#define SORAGH_CORE_H
#include <stddef.h>
#include <stdint.h>

// Folds one code point for searching Persian/Arabic text.
// Returns 0 when the character should be ignored (diacritics, ZWNJ, tatweel...).
uint32_t vq_fold(uint32_t c);
// Letters of a page's text, without the lines that at least `times` (1 or more) of the pages near it have too: a web site's
// stamp is no reason to skip OCR. Digits count as equal, so "page 3 of 100" is a stamp too.
long vq_own_text(const uint32_t *page, long n, const uint32_t *const *near, const long *length, int pages, int times);
// For text read by an Arabic-only OCR model, which has no pe, che, zhe or gaf.
uint32_t vq_loose(uint32_t folded);

// Arabic letters and digits to the ones Persian uses: yeh, kaf, teh marbuta (heh with hamza), 0-9.
uint32_t vq_persian(uint32_t c);
// Is this folded text Arabic rather than Persian? Goes by common words; Persian when unsure.
int vq_looks_arabic(const uint32_t *folded, long n);

// First match of q in t at or after `from`, or -1.
long vq_find(const uint32_t *t, long n, const uint32_t *q, long m, long from);
// The same in text an Arabic-only model read. t went through vq_loose, q did not:
// such a model reads pe as be, but also as yeh. It also loses spaces, so a space in q is optional.
// *end gets the position after the match.
long vq_find_loose(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end);
// The same for text with the right letters, neither of them loosened: only the spaces are optional.
long vq_find_spaced(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end);
// The same for words spelled a little differently, as OCR leaves them. A match starts with a word. Letters that differ only
// in their dots or strokes (be and te, re and ze) count half; short words may differ less than long ones.
long vq_find_similar(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end);

// Searching for several words: where each of them (term 0, 1, ...) was found in t.
typedef struct { long from, to; int term; } VQPlace;
// Puts the places in order and finds passages of at most `words` words that have all the terms. out gets the first and last
// place of each, at most `room`; passages don't overlap. Returns how many. terms: at most 32.
long vq_near(const uint32_t *t, long n, VQPlace *place, long count, int terms, long words, long (*out)[2], long room);

// Finds the text block of a grayscale page (0 = black, 255 = white, top row first).
// box = {x0, y0, x1, y1}, x1/y1 exclusive. Returns 1 when a block was found.
int vq_content_box(const uint8_t *gray, int w, int h, int box[4]);

// Corrects a line read by an Arabic-only model from a second reading by a Persian one: pe, che,
// zhe, gaf, and the digits 4 and 6, whose Persian shapes the first model doesn't know.
// A digit only changes when the rest of its number is the same in both readings.
// Everything else in `line` stays. Returns the number of characters changed.
int vq_repair(uint32_t *line, long n, const uint32_t *second, long m);

// ---- One printed line, for a line recognizer ----
// Pictures are grayscale, 0 = black, top row first.

// Where a line lies in its page picture: the corners of its box in pixels, y down.
typedef struct { double x, y, ux, uy; int w, h; } VQCut;   // position of pixel 0,0 and the step to the right
VQCut vq_cut(const double topLeft[2], const double topRight[2], const double bottomLeft[2], double marginV, double marginH);
void vq_cut_pixels(const uint8_t *page, int pw, int ph, VQCut c, uint8_t *out);     // out: c.w * c.h
void vq_cut_point(VQCut c, double x, double y, double out[2]);                      // back to the page picture

// Lines the finder missed: gaps of twice the usual distance or more between a line and the next one under it.
// line, out: corners top left x, y, top right x, y, bottom left x, y, y down. after[k]: the line out[k] comes after.
// Only places to look at: most gaps are empty. Returns the number of places, at most `room`.
int vq_missing_lines(const double (*line)[6], int n, double (*out)[6], int *after, int room);
// Is there text at such a place, as dark as in the line `beside`? Then cuts off long empty ends. Text shining through
// the paper and a ruled line don't count.
int vq_trim_line(const uint8_t *page, int pw, int ph, const double beside[6], double place[6]);

// Lines on curved pages are bent, but the recognizer wants them straight. `out` has rows of 2 * w bytes, of which the
// returned number is used; pixel x, y came from column[x].x + y * dx, column[x].y + y * dy. column has room for 2 * w.
// band gets the rows [band[0], band[1]) of the middle line, without margins. Returns 0 when out of memory.
typedef struct { float x, y, dx, dy; } VQColumn;
int vq_straighten(const uint8_t *g, int w, int h, uint8_t *out, VQColumn *column, int band[2]);

// Vision takes two lines for one where something is stamped across them. If `line` (corners as for vq_cut) is much higher
// than `usual` and has two rows of ink, out gets the two lines and the result is 1. A big headline has only one row.
int vq_split_line(const uint8_t *page, int pw, int ph, const double line[6], double usual, double out[2][6]);

// Scales the rows [y0, y1) to `rows` rows: ink 1, paper 0. The picture's rows are `across` bytes apart.
// Returns the new width, at most `stride`.
int vq_line_input(const uint8_t *g, int across, int w, int h, int y0, int y1, int rows, int stride, float *out);

typedef struct { uint32_t c; float conf, x; } VQLetter;   // x: where it was seen
// Left to right as printed -> the order it is read in. Numbers and Latin words keep their direction.
void vq_reading_letters(VQLetter *s, long n);

// Three readings of one line: `s` is the most reliable one, `arabic` comes from a model without pe, che,
// zhe and gaf, `persian` from one with them. Where the other two agree against s, s is corrected.
// Numbers are never outvoted, and no letter loses its dots: small print loses them easily.
// s has room for `room` letters, *n is its length. Returns the number of corrections.
int vq_vote(VQLetter *s, long *n, long room, const uint32_t *arabic, long na, const uint32_t *persian, long np);
// Words s was unsure of (mean confidence below 0.7) are replaced by what the other reading has in their place, if the
// two agree on both sides of the word. Returns the number of words changed.
int vq_replace_doubtful(VQLetter *s, long *n, long room, const uint32_t *other, long m);
// Share of the letters of two readings that agree, 0 to 1. b may come from an Arabic-only model.
// A line of numbers, with at most one letter for every three digits (an index, a table).
int vq_mostly_digits(const uint32_t *s, long n);
double vq_agreement(const uint32_t *a, long na, const uint32_t *b, long nb);

// ---- OCR geometry ----
// "Upright" space: page space turned so the page reads upright (y still points up).
// Rectangles are {x0, y0, x1, y1} with x0 <= x1 and y0 <= y1.
typedef struct {
    double x0, y0, x1, y1;      // upright space
    int32_t start, len;         // UTF-16 range in the page's text
    int32_t line, conf;         // line number, confidence 0..100
} VQWord;

void vq_to_upright(int rotation, double r[4]);
void vq_from_upright(int rotation, double r[4]);

// Reading order of n line boxes: columns first, then top to bottom. order[] gets indexes.
void vq_reading_order(const double (*box)[4], int n, int rtl, int *order);

// Box of characters [from, from + len) of a line of `total` characters, assuming even widths.
void vq_slice(const double line[4], long total, long from, long len, int rtl, double out[4]);

// Word nearest to a point (or -1). *dist gets the distance, 0 when inside the word.
long vq_nearest_word(const VQWord *w, long n, double x, double y, double *dist);

// One word row of Tesseract's TSV output. `text` points into the buffer given to vq_next_tsv.
typedef struct { int left, top, width, height, line, conf; const char *text; long len; } VQTsv;
// Reads the next word. Start with *pos = 0 and a zeroed VQTsv; returns 0 at the end.
int vq_next_tsv(const char *buf, long size, long *pos, VQTsv *w);
#endif
