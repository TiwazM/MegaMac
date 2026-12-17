#!/bin/bash
# MegaMac (2026-10-29): the island under a DMA storm with interrupts (tb_dmastress.sv +
# move16_asm/dmastress.s): the MMU on, the data cache copyback, a self-checking loop that
# flushes the ATC, fills lines from the region the bench's DMA agent writes, checksums a
# table, dirties a work region and pushes/pops; level-2 interrupts held until the handler
# acknowledges. Two stacks: 2 mod 4 (as Mac OS keeps it) and aligned. The 2-mod-4 stack
# with DMA and interrupts FAILS on the production island (MISPLIT 1): a split store's row
# invalidate displaced by a DMA snoop leaves a stale line that the next piece dirties, and
# its push overwrites memory - the LAN-flood crashes of 2026-10-29.
#   CORE/sim/mac/run_dmastress.sh            the four cases
#   CORE/sim/mac/run_dmastress.sh 2 +seed=3  one case: stack 2|4 (mod 4), extra plusargs
#     (+nodma, +noirq, +nirq=N, +logirq=N, +seed=N; +latlog=N logs every coherency
#   L1KB=16 run_dmastress.sh                 the island with 16 KB first-level caches (l1-size, 2026-12-11; default 4)
#     handshake that waited N bus clocks or more - run vvp directly to see those lines)
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
./run_move16.sh prep > /dev/null
( cd move16_asm && for v in "2 3E002" "4 3E000"; do set -- $v
	sed "s/#STK,sp/#\$$2,sp/" dmastress.s > dmastress$1.s
	vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o dmastress$1.bin dmastress$1.s
	python3 -c "
d = open('dmastress$1.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('dmastress$1.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')"
done; rm -f dmastress2.s dmastress4.s )
python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_dmastress.P_L1_KB=$L1KB} -I $R -o work/tb_dmastress.vvp tb_dmastress.sv $R/ap040_pipe_pkg.sv $(ls work/rtl/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
run() { timeout 900 vvp work/tb_dmastress.vvp +hex=move16_asm/dmastress$1.hex "${@:2}" | grep -E "^PASS|^FAIL|interrupts:" | head -3; }
if [ -n "$1" ]; then run "$@"; exit; fi
for c in "4 +nodma" "4 +noirq" "4" "2 +nodma" "2 +noirq" "2"; do set -- $c
	echo "== stack $1 mod 4 ${2:-, DMA + interrupts}"; run "$@"
done
# the directed programs on the same bench (misalign.s/misalign_nc.s: every misaligned access, 2026-10-30;
# auxbf.s: a bitfield through a memory-indirect <ea> and the list head at 2 mod 4, A/UX 2026-12-17)
( cd move16_asm && for p in misalign misalign_nc auxbf; do vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $p.bin $p.s && python3 -c "
d = open('$p.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('$p.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')"; done )
for p in misalign misalign_nc auxbf; do
	echo "== $p"; timeout 900 vvp work/tb_dmastress.vvp +hex=move16_asm/$p.hex +nodma +noirq +tmo=400 | grep -E "^PASS|^FAIL" | head -2
done
