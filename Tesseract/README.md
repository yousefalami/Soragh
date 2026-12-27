# Tesseract

`make.sh` builds the [Tesseract](https://github.com/tesseract-ocr/tesseract) 5.5.6 that comes with Soragh, for Intel and Apple Silicon, from the
official sources: Tesseract at a fixed commit, [Leptonica](https://github.com/DanBloomberg/leptonica) 1.87.0 and the Persian data of
[tessdata_fast](https://github.com/tesseract-ocr/tessdata_fast) 4.1.0, the last two checked by SHA-256. Nothing in them is changed.

It needs `git` and `cmake` and takes a few minutes. The result goes to `Tesseract/out`, which is not in git; `build.sh` puts it into the app
if it is there. Left out are the older recognizer, training, and the libraries for picture files: Soragh hands over PGM pictures.

Tesseract and its data are under the Apache License 2.0, Leptonica under a BSD-style license. Both texts go into the app.
