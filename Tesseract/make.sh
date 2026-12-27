#!/bin/bash
# Builds the Tesseract that goes into Soragh.app, for Intel and Apple Silicon, from the official sources.
#   ./Tesseract/make.sh     needs git, cmake and about five minutes; result in Tesseract/out (not in git)
# build.sh puts it into the app when it is there. Soragh works without it too.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=5.5.6
COMMIT=fd17c671c51d6f752f5497345b8cd789297042a6
LEPTONICA=1.87.0
LEPTONICA_SHA=c73363397f96eb1295602bf44d708a994ad42046c791bf03ea0505d829bdb6a7
PERSIAN_SHA=db1c0a91208aff00d3cf1ed2c1d23f76419afd5f024688b4f71adc3f2ce4a505   # tessdata_fast 4.1.0

if [ -e out ]; then echo "Tesseract/out is there already. Move it away to build again."; exit 1; fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
OUT="$PWD/out"
cd "$WORK"

git -c advice.detachedHead=false clone -q --depth 1 --branch "$VERSION" https://github.com/tesseract-ocr/tesseract.git tesseract
[ "$(git -C tesseract rev-parse HEAD)" = "$COMMIT" ] || { echo "This is not the Tesseract that was tested"; exit 1; }
curl -fsSL -o leptonica.tar.gz "https://github.com/DanBloomberg/leptonica/releases/download/$LEPTONICA/leptonica-$LEPTONICA.tar.gz"
curl -fsSL -o fas.traineddata https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/4.1.0/fas.traineddata
printf '%s  %s\n' "$LEPTONICA_SHA" leptonica.tar.gz "$PERSIAN_SHA" fas.traineddata | shasum -a 256 -c -
tar xzf leptonica.tar.gz

# Only what Soragh uses: pictures come as BMP, so none of the picture libraries are needed.
make_for() {
    local arch=$1 all
    all=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 -DBUILD_SHARED_LIBS=OFF
         -DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR="$arch"   # without the name, CMake takes this Mac's processor for both
         -DCMAKE_IGNORE_PREFIX_PATH="/usr/local;/opt/homebrew;/opt/local" -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=ON
         -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -Wno-dev)
    cmake -S "leptonica-$LEPTONICA" -B "l-$arch" "${all[@]}" -DCMAKE_INSTALL_PREFIX="$WORK/i-$arch" -DBUILD_PROG=OFF -DENABLE_ZLIB=OFF \
        -DENABLE_PNG=OFF -DENABLE_GIF=OFF -DENABLE_JPEG=OFF -DENABLE_TIFF=OFF -DENABLE_WEBP=OFF -DENABLE_OPENJPEG=OFF
    cmake --build "l-$arch" --target install -j 4
    cmake -S tesseract -B "t-$arch" "${all[@]}" -DLeptonica_DIR="$WORK/i-$arch/lib/cmake/leptonica" \
        -DBUILD_TRAINING_TOOLS=OFF -DGRAPHICS_DISABLED=ON -DDISABLED_LEGACY_ENGINE=ON -DDISABLE_TIFF=ON -DLEPT_TIFF_RESULT=1 -DDISABLE_ARCHIVE=ON \
        -DDISABLE_CURL=ON -DOPENMP_BUILD=OFF -DENABLE_CCACHE=OFF
    cmake --build "t-$arch" --target tesseract -j 4
}
make_for x86_64 > x86_64.log 2>&1 & one=$!
make_for arm64 > arm64.log 2>&1 & two=$!
for j in "x86_64 $one" "arm64 $two"; do wait "${j#* }" || { tail -40 "${j% *}.log"; exit 1; }; done

mkdir ready
lipo -create "$(find t-x86_64 -name tesseract -type f -perm +111)" "$(find t-arm64 -name tesseract -type f -perm +111)" -output ready/tesseract
strip -x ready/tesseract
codesign --force --sign - ready/tesseract
cp fas.traineddata ready/
cat tesseract/LICENSE > ready/LICENSE-tesseract.txt
cat "leptonica-$LEPTONICA/leptonica-license.txt" > ready/LICENSE-leptonica.txt
if otool -L ready/tesseract | grep -vE '^ready|/usr/lib/|/System/' ; then echo "It needs a library that is not part of macOS"; exit 1; fi
mv ready "$OUT"
ls -la "$OUT"
