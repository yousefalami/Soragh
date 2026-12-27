"""Plain Persian text for lines.m, out of a Wikisource dump.

    python3 -I text.py fawikisource.xml.bz2 out.txt [test.txt ...]

Takes running text (not talk, templates or dictionaries), of scanned books only pages that someone proofread, and not too
much of any one work. Sentences that share five words in a row with one of the test files (page|line|text) are left out,
so that a test stays a test. One paragraph a line. Python's own library is all it needs."""
import bz2, collections, html, re, sys
from multiprocessing import Pool

MOST = 400_000                      # letters from one work ...
MORE = {"مذاکرات مجلس شورای ملی": 9_000_000}   # ... and from the one that is most like a modern book
SKIP = ("فرهنگ", "قرآن", "Theholybible", "FarhangeNafisi", "لغت")
COMMON = set("و در به از که را این است با آن برای تا بر هم یا یک شد بود می های ها کرد خود نیز او ما شود شده دارد باید".split())
SAME = str.maketrans("يىكة٠١٢٣٤٥٦٧٨٩ۂہھ", "ییکه۰۱۲۳۴۵۶۷۸۹ههه", "\u0640\u200e\u200f\u200d\ufeff\u00ad\u2060\u202a\u202b\u202c\u202d\u202e")
NOT_KNOWN = re.compile(r"[^\u0621-\u063A\u0641-\u0652\u0654\u067E\u0686\u0698\u06A9\u06AF\u06CC\u06F0-\u06F9\u200c 0-9A-Za-z.,:;!?()\[\]«»،؛؟٪/\-–…*+=%\"']")


def clean(t):
    t = re.sub(r"(?s)<noinclude>.*?</noinclude>|<!--.*?-->|<ref[^>/]*>.*?</ref>|<ref[^>]*/>|<(math|gallery|table|score)\b.*?</\1>", " ", t)
    for _ in range(6):              # templates and tables stand inside each other
        t, n = re.subn(r"\{\{[^{}]*\}\}|\{\|[^{}]*?\|\}", " ", t)
        if not n: break
    t = re.sub(r"\[\[(?:[^\[\]|]*:[^\[\]]*)\]\]", " ", t)        # pictures, categories
    t = re.sub(r"\[\[(?:[^\[\]|]*\|)?([^\[\]]*)\]\]", r"\1", t)
    t = re.sub(r"\[?https?://\S+|</?[a-zA-Z][^>]*>|__\w+__|'{2,}", " ", t)
    return re.sub(r"(?m)^[=*#:;| ]+|=+ *$", "", t)


def fold(s):
    return re.sub(r"[^\w ]", " ", re.sub(r"[\u064B-\u0652\u0654\u0670\u200c]", "", s.translate(SAME)).replace("آ", "ا")).split()


def fives(words):
    return {" ".join(words[i:i + 5]) for i in range(len(words) - 4)}


def start(tests):
    global seen
    seen = tests


def page(job):
    title, ns, raw = job
    raw = html.unescape(raw)
    if ns == "104":                 # 3: proofread, 4: checked by a second person
        q = re.search(r'pagequality level="(\d)"', raw)
        if not q or q[1] not in "34": return title, [], 0
    good, left = [], 0
    for p in clean(raw).replace("\r", "").split("\n\n" if ns == "104" else "\n"):
        p = re.sub(r"\s+", " ", re.sub(r"(?<=\S)\n(?=\S)", " ", p)).strip().translate(SAME).replace("ۀ", "ه\u0654")
        p = re.sub(r" +(?=[.،؛:؟!»)\]])|(?<=[«(\[]) +", "", p)
        p = re.sub(r"\u200c+(?=[ .،؛:؟!»)\]]|$)|(?<![^ «(\[])\u200c+", "", p)
        if len(p) < 25 or "{" in p or "}" in p or "|" in p or NOT_KNOWN.search(p): continue
        w = p.split()
        # Persian and not Arabic, and sentences rather than lists of names
        if sum(x in COMMON for x in w) < .12 * len(w) or sum(x.startswith("ال") for x in w) > .2 * len(w): continue
        if seen and fives(fold(p)) & seen:
            parts = re.split(r"(?<=[.؟!؛:]) ", p)
            keep = [s for s in parts if len(s) > 24 and not fives(fold(s)) & seen]
            left += len(parts) - len(keep)
            good += keep
        else: good.append(p)
    return title, good, left


def pages(path):
    title = ns = None
    text = None
    for line in bz2.open(path, "rt", encoding="utf-8"):
        if text is None:
            if line.startswith("    <title>"): title = html.unescape(line[11:line.rindex("<")])
            elif line.startswith("    <ns>"): ns = line[8:line.index("<", 8)]
            elif line.startswith("      <text"):
                line = line[line.index(">") + 1:] if not line.rstrip().endswith("/>") else "</text>"
                text = []
        if text is not None:
            end = line.find("</text>")
            text.append(line if end < 0 else line[:end])
            if end >= 0:
                if ns in ("0", "104") and not any(s in title for s in SKIP): yield title, ns, "".join(text)
                text = None


def main():
    if len(sys.argv) < 3: sys.exit(__doc__)
    tests = set()
    for f in sys.argv[3:]:          # over line ends too
        tests |= fives(fold(" ".join(l.rstrip("\n").split("|")[-1] for l in open(f, encoding="utf-8"))))
    taken, dropped, known = collections.Counter(), 0, set()
    with Pool(4, start, (tests,)) as pool, open(sys.argv[2], "w", encoding="utf-8") as out:
        for title, good, left in pool.imap(page, pages(sys.argv[1]), 40):
            work = re.split(r"[/]", title.split(":", 1)[-1] if ":" in title else title)[0]
            dropped += left
            for p in good:
                if taken[work] > MORE.get(work, MOST): break
                if hash(p) in known: continue
                known.add(hash(p))
                taken[work] += len(p)
                out.write(p + "\n")
    print(f"{sum(taken.values())} letters from {len(taken)} works, {dropped} sentences left out because of the tests")
    for w, n in taken.most_common(25): print(f"{n:9} {w}")


if __name__ == "__main__": main()
