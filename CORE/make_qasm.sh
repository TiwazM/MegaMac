#!/usr/bin/env bash
# Rebuild the QNICE assembler binaries for the OS this script runs on.
# build_all.sh calls it before the first synthesis, because the binaries live in
# a folder shared between macOS and the Linux build container, and whichever OS
# compiled them last wins. Megamiga kept this script local (gitignored);
# MegaMac tracks it so a fresh clone builds.
set -e
cd "$(dirname "$0")/../M2M/QNICE/assembler"
CC=$(command -v gcc || command -v cc)
"$CC" -O2 -w -o qasm qasm.c
"$CC" -O2 -w -std=c99 -o qasm2rom qasm2rom.c
echo "QNICE assembler built for $(uname -s) in $(pwd)"
