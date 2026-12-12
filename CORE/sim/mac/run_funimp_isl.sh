#!/bin/bash
# MegaMac 2026-11-02: funimp_asm/funimp_isl.s (an unimplemented FP instruction in every position
# of the FP hand-over, a ROM-like F-line handler, an FP context switch in the interrupt handler)
# on the REAL ISLAND under tb_funimp_isl.sv (tb_dmastress.sv's machine: MMU on, copyback RAM,
# SDRAM slot model, level-2 interrupts at random intervals), on this tree's RTL and, with
# OLD=<commit>, on that commit's ap040_fpu.v / ap040_ea_fetch.v / ap040_pipe_core.v too.
#   CORE/sim/mac/run_funimp_isl.sh [seed ...]       default seeds: 1 2 3 (and +noirq once)
#   OLD=4c00666 STACKS="2 4" MODES="0 1" ...        stack 2|4 mod 4, handler mode 0|1
# Needs work/rtl from run_funimp.sh / run_fdiv_irq.sh (built here if missing), vasmm68k_mot.
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work
mkdir -p $W/funimp
SEEDS=${@:-1 2 3}
STACKS=${STACKS:-2 4}
MODES=${MODES:-0 1}
asm() {    # $1 = stack (2|4), $2 = mode
	local n=funimp_isl_s$1_m$2
	( cd funimp_asm && sed "s/#STK,sp/#\$3E00$1,sp/; s/#MODEV,/#$2,/" funimp_isl.s | sed "s/3E004/3E000/" > $W/funimp/$n.s &&
	  vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/funimp/$n.bin $W/funimp/$n.s -L $W/funimp/$n.lst )
	python3 - $W/funimp/$n.bin $W/funimp/$n.hex <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4)
open(sys.argv[2], 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')
PY
}
prep() {   # $1 = rtl dir (must end in work/rtl), $2 = commit or ""
	local D=$1 C=$2 f
	mkdir -p $D
	for f in $R/ap040_*.v $R/../ap040_island.v $R/../../vhdl/mac_rammap.v; do cp "$f" $D/; done   # (the island's set, as run_move16.sh)
	if [ -n "$C" ]; then
		for f in ap040_fpu.v ap040_ea_fetch.v ap040_pipe_core.v; do
			( cd $R/../../.. && git show $C:CORE/rtl_mac/ap040/$f ) > $D/$f
		done
	fi
	sed -i.bak \
		-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
		-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
		$D/ap040_decode.v && rm -f $D/ap040_decode.v.bak
}
build() {  # $1 = rtl dir, $2 = tag
	python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_funimp_isl.P_L1_KB=$L1KB} -I $R -o $W/funimp/isl_$2.vvp tb_funimp_isl.sv $R/ap040_pipe_pkg.sv $(ls $1/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
}
run() {    # $1 = tag
	local S K M out args
	for K in $STACKS; do for M in $MODES; do
		asm $K $M
		for S in $SEEDS noirq; do
			out=$W/funimp/isl_$1_s${K}_m${M}_$S.txt
			if [ $S = noirq ]; then args="+noirq"; else args="+seed=$S"; fi
			timeout 1200 vvp $W/funimp/isl_$1.vvp +hex=$W/funimp/funimp_isl_s${K}_m$M.hex $args > $out 2>&1 || true
			printf "  %-5s stack=%s mode=%s %-7s " "$1" "$K" "$M" "$S"
			grep -E "^PASS|^FAIL" $out | head -1 | cut -c1-90 | tr '\n' ' '
			grep -E "^counts:" $out | cut -c9-200
			grep -E "^program:" $out | sed 's/^/        /'
		done
	done; done
}
prep $W/rtl ""
build $W/rtl head
echo "== HEAD RTL"
run head
if [ -n "$OLD" ]; then
	prep $W/fphand/work/rtl $OLD
	build $W/fphand/work/rtl old
	echo "== $OLD RTL"
	run old
	echo "== diff (old -> head), cycle numbers stripped"
	for K in $STACKS; do for M in $MODES; do for S in $SEEDS noirq; do
		if ! diff <(sed -E 's/cyc [0-9]+ //; s/\(.*DMA writes.*\)//' $W/funimp/isl_old_s${K}_m${M}_$S.txt | grep -v "^  the storm\|^  interrupts:") \
		          <(sed -E 's/cyc [0-9]+ //; s/\(.*DMA writes.*\)//' $W/funimp/isl_head_s${K}_m${M}_$S.txt | grep -v "^  the storm\|^  interrupts:") > $W/funimp/isl_diff_s${K}_m${M}_$S.txt; then
			echo "  stack=$K mode=$M $S: DIFFERENT ($(wc -l < $W/funimp/isl_diff_s${K}_m${M}_$S.txt) lines, work/funimp/isl_diff_s${K}_m${M}_$S.txt)"
		else echo "  stack=$K mode=$M $S: identical"; fi
	done; done; done
fi
