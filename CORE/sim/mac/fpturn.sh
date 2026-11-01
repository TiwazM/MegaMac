#!/bin/bash
# MegaMac: one FP loop body under tb_fdiv_irq (the island's core with the real FPU): clocks a loop turn.
#   CORE/sim/mac/fpturn.sh NAME W0 W1 W2 W3 [TRACE]   W0/W1 at $422/$424, W2/W3 at $426/$428 (hex words; 0 = none),
#   then SUBQ.L #1,D0 / BNE. Needs work/rtl from a run_fdiv_irq.sh run. Output: work/fpturn/NAME.txt (TRACE=1: two
#   iterations clock by clock). E.g. fpturn.sh fadd F200 0422 0000 0000 1
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
N=$1; W0=$2; W1=$3; W2=$4; W3=$5; T=${6:-0}
SRC="$R/ap040_pipe_pkg.sv $(ls work/rtl/*.v)"
mkdir -p work/fpturn; O=work/fpturn/$N
python3 hoist_iverilog13.py iverilog -g2012 -I $R -P tb_fdiv_irq.IRQ_PERIOD=1000000 -P tb_fdiv_irq.TRACE=$T \
  -P "tb_fdiv_irq.W0=16'h$W0" -P "tb_fdiv_irq.W1=16'h$W1" -P "tb_fdiv_irq.W2=16'h$W2" -P "tb_fdiv_irq.W3=16'h$W3" \
  -o $O.vvp tb_fdiv_irq.sv $SRC >/dev/null 2>&1
timeout 300 vvp $O.vvp > $O.txt 2>&1 || true
printf "%-14s " "$N"; grep -E "^PASS|^HANG" $O.txt | cut -c1-110
