#!/bin/sh
# MegaMac: build the Floppy driver extension with Retro68 in Docker (as CORE/qdaccel/build.sh);
# CORE/sdtool/make_cd.sh puts it on megamac-tools.iso. CORE is mounted (the blitter header
# comes from ../qdaccel).
set -e
cd "$(dirname "$0")"
docker run --rm --platform linux/amd64 -v "$PWD/..":/core -w /core/flpdrv ghcr.io/autc04/retro68:latest \
    bash -c 'mkdir -p build && cd build && cmake .. -DCMAKE_TOOLCHAIN_FILE=/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake > /dev/null && make 2>&1 | grep -v "^make"'
ls -la build/*.bin
