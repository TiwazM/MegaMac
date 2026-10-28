#!/bin/sh
# MegaMac: build the SONIC test (sonictest.c) with Retro68 (ghcr.io/autc04/retro68, the
# 68k Mac OS cross compiler) in Docker, as CORE/sdtool/build.sh does the SD card tool:
# build/SONICTest.bin (MacBinary), then it joins the tools on the HFS CD image
# CORE/sdtool/megamac-tools.iso (make_cd.sh there takes it when it is built).
set -e
cd "$(dirname "$0")"
docker run --rm --platform linux/amd64 -v "$PWD":/src -w /src ghcr.io/autc04/retro68:latest \
    bash -c 'mkdir -p build && cd build && cmake .. -DCMAKE_TOOLCHAIN_FILE=/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake > /dev/null && make 2>&1 | grep -v "^make"'
../sdtool/make_cd.sh
