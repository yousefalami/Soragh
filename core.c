#include "core.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

uint32_t vq_fold(uint32_t c) {
    // Arabic marks, Quranic signs, tatweel, lone hamza, letter mark
    if ((c >= 0x064B && c <= 0x065F) || c == 0x0670 || (c >= 0x06D6 && c <= 0x06DC) ||
        (c >= 0x06DF && c <= 0x06E8 && c != 0x06E5 && c != 0x06E6) || (c >= 0x06EA && c <= 0x06ED) ||
        c == 0x0640 || c == 0x0621 || c == 0x061C) return 0;
    // ZWNJ, ZWJ, direction marks, BOM, soft hyphen
    if ((c >= 0x200B && c <= 0x200F) || (c >= 0x202A && c <= 0x202E) ||
        (c >= 0x2060 && c <= 0x2069) || c == 0xFEFF || c == 0x00AD) return 0;
    if (c <= 0x20 || c == 0x7F || c == 0xA0 || (c >= 0x2000 && c <= 0x200A) ||
        c == 0x2028 || c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000) return ' ';
    if (c >= 0x0660 && c <= 0x0669) return c - 0x0660 + '0';
    if (c >= 0x06F0 && c <= 0x06F9) return c - 0x06F0 + '0';
    switch (c) {
        case 0x0622: case 0x0623: case 0x0625: case 0x0671: return 0x0627;             // alef
        case 0x0624: return 0x0648;                                                     // waw
        case 0x0626: case 0x0649: case 0x064A: case 0x06D2: case 0x06D3: return 0x06CC; // yeh
        case 0x0643: return 0x06A9;                                                     // kaf
        case 0x0629: case 0x06BE: case 0x06C0: case 0x06C1:
        case 0x06C2: case 0x06C3: case 0x06D5: return 0x0647;                           // heh
        case 0x060C: return ','; case 0x061B: return ';';
        case 0x061F: return '?'; case 0x06D4: return '.';
        case 0x00AB: case 0x00BB: case 0x201C: case 0x201D: case 0x201E: case 0x201F: return '"';
        case 0x2018: case 0x2019: case 0x201A: case 0x201B: return '\'';
        case 0x2010: case 0x2011: case 0x2012: case 0x2013: case 0x2014: case 0x2015:
        case 0x2212: return '-';
    }
    return c;
}

static int line_end(uint32_t c) { return c == '\n' || c == '\r' || c == 0x2028 || c == 0x2029; }

// The next letter of a line, folded, every digit the same. 0 at the end of the line.
static uint32_t line_letter(const uint32_t *s, long n, long *i) {
    while (*i < n && !line_end(s[*i])) {
        uint32_t c = vq_fold(s[(*i)++]);
        if (c && c != ' ') return c >= '0' && c <= '9' ? '0' : c;
    }
    return 0;
}

long vq_own_text(const uint32_t *page, long n, const uint32_t *const *near, const long *length, int pages, int times) {
    long own = 0;
    for (long a = 0; a < n; a++) {
        long i = a, letters = 0;
        while (line_letter(page, n, &i)) letters++;
        int on = 0;
        for (int k = 0; letters && k < pages; k++) {
            int seen = 0;
            for (long b = 0; !seen && b < length[k]; b++) {
                long p = a, q = b;
                uint32_t c, d;
                do { c = line_letter(page, n, &p); d = line_letter(near[k], length[k], &q); } while (c && c == d);
                seen = c == d;
                while (q < length[k] && !line_end(near[k][q])) q++;
                b = q;
            }
            on += seen;
        }
        if (on < times) own += letters;
        a = i;
    }
    return own;
}

uint32_t vq_loose(uint32_t c) {
    switch (c) {
        case 0x067E: return 0x0628;   // pe  -> be
        case 0x0686: return 0x062C;   // che -> jim
        case 0x0698: return 0x0632;   // zhe -> ze
        case 0x06AF: return 0x06A9;   // gaf -> kaf
    }
    return c;
}

uint32_t vq_persian(uint32_t c) {
    if (c >= 0x0660 && c <= 0x0669) return c - 0x0660 + 0x06F0;
    switch (c) {
        case 0x0649: case 0x064A: return 0x06CC;
        case 0x0643: return 0x06A9;
        case 0x0629: return 0x06C0;
    }
    return c;
}

int vq_looks_arabic(const uint32_t *t, long n) {
    // Words only one of the two languages uses, in folded spelling.
    static const uint32_t persian[][5] = {
        {0x627,0x633,0x62A}, {0x627,0x632}, {0x6A9,0x647}, {0x631,0x627}, {0x628,0x647}, {0x627,0x6CC,0x646}, {0x62F,0x631},
        {0x645,0x6CC}, {0x628,0x627}, {0x628,0x631,0x627,0x6CC}, {0x634,0x62F}, {0x628,0x648,0x62F}, {0x647,0x627,0x6CC},
        {0x6CC,0x6A9}, {0x62E,0x648,0x62F} };   // ast az ke ra be in dar mi ba baraye shod bud haye yek khod
    static const uint32_t arabic[][5] = {
        {0x641,0x6CC}, {0x627,0x644,0x6CC}, {0x639,0x646}, {0x647,0x630,0x627}, {0x647,0x630,0x647}, {0x630,0x644,0x6A9},
        {0x627,0x644,0x62A,0x6CC}, {0x627,0x644,0x630,0x6CC} };   // fi ila an hadha hadhihi dhalik allati alladhi
    long fa = 0, ar = 0, words = 0;
    for (long i = 0; i < n;) {
        while (i < n && t[i] == ' ') i++;
        long a = i;
        while (i < n && t[i] != ' ') i++;
        long len = i - a;
        words += len >= 2;
        if (len >= 2 && len <= 4) {
            for (size_t k = 0; k < sizeof persian / sizeof *persian; k++)
                if (!persian[k][len] && persian[k][len - 1] && !memcmp(persian[k], t + a, (size_t)len * sizeof *t)) fa++;
            for (size_t k = 0; k < sizeof arabic / sizeof *arabic; k++)
                if (!arabic[k][len] && arabic[k][len - 1] && !memcmp(arabic[k], t + a, (size_t)len * sizeof *t)) ar++;
        }
        if (len >= 5 && t[a] == 0x627 && t[a + 1] == 0x644) ar++;   // the article al-
    }
    return ar > fa && ar * 8 >= words;   // a list of names has al- here and there, Arabic has it everywhere
}

static int is_digit(uint32_t c) { return c >= '0' && c <= '9'; }

static long find_spaced(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end, int arabic) {
    while (m > 0 && *q == ' ') { q++; m--; }
    if (m <= 0 || from < 0) return -1;
    for (long i = from; i < n; i++) {
        long k = 0, j = i;
        for (; k < m; k++) {
            if (q[k] == ' ') { if (j < n && t[j] == ' ') j++; continue; }
            if (j >= n || !(arabic ? t[j] == vq_loose(q[k]) || (q[k] == 0x067E && t[j] == 0x06CC) : t[j] == q[k])) break;
            j++;
        }
        if (k == m) { *end = j; return i; }
    }
    return -1;
}
long vq_find_loose(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end) {
    return find_spaced(t, n, q, m, from, end, 1);
}
long vq_find_spaced(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end) {
    return find_spaced(t, n, q, m, from, end, 0);
}

long vq_find(const uint32_t *t, long n, const uint32_t *q, long m, long from) {
    if (m <= 0 || from < 0) return -1;
    for (long i = from; i + m <= n; i++)
        if (t[i] == q[0] && !memcmp(t + i, q, (size_t)m * sizeof *t)) return i;
    return -1;
}

// Letters with the same shape under the dots, folded.
static uint32_t shape(uint32_t c) {
    switch (c) {
        case 0x067E: case 0x062A: case 0x062B: case 0x0646: case 0x06CC: return 0x0628;   // pe te se nun yeh: be
        case 0x062C: case 0x0686: case 0x062E: return 0x062D;                             // jim che khe: he
        case 0x0630: return 0x062F;                                                       // zal: dal
        case 0x0632: case 0x0698: return 0x0631;                                          // ze zhe: re
        case 0x0634: return 0x0633; case 0x0636: return 0x0635; case 0x0638: return 0x0637; case 0x063A: return 0x0639;
        case 0x0642: return 0x0641; case 0x06AF: return 0x06A9;                           // ghaf: fe, gaf: kaf
    }
    return c;
}

