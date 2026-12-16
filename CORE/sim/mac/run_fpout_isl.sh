#!/bin/bash
# MegaMac 2026-12-12 (fp-post): funimp_asm/fpout_isl.s - FMOVE OUT with an ENABLED exception
# (OPERR/SNAN/OVFL/UNFL/INEX, b/w/l/s/d destinations in memory and Dn, (An)+/-(An), a longword
# at 2 mod 4, the exceptions disabled) under a ROM-like (FPSP-shaped) handler on the REAL
# ISLAND, tb_funimp_isl.sv's machine (MMU on, copyback RAM, SDRAM slot model, level-2
# interrupts at random intervals with an FP context switch in the handler).  The program checks
# itself; the bench's EXC lines show every vector/format/EA EA-fetch decided on.
#   CORE/sim/mac/run_fpout_isl.sh [seed ...]       default seeds: 1 2 (and +noirq once)
#   L1KB=16 ...                                    the 16 KB first-level caches (the board)
#   OLD=<commit> ...                               that commit's FPU files too (before/after)
#   PROG=fparith_isl ...                           funimp_asm/fparith_isl.s instead: an enabled exception on a
#                                                  released arithmetic op, taken at the next FP instruction (round 2)
#   STACKS="2 4" MODES="0"                         stack 2|4 mod 4 (MODE is unused here)
# Needs vasmm68k_mot, iverilog.  Its own work/fpout/work/rtl copy (two benches must not compile
# through hoist_iverilog13.py on the same work/rtl at once).
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work
mkdir -p $W/fpout
SEEDS=${@:-1 2}
P=${PROG:-fpout_isl}        # PROG=fparith_isl: the arithmetic-exception program (fp-post round 2)
STACKS=${STACKS:-2 4}
asm() {    # $1 = stack (2|4)
	local n=${P}_s$1
	( cd funimp_asm && sed "s/#STK,sp/#\$3E00$1,sp/; s/#MODEV,/#0,/" $P.s | sed "s/3E004/3E000/" > $W/fpout/$n.s &&
	  vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/fpout/$n.bin $W/fpout/$n.s -L $W/fpout/$n.lst )
	python3 - $W/fpout/$n.bin $W/fpout/$n.hex <<'PY'
import sys
d = open(sys.argv[1], 'rb').read(); d += bytes(-len(d) % 4)
open(sys.argv[2], 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')
PY
}
prep() {   # $1 = rtl dir, $2 = commit or ""
	local D=$1 C=$2 f
	mkdir -p $D
	for f in $R/ap040_*.v $R/../ap040_island.v $R/../../vhdl/mac_rammap.v; do cp "$f" $D/; done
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
	python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_funimp_isl.P_L1_KB=$L1KB} -I $R -o $W/fpout/isl_$2.vvp tb_funimp_isl.sv $R/ap040_pipe_pkg.sv $(ls $1/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
}
run() {    # $1 = tag
	local S K out args fail=0
	for K in $STACKS; do
		asm $K
		for S in $SEEDS noirq; do
			out=$W/fpout/${P}_$1_s${K}_$S.txt
			if [ $S = noirq ]; then args="+noirq"; else args="+seed=$S"; fi
			timeout 1200 vvp $W/fpout/isl_$1.vvp +hex=$W/fpout/${P}_s$K.hex $args +nolog > $out 2>&1 || true
			printf "  %-5s stack=%s %-7s " "$1" "$K" "$S"
			grep -E "^PASS|^FAIL" $out | head -1 | cut -c1-120 | tr '\n' ' '
			grep -E "^PASS" $out > /dev/null || fail=1
			echo
			grep -E "^counts:" $out | cut -c9-200 | sed 's/^/        /'
			grep -E "^program:" $out | sed 's/^/        /'
			grep -E "EXC vec" $out | awk '{print $4, $5, $7}' | sort | uniq -c | sed 's/^/        /'
		done
	done
	return $fail
}
prep $W/fpout/work/rtl ""
build $W/fpout/work/rtl head
echo "== HEAD RTL"
run head; rc=$?
if [ -n "$OLD" ]; then
	prep $W/fpout/old/work/rtl $OLD
	build $W/fpout/old/work/rtl old
	echo "== $OLD RTL"
	run old || true
fi
exit $rc
