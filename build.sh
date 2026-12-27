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
    main.m OCR.m Ketab.m core.c -framework Cocoa -framework PDFKit -framework Vision -framework CoreText \
    -framework CoreML -framework Metal \
    -o "$APP/Contents/MacOS/Soragh"
cp Ketab/alphabet.json "$APP/Contents/Resources/Ketab.json"
cp Ketab/LICENSE "$APP/Contents/Resources/Ketab-LICENSE.txt"
"$APP/Contents/MacOS/Soragh" --compile-model "$PWD/Ketab/Ketab.mlpackage" "$APP/Contents/Resources/Ketab.mlmodelc"
codesign --force --sign - "$APP"

rm -rf Soragh.app
mv "$APP" Soragh.app
echo "Done: $PWD/Soragh.app ($(lipo -archs Soragh.app/Contents/MacOS/Soragh))"
