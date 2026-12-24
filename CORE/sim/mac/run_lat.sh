#!/bin/bash
# MegaMac 2026-12-11: the L2 / SDRAM latency windows (move16_asm/lat.s on tb_move16.sv), and the
# miss chain clock by clock (tb_lat_trace.sv).
#   run_lat.sh                     the nine windows' PERF lines (CPU clocks a turn = "a MOVE16")
#   run_lat.sh PASS FROM LEN       + the trace of window PASS from CPU clock FROM, LEN clocks
#   L1KB=4 run_lat.sh              the lifted 4 KB caches (default 16 = the board)
#   LATW=work/lat2 run_lat.sh      the sources copied under work/lat2 instead (a prototype edited there)
# A private copy of the sources under work/rtl/lat/ (two benches must not hoist the same copy).
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
W=${LATW:-work/lat}       # LATW=work/lat2: another copy of the sources (a prototype edited there)
if [ ! -d $W/work/rtl ] || [ -n "$FRESH" ]; then      # the snapshot is taken once (FRESH=1: again); traces may then run side by side
mkdir -p $W/work/rtl
for f in $R/ap040_*.v $R/ap040_pipe_pkg.sv $R/*.svh $R/*.vh ../../rtl_mac/ap040_island.v ../../vhdl/mac_rammap.v; do cp "$f" $W/work/rtl/; done
sed -i.bak \
	-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
	-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
	$W/work/rtl/ap040_decode.v && rm -f $W/work/rtl/ap040_decode.v.bak
fi
( cd move16_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o lat.bin lat.s && python3 -c "
d = open('lat.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('lat.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')" )
TR=""; V=$W/tb_lat.vvp
[ -n "$1" ] && TR="-P tb_lat_trace.LAT_PASS=$1 -P tb_lat_trace.LAT_FROM=$2 -P tb_lat_trace.LAT_LEN=$3" && V=$W/tb_lat_$1_$2_$3.vvp
python3 hoist_iverilog13.py iverilog -g2012 -I $W/work/rtl -DSRC_ADDR=131072 -DDST_ADDR=131072 \
	-P tb_move16.P_L1_KB=${L1KB:-16} $TR -o $V tb_move16.sv tb_lat_trace.sv esp_model.sv sdram_chip.sv dpram_stub.v ../../rtl_mac/sdram_ctrl.v ../../rtl_mac/cpu_cache_new.v $W/work/rtl/ap040_pipe_pkg.sv $W/work/rtl/*.v 2>&1 | grep -v "warning\|hoisted" | head -20
timeout 900 vvp $V +hex=move16_asm/lat.hex | grep -E "^PERF|^     fills|^     SDRAM|^PASS|^FAIL|^[CBS] "
