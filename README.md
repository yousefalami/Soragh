# Soragh

[فارسی](README.fa.md)

A small native macOS PDF reader for scanned Persian and Arabic books. It recognizes the text on your Mac, so you can
select, copy and search pages that are only pictures. Soragh itself makes no network connections.

The name is Persian: سراغ (*so-rāgh*) is a trace, and what you ask for when you look for something.

> **Experimental.** Version 0.2 is young and lightly tested. Keep a copy of PDFs that matter to you.

## What it does

- Recognizes scanned pages as you read, or the whole book at once
- Search that treats ی/ي, ک/ك, Persian and Arabic digits, diacritics and ZWNJ variants as the same
- Exports a searchable PDF or plain text
- Highlights, notes and bookmarks
- Crops scan margins on screen, without changing the file
- Right-to-left two-page view
- Reads pages that were scanned sideways, and can turn them upright on screen

The original PDF changes only when you save annotations.

## Persian accuracy

Apple's text recognition has an Arabic model but no Persian one, so it confuses پ چ ژ گ and the digits ۴ and ۶ with
others. Soragh therefore reads each page more than once and compares the results:

1. Apple's Vision finds the lines and reads them.
2. [Ketab OCR](https://github.com/iw4p/ketab-ocr), a model for printed Persian that comes with Soragh, reads each line.
3. Tesseract reads the page too, if it is installed. It is optional and helps a little.

Ketab's reading is the base. Where it is unsure and the other two agree, they correct it.

```bash
brew install tesseract tesseract-lang
```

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

There is no download yet. You need Apple's command line tools (`xcode-select --install`); full Xcode is not required.

```bash
bash build.sh
```

```bash
open Soragh.app
```

`bash build.sh universal` builds for both Intel and Apple Silicon. The app is set to run on macOS 11 or later, but it has
only been tried on macOS 26 on an Intel Mac. **OCR > OCR Status** shows what your Mac can read.

## Command line

```
Soragh.app/Contents/MacOS/Soragh --ocr-info
Soragh.app/Contents/MacOS/Soragh --ocr book.pdf 12 [vision|ketab|tesseract]
Soragh.app/Contents/MacOS/Soragh --embed book.pdf out.pdf [first last] [vision|ketab|tesseract]
```

## Privacy

Recognized text is saved unencrypted in `~/Library/Application Support/Soragh/OCR`, so a page is read only once.
**OCR > Delete Recognized Text** removes it for the open PDF. Text from a PDF that needs a password is never saved there.

## Known gaps

- Newspaper pages are read column by column, but this was tried on two newspapers only. Lines under a watermark can be missed or end up in the wrong place, and a strip of the next page in the picture is read too
- An exported searchable PDF loses links, and its annotations become plain drawing. Sideways pages come out upright
- Recognize All Pages skips pages that are already done; use Recognize This Page after changing engines
- In an exported PDF, half-spaces come back as spaces when you copy or search
- Ketab needs a Mac with Metal. It runs in a separate process, so a crash in it does not close Soragh. Soragh tests it once and does without it if it fails
- The interface is in English only

## Contributing

Bug reports are welcome. Please include the text from **OCR > OCR Status**, and only attach pages you may share.
Logic that needs no Apple framework belongs in `core.c`, with a test in `test_core.c`.

## License

[MIT](LICENSE) © 2026 [Yousef Alami](https://github.com/yousefalami)

The model in `Ketab/` is by Nima Akbarzadeh ([@iw4p](https://github.com/iw4p)), under the [Apache License 2.0](Ketab/LICENSE).
