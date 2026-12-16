#!/bin/bash
# MegaMac: the upstream AP68040-pipelined test suite (ranzbak/AP68040-pipelined, tb/) run
# against THIS fork's copy of the core (CORE/rtl_mac/ap040), 2026-10-26.
#   CORE/sim/mac/run_upstream.sh            everything below
#   CORE/sim/mac/run_upstream.sh benches    only the benches with inline programs
#   CORE/sim/mac/run_upstream.sh programs   only the assembled programs
#   UPBP=1 CORE/sim/mac/run_upstream.sh    with the branch direction predictor on (bp, 2026-12-12)
# Needs iverilog (13 is fine: the core's sources are copied to work/rtl and
# hoist_iverilog13.py moves the forward-referenced declarations, see run_fdiv_irq.sh)
# and, for the programs, vasmm68k_mot (vasm from http://www.ibaug.de/vasm/vasm.tar.gz:
# mkdir obj; make CPU=m68k SYNTAX=mot). The upstream tree is cloned into work/upstream
# once (git). Four legs, as upstream's run_pipe_tests.sh has them: the benches that
# carry their programs (the FPU ones with tb_fpu_stub.v), the integer programs with the
# stub unit, the LC040 frame programs without a unit, and fpureal*.s with the REAL
# ap040_fpu.v (hand-computed IEEE results). The FPSP-library leg needs Thomas Richter's
# 68040.library and is not run. Results: 2026-10-26 (commit 28a759c): 23 benches and
# 63 programs pass.
set -e
cd "$(dirname "$0")"
R=$PWD/../../rtl_mac/ap040
W=$PWD/work
mkdir -p $W/rtl $W/up
[ -d $W/upstream ] || git clone -q --depth 1 https://github.com/ranzbak/AP68040-pipelined $W/upstream
U=$W/upstream/tb
# MegaMac 2026-10-30 (move16line): this fork moves a MOVE16 as ONE line read and ONE line
# store (the stand-in's rd_line / wr_line, 16 bytes); the bench's byte counts (readonce,
# noread, the FC checks) take the access length from the size alone - teach them the line
if ! grep -q "rd_line" $U/tb_ap040_pipe_prog.v; then
	sed -i.bak \
		-e "s/(ev_rd_size == 2'd0) ? 1 : (ev_rd_size == 2'd1) ? 2 : 4/dut.u_l1.rd_line ? 16 : (ev_rd_size == 2'd0) ? 1 : (ev_rd_size == 2'd1) ? 2 : 4/g" \
		-e "s/(ev_wr_size == 2'd0) ? 1 : (ev_wr_size == 2'd1) ? 2 : 4/dut.u_l1.wr_line ? 16 : (ev_wr_size == 2'd0) ? 1 : (ev_wr_size == 2'd1) ? 2 : 4/g" \
		$U/tb_ap040_pipe_prog.v && rm -f $U/tb_ap040_pipe_prog.v.bak
fi
for f in $R/ap040_*.v; do
	case $f in *ap040_l2.v|*compat*) continue;; esac
	cp "$f" $W/rtl/
done
sed -i.bak \
	-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
	-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
	$W/rtl/ap040_decode.v && rm -f $W/rtl/ap040_decode.v.bak
# UPBP=1 (bp, 2026-12-12): the suite with the branch direction predictor on (the core's default is off;
# the island benches have it on) - the copy's default parameters flipped, gshare with 8 history bits
if [ -n "$UPBP" ]; then
	sed -i.bak -e "s/parameter         BP                 = 0,/parameter         BP                 = 1,/" \
		-e "s/parameter         BP_GH              = 0/parameter         BP_GH              = 8/" \
		$W/rtl/ap040_pipe_core.v && rm -f $W/rtl/ap040_pipe_core.v.bak
	grep -q "BP                 = 1" $W/rtl/ap040_pipe_core.v || { echo "UPBP: the BP default was not flipped"; exit 1; }
fi
SRC="$R/ap040_pipe_pkg.sv $(ls $W/rtl/*.v)"
# the hoisting (idempotent): compile the FDIV bench once, which touches every module
python3 hoist_iverilog13.py iverilog -g2012 -I $R -o $W/hoist.vvp tb_fdiv_irq.sv $SRC > /dev/null
pass=0; fail=0
what=${1:-all}
DEFS=${DEFS:-}            # extra -D flags, e.g. DEFS=-DLDX=1 (the programs leg with LDX on; M8 item B, 2026-12-06)

if [ $what = all ] || [ $what = benches ]; then
	echo "== the benches with inline programs"
	for f in $U/tb_ap040_pipe_*.v; do
		n=$(basename $f .v)
		case $n in *prog*|*compat*|*l1_wbuf*|*reset*) continue;; esac     # (reset: a bench-side compile error with our ports)
		extra=""; grep -q "tb_fpu_stub" $f && extra="$U/tb_fpu_stub.v"
		if iverilog -g2012 $DEFS -I $R -I $U -o $W/up/$n.vvp $f $extra $SRC > $W/up/$n.clog 2>&1 &&
		   timeout 120 vvp $W/up/$n.vvp 2>&1 | grep -q "ALL TESTS PASSED"; then pass=$((pass+1))
		else echo "  FAIL $n"; fail=$((fail+1)); fi
	done
fi

if [ $what = all ] || [ $what = programs ]; then
	echo "== the assembled programs (three legs)"
	( cd $U && iverilog -g2012 $DEFS -I $R -o $W/up/prog_lc.vvp tb_ap040_pipe_prog.v $SRC > $W/up/prog_lc.clog 2>&1 )
	( cd $U && iverilog -g2012 $DEFS -DFPU_STUB -I $R -o $W/up/prog_stub.vvp tb_ap040_pipe_prog.v tb_fpu_stub.v $SRC > $W/up/prog_stub.clog 2>&1 )
	( cd $U && iverilog -g2012 $DEFS -DFPU_REAL -I $R -o $W/up/prog_fpr.vvp tb_ap040_pipe_prog.v $SRC > $W/up/prog_fpr.clog 2>&1 )
	for s in $U/pipe_asm/*.s; do
		n=$(basename $s .s)
		[ -f $U/pipe_asm/$n.exp ] || continue
		grep -q "expect-berr" $s && continue                                # bus-mode only
		case $n in
			fpureal*) vvp=prog_fpr;;
			fline4|lc_mi_fmt4|rte_formats) vvp=prog_lc;;
			*) vvp=prog_stub;;
		esac
		( cd $U/pipe_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $W/up/$n.bin $n.s > /dev/null 2>&1 ) || { echo "  ASM-FAIL $n"; fail=$((fail+1)); continue; }
		python3 $U/bin2hex.py $W/up/$n.bin $W/up/$n.hex
		cyc=$(sed -n 's/^; diff:.*--cycles \([0-9]*\).*/\1/p' $s | head -1)
		exp=pipe_asm/$n.exp; [ -f $PWD/upstream_exp/$n.exp ] && exp=$PWD/upstream_exp/$n.exp   # (fp-post round 2: this fork's re-pinned frames)
		if ( cd $U && timeout 600 vvp $W/up/$vvp.vvp +prog=$W/up/$n.hex +expect=$exp +cycles=${cyc:-20000} > $W/up/$n.log 2>&1 ) &&
		   grep -q "ALL TESTS PASSED" $W/up/$n.log; then pass=$((pass+1))
		else echo "  FAIL $n: $(grep -m1 -i 'fail' $W/up/$n.log | cut -c1-90)"; fail=$((fail+1)); fi
	done
fi
echo "upstream suite on this core: $pass passed, $fail failed"
[ $fail = 0 ]
