#!/bin/bash
# MegaMac 2026-11-02: an unimplemented FP instruction in every position of the FP hand-over
# (funimp_asm/funimp.s under tb_funimp.sv: the core alone with the real FPU, a ROM-like
# F-line handler that FSAVEs/FRESTOREs, an interrupt handler that switches the FP context),
# run on THIS tree's RTL and, when OLD=<commit> is given, on that commit's ap040_fpu.v /
# ap040_ea_fetch.v / ap040_pipe_core.v too (git show into work/fphand/work/rtl), the two
# outputs diffed.
#   CORE/sim/mac/run_funimp.sh [period ...]        default: 0 (no interrupt) 61 97 331
#   OLD=4c00666 CORE/sim/mac/run_funimp.sh         ... and the second round's RTL beside it
#   ACK=1                                          the interrupt line held until the handler acknowledges (IRQ_ACK)
#   MODES="0 1"                                    the handler FRESTOREs the frame as saved (0) / as IDLE (1)
# Needs iverilog (13, hoist_iverilog13.py as run_fdiv_irq.sh) and vasmm68k_mot.
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work
mkdir -p $W/rtl $W/funimp
# the program
( cd funimp_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/funimp/funimp.bin funimp.s -L $W/funimp/funimp.lst )
python3 $W/upstream/tb/bin2hex.py $W/funimp/funimp.bin $W/funimp/funimp.hex 2>/dev/null ||
python3 - "$W/funimp/funimp.bin" "$W/funimp/funimp.hex" <<'EOF'
import sys
d = open(sys.argv[1], "rb").read()
if len(d) % 2: d += b"\0"
open(sys.argv[2], "w").write("".join("%02x%02x\n" % (d[i], d[i+1]) for i in range(0, len(d), 2)))
EOF
prep() {   # $1 = rtl dir (must end in work/rtl), $2 = commit or ""
	local D=$1 C=$2 f
	mkdir -p $D
	for f in $R/ap040_*.v; do
		case $f in *ap040_l2.v|*compat*) continue;; esac
		cp "$f" $D/
	done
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
build() {  # $1 = rtl dir, $2 = tag, $3 = extra iverilog flags
	local SRC="$R/ap040_pipe_pkg.sv $(ls $1/*.v)" P
	python3 hoist_iverilog13.py iverilog -g2012 $3 -I $R -o $W/funimp/hoist_$2.vvp tb_funimp.sv $SRC > /dev/null
	for P in $PERIODS; do
		iverilog -g2012 $3 -I $R -P tb_funimp.IRQ_PERIOD=$P -P tb_funimp.IRQ_ACK=${ACK:-0} -o $W/funimp/tb_$2_p$P.vvp tb_funimp.sv $SRC 2>/dev/null
	done
}
run() {    # $1 = tag
	local P M out
	for P in $PERIODS; do for M in $MODES; do
		out=$W/funimp/$1_p${P}_m$M.txt
		timeout 600 vvp $W/funimp/tb_$1_p$P.vvp +prog=$W/funimp/funimp.hex +mode=$M > $out 2>&1 || true
		printf "  %-8s irq=%-5s mode=%s  " "$1" "$P" "$M"
		grep -E "^HALT|^HANG" $out | cut -c1-80 | tr '\n' ' '
		grep -E "^counts:" $out | cut -c1-200
		grep -E "^program:" $out | sed 's/^/      /'
	done; done
}
PERIODS=${@:-0 61 97 331}
MODES=${MODES:-0 1}
prep $W/rtl ""
build $W/rtl head ""
echo "== HEAD RTL"
run head
if [ -n "$OLD" ]; then
	prep $W/fphand/work/rtl $OLD
	build $W/fphand/work/rtl old -DOLD_RTL
	echo "== $OLD RTL"
	run old
	echo "== diff (old -> head), the clock numbers stripped"
	for P in $PERIODS; do for M in $MODES; do
		if ! diff <(sed -E 's/clk [0-9]+ //; s/after [0-9]+ clocks//' $W/funimp/old_p${P}_m$M.txt) \
		          <(sed -E 's/clk [0-9]+ //; s/after [0-9]+ clocks//' $W/funimp/head_p${P}_m$M.txt) > $W/funimp/diff_p${P}_m$M.txt; then
			echo "  irq=$P mode=$M: DIFFERENT ($(wc -l < $W/funimp/diff_p${P}_m$M.txt) lines, work/funimp/diff_p${P}_m$M.txt)"
		else
			echo "  irq=$P mode=$M: identical"
		fi
	done; done
fi
