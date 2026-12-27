#!/bin/bash
# Draws the icon again after a change to icon.m: icon/Soragh.icns for the app, icon/Soragh.png for the README.
set -euo pipefail
cd "$(dirname "$0")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
clang -fobjc-arc -Wall icon.m -framework Cocoa -o "$WORK/icon"
mkdir "$WORK/Soragh.iconset"
"$WORK/icon" "$WORK/Soragh.iconset" 16 icon_16x16.png 32 icon_16x16@2x.png 32 icon_32x32.png 64 icon_32x32@2x.png \
    128 icon_128x128.png 256 icon_128x128@2x.png 256 icon_256x256.png 512 icon_256x256@2x.png 512 icon_512x512.png 1024 icon_512x512@2x.png
iconutil -c icns "$WORK/Soragh.iconset" -o Soragh.icns
cp "$WORK/Soragh.iconset/icon_256x256.png" Soragh.png
