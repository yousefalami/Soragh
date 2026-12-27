#!/bin/bash
# Builds Soragh.app next to this script.
#   ./build.sh             for this Mac only
#   ./build.sh universal   Intel + Apple Silicon
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
    echo "Apple's command line tools are missing. Run: xcode-select --install"
    exit 1
fi

ARCHS=(-arch "$(uname -m)")
if [ "${1:-}" = universal ]; then ARCHS=(-arch x86_64 -arch arm64); fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Testing the core..."
clang -std=c11 -Wall -O1 core.c test_core.c -lm -o "$WORK/test_core"
"$WORK/test_core"

echo "Building..."
APP="$WORK/Soragh.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
clang "${ARCHS[@]}" -mmacosx-version-min=11.0 -O2 -fobjc-arc -Wall -Wno-deprecated-declarations \
    main.m OCR.m Ketab.m Update.m core.c -framework Cocoa -framework PDFKit -framework Vision -framework CoreText \
    -framework CoreML -framework Metal -framework Security \
    -o "$APP/Contents/MacOS/Soragh"
cp icon/Soragh.icns "$APP/Contents/Resources/Soragh.icns"
cp Ketab/alphabet.json "$APP/Contents/Resources/Ketab.json"
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
cp Ketab/LICENSE "$APP/Contents/Resources/Ketab-LICENSE.txt"
for W in 128 256 384 512 768 1024 1280 1600; do   # one model for each width in Ketab.m, all with the same weights
    python3 -I Ketab/fixed.py Ketab/Ketab.mlpackage "$WORK/$W.mlpackage" $W
    M="$APP/Contents/Resources/Ketab-$W.mlmodelc"
    "$APP/Contents/MacOS/Soragh" --compile-model "$WORK/$W.mlpackage" "$M"
    if [ $W != 128 ]; then
        cmp "$M/weights/weight.bin" "$APP/Contents/Resources/Ketab-128.mlmodelc/weights/weight.bin"
        ln -sf ../../Ketab-128.mlmodelc/weights/weight.bin "$M/weights/weight.bin"
    fi
done
if [ -x Tesseract/out/tesseract ]; then   # made by Tesseract/make.sh
    mkdir "$APP/Contents/Helpers" "$APP/Contents/Resources/tessdata"
    cp Tesseract/out/tesseract "$APP/Contents/Helpers/"
    cp Tesseract/out/fas.traineddata "$APP/Contents/Resources/tessdata/"
    cp Tesseract/out/LICENSE-*.txt "$APP/Contents/Resources/"
else echo "Without Tesseract. Tesseract/make.sh makes it."; fi
codesign --force --sign - "$APP"

rm -rf Soragh.app
mv "$APP" Soragh.app
echo "Done: $PWD/Soragh.app ($(lipo -archs Soragh.app/Contents/MacOS/Soragh))"
