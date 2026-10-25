#!/bin/sh
# MegaMac: build the SD card tool with Retro68 (ghcr.io/autc04/retro68, the 68k
# Mac OS cross compiler) in Docker, then put it on an HFS CD image the core
# mounts on its CD: line: build/SDTool.bin (MacBinary) and megamac-tools.iso.
# The image is made with hfsutils (brew install hfsutils; also in the Retro68
# image).
set -e
cd "$(dirname "$0")"
docker run --rm --platform linux/amd64 -v "$PWD":/src -w /src ghcr.io/autc04/retro68:latest \
    bash -c 'mkdir -p build && cd build && cmake .. -DCMAKE_TOOLCHAIN_FILE=/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake > /dev/null && make 2>&1 | grep -v "^make"'
./make_cd.sh
