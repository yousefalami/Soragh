#!/bin/bash
# Makes the files of a release in release/out. Raise both version numbers in Info.plist first.
#   ./release/release.sh "What is new, in a sentence or two"
# Upload them all to a GitHub release with the tag v<version>. Installed copies of Soragh find update.json there.
# Without the key "Soragh update key" in the keychain nobody can make updates that Soragh accepts.
set -euo pipefail
cd "$(dirname "$0")/.."
NOTES="${1:?Say what is new}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' Info.plist)"
MINIMUM="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' Info.plist)"
OUT=release/out
mkdir -p "$OUT"
ZIP="$OUT/Soragh-$VERSION.zip"
DMG="$OUT/Soragh-$VERSION.dmg"
if [ -e "$ZIP" ] || [ -e "$DMG" ]; then echo "$ZIP or $DMG is there already. Move it away, or raise the version."; exit 1; fi

clang -fobjc-arc -Wall release/sign.m -framework Foundation -framework Security -o "$WORK/sign"
key() { security find-generic-password -s "Soragh update key" -w; }
if ! grep -qF "\"$(key | "$WORK/sign" public)\"" release/key.h; then echo "The key in the keychain is not the one in release/key.h"; exit 1; fi

# Built in a folder of its own, so an open Soragh.app stays as it is.
if [ ! -x Tesseract/out/tesseract ]; then echo "Run Tesseract/make.sh first"; exit 1; fi
mkdir -p "$WORK/source/Tesseract"
cp -R Tesseract/out "$WORK/source/Tesseract/out"
git ls-files -z --cached --others --exclude-standard | xargs -0 tar cf - | tar xf - -C "$WORK/source"
bash "$WORK/source/build.sh" universal
APP="$WORK/source/Soragh.app"
ditto -c -k --keepParent "$APP" "$ZIP"

mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Soragh.app"
ln -s /Applications "$WORK/dmg/Applications"
cp release/first.txt "$WORK/dmg/راهنمای نصب - Read me first.txt"
hdiutil create -quiet -volname "Soragh" -srcfolder "$WORK/dmg" -format UDZO "$DMG"
cp "$DMG" "$OUT/Soragh.dmg"   # the same name in every release, for a link that never changes

plutil -create xml1 "$WORK/p"
plutil -insert version -string "$VERSION" "$WORK/p"
plutil -insert build -integer "$BUILD" "$WORK/p"
plutil -insert minimum -string "$MINIMUM" "$WORK/p"
plutil -insert notes -string "$NOTES" "$WORK/p"
plutil -insert size -integer "$(stat -f %z "$ZIP")" "$WORK/p"
plutil -insert sha256 -string "$(shasum -a 256 "$ZIP" | cut -d' ' -f1)" "$WORK/p"
plutil -convert json -o "$WORK/payload.json" "$WORK/p"
key | "$WORK/sign" file "$WORK/payload.json" > "$OUT/update.json"
ls -la "$OUT"
