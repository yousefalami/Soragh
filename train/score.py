"""Compares recognized pages with text typed by eye.

    python3 score.py truth.txt folder

truth.txt: page|line number|text. folder/<page>.txt: what `Soragh --ocr book.pdf <page>` printed. Spelling variants count
as equal, spaces and vowel marks do not count. Every typed line is compared with the most similar line of the page, so
a line that was missed counts as wrong nearly in full. The last column is the first 12 letters of each line.
"""

import re
import sys
from pathlib import Path

SAME = str.maketrans("يىئكةۀؤأإٱآ٠١٢٣٤٥٦٧٨٩٪", "یییکههواااا۰۱۲۳۴۵۶۷۸۹%")
NUMBER = re.compile(r"[۰-۹]+(?:/[۰-۹]+)*")


def plain(s):
    return re.sub(r"[\s\u200b-\u200f\u0610-\u061a\u064b-\u065f\u0670\u0640\-–]", "", s.translate(SAME))


def mistakes(a, b):
    """For every mistake in b, the place in a."""
    d = [list(range(len(b) + 1))]
    for i, x in enumerate(a, 1):
        d.append([i])
        for j, y in enumerate(b, 1):
            d[i].append(min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (x != y)))
    i, j, out = len(a), len(b), []
    while i or j:
        if i and j and d[i][j] == d[i - 1][j - 1] + (a[i - 1] != b[j - 1]):
            if a[i - 1] != b[j - 1]:
                out.append(i - 1)
            i, j = i - 1, j - 1
        elif i and d[i][j] == d[i - 1][j] + 1:
            out.append(i - 1)
            i -= 1
        else:
            out.append(min(i, len(a) - 1))
            j -= 1
    return out


def main():
    pages, count = {}, lambda: [0] * 6
    for row in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines():
        page, _, text = row.split("|", 2)
        read = [x for x in (Path(sys.argv[2]) / f"{page}.txt").read_text(encoding="utf-8").splitlines() if plain(x)]
        a = plain(text)
        wrong, best = min(((mistakes(a, plain(x)), x) for x in read), key=lambda m: len(m[0]))
        numbers, found = NUMBER.findall(text.translate(SAME)), NUMBER.findall(best.translate(SAME))
        for n, x in enumerate([len(wrong), len(a), sum(q in found for q in numbers), len(numbers), sum(q < 12 for q in wrong), min(12, len(a))]):
            for key in (page, "all"):
                pages.setdefault(key, count())[n] += x
    print(f"{'page':>5} {'letters wrong':>20} {'numbers right':>14} {'line starts':>12}")
    for page in [p for p in pages if p != "all"] + ["all"]:
        e, t, n, m, s, k = pages[page]
        print(f"{page:>5} {f'{e} of {t} = {100 * e / t:.2f}%':>20} {f'{n} of {m}':>14} {f'{100 * s / k:.1f}%':>12}")


main()
