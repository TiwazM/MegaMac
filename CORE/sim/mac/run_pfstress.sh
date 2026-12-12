#!/bin/bash
# MegaMac (2026-10-31): the island on the Quadra ROM's own memory patterns (tb_dmastress.sv +
# move16_asm/pfstress.s): a buffer filled by longword stores and byte-checksummed back (the
# SCSI driver's PDMA loop and the ROM's pmBootCksum), the ROM's BlockMove loop (two MOVE16 a
# turn) and the copy's checksum, an in-place transform, a forward overlapping copy that puts
# stores one line ahead of a sequential read stream; at varying line offsets, the data cache
# flushed every other turn, never, or always. Written for the move16line regression: the
# island handed the L2 the four longwords of a line store on consecutive clocks and the L2
# dropped the second (l2-store-pace) - check 5 failed in the second turn.
#   CORE/sim/mac/run_pfstress.sh              the six cases
#   CORE/sim/mac/run_pfstress.sh push +seed=3 one case: alt | nopush | push, extra plusargs
#   L1KB=16 CORE/sim/mac/run_pfstress.sh      the island with 16 KB first-level caches (l1-size, 2026-12-11)
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
./run_move16.sh prep > /dev/null
( cd move16_asm && for v in alt nopush push; do
	case $v in
		alt)    cp pfstress.s pfstress_$v.s ;;
		nopush) sed 's/^\tbtst\t#0,d7$/\tbra\t.nopush/' pfstress.s > pfstress_$v.s ;;
		push)   sed 's/^\tbtst\t#0,d7$/\tnop/; s/^\tbeq\t.nopush$/\tnop/' pfstress.s > pfstress_$v.s ;;
	esac
	vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o pfstress_$v.bin pfstress_$v.s
	python3 -c "
d = open('pfstress_$v.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('pfstress_$v.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')"
	rm -f pfstress_$v.s pfstress_$v.bin
done )
python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_dmastress.P_L1_KB=$L1KB} -I $R -o work/tb_pfstress.vvp tb_dmastress.sv $R/ap040_pipe_pkg.sv $(ls work/rtl/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
run() { timeout 1800 vvp work/tb_pfstress.vvp +hex=move16_asm/pfstress_$1.hex +tmo=400 "${@:2}" | grep -E "^PASS|^FAIL" | head -2 | sed "s/^/$1 ${2:-+dma+irq}: /"; }
if [ -n "$1" ]; then run "$@"; exit; fi
for c in "alt +nodma +noirq" "nopush +nodma +noirq" "push +nodma +noirq" "alt" "nopush" "push"; do set -- $c
	run "$@" &                                  # (the six cases side by side: ~12 min)
done
wait