static int word_start(const uint32_t *t, long i) { return t[i] != ' ' && (i == 0 || t[i - 1] == ' ' || t[i - 1] < '0'); }
static int word_end(const uint32_t *t, long n, long i) { return i == n || t[i] == ' ' || t[i] < '0' || (t[i] > '9' && t[i] < 'A'); }

// Is what is left of the word an ending such as plural ha, haye or the short verb "is"?
static int ending(const uint32_t *t, long n, long i) {
    static const uint32_t list[][4] = { {0x647,0x627}, {0x647,0x627,0x6CC}, {0x6CC}, {0x627,0x646}, {0x627,0x645}, {0x627,0x62A}, {0x627,0x634} };
    for (size_t k = 0; k < sizeof list / sizeof *list; k++) {
        long l = 0;
        while (l < 4 && list[k][l] && i + l < n && t[i + l] == list[k][l]) l++;
        if ((l == 4 || !list[k][l]) && word_end(t, n, i + l)) return 1;
    }
    return 0;
}

long vq_find_similar(const uint32_t *t, long n, const uint32_t *q, long m, long from, long *end) {
    while (m > 0 && *q == ' ') { q++; m--; }
    if (m <= 0 || m > 200 || from < 0) return -1;
    long letters = 0;
    for (long k = 0; k < m; k++) letters += q[k] != ' ';
    // In halves of a letter. Numbers have to be right.
    int most = letters < 3 ? 0 : letters < 5 ? 1 : letters < 8 ? 2 : letters < 12 ? 3 : 4;
    int row[2][201];
    for (long i = from; i < n; i++) {
        if (!word_start(t, i)) continue;
        int best = most + 1;
        for (long k = 0; k <= m; k++) row[0][k] = k ? row[0][k - 1] + (q[k - 1] == ' ' ? 0 : 2) : 0;
        for (long j = 0; i + j < n; j++) {
            int *a = row[j & 1], *b = row[!(j & 1)], least;
            uint32_t c = t[i + j];
            least = b[0] = a[0] + (c == ' ' ? 0 : 2);
            for (long k = 1; k <= m; k++) {
                uint32_t p = q[k - 1];
                int d = a[k - 1] + (p == c ? 0 : p == ' ' || c == ' ' || is_digit(p) || is_digit(c) ? 9 : shape(p) == shape(c) ? 1 : 2);
                int drop = b[k - 1] + (p == ' ' ? 0 : is_digit(p) ? 9 : 2), extra = a[k] + (c == ' ' ? 0 : is_digit(c) ? 9 : 2);
                b[k] = d < drop ? (d < extra ? d : extra) : (drop < extra ? drop : extra);
                if (b[k] < least) least = b[k];
            }
            // A match with mistakes has to be the whole word, apart from its ending.
            if (c != ' ' && b[m] < best && (b[m] == 0 || word_end(t, n, i + j + 1) || ending(t, n, i + j + 1))) {
                best = b[m];
                *end = i + j + 1;
            }
            if (least > most || !best) break;
        }
        if (best <= most) return i;
    }
    return -1;
}

static int by_place(const void *a, const void *b) {
    const VQPlace *x = a, *y = b;
    if (x->from != y->from) return x->from < y->from ? -1 : 1;
    if (x->to != y->to) return x->to < y->to ? -1 : 1;
    return x->term - y->term;
}
long vq_near(const uint32_t *t, long n, VQPlace *p, long count, int terms, long words, long (*out)[2], long room) {
    if (count <= 0 || terms < 1 || terms > 32) return 0;
    qsort(p, (size_t)count, sizeof *p, by_place);
    long seen[32] = {0}, found = 0;
    int have = 0;
    for (long a = 0, b = 0; b < count && found < room; b++) {
        if (!seen[p[b].term]++) have++;
        while (have == terms) {
            if (seen[p[a].term] > 1) { seen[p[a++].term]--; continue; }
            // The shortest passage that ends here.
            long gaps = 0, to = p[a].to;
            for (long k = a; k <= b; k++) if (p[k].to > to) to = p[k].to;
            for (long i = p[a].from; i < to && i < n; i++) gaps += t[i] == ' ';
            if (gaps < words) {
                out[found][0] = a;
                out[found++][1] = b;
                memset(seen, 0, sizeof seen);
                have = 0;
                a = b + 1;
            } else {
                seen[p[a++].term]--;
                have--;
            }
        }
    }
    return found;
}

static int same_letter(uint32_t arabic, uint32_t persian) {   // both folded
    return arabic == persian || arabic == vq_loose(persian) || (persian == 0x067E && arabic == 0x06CC);
}

// The next number in t, such as 25/6/8, from *i on. Returns its length, 0 when there is none.
static long next_number(const uint32_t *t, long n, long *i) {
    while (*i < n && !is_digit(vq_fold(t[*i]))) ++*i;
    long e = *i;
    while (e < n && (is_digit(vq_fold(t[e])) || t[e] == '/')) e++;
    while (e > *i && t[e - 1] == '/') e--;
    return e - *i;
}

// 0: different numbers, 1: the same, 2: differ only where Persian 4 and 6 were misread
static int compare_numbers(const uint32_t *a, const uint32_t *b, long len) {
    int r = 1;
    for (long k = 0; k < len; k++) {
        uint32_t x = vq_fold(a[k]), y = vq_fold(b[k]);
        if (x == y) continue;
        if (!(y == '4' && (x == '2' || x == '3')) && !(y == '6' && (x == '2' || x == '3' || x == '4'))) return 0;
        r = 2;
    }
    return r;
}

static int repair_numbers(uint32_t *line, long n, const uint32_t *second, long m) {
    int changed = 0;
    for (long i = 0, len; (len = next_number(line, n, &i)); i += len) {
        long found = -1;
        int count = 0;
        for (long j = 0, l2; (l2 = next_number(second, m, &j)); j += l2) {
            int same = l2 == len ? compare_numbers(line + i, second + j, len) : 0;
            if (same == 1) { count = 0; break; }
            if (same == 2) { count++; found = j; }
        }
        if (count != 1) continue;   // nothing to correct, or no telling which
        for (long k = 0; k < len; k++) {
            uint32_t y = vq_fold(second[found + k]);
            if (y != vq_fold(line[i + k])) { line[i + k] = y - '0' + 0x06F0; changed++; }
        }
    }
    return changed;
}

int vq_repair(uint32_t *line, long n, const uint32_t *second, long m) {
    if (n <= 0 || m <= 0 || n > 2000 || m > 2000) return 0;
    // Edit distance over the characters that matter: spaces and joiners differ between engines.
    long *ai = malloc((size_t)(n + m) * sizeof *ai), a = 0, b = 0;
    if (!ai) return 0;
    long *bi = ai + n;
    for (long i = 0; i < n; i++) if (vq_fold(line[i]) > ' ') ai[a++] = i;
    for (long i = 0; i < m; i++) if (vq_fold(second[i]) > ' ') bi[b++] = i;
    long w = b + 1;
    int *d = malloc((size_t)((a + 1) * w) * sizeof *d), changed = repair_numbers(line, n, second, m);
    if (!d) { free(ai); return changed; }
    for (long i = 0; i <= a; i++) for (long j = 0; j <= b; j++) {
        if (!i || !j) { d[i * w + j] = (int)(2 * (i + j)); continue; }
        uint32_t x = vq_fold(line[ai[i - 1]]), y = vq_fold(second[bi[j - 1]]);
        int best = d[(i - 1) * w + j - 1] + (same_letter(x, y) ? 0 : is_digit(x) && is_digit(y) ? 1 : 3);
        if (d[(i - 1) * w + j] + 2 < best) best = d[(i - 1) * w + j] + 2;
        if (d[i * w + j - 1] + 2 < best) best = d[i * w + j - 1] + 2;
        d[i * w + j] = best;
    }
    for (long i = a, j = b; i > 0 && j > 0;) {
        uint32_t x = vq_fold(line[ai[i - 1]]), y = vq_fold(second[bi[j - 1]]);
        int cost = same_letter(x, y) ? 0 : is_digit(x) && is_digit(y) ? 1 : 3;
        if (d[i * w + j] == d[(i - 1) * w + j - 1] + cost) {
            // Pe is only taken for yeh at the start of a word, maybe after "and".
            long at = ai[i - 1];
            int start = at == 0 || vq_fold(line[at - 1]) <= ' ' ||
                        (vq_fold(line[at - 1]) == 0x0648 && (at == 1 || vq_fold(line[at - 2]) <= ' '));
            if (x != y && cost == 0 && (x != 0x06CC || start)) { line[at] = y; changed++; }
            i--; j--;
        } else if (d[i * w + j] == d[(i - 1) * w + j] + 2) i--;
        else j--;
    }
    free(d);
    free(ai);
    return changed;
}

