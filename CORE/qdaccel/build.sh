#!/bin/sh
# MegaMac: build BlitTest, QDBench and QDAccel with Retro68 in Docker (as CORE/sdtool/build.sh);
# CORE/sdtool/make_cd.sh puts them on megamac-tools.iso.
set -e
cd "$(dirname "$0")"
docker run --rm --platform linux/amd64 -v "$PWD":/src -w /src ghcr.io/autc04/retro68:latest \
    bash -c 'mkdir -p build && cd build && cmake .. -DCMAKE_TOOLCHAIN_FILE=/Retro68-build/toolchain/m68k-apple-macos/cmake/retro68.toolchain.cmake > /dev/null && make 2>&1 | grep -v "^make"'
ls -la build/*.bin
