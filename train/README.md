# Teaching Ketab about bent pages

Ketab reads flat lines well, but makes many mistakes where a line bends into the spine. These tools make lines with that
bend, for training the model further from its published weights.

> The whole way has been tried on a Mac with a few hundred lines, up to a page read by the app. **A real training on a GPU has not been
> done yet.**

## 1. Make lines (Mac)

```bash
clang -fobjc-arc -O2 train/lines.m Ketab.m core.c -framework Cocoa -framework CoreText -framework CoreML -framework Metal -o /tmp/lines
```

```bash
/tmp/lines make text.txt /tmp/bent 20000 1 fonts
```

`text.txt` is any Persian text you may use, `fonts` an optional folder of `.ttf` and `.otf` files (see "Text and fonts"). Each line is drawn on a
page that bends, narrows and darkens towards the spine, and is then cut out and straightened by Soragh's own code, so
the model learns from what it will see. About 45 lines a second on a 2020 Intel MacBook Pro.

`lines check` reads such lines with the model instead (put `Ketab.mlmodelc` and `Ketab.json` from the app's `Resources`
next to the program). With 520 lines the published model got 13% of the first 12 letters wrong on strongly bent
lines, and 0.4% of the rest. On real pages of that kind it was 17% and 2%.

With the text and fonts below (1800 lines) it got 3.8% of all letters wrong on strongly bent lines, 2.0% on the others, and 6% of the
digits on lines of page numbers, which are made on purpose: an index is hard for it too.

## Text and fonts

None of this is part of Soragh; get it yourself.

| What | Where | License |
| --- | --- | --- |
| Text: Persian Wikisource, dump of 2026-12-01 | https://dumps.wikimedia.org/fawikisource/ | CC BY-SA 4.0 |
| IR fonts (Lotus, Nazanin, Mitra, Zar, Badr ...), Information Technology Organization of Iran, commit `18ddafe` | https://github.com/farsi-fonts/IRFonts | OFL 1.1 |
| Parastoo 2.0.1 and Sahel 3.4.0, Saber Rastikerdar | https://github.com/rastikerdar | OFL 1.1 |
| ParsiMatn, Sajad Kazemi | https://ctan.org/pkg/parsimatn | OFL 1.1 |
| Noto Naskh Arabic 2.021 | https://github.com/notofonts/arabic | OFL 1.1 |

```bash
python3 -I train/text.py fawikisource-latest-pages-articles.xml.bz2 text.txt truth.txt
```

It keeps running Persian text, of scanned books only pages that were proofread, at most 400,000 letters of one work (9 million of the
proceedings of parliament, whose language is nearest to modern books), and leaves out sentences that are also in the test file.
Name these sources if you publish a model trained with them.

## 2. Train (Kaggle)

Make many lines in one file, and some more for measuring from text that is not used for training:

```bash
/tmp/lines pack text-train.txt lines 80000 1 fonts
```

```bash
/tmp/lines pack text-held.txt held 3000 2 fonts
```

`ketab-ocr` is Ketab's source at tag v1.8.1, `v10.safetensors` comes from https://huggingface.co/iw4p/ketab-ocr (folder `pytorch`):

```bash
bash train/bundle.sh ketab-ocr v10.safetensors lines held soragh-ketab.zip
```

On Kaggle:

1. Create > New Dataset, upload `soragh-ketab.zip`, keep it private.
2. Create > New Notebook, File > Import Notebook, choose `train/kaggle.ipynb`.
3. Add Input: the data set. Settings > Accelerator: GPU T4 x2 (needs a verified phone number). Internet is not needed.
4. Save Version > Save & Run All. When it is done, download `soragh-result.zip` from Output.

`train.py` measures the held-out lines after every epoch in three groups (bent, flat, numbers) and keeps the best epoch. `coreml.py` puts the
weights into the Core ML package; the network stays the same, so there is no conversion.

## 3. Measure

```bash
python3 train/score.py truth.txt folder
```

To try a model, put its `Ketab.mlpackage` into `Ketab/` in a copy of the project and run `bash build.sh`.

A new model goes into Soragh only if it makes fewer mistakes than v10 on pages that were not used for training, and does
not get worse at numbers, پ چ ژ گ or flat lines.