// ---- One printed line ----

VQCut vq_cut(const double tl[2], const double tr[2], const double bl[2], double mv, double mh) {
    double w = hypot(tr[0] - tl[0], tr[1] - tl[1]), h = hypot(bl[0] - tl[0], bl[1] - tl[1]);
    VQCut c = {0};
    if (!(w >= 4 && h >= 4 && w < 20000 && h < 5000)) return c;
    c.ux = (tr[0] - tl[0]) / w;
    c.uy = (tr[1] - tl[1]) / w;
    c.w = (int)lround(w + 2 * mh * h);
    c.h = (int)lround(h + 2 * mv * h);
    c.x = tl[0] - c.ux * mh * h + c.uy * mv * h;
    c.y = tl[1] - c.uy * mh * h - c.ux * mv * h;
    return c;
}

void vq_cut_point(VQCut c, double x, double y, double out[2]) {
    out[0] = c.x + c.ux * x - c.uy * y;
    out[1] = c.y + c.uy * x + c.ux * y;
}

void vq_cut_pixels(const uint8_t *page, int pw, int ph, VQCut c, uint8_t *out) {
    for (int y = 0; y < c.h; y++) for (int x = 0; x < c.w; x++) {
        double p[2];
        vq_cut_point(c, x, y, p);
        double fx = floor(p[0]), fy = floor(p[1]), v = 255;
        if (fx >= 0 && fy >= 0 && fx + 1 < pw && fy + 1 < ph) {
            const uint8_t *q = page + (long)fy * pw + (long)fx;
            double a = p[0] - fx, b = p[1] - fy;
            v = (q[0] * (1 - a) + q[1] * a) * (1 - b) + (q[pw] * (1 - a) + q[pw + 1] * a) * b;
        }
        out[(long)y * c.w + x] = (uint8_t)(v + 0.5);
    }
}

static int percentile(const long hist[256], long n, double q) {
    long sum = 0, want = (long)(q * (double)(n - 1));
    for (int i = 0; i < 256; i++) if ((sum += hist[i]) > want) return i;
    return 255;
}

enum { STRIPS = 96, PARTS = 16 };

int vq_straighten(const uint8_t *g, int w, int h, uint8_t *out, VQColumn *column, int band[2]) {
    band[0] = 0;
    band[1] = h;
    if (w < STRIPS || h < 8) {
        for (int y = 0; y < h; y++) memcpy(out + (long)y * 2 * w, g + (long)y * w, (size_t)w);
        for (int x = 0; x < w; x++) column[x] = (VQColumn){ (float)x, 0, 0, 1 };
        return w;
    }
    int reach = h * 6 / 10, room = h / 5 > 1 ? h / 5 : 1, states = 2 * room + 1;
    int *ink = calloc((size_t)(STRIPS + 1) * (size_t)h, sizeof *ink);
    double *cost = malloc((size_t)PARTS * (size_t)states * sizeof *cost);
    int *back = malloc((size_t)PARTS * (size_t)states * sizeof *back);
    double *bend = malloc((size_t)w * 2 * sizeof *bend);
    if (!ink || !cost || !back || !bend) { free(ink); free(cost); free(back); free(bend); return 0; }
    int *row = ink + (long)STRIPS * h;
    long hist[256] = {0}, all = (long)w * h;
    for (long i = 0; i < all; i++) hist[g[i]]++;
    int lo = percentile(hist, all, .01), paper = percentile(hist, all, .9), t = lo + (paper - lo) / 2;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) ink[(long)x * STRIPS / w * h + y] += g[(long)y * w + x] <= t;

    // The slope and bend that make the rows of ink sharpest, first roughly, then finely.
    double A = 0, B = 0, best = -1;
    for (int pass = 0; pass < 2; pass++) {
        double a0 = A, b0 = B, step = pass ? 1 : 4, ra = pass ? 4 : reach, rb = pass ? 4 : reach / 2;
        for (double a = a0 - ra; a <= a0 + ra; a += step) for (double b = b0 - rb; b <= b0 + rb; b += step) {
            memset(row, 0, (size_t)h * sizeof *row);
            for (int k = 0; k < STRIPS; k++) {
                double u = (2 * k + 1.0) / STRIPS - 1;
                int o = (int)lround(a * u + b * (u * u - 1 / 3.0));
                for (int y = o < 0 ? -o : 0; y < h && y + o < h; y++) row[y] += ink[k * h + y + o];
            }
            double q = 0;
            for (int y = 0; y < h; y++) q += (double)row[y] * row[y];
            q *= 1 - .02 * (fabs(a) + fabs(b)) / h;
            if (q > best) { best = q; A = a; B = b; }
        }
    }
    // Then let each part of the line move a little on its own, near the spine pages bend sharply.
    double base[STRIPS], own[PARTS] = {0};
    for (int k = 0; k < STRIPS; k++) { double u = (2 * k + 1.0) / STRIPS - 1; base[k] = A * u + B * (u * u - 1 / 3.0); }
    for (int pass = 0; pass < 2; pass++) {
        memset(row, 0, (size_t)h * sizeof *row);
        for (int k = 0; k < STRIPS; k++) {
            int o = (int)lround(base[k] + own[k * PARTS / STRIPS]);
            for (int y = o < 0 ? -o : 0; y < h && y + o < h; y++) row[y] += ink[k * h + y + o];
        }
        double norm = 1;
        for (int y = 0; y < h; y++) norm += (double)row[y] * row[y];
        for (int p = 0; p < PARTS; p++) for (int s = 0; s < states; s++) {
            double match = 0;
            for (int k = p * STRIPS / PARTS; k < (p + 1) * STRIPS / PARTS; k++) {
                int o = (int)lround(base[k]) + s - room;
                for (int y = o < 0 ? -o : 0; y < h && y + o < h; y++) match += (double)row[y] * ink[k * h + y + o];
            }
            double c = -match / norm * PARTS + .5 * fabs((double)(s - room)) / h;
            int from = s;
            if (p) {
                double low = 1e300;
                for (int r = 0; r < states; r++) {
                    double d = (double)(s - r) / h, v = cost[(p - 1) * states + r] + 60 * d * d;
                    if (v < low) { low = v; from = r; }
                }
                c += low;
            }
            cost[p * states + s] = c;
            back[p * states + s] = from;
        }
        int s = 0;
        for (int r = 1; r < states; r++) if (cost[(PARTS - 1) * states + r] < cost[(PARTS - 1) * states + s]) s = r;
        for (int p = PARTS - 1; p >= 0; p--) { own[p] = s - room; s = back[p * states + s]; }
    }
    // How far down the line is at each x, without corners.
    double *smooth = bend + w;
    for (int x = 0; x < w; x++) {
        double u = 2 * (x + .5) / w - 1, at = (x + .5) * PARTS / w - .5;
        int p = at < 0 ? 0 : at >= PARTS - 1 ? PARTS - 2 : (int)at;
        double f = at - p;   // past the middle of the last part the bend goes on
        bend[x] = A * u + B * (u * u - 1 / 3.0) + own[p] * (1 - f) + own[p + 1] * f;
    }
    int reachX = w / PARTS / 2;
    for (int x = 0; x < w; x++) {
        int r = x < w - 1 - x ? x : w - 1 - x;
        if (r > reachX) r = reachX;
        double sum = 0;
        for (int i = -r; i <= r; i++) sum += bend[x + i];
        smooth[x] = sum / (2 * r + 1);
    }
    // Walk along it, with every column at a right angle to the line.
    int wide = 2 * w, n = 0;
    double middle = h / 2.0;
    memset(row, 0, (size_t)h * sizeof *row);
    for (double at = 0; at < w && n < wide; n++) {
        int x = (int)at, a = x > h / 8 ? x - h / 8 : 0, b = x + h / 8 < w ? x + h / 8 : w - 1;
        double slope = (smooth[b] - smooth[a]) / (b - a), size = sqrt(1 + slope * slope);
        double dx = -slope / size, dy = 1 / size;
        column[n] = (VQColumn){ (float)(at - middle * dx), (float)(middle + smooth[x] - middle * dy), (float)dx, (float)dy };
        for (int y = 0; y < h; y++) {
            double fx = column[n].x + y * dx, fy = column[n].y + y * dy, v = paper;
            int px = (int)floor(fx), py = (int)floor(fy);
            if (px >= 0 && py >= 0 && px + 1 < w && py + 1 < h) {
                const uint8_t *q = g + (long)py * w + px;
                fx -= px;
                fy -= py;
                v = (q[0] * (1 - fx) + q[1] * fx) * (1 - fy) + (q[w] * (1 - fx) + q[w + 1] * fx) * fy;
            }
            out[(long)y * wide + n] = (uint8_t)(v + .5);
            row[y] += v <= t;
        }
        at += 1 / size;
    }
    // The middle line: from the strongest row near the centre outwards, with the dots and marks around it.
    int c = h / 2;
    double top = -1;
    for (int y = h / 4; y < h * 3 / 4; y++) {
        double v = row[y] * (1 - .8 * fabs(y - h / 2.0) / (h / 2.0));
        if (v > top) { top = v; c = y; }
    }
    int low = row[c] / 25 > 2 ? row[c] / 25 : 2, some = n * 3 / 1000 > 1 ? n * 3 / 1000 : 1, a = c, b = c;
    while (a > 0 && row[a - 1] > low) a--;
    while (b < h && row[b] > low) b++;
    for (int side = 0; side < 2; side++) {
        int gap = (b - a) * 12 / 100 > 1 ? (b - a) * 12 / 100 : 1, far = (b - a) * 3 / 10, e = side ? b : a;
        for (int i = 0, miss = 0; i < far && miss <= gap; i++) {
            int y = side ? b + i : a - 1 - i;
            if (y < 0 || y >= h) break;
            if (row[y] > some) { e = side ? y + 1 : y; miss = 0; } else miss++;
        }
        if (side) b = e; else a = e;
    }
    if (b - a >= 4) { band[0] = a; band[1] = b; }
    free(ink); free(cost); free(back); free(bend);
    return n;
}

