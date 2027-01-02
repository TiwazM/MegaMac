#!/bin/bash
# MegaMac mount check: mntchk.asm in the QNICE emulator on FAT32 images gen.py damages.
#   ./run.sh [SPC ...]    sectors per cluster (default: 1 8 64)
# Needs cc, python3, perl, mkfs.vfat, mtools. Everything under ./work (the assembler and
# the emulator are built once, as CORE/sim/exchange/run.sh builds them).
set -e
H=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$H/../../../M2M/QNICE" && pwd)
W=${WORK:-$H/work}
mkdir -p "$W"
if [ ! -x "$W/qasm" ]; then cc -O2 -w -o "$W/qasm" "$ROOT/assembler/qasm.c"; fi
if [ ! -x "$W/emu/qnice" ]; then
    rm -rf "$W/emu" "$W/dist_kit"; mkdir -p "$W/emu" "$W/dist_kit"
    cp "$ROOT"/emulator/*.c "$ROOT"/emulator/*.h "$W/emu/"
    perl "$ROOT/monitor/sysdef2header.pl" "$ROOT/monitor/sysdef.asm" "$W/dist_kit/sysdef.h"
    (cd "$W/emu" && cc qnice.c uart.c sd.c timer.c -O3 -fcommon -DUSE_SD -DUSE_UART -DUSE_TIMER \
        -UUSE_VGA -UUSE_IDE -U__EMSCRIPTEN__ -UDEBUG -lpthread -o qnice 2>/dev/null)
fi
B=$W/build; rm -rf "$B"; mkdir -p "$B"
cp "$ROOT"/monitor/*.asm "$B/"
cp "$H/harness.asm" "$H/../../m2m-rom/mntchk.asm" "$H/../../m2m-rom/mntchk_vars.asm" "$B/"
(cd "$B" && cc -xc -E harness.asm 2>cpp.err | sed '/^#.*/d' > __t.asm && "$W/qasm" __t.asm test.out test.lis > qasm.log 2>&1) || { tail -20 "$B/qasm.log"; exit 1; }
FAIL=0
for spc in ${@:-1 8 64}; do
    C=$W/case$spc; rm -rf "$C"
    python3 "$H/gen.py" "$C" $spc > "$C.gen.log" 2>&1 || { cat "$C.gen.log"; exit 1; }
    cp "$C/sd.img" "$B/sd.img"
    (cd "$B" && timeout ${TMO:-600} "$W/emu/qnice" -a sd.img test.out < /dev/null > "$C/emu.log" 2>&1) || true
    echo "cluster $((spc * 512)) bytes:"; python3 "$H/compare.py" "$C/emu.log" || FAIL=1
done
exit $FAIL
