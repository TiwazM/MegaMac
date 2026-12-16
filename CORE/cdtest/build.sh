#!/bin/sh
# MegaMac: build CDTest with Retro68 in Docker (as CORE/sdtool/build.sh), then put it alone on
# a 1440 KB HFS floppy image for the core's Floppy: line (cdtest.img).
set -e
cd "$(dirname "$0")"
docker run --rm --platform linux/amd64 -v "$PWD":/src -w /src ghcr.io/autc04/retro68:latest \
    bash -c 'mkdir -p build && cd build && cmake .. -DCMAKE_TOOLCHAIN_FILE=/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake > /dev/null && make 2>&1 | grep -v "^make"'
rm -f cdtest.img
dd if=/dev/zero of=cdtest.img bs=1024 count=1440 2> /dev/null
hformat -l "CD Test" cdtest.img > /dev/null
hmount cdtest.img > /dev/null
hcopy -m build/CDTest3.bin ":CD Test 3"
hls -l
humount
echo "cdtest.img written"
