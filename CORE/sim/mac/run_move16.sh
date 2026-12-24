#!/bin/bash
# MegaMac: the island running Speedometer's MOVE16 copy loop (tb_move16.sv), the source and
# the destination in RAM or VRAM: clocks per MOVE16 and where they go.
#   CORE/sim/mac/run_move16.sh [SRC DST [LF_LAT]]     default: the three cases below
#   CORE/sim/mac/run_move16.sh prep                    only copy the sources and assemble (run.sh's tb_dmacoh)
# Needs iverilog (13: the island's sources are copied to work/rtl and hoist_iverilog13.py
# moves the forward-referenced declarations, as run_fdiv_irq.sh) and vasmm68k_mot.
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
mkdir -p work/rtl
for f in $R/ap040_*.v ../../rtl_mac/ap040_island.v ../../vhdl/mac_rammap.v; do
	cp "$f" work/rtl/
done
sed -i.bak \
	-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
	-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
	work/rtl/ap040_decode.v && rm -f work/rtl/ap040_decode.v.bak
for prog in move16 dmacoh; do
( cd move16_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o $prog.bin $prog.s &&
  python3 -c "
d = open('$prog.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('$prog.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')" )
done
[ "$1" = prep ] && exit 0          # (run.sh: the sources copied and the programs assembled, nothing run)
SRC_LIST="$R/ap040_pipe_pkg.sv $(ls work/rtl/*.v)"
build() {   # SRC DST LF_LAT
	python3 hoist_iverilog13.py iverilog -g2012 -I $R -DSRC_ADDR=$1 -DDST_ADDR=$2 -P tb_move16.LF_LAT=${3:-24} ${L1KB:+-P tb_move16.P_L1_KB=$L1KB} \
		-o work/tb_move16.vvp tb_move16.sv esp_model.sv sdram_chip.sv dpram_stub.v ../../rtl_mac/sdram_ctrl.v ../../rtl_mac/cpu_cache_new.v $SRC_LIST 2>&1 | grep -v "warning\|hoisted" | head -20
}
if [ -n "$1" ]; then
	build "$1" "$2" "$3"; timeout 600 vvp work/tb_move16.vvp | grep -E "PERF|fills|SDRAM|VRAM|PASS|FAIL|bus:"
	exit
fi
# (decimal: 131072 = $00020000, 196608 = $00030000, 4177526784 = $F9000000, 4177592320 = $F9010000)
for c in "RAM-VRAM 131072 4177526784" "VRAM-VRAM 4177526784 4177592320" "RAM-RAM 131072 196608"; do
	set -- $c
	echo "== $1 (source $2, destination $3)"
	build $2 $3
	timeout 600 vvp work/tb_move16.vvp | grep -E "PERF|fills|SDRAM|VRAM|PASS|FAIL"
done