static double middle_at(const double q[6], double x) {   // the line's middle, y, at x
    double y0 = (q[1] + q[5]) / 2, slope = q[2] > q[0] ? (q[3] - q[1]) / (q[2] - q[0]) : 0;
    return y0 + slope * (x - (q[0] + q[4]) / 2);
}
static double height_of(const double q[6]) { return hypot(q[4] - q[0], q[5] - q[1]); }
static double shared(const double a[6], const double b[6], double *x) {   // width both have; x: its middle
    double lo = a[0] > b[0] ? a[0] : b[0], hi = a[2] < b[2] ? a[2] : b[2];
    if (x) *x = (lo + hi) / 2;
    return hi - lo;
}
static int by_size(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}
int vq_missing_lines(const double (*line)[6], int n, double (*out)[6], int *after, int room) {
    if (n < 4) return 0;
    int *next = malloc((size_t)n * sizeof *next), found = 0, m = 0;
    double *step = malloc((size_t)n * 2 * sizeof *step), *sorted = step + n;
    if (!next || !step) { free(next); free(step); return 0; }
    for (int i = 0; i < n; i++) {
        next[i] = -1;
        step[i] = 1e30;
        for (int j = 0; j < n; j++) {
            double wi = line[i][2] - line[i][0], wj = line[j][2] - line[j][0], x;
            if (j == i || shared(line[i], line[j], &x) < .5 * (wi < wj ? wi : wj)) continue;
            double d = middle_at(line[j], x) - middle_at(line[i], x);
            if (d > height_of(line[i]) * .3 && d < step[i]) { step[i] = d; next[i] = j; }
        }
        if (next[i] >= 0) sorted[m++] = step[i];
    }
    if (m >= 3) {
        qsort(sorted, (size_t)m, sizeof *sorted, by_size);
        double usual = sorted[m / 2];
        for (int i = 0; i < n; i++) {
            if (next[i] < 0 || step[i] < 1.65 * usual || step[i] > 4.5 * usual) continue;
            const double *a = line[i], *b = line[next[i]];
            double x0 = a[0] < b[0] ? a[0] : b[0], x1 = a[2] > b[2] ? a[2] : b[2];
            double h = height_of(a) < height_of(b) ? height_of(a) : height_of(b);
            if (h > 1.2 * usual) h = 1.2 * usual;
            int k = (int)(step[i] / usual + .5) - 1;
            for (int p = 1; p <= k && found < room; p++) {
                double t = (double)p / (k + 1);
                double y0 = middle_at(a, x0) * (1 - t) + middle_at(b, x0) * t, y1 = middle_at(a, x1) * (1 - t) + middle_at(b, x1) * t;
                double q[6] = { x0, y0 - h / 2, x1, y1 - h / 2, x0, y0 + h / 2 };
                int taken = 0;
                for (int j = 0; j < n && !taken; j++) {   // a line that is there, for example a signature at the side
                    double x, w = shared(q, line[j], &x);
                    if (w <= 0 || fabs(middle_at(q, x) - middle_at(line[j], x)) >= .5 * usual) continue;
                    taken = w > .2 * (line[j][2] - line[j][0]) || w > .2 * (q[2] - q[0]);
                    double slope = (q[3] - q[1]) / (q[2] - q[0]), cut = line[j][0] > q[0] ? line[j][0] - h / 4 : line[j][2] + h / 4;
                    if (taken) break;
                    if (line[j][0] > q[0]) { q[3] = q[1] + slope * (cut - q[0]); q[2] = cut; }
                    else { double down = slope * (cut - q[0]); q[1] += down; q[5] += down; q[0] = q[4] = cut; }
                    taken = q[2] - q[0] < 2 * h;
                }
                if (taken) continue;
                memcpy(out[found], q, sizeof q);
                after[found++] = i;
            }
        }
    }
    free(next);
    free(step);
    return found;
}

int vq_trim_line(const uint8_t *page, int pw, int ph, const double beside[6], double place[6]) {
    VQCut a = vq_cut(beside, beside + 2, beside + 4, 0, 0), b = vq_cut(place, place + 2, place + 4, 0, 0);
    if (a.w < 8 || a.h < 8 || b.w < 8 || b.h < 8) return 0;
    long na = (long)a.w * a.h, nb = (long)b.w * b.h;
    uint8_t *g = malloc((size_t)(na > nb ? na : nb));
    if (!g) return 0;
    long hist[256] = {0}, dark = 0, there = 0;
    vq_cut_pixels(page, pw, ph, a, g);
    for (long i = 0; i < na; i++) hist[g[i]]++;
    int ink = percentile(hist, na, .03), paper = percentile(hist, na, .6), limit = (ink + paper) / 2;
    for (int i = 0; i <= limit; i++) dark += hist[i];
    vq_cut_pixels(page, pw, ph, b, g);
    int first = b.w, last = -1, rows = 0;
    for (int y = b.h / 6; y < b.h - b.h / 6; y++) {   // not the edges: tails of the lines above and below
        int some = 0;
        for (int x = 0; x < b.w; x++) if (g[(long)y * b.w + x] <= limit) {
            some++;
            if (x < first) first = x;
            if (x > last) last = x;
        }
        there += some;
        rows += some > 1;
    }
    free(g);
    // At least a short word's worth of ink, and not all of it in a few rows.
    if (paper - ink < 30 || there < (double)dark / na * b.h * b.h || rows < b.h / 4) return 0;
    double from = first > 3 * b.h ? first - b.h / 4 : 0, to = b.w - last > 3 * b.h ? last + b.h / 4 : b.w, p[2], q[2], r[2];
    vq_cut_point(b, from, 0, p);
    vq_cut_point(b, to, 0, q);
    vq_cut_point(b, from, b.h, r);
    double all[6] = { p[0], p[1], q[0], q[1], r[0], r[1] };
    memcpy(place, all, sizeof all);
    return 1;
}

