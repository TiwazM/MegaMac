#!/bin/bash
# MegaMac: runs INSIDE the m65build container (see docker-build.sh).
# /core = this repository, /home/user = vivado-on-mac.
set -e
VIVADODIR=$(ls -1d /home/user/Xilinx/*/Vivado /home/user/Xilinx/Vivado/* 2>/dev/null | sort | tail -1)
[ -n "$VIVADODIR" ] || { echo "ERROR: no Vivado under /home/user/Xilinx"; exit 1; }
echo "Vivado: $VIVADODIR"
. "$VIVADODIR/settings64.sh"

# QNICE assembler as Linux binaries, for the pre-synthesis firmware hook.
asm=/core/M2M/QNICE/assembler
CC=$(command -v gcc || command -v cc)
if [ ! -x "$asm/qasm" ] || [ "$asm/qasm.c" -nt "$asm/qasm" ]; then
    echo "Compiling the QNICE assembler"
    "$CC" -O2 -w -o "$asm/qasm" "$asm/qasm.c"
    "$CC" -O2 -w -std=c99 -o "$asm/qasm2rom" "$asm/qasm2rom.c"
fi
# .cor packaging tool, used on the Mac afterwards; built here for completeness.
tools=/core/M2M/QNICE/tools
[ -x "$tools/bit2core" ] || "$CC" -O3 -o "$tools/bit2core" "$tools/bit2core.c" || true

cd /core/CORE
if [ -n "${BUILD_CMD:-}" ]; then
    echo "Running: $BUILD_CMD"
    exec bash -c "$BUILD_CMD"
fi
echo "Boards: $BOARDS  JOBS: $JOBS"
exec ./build_all.sh $BOARDS
