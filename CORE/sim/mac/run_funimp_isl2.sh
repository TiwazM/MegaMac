#!/bin/bash
# MegaMac 2026-11-04 (fline2): funimp_asm/funimp_isl2.s on the island under tb_funimp_isl2.sv,
# on this tree's RTL and, with OLD=<commit>, on that commit's ap040_fpu.v / ap040_ea_fetch.v /
# ap040_pipe_core.v (compiled with -DOLD_RTL). Variants run in parallel (PAR, default 8), each
# under its own timeout (TMO seconds, default 900).
#   CORE/sim/mac/run_funimp_isl2.sh [variant ...]      default: noirq seed=1 seed=2
#   a variant = plusargs without the '+', comma separated: "irqon=2,irqafter=7"  "noirq"  "seed=3"
#   OLD=4c00666 STACKS="2 4" MODES="0 1 2" PAR=8 TMO=900 NOBUILD=1 WD=fline2 PROG=funimp_isl2
#   (WD = the work/ subdirectory, PROG = the program in funimp_asm/; the F-line handler's address range
#   for the bench's recursion probe is taken from the listing: h_fline .. nest_fail)
# (the RTL copies must live in a .../work/rtl/ directory: hoist_iverilog13.py matches that path)
# Results: work/fline2/<tag>_s<stack>_m<mode>_<variant>.txt, a summary line per run, and the
# old->head diff of the probe streams (cycle numbers stripped) when OLD is set.
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work
WD=${WD:-fline2}
PROG=${PROG:-funimp_isl2}
mkdir -p $W/$WD
VARS=${@:-noirq seed=1 seed=2}
STACKS=${STACKS:-2 4}
MODES=${MODES:-0 1 2}
PAR=${PAR:-8}
TMO=${TMO:-900}
asm() {    # $1 = stack (2|4), $2 = mode
	local n=${PROG}_s$1_m$2
	( cd funimp_asm && sed "s/#STK,sp/#\$3E00$1,sp/; s/#MODEV,/#$2,/" $PROG.s | sed "s/3E004/3E000/" > $W/$WD/$n.s &&
	  vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/$WD/$n.bin $W/$WD/$n.s -L $W/$WD/$n.lst )
	HLO=$(grep -E "^h_fline " $W/$WD/$n.lst | sed -E 's/.*=0x([0-9a-f]+)\).*/\1/')
	HHI=$(grep -E "^nest_fail " $W/$WD/$n.lst | sed -E 's/.*=0x([0-9a-f]+)\).*/\1/')
	echo "+hlo=408$(printf %05x $((0x$HLO))) +hhi=408$(printf %05x $((0x$HHI)))" > $W/$WD/$n.hrange
	python3 - $W/$WD/$n.bin $W/$WD/$n.hex <<'PY'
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
build() {  # $1 = rtl dir, $2 = tag, $3 = extra flags
	python3 hoist_iverilog13.py iverilog -g2012 $3 -I $R -o $W/$WD/isl_$2.vvp tb_funimp_isl2.sv $R/ap040_pipe_pkg.sv $(ls $1/*.v) 2>&1 | grep -v "warning\|hoisted" | head -5
	[ -s $W/$WD/isl_$2.vvp ] || { echo "build $2 FAILED"; exit 1; }
}
one() {    # $1 = tag, $2 = stack, $3 = mode, $4 = variant
	local out=$W/$WD/$1_s$2_m$3_$4.txt args
	args="$(echo "$4" | sed 's/,/ +/g; s/^/+/') $(cat $W/$WD/${PROG}_s$2_m$3.hrange)"
	timeout $TMO vvp $W/$WD/isl_$1.vvp +hex=$W/$WD/${PROG}_s$2_m$3.hex $args > $out 2>&1 || echo "  (timeout/abort $?)" >> $out
	printf "  %-5s stack=%s mode=%s %-22s %s | %s | %s\n" "$1" "$2" "$3" "$4" "$(grep -E "^PASS|^FAIL" $out | head -1 | cut -c1-110)" \
		"$(grep -E "^counts:" $out | cut -c9-230)" "$(grep -E "^program:" $out | cut -c10-)"
}
export -f one; export W WD PROG TMO
if [ -z "$NOBUILD" ]; then
	prep $W/$WD/head/work/rtl ""
	build $W/$WD/head/work/rtl head ""
	if [ -n "$OLD" ]; then prep $W/$WD/old/work/rtl $OLD; build $W/$WD/old/work/rtl old "-DOLD_RTL"; fi
fi
for K in $STACKS; do for M in $MODES; do asm $K $M; done; done
TAGS=head; [ -n "$OLD" ] && TAGS="head old"
jobs=$W/$WD/jobs.txt; : > $jobs
for T in $TAGS; do for K in $STACKS; do for M in $MODES; do for V in $VARS; do echo "$T $K $M $V" >> $jobs; done; done; done; done
xargs -P $PAR -L 1 bash -c 'one $0 $1 $2 $3' < $jobs | sort
if [ -n "$OLD" ]; then
	echo "== diff (old -> head), cycle numbers stripped"
	for K in $STACKS; do for M in $MODES; do for V in $VARS; do
		if ! diff <(sed -E 's/cyc [0-9]+ //; s/\(.*DMA writes.*\)//' $W/$WD/old_s${K}_m${M}_$V.txt | grep -v "^  the storm\|^  interrupts:\|^[0-9]* *cst\|^[0-9]* *tag write\|^[0-9]* *row63") \
		          <(sed -E 's/cyc [0-9]+ //; s/\(.*DMA writes.*\)//' $W/$WD/head_s${K}_m${M}_$V.txt | grep -v "^  the storm\|^  interrupts:\|^[0-9]* *cst\|^[0-9]* *tag write\|^[0-9]* *row63") > $W/$WD/diff_s${K}_m${M}_$V.txt; then
			echo "  stack=$K mode=$M $V: DIFFERENT ($(wc -l < $W/$WD/diff_s${K}_m${M}_$V.txt) lines, work/fline2/diff_s${K}_m${M}_$V.txt)"
		else echo "  stack=$K mode=$M $V: identical"; fi
	done; done; done
fi