int vq_split_line(const uint8_t *page, int pw, int ph, const double line[6], double usual, double out[2][6]) {
    if (!(usual > 4) || height_of(line) < 2.2 * usual) return 0;
    VQCut c = vq_cut(line, line + 2, line + 4, 0, 0);
    if (c.w < 8 || c.h < 16) return 0;
    long n = (long)c.w * c.h, hist[256] = {0}, all = 0, above = 0;
    uint8_t *g = malloc((size_t)n);
    long *row = calloc((size_t)c.h * 2, sizeof *row), *soft = row + c.h;
    if (!g || !row) { free(g); free(row); return 0; }
    vq_cut_pixels(page, pw, ph, c, g);
    for (long i = 0; i < n; i++) hist[g[i]]++;
    int ink = percentile(hist, n, .03), paper = percentile(hist, n, .6), limit = (ink + paper) / 2;
    for (long i = 0; i < n; i++) if (g[i] <= limit) { row[i / c.w]++; all++; }
    free(g);
    int reach = (int)(usual * .08);
    for (int y = 0; y < c.h; y++) for (int k = -reach; k <= reach; k++) if (y + k >= 0 && y + k < c.h) soft[y] += row[y + k];
    int cut = 0;
    for (int y = c.h * 3 / 10; y <= c.h * 7 / 10; y++) if (!cut || soft[y] < soft[cut]) cut = y;
    long top = 0, bottom = 0;
    for (int y = 0; y < c.h; y++) {
        if (y < cut) { above += row[y]; if (soft[y] > top) top = soft[y]; }
        else if (soft[y] > bottom) bottom = soft[y];
    }
    int two = paper - ink >= 30 && above * 4 >= all && (all - above) * 4 >= all && top >= 3 * soft[cut] && bottom >= 3 * soft[cut];
    free(row);
    if (!two) return 0;
    for (int k = 0; k < 2; k++) {
        vq_cut_point(c, 0, k ? cut : 0, out[k]);
        vq_cut_point(c, c.w, k ? cut : 0, out[k] + 2);
        vq_cut_point(c, 0, k ? c.h : cut, out[k] + 4);
    }
    return 1;
}

int vq_line_input(const uint8_t *g, int across, int w, int h, int y0, int y1, int rows, int stride, float *out) {
    if (y0 < 0) y0 = 0;
    if (y1 > h) y1 = h;
    memset(out, 0, (size_t)rows * (size_t)stride * sizeof *out);
    if (w < 1 || y1 <= y0) return 0;
    long hist[256] = {0}, n = (long)w * (y1 - y0);
    for (int y = y0; y < y1; y++) for (int x = 0; x < w; x++) hist[g[(long)y * across + x]]++;
    int lo = percentile(hist, n, .01), hi = percentile(hist, n, .99);
    int faint = hi - lo < 100 && hi - lo >= 25;   // only faint print is stretched: the model knows normal paper
    double k = faint ? 255.0 / (hi - lo) : 1, base = faint ? lo : 0, sy = (y1 - y0) / (double)rows;
    int nw = (int)lround(w / sy);
    nw = nw < 8 ? 8 : nw;
    if (nw > stride) nw = stride;
    double sx = w / (double)nw;
    for (int r = 0; r < rows; r++) for (int c = 0; c < nw; c++) {
        double ya = y0 + r * sy, yb = ya + sy, xa = c * sx, xb = xa + sx, sum = 0, area = 0;
        for (int y = (int)ya; y < yb && y < y1; y++) for (int x = (int)xa; x < xb && x < w; x++) {
            double q = ((yb < y + 1 ? yb : y + 1) - (ya > y ? ya : y)) * ((xb < x + 1 ? xb : x + 1) - (xa > x ? xa : x));
            sum += q * g[(long)y * across + x];
            area += q;
        }
        double v = area > 0 ? (sum / area - base) * k : 255;
        out[(long)r * stride + c] = (float)(1 - (v < 0 ? 0 : v > 255 ? 255 : v) / 255);
    }
    return nw;
}

static int is_latin(uint32_t c) { return ((c | 32) >= 'a' && (c | 32) <= 'z') || (c >= 0xC0 && c < 0x250 && c != 0xD7 && c != 0xF7); }
static uint32_t mirrored(uint32_t c) {
    static const uint32_t pairs[] = { '(', ')', '[', ']', '{', '}', '<', '>', 0xAB, 0xBB, 0x2039, 0x203A };
    for (int i = 0; i < 12; i++) if (pairs[i] == c) return pairs[i ^ 1];
    return c;
}
static void reverse(VQLetter *s, long n) {
    for (long i = 0; i < n / 2; i++) { VQLetter t = s[i]; s[i] = s[n - 1 - i]; s[n - 1 - i] = t; }
}
void vq_reading_letters(VQLetter *s, long n) {
    int rtl = 0, latin_too = 0, numbers = 0;
    for (long i = 0; i < n; i++) {
        uint32_t c = s[i].c;
        if (is_latin(c)) latin_too = 1;
        else if (c >= 0x600 && c < 0x700) { if (is_digit(vq_fold(c))) numbers = 1; else rtl = 1; }
    }
    if (!rtl && (!numbers || latin_too)) return;   // Persian numbers alone follow each other from right to left too
    reverse(s, n);
    for (long i = 0; i < n;) {
        if (!is_latin(s[i].c) && !is_digit(vq_fold(s[i].c))) { s[i].c = mirrored(s[i].c); i++; continue; }
        long e = i + 1;   // up to the last digit or Latin letter of this run
        int latin = is_latin(s[i].c);
        for (long j = i + 1; j < n; j++) {   // a Persian comma ends it: it stands between numbers, not in them
            uint32_t c = s[j].c, f = vq_fold(c);
            if (is_latin(c) || is_digit(f)) { latin |= is_latin(c); e = j + 1; }
            else if (!(f == '.' || f == '/' || f == ':' || c == ',' || f == '-' || c == 0x066B || c == 0x066C || (latin && f == ' '))) break;
        }
        reverse(s + i, e - i);
        i = e;
    }
}

static int is_letter(uint32_t f) { return is_latin(f) || (f >= 0x0620 && f < 0x0700 && f != 0x066A && f != 0x066B && f != 0x066C); }
static uint32_t undotted(uint32_t f) {   // the letter that is left when the dots are lost
    switch (f) {
        case 0x062C: case 0x0686: case 0x062E: return 0x062D;
        case 0x0630: return 0x062F;
        case 0x0632: case 0x0698: return 0x0631;
        case 0x0634: return 0x0633;
        case 0x0636: return 0x0635;
        case 0x0638: return 0x0637;
        case 0x063A: return 0x0639;
    }
    return 0;
}

typedef struct { long *at, n; uint32_t *f; } Marks;   // the characters that matter, folded, and where they are
static void add_mark(Marks *m, long at, uint32_t c) {
    uint32_t f = vq_fold(c);
    if (f > ' ') { m->at[m->n] = at; m->f[m->n++] = f; }
}
static int align_cost(uint32_t x, uint32_t y, int arabic) {   // y from the other reading
    if (x == y || (arabic && (vq_loose(x) == vq_loose(y) || (x == 0x067E && y == 0x06CC)))) return 0;
    return (is_letter(x) || is_digit(x)) == (is_letter(y) || is_digit(y)) ? 3 : 4;
}
// match[i] gets the index in b of what a[i] corresponds to, or -1. Returns the number of equal ones, -1 without memory.
static long align(const Marks *a, const Marks *b, int arabic, long *match) {
    long w = b->n + 1, equal = 0;
    int *d = malloc((size_t)((a->n + 1) * w) * sizeof *d);
    if (!d) return -1;
    for (long i = 0; i <= a->n; i++) for (long j = 0; j <= b->n; j++) {
        if (!i || !j) { d[i * w + j] = (int)(2 * (i + j)); continue; }
        int best = d[(i - 1) * w + j - 1] + align_cost(a->f[i - 1], b->f[j - 1], arabic);
        if (d[(i - 1) * w + j] + 2 < best) best = d[(i - 1) * w + j] + 2;
        if (d[i * w + j - 1] + 2 < best) best = d[i * w + j - 1] + 2;
        d[i * w + j] = best;
    }
    for (long i = 0; i < a->n; i++) match[i] = -1;
    for (long i = a->n, j = b->n; i > 0 && j > 0;) {
        int cost = align_cost(a->f[i - 1], b->f[j - 1], arabic);
        if (d[i * w + j] == d[(i - 1) * w + j - 1] + cost) { match[--i] = --j; equal += !cost; }
        else if (d[i * w + j] == d[(i - 1) * w + j] + 2) i--;
        else j--;
    }
    free(d);
    return equal;
}

