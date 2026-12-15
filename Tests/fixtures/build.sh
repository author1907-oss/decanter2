#!/bin/sh
# Builds the Windows programs the tests use. Needs mingw-w64, nsis and Python with Pillow.
# Usage: build.sh OUTPUT_FOLDER
set -e
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
cp "$here/hello.c" "$here/setup.nsi" "$here/make_icons.py" "$1"
cd "$1"
python3 make_icons.py
for pair in bmp32:x86_64 png256:x86_64 pal8:i686; do
    name=${pair%:*}; arch=${pair#*:}
    echo "1 ICON \"$name.ico\"" > "$name.rc"
    "$arch-w64-mingw32-windres" "$name.rc" -O coff -o "$name.res"
    "$arch-w64-mingw32-gcc" -O2 -s hello.c "$name.res" -o "$name.exe"
done
makensis -V1 setup.nsi
