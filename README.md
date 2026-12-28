<img src="icon/Soragh.png" width="128" alt="">

# Soragh

[Persian](README.fa.md)

A small native macOS PDF reader for scanned Persian and Arabic books, also old ones, and for newspapers. It recognizes the text on your Mac, so you can
select, copy and search pages that are only pictures. Your books never leave your Mac. The only thing Soragh
asks the network for is a new version of itself, and you can turn that off.

[![Soragh reads a scanned page, copies its text and searches it](docs/soragh.gif)](https://youtu.be/qbYvXDr9hoE)

**[Watch the video](https://youtu.be/qbYvXDr9hoE)** (53 seconds): a magazine from 1944, a newspaper from 1945 and a book with pale print.

The name is Persian: *sorāgh* is a trace, and what you ask for when you look for something.

> **Experimental.** Version 0.3 is young and lightly tested. Keep a copy of PDFs that matter to you.

## Install

1. Download [Soragh.dmg](https://github.com/yousefalami/Soragh/releases/latest/download/Soragh.dmg), open it and drag Soragh to Applications.
2. Open Soragh. macOS says it can't check it, because Soragh is not registered with Apple (that costs 99 dollars a year). Press **Done**.
3. Open **System Settings > Privacy & Security**, scroll down and press **Open Anyway** next to Soragh. This is needed once.

Everything is inside, nothing else needs to be installed. When there is a new version, Soragh asks, then downloads it, checks
that it was signed with the author's key, and replaces itself. Turn that off with **Soragh > Check for Updates Automatically**.

## What it does

- Recognizes scanned pages as you read, and the next five ahead of you, or the whole book at once
- Search that treats ی/ي, ک/ك, Persian and Arabic digits, diacritics and ZWNJ variants as the same
- Searches for a phrase, for several words close together or on one page, or for any of them, and finds words that OCR read slightly wrong
- Says when pages have not been read yet, and adds their results to the list as they are read
- Exports a searchable PDF or plain text
- Highlights, notes and bookmarks
- Remembers how you like to read, and **Soragh > Restore Default Settings…** brings back the original settings
- Crops scan margins on screen, without changing the file
- Right-to-left two-page view
- Reads pages that were scanned sideways, and can turn them upright on screen

The original PDF changes only when you save annotations.

| Select and copy | Search |
| --- | --- |
| ![Two lines of a scanned page are selected](docs/select.jpg) | ![Results for a word on two scanned pages](docs/search.jpg) |

Pages shown: the magazine *Yadgar*, 1944, public domain, from [Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Yadegar_Volume_1_Issue_1.pdf).

## Persian accuracy

Apple's text recognition has an Arabic model but no Persian one, so it confuses پ چ ژ گ and the digits ۴ and ۶ with
others. Soragh therefore reads each page more than once and compares the results:

1. Apple's Vision finds the lines and reads them.
2. [Ketab OCR](https://github.com/iw4p/ketab-ocr), a model for printed Persian that comes with Soragh, reads each line.
3. [Tesseract](https://github.com/tesseract-ocr/tesseract), which comes with Soragh too, reads the page.

Ketab's reading is the base. Where it is unsure and the other two agree, they correct it.

Measured on ten pages of one photographed book that were not used while writing Soragh, against text typed by eye
(13786 letters):

| | Vision + Tesseract | Ketab alone | All three compared |
| --- | --- | --- | --- |
| Wrong letters | 5.3% | 2.9% | 1.9% |
| Numbers right | 82 of 213 | 201 of 213 | 201 of 213 |

Flat lines come out well: on the five right-hand pages 0.6% of the letters were wrong. On left-hand pages, lines start in
the fold of the book, and there about one in eight of the first letters was wrong. Apple Vision missed two of the 293
lines; Soragh now looks for such gaps and reads them with Ketab. That was built after seeing these pages, so the
last column is a little flattering. This is one book, not a benchmark. `train/` has tools for teaching the model such lines.

**Do not trust numbers without checking the page.**

A page takes about 10 to 30 seconds on a 2020 Intel MacBook Pro.

## Build

You need Apple's command line tools (`xcode-select --install`); full Xcode is not required.

```bash
bash build.sh
```

```bash
open Soragh.app
```

Run `bash Tesseract/make.sh` once before that if you want Tesseract inside the app (needs `cmake`, takes a few minutes).
Without it Soragh uses an installed one, or none.

`bash build.sh universal` builds for both Intel and Apple Silicon. The app is set to run on macOS 11 or later. It is
used on an Intel Mac with macOS 26; on Apple Silicon, reading a page was tested on virtual Macs with macOS 15 and 26. **OCR > OCR Status** shows what your Mac can read.

## Command line

```
Soragh.app/Contents/MacOS/Soragh --ocr-info
Soragh.app/Contents/MacOS/Soragh --ocr book.pdf 12 [vision|ketab|tesseract]
Soragh.app/Contents/MacOS/Soragh --embed book.pdf out.pdf [first last] [vision|ketab|tesseract]
```

## Privacy

Pages are read on your Mac and sent nowhere. Once a day Soragh asks GitHub for the number of the newest version, without anything
about you or your books; GitHub sees your IP address, as with any page you open there.

Recognized text is saved unencrypted in `~/Library/Application Support/Soragh/OCR`, so a page is read only once, also after you rename or move the PDF.
**OCR > Delete Recognized Text** removes it for the open PDF. Text from a PDF that needs a password is never saved there.

## Known gaps

- Newspaper pages are read column by column, but this was tried on two newspapers only. Lines under a watermark can be missed or end up in the wrong place, and a strip of the next page in the picture is read too
- An exported searchable PDF loses links, and its annotations become plain drawing. Sideways pages come out upright
- Recognize All Pages skips pages that are already done; use Recognize This Page after changing engines
- In an exported PDF, half-spaces come back as spaces when you copy or search
- Ketab needs macOS 13 or later. It runs in a separate process, so a crash in it does not close Soragh. Soragh tests it once and does without it if it fails
- The interface is in English only

## Contributing

Bug reports are welcome. Please include the text from **OCR > OCR Status**, and only attach pages you may share.
Logic that needs no Apple framework belongs in `core.c`, with a test in `test_core.c`.

## License

© 2026 [Yousef Alami](https://github.com/yousefalami). Soragh is free software under the [GNU General Public License, version 3](LICENSE):
use it, change it and pass it on, but whoever passes on a changed version must do so under the same license and with its source code.
Versions before 0.3.3 were under the MIT license.

The model in `Ketab/` is by Nima Akbarzadeh ([@iw4p](https://github.com/iw4p)), under the [Apache License 2.0](Ketab/LICENSE).
The finished app also contains [Tesseract](https://github.com/tesseract-ocr/tesseract) (Apache License 2.0) and
[Leptonica](https://github.com/DanBloomberg/leptonica) (BSD 2-Clause); see [Tesseract/README.md](Tesseract/README.md).