// What separates mark i from the next one: 0 nothing, ' ' or a half-space.
static uint32_t separator(const uint32_t *s, const Marks *m, long i) {
    uint32_t r = 0;
    for (long k = m->at[i] + 1; k < m->at[i + 1]; k++) {
        if (vq_fold(s[k]) == ' ') return ' ';
        if (s[k] == 0x200C) r = s[k];
    }
    return r;
}

enum { LONGEST = 2000 };
static int marks(Marks *m, long n) {
    m->n = 0;
    m->at = malloc((size_t)(n + 1) * sizeof *m->at);
    m->f = malloc((size_t)(n + 1) * sizeof *m->f);
    return m->at && m->f;
}
static void drop(Marks *m) { free(m->at); free(m->f); }

int vq_mostly_digits(const uint32_t *s, long n) {
    long digits = 0, letters = 0;
    for (long i = 0; i < n; i++) {
        uint32_t f = vq_fold(s[i]);
        if (f >= '0' && f <= '9') digits++;
        else if (f > '@') letters++;
    }
    return digits >= 2 && digits >= 3 * letters;
}

double vq_agreement(const uint32_t *a, long na, const uint32_t *b, long nb) {
    if (na <= 0 || nb <= 0 || na > LONGEST || nb > LONGEST) return 0;
    Marks x, y;
    int okx = marks(&x, na), oky = marks(&y, nb);
    long *match = malloc((size_t)na * sizeof *match), equal = 0;
    if (okx && oky && match) {
        for (long i = 0; i < na; i++) add_mark(&x, i, a[i]);
        for (long i = 0; i < nb; i++) add_mark(&y, i, b[i]);
        equal = align(&x, &y, 1, match);
    }
    double r = equal > 0 ? (double)equal / (x.n > y.n ? x.n : y.n) : 0;
    free(match); drop(&x); drop(&y);
    return r;
}

int vq_vote(VQLetter *s, long *n, long room, const uint32_t *ar, long na, const uint32_t *fa, long np) {
    if (*n <= 0 || na <= 0 || np <= 0 || *n > LONGEST || na > LONGEST || np > LONGEST) return 0;
    Marks k, a, p;
    int ok = marks(&k, *n), changed = 0;
    ok &= marks(&a, na);
    ok &= marks(&p, np);
    long *ma = malloc((size_t)*n * sizeof *ma), *mp = malloc((size_t)*n * sizeof *mp);
    uint32_t *text = malloc((size_t)*n * sizeof *text);
    if (!ok || !ma || !mp || !text) goto done;
    for (long i = 0; i < *n; i++) { text[i] = s[i].c; add_mark(&k, i, s[i].c); }
    for (long i = 0; i < na; i++) add_mark(&a, i, ar[i]);
    for (long i = 0; i < np; i++) add_mark(&p, i, fa[i]);
    // A reading that differs in many places is a bad witness.
    if (align(&k, &a, 1, ma) * 100 < k.n * 80 || align(&k, &p, 0, mp) * 100 < k.n * 80) goto done;
    for (long i = 0; i < k.n; i++) {
        if (ma[i] < 0 || mp[i] < 0) continue;
        uint32_t x = k.f[i], v = a.f[ma[i]], t = p.f[mp[i]];
        if (x == t || !align_cost(x, v, 1) || align_cost(t, v, 1) || s[k.at[i]].conf >= .95f) continue;
        // The Persian zero is a dot.
        int zero = x == '.' && t == '0' && i > 0 && i + 1 < k.n && is_digit(k.f[i - 1]) && is_digit(k.f[i + 1]);
        if (zero) s[k.at[i]].c = 0x06F0;
        else if (is_letter(x) && is_letter(t) && t != undotted(x)) s[k.at[i]].c = vq_persian(fa[p.at[mp[i]]]);
        else continue;
        changed++;
    }
    for (long i = k.n - 2; i >= 0; i--) {   // from the end, so the positions before stay right
        if (ma[i] < 0 || ma[i + 1] != ma[i] + 1 || mp[i] < 0 || mp[i + 1] != mp[i] + 1) continue;
        if (!(is_letter(k.f[i]) || is_digit(k.f[i])) || !(is_letter(k.f[i + 1]) || is_digit(k.f[i + 1]))) continue;
        uint32_t mine = separator(text, &k, i), v = separator(ar, &a, ma[i]), t = separator(fa, &p, mp[i]);
        long at = k.at[i + 1];
        if (!mine && v && t && *n < room) {
            memmove(s + at + 1, s + at, (size_t)(*n - at) * sizeof *s);
            s[at] = (VQLetter){ t, 1, (s[at - 1].x + s[at + 1].x) / 2 };
            ++*n;
            changed++;
        } else if (mine == ' ' && !v && !t) {
            long q = k.at[i] + 1;
            while (vq_fold(s[q].c) != ' ') q++;
            if (s[q].conf >= .5f) continue;   // Vision leaves out many spaces
            memmove(s + q, s + q + 1, (size_t)(*n - q - 1) * sizeof *s);
            --*n;
            changed++;
        }
    }
done:
    free(ma); free(mp); free(text);
    drop(&k); drop(&a); drop(&p);
    return changed;
}

int vq_replace_doubtful(VQLetter *s, long *n, long room, const uint32_t *other, long m) {
    if (*n <= 0 || m <= 0 || *n > LONGEST || m > LONGEST) return 0;
    Marks k, o;
    int ok = marks(&k, *n), changed = 0;
    ok &= marks(&o, m);
    long *match = malloc((size_t)*n * sizeof *match);
    if (!ok || !match) goto done;
    for (long i = 0; i < *n; i++) add_mark(&k, i, s[i].c);
    for (long i = 0; i < m; i++) add_mark(&o, i, other[i]);
    if (align(&k, &o, 1, match) * 100 < k.n * 60) goto done;
    for (long e = *n, last = k.n; e > 0;) {   // words from the end, so the positions before stay right
        if (vq_fold(s[e - 1].c) == ' ') { e--; continue; }
        long a = e;
        double sum = 0;
        float x0 = s[e - 1].x, x1 = x0;
        for (; a > 0 && vq_fold(s[a - 1].c) != ' '; a--) {
            sum += s[a - 1].conf;
            if (s[a - 1].x < x0) x0 = s[a - 1].x;
            if (s[a - 1].x > x1) x1 = s[a - 1].x;
        }
        long len = e - a, first = last;   // marks [first, last) belong to this word
        while (first > 0 && k.at[first - 1] >= a) first--;
        long p = first - 1, q = last, from = 0, to = o.n;
        e = a;
        last = first;
        if (sum >= .7 * len || (p < 0 && q >= k.n)) continue;
        // Both neighbours must be the same in the two readings, to know which part of the other one to take.
        if (p >= 0) { if (match[p] < 0 || align_cost(k.f[p], o.f[match[p]], 1)) continue; from = match[p] + 1; }
        if (q < k.n) { if (match[q] < 0 || align_cost(k.f[q], o.f[match[q]], 1)) continue; to = match[q]; }
        if (to <= from) continue;
        long b = o.at[from], count = o.at[to - 1] + 1 - b;
        int letters = 0, numbers = 0;
        for (long i = first; i < q; i++) numbers |= is_digit(k.f[i]);
        for (long i = from; i < to; i++) { letters += is_letter(o.f[i]); numbers |= is_digit(o.f[i]); }
        if (!letters || numbers || count > 2 * len + 6 || *n + count - len > room) continue;
        memmove(s + a + count, s + a + len, (size_t)(*n - a - len) * sizeof *s);
        for (long i = 0; i < count; i++)
            s[a + i] = (VQLetter){ vq_persian(other[b + i]), .5f, count > 1 ? x1 - (x1 - x0) * (float)i / (float)(count - 1) : (x0 + x1) / 2 };
        *n += count - len;
        changed++;
    }
done:
    free(match);
    drop(&k); drop(&o);
    return changed;
}

