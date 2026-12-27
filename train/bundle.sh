#!/bin/bash
# bundle.sh ketab-ocr v10.safetensors lines held out.zip : what the notebook kaggle.ipynb needs, in one file
set -euo pipefail
[ $# = 5 ] || { sed -n 2p "$0"; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
[ ! -e "$5" ] || { echo "$5 is there already"; exit 1; }
out="$(cd "$(dirname "$5")" && pwd)/$(basename "$5")"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/ketab-ocr/train" "$d/ketab-ocr/src/ketab_ocr" "$d/lines" "$d/held"
cp "$1/LICENSE" "$d/ketab-ocr/"
cp "$1/train/finetune.py" "$d/ketab-ocr/train/"
cp "$1/src/ketab_ocr/ocr.py" "$1/src/ketab_ocr/bidi.py" "$d/ketab-ocr/src/ketab_ocr/"
cp "$2" "$d/v10.safetensors"
for f in pictures.bin sizes.txt labels.tsv how.tsv; do cp "$3/$f" "$d/lines/"; cp "$4/$f" "$d/held/"; done
cp "$here/train.py" "$here/coreml.py" "$d/"
cp -R "$here/../Ketab/Ketab.mlpackage" "$d/"
(cd "$d" && zip -qr -1 -X "$out" .)
ls -lh "$out"
