#!/bin/bash
# MegaMac: the island's core alone (its L1 memory stand-in) with the REAL FPU, running
# CPU Info's FDIV loop while a level-1 interrupt fires every N clocks - the bench that
# reproduced the FP hang of 2026-10-26 (a released operation's `done` in a flush clock).
#   CORE/sim/mac/run_fdiv_irq.sh [period ...]      default: 1000000 (none) 61 97
# Icarus 13 refuses the core's forward references and two enum assignments: the sources
# are copied to work/rtl, hoist_iverilog13.py moves the declarations, sed adds the casts.
# Also runs tb_fpu_fdiv.sv, the unit alone (3/1.5, 1/1.0000001 ten times, a request
# while busy). Needs iverilog only.
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
mkdir -p work/rtl
for f in $R/ap040_*.v; do
	case $f in *ap040_l2.v|*compat*) continue;; esac
	cp "$f" work/rtl/
done
sed -i.bak \
	-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
	-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
	work/rtl/ap040_decode.v && rm -f work/rtl/ap040_decode.v.bak
SRC="$R/ap040_pipe_pkg.sv $(ls work/rtl/*.v)"
python3 hoist_iverilog13.py iverilog -g2012 -I $R -o work/tb_fdiv_irq.vvp tb_fdiv_irq.sv $SRC
echo "== the unit alone"
iverilog -g2012 -I $R -o work/tb_fpu_fdiv.vvp tb_fpu_fdiv.sv $R/ap040_fpu.v 2>/dev/null
vvp work/tb_fpu_fdiv.vvp | grep -E "fdiv fp|done #|fmul"
fail=0
for P in ${@:-1000000 61 97}; do
	iverilog -g2012 -I $R -P tb_fdiv_irq.IRQ_PERIOD=$P -o work/tb_p.vvp tb_fdiv_irq.sv $SRC 2>/dev/null
	printf "== interrupt every %-8s " "$P"
	out=$(timeout 300 vvp work/tb_p.vvp | grep -E "^PASS|^HANG")
	echo "$out" | cut -c1-100
	case $out in HANG*) fail=1;; esac
done
exit $fail