// Joins inked runs separated by small gaps and returns the span of all runs that
// carry a meaningful share of the ink, so dust and thin edge shadows drop out.
static int span(const long *p, int a, int b, long minInk, int gap, double share, int *lo, int *hi) {
    long best = 0;
    for (int pass = 0; pass < 2; pass++) {
        int s = -1, e = -1; long ink = 0;
        if (pass) { *lo = -1; *hi = -1; }
        for (int i = a; i <= b; i++) {
            int on = i < b && p[i] >= minInk;
            if (s >= 0 && (i == b || (on && i - e > gap))) {
                if (!pass) { if (ink > best) best = ink; }
                else if (ink >= best * share) { if (*lo < 0) *lo = s; *hi = e; }
                s = -1; ink = 0;
            }
            if (on) { if (s < 0) s = i; e = i + 1; ink += p[i]; }
        }
        if (!best) return 0;
    }
    return *lo >= 0;
}

int vq_content_box(const uint8_t *g, int w, int h, int box[4]) {
    if (w < 16 || h < 16) return 0;
    long hist[256] = {0}, total = (long)w * h, sum = 0;
    for (long i = 0; i < total; i++) hist[g[i]]++;
    int paper = 0;
    for (; paper < 255; paper++) if ((sum += hist[paper]) * 100 >= total * 85) break;
    double t = paper * 0.62;
    int thr = (int)(t < 20 ? 20 : t > 200 ? 200 : t);

    int big = w > h ? w : h, ok = 0;
    long *col = calloc((size_t)big, sizeof *col), *row = calloc((size_t)big, sizeof *row);
    if (!col || !row) goto done;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++)
        if (g[(long)y * w + x] < thr) { col[x]++; row[y]++; }

    // Dark scanner borders: skip past the innermost mostly-dark line near each edge.
    int x0 = 0, x1 = w, y0 = 0, y1 = h;
    for (int i = 0; i < w * 15 / 100; i++) {
        if (col[i] > h * 0.5) x0 = i + 3;
        if (col[w - 1 - i] > h * 0.5) x1 = w - i - 3;
    }
    for (int i = 0; i < h * 15 / 100; i++) {
        if (row[i] > w * 0.7) y0 = i + 3;
        if (row[h - 1 - i] > w * 0.7) y1 = h - i - 3;
    }
    if (x1 - x0 < 16 || y1 - y0 < 16) goto done;

    memset(col, 0, (size_t)big * sizeof *col);
    long ink = 0;
    for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++)
        if (g[(long)y * w + x] < thr) { col[x]++; ink++; }
    if (ink < 40 || ink * 400 < (long)(x1 - x0) * (y1 - y0)) goto done;   // blank page

    int a, b, c, d;
    if (!span(col, x0, x1, h / 250 > 1 ? h / 250 : 1, w / 40 > 2 ? w / 40 : 2, 0.05, &a, &b)) goto done;
    memset(row, 0, (size_t)big * sizeof *row);
    for (int y = y0; y < y1; y++) for (int x = a; x < b; x++) if (g[(long)y * w + x] < thr) row[y]++;
    // Rows: keep even a lone page number, only drop specks.
    if (!span(row, y0, y1, 2, h / 60 > 2 ? h / 60 : 2, 0.002, &c, &d)) goto done;
    if (b - a < w * 0.25 || d - c < h * 0.10) goto done;
    box[0] = a; box[1] = c; box[2] = b; box[3] = d; ok = 1;
done:
    free(col); free(row);
    return ok;
}

// ---- OCR geometry ----

static void turn(double r[4], int quarter) {   // clockwise quarter turns
    double a = r[0], b = r[1], c = r[2], d = r[3];
    switch (quarter & 3) {
        case 1: r[0] = b;  r[1] = -c; r[2] = d;  r[3] = -a; break;
        case 2: r[0] = -c; r[1] = -d; r[2] = -a; r[3] = -b; break;
        case 3: r[0] = -d; r[1] = a;  r[2] = -b; r[3] = c;  break;
    }
}
void vq_to_upright(int rotation, double r[4]) { turn(r, (rotation % 360 + 360) / 90); }
void vq_from_upright(int rotation, double r[4]) { turn(r, 4 - ((rotation % 360 + 360) / 90 & 3)); }

typedef struct { const double (*b)[4]; int *idx, *tmp, *order, n, rtl; } Order;

static void sort_by(Order *o, int a, int n, int key, int down) {   // insertion sort, stable
    for (int i = a + 1; i < a + n; i++) {
        int v = o->idx[i], j = i - 1;
        double k = o->b[v][key];
        while (j >= a && (down ? o->b[o->idx[j]][key] < k : o->b[o->idx[j]][key] > k)) { o->idx[j + 1] = o->idx[j]; j--; }
        o->idx[j + 1] = v;
    }
}

// Newspapers: columns side by side, some headlines across several of them, and no empty strip through the whole page.
// A line comes before the ones below it in its column, and a column before the next one, unless a headline
// across both lies between them (Breuel 2003). x is compared a little inside the boxes, which touch now and then.
static int over(const double *a, const double *b) {
    double ha = a[3] - a[1], hb = b[3] - b[1], wa = a[2] - a[0], wb = b[2] - b[0];
    double ia = ha * .3 < wa * .1 ? ha * .3 : wa * .1, ib = hb * .3 < wb * .1 ? hb * .3 : wb * .1;
    return (a[2] - ia < b[2] - ib ? a[2] - ia : b[2] - ib) > (a[0] + ia > b[0] + ib ? a[0] + ia : b[0] + ib);
}
static int same_row(const double *a, const double *b) {
    double ma = (a[1] + a[3]) / 2, mb = (b[1] + b[3]) / 2;
    return ma > b[1] && ma < b[3] && mb > a[1] && mb < a[3];
}
static int before(const double (*own)[4], const double (*b)[4], int n, int rtl, int i, int j) {
    const double *p = b[i], *q = b[j];
    double y = p[1] + p[3], z = q[1] + q[3];
    int row = same_row(own[i], own[j]) && !over(own[i], own[j]);   // two pieces of one line: in reading direction
    if (over(p, q) && !row) return y > z || (y == z && i < j);
    if (rtl ? own[i][0] + own[i][2] < own[j][0] + own[j][2] : own[i][0] + own[i][2] > own[j][0] + own[j][2]) return 0;
    if (y >= z || row) return 1;
    for (int k = 0; k < n; k++) {   // q is higher up: does something across both keep them apart?
        double m = b[k][1] + b[k][3];
        if (m > y && m < z && over(b[k], p) && over(b[k], q)) return 0;
    }
    return 1;
}
// The column a line is in: above and below it, at least two lines each of the same size and from the same edge to the
// same edge. Lines are found in pieces where something is printed over them, and the pieces must not become columns.
static int frame(const double (*b)[4], int n, int i, double out[4]) {
    const double *p = b[i];
    double h = p[3] - p[1];
    int above = 0;
    for (int k = 0; k < n; k++) {
        const double *c = b[k];
        double t = c[3] - c[1], up = (c[1] + c[3] - p[1] - p[3]) / 2;
        if (up < h / 2 || up > 45 * h || t > 1.5 * h || h > 1.5 * t || c[0] > p[0] + h || c[2] < p[2] - h) continue;
        int below = 0;
        for (int m = 0; m < n; m++) {
            const double *d = b[m];
            double u = d[3] - d[1], down = (p[1] + p[3] - d[1] - d[3]) / 2, x = d[0] - c[0], y = d[2] - c[2];
            below += down > h / 2 && down < 45 * h && u < 1.5 * h && h < 1.5 * u && x < h && x > -h && y < h && y > -h;
        }
        if (below < 2 || ++above < 2) continue;
        out[0] = c[0] < p[0] ? c[0] : p[0];
        out[2] = c[2] > p[2] ? c[2] : p[2];
        return 1;
    }
    return 0;
}
// A short line, the last one of a paragraph or one in the middle of a headline, stands for its whole column:
// it gets the width of the line above or below it, if nothing else is in that place.
static void widen(const double (*b)[4], int n, int i, double out[4]) {
    double h = b[i][3] - b[i][1], width = 0;
    memcpy(out, b[i], 4 * sizeof(double));
    if (frame(b, n, i, out)) return;
    for (int k = 0; k < n; k++) {
        double t = b[k][3] - b[k][1], gap = b[k][1] > b[i][1] ? b[k][1] - b[i][3] : b[i][1] - b[k][3];
        double w[4] = { b[k][0] < b[i][0] ? b[k][0] : b[i][0], b[i][1], b[k][2] > b[i][2] ? b[k][2] : b[i][2], b[i][3] };
        if (k == i || same_row(b[k], b[i]) || !over(b[k], b[i]) || gap > 1.5 * (h < t ? h : t) || h > 2 * t || t > 2 * h) continue;
        if (width && w[2] - w[0] >= width) continue;   // the narrower one of the two
        int taken = 0;
        for (int j = 0; j < n && !taken; j++) taken = j != i && b[j][1] < b[i][3] && b[j][3] > b[i][1] && over(b[j], w) && !over(b[j], b[i]);
        if (taken) continue;
        width = w[2] - w[0];
        memcpy(out, w, sizeof w);
    }
}
static int columns(Order *o, int a, int n) {
    int *wait = calloc((size_t)n, sizeof(int));
    char *first = malloc((size_t)n * (size_t)n);
    double (*own)[4] = malloc((size_t)n * sizeof *own), (*b)[4] = malloc((size_t)n * sizeof *b);
    int ok = wait && first && own && b;
    for (int i = 0; ok && i < n; i++) memcpy(own[i], o->b[o->idx[a + i]], sizeof *own);
    for (int i = 0; ok && i < n; i++) widen((const double (*)[4])own, n, i, b[i]);
    for (int i = 0; ok && i < n; i++)
        for (int j = 0; j < n; j++) wait[j] += first[i * n + j] = (char)(i != j && before((const double (*)[4])own, (const double (*)[4])b, n, o->rtl, i, j));
    for (int k = 0, last = -1; ok && k < n; k++) {
        int best = -1, score = 0;
        for (int i = 0; i < n; i++) {
            if (wait[i] < 0) continue;
            // Stay in the column if possible. Boxes can also wait for each other in a circle: then the freest one goes.
            int s = wait[i] * 2 + !(last >= 0 && over(b[last], b[i]));
            if (best < 0 || s < score || (s == score && b[i][3] > b[best][3])) { best = i; score = s; }
        }
        o->order[o->n++] = o->idx[a + best];
        wait[best] = -1;
        for (int j = 0; j < n; j++) if (first[best * n + j] && wait[j] > 0) wait[j]--;
        last = best;
    }
    free(first);
    free(wait);
    free(own);
    free(b);
    return ok;
}

enum { MANY = 6 };   // this many lines with a neighbour in the same row are columns, not lines found in two pieces
static void cut(Order *o, int a, int n, int depth) {
    if (n <= 0) return;
    double height = 0;
    for (int i = a; i < a + n; i++) height += o->b[o->idx[i]][3] - o->b[o->idx[i]][1];
    height /= n;

    // Columns: an empty vertical strip with several lines on both sides.
    if (n >= 6 && depth < 200) {
        sort_by(o, a, n, 0, 0);
        double right = o->b[o->idx[a]][2], best = height * 0.6;
        int at = 0;
        for (int i = 1; i < n; i++) {
            const double *b = o->b[o->idx[a + i]];
            if (b[0] - right > best && i >= 3 && n - i >= 3) { best = b[0] - right; at = i; }
            if (b[2] > right) right = b[2];
        }
        if (at) {
            if (o->rtl) {   // the right column is read first
                memcpy(o->tmp, o->idx + a, (size_t)n * sizeof(int));
                memcpy(o->idx + a, o->tmp + at, (size_t)(n - at) * sizeof(int));
                memcpy(o->idx + a + n - at, o->tmp, (size_t)at * sizeof(int));
                at = n - at;
            }
            cut(o, a, at, depth + 1);
            cut(o, a + at, n - at, depth + 1);
            return;
        }
    }
    sort_by(o, a, n, 3, 1);
    int pairs = 0;
    for (int i = a; i < a + n && n >= 6; i++)
        for (int j = i + 1; j < a + n; j++) {
            const double *p = o->b[o->idx[i]], *q = o->b[o->idx[j]];
            if (same_row(p, q) && !over(p, q)) { pairs++; break; }
        }
    if (pairs >= MANY && columns(o, a, n)) return;
    // Otherwise split at the tallest empty horizontal strip.
    double low = o->b[o->idx[a]][1], best = 0;
    int at = 0;
    if (n >= 6 && depth < 200)
        for (int i = 1; i < n; i++) {
            const double *b = o->b[o->idx[a + i]];
            if (low - b[3] > best) { best = low - b[3]; at = i; }
            if (b[1] < low) low = b[1];
        }
    if (at) {
        cut(o, a, at, depth + 1);
        cut(o, a + at, n - at, depth + 1);
        return;
    }
    // Few lines or tightly packed: rows top to bottom, pieces of a row in reading direction.
    for (int i = a; i < a + n;) {
        const double *f = o->b[o->idx[i]];
        int j = i + 1;
        while (j < a + n) {
            const double *b = o->b[o->idx[j]];
            double mid = (b[1] + b[3]) / 2, fm = (f[1] + f[3]) / 2;
            if (!(mid > f[1] && mid < f[3] && fm > b[1] && fm < b[3])) break;
            j++;
        }
        sort_by(o, i, j - i, o->rtl ? 2 : 0, o->rtl);
        for (; i < j; i++) o->order[o->n++] = o->idx[i];
    }
}

void vq_reading_order(const double (*box)[4], int n, int rtl, int *order) {
    int *mem = n > 0 ? malloc((size_t)n * 2 * sizeof(int)) : NULL;
    for (int i = 0; i < n; i++) order[i] = i;
    if (!mem) return;
    Order o = { box, mem, mem + n, order, 0, rtl };
    for (int i = 0; i < n; i++) o.idx[i] = i;
    cut(&o, 0, n, 0);
    free(mem);
}

void vq_slice(const double line[4], long total, long from, long len, int rtl, double out[4]) {
    double w = line[2] - line[0], a = total > 0 ? (double)from / total : 0, b = total > 0 ? (double)(from + len) / total : 1;
    out[0] = rtl ? line[2] - b * w : line[0] + a * w;
    out[2] = rtl ? line[2] - a * w : line[0] + b * w;
    out[1] = line[1];
    out[3] = line[3];
}

long vq_nearest_word(const VQWord *w, long n, double x, double y, double *dist) {
    long best = -1;
    double score = 0;
    for (long i = 0; i < n; i++) {
        double dx = x < w[i].x0 ? w[i].x0 - x : x > w[i].x1 ? x - w[i].x1 : 0;
        double dy = y < w[i].y0 ? w[i].y0 - y : y > w[i].y1 ? y - w[i].y1 : 0;
        double s = dx + 4 * dy;   // prefer staying on the same line
        if (best < 0 || s < score) {
            best = i;
            score = s;
            if (dist) *dist = sqrt(dx * dx + dy * dy);
        }
    }
    return best;
}

int vq_next_tsv(const char *buf, long size, long *pos, VQTsv *w) {
    // level page block par line word left top width height conf text
    while (*pos < size) {
        const char *s = buf + *pos, *e = memchr(s, '\n', (size_t)(size - *pos));
        if (!e) e = buf + size;
        *pos = e - buf + 1;
        long v[11];
        int f = 0;
        const char *p = s;
        for (; f < 11 && p < e; f++) {
            long x = 0;
            int neg = 0, digits = 0;
            if (p < e && *p == '-') { neg = 1; p++; }
            for (; p < e && *p >= '0' && *p <= '9' && digits < 9; p++, digits++) x = x * 10 + (*p - '0');
            if (!digits) break;                    // the header row
            while (p < e && *p != '\t') p++;       // fraction of the confidence
            v[f] = neg ? -x : x;
            if (p < e) p++;
        }
        if (f < 11) continue;
        if (v[0] == 4) { w->line++; continue; }    // a new line of text
        if (v[0] != 5) continue;
        while (e > p && (e[-1] == '\r' || e[-1] == ' ')) e--;
        while (p < e && *p == ' ') p++;
        if (p >= e) continue;
        w->left = (int)v[6]; w->top = (int)v[7]; w->width = (int)v[8]; w->height = (int)v[9];
        w->conf = (int)v[10];
        w->text = p;
        w->len = e - p;
        return 1;
    }
    return 0;
}
