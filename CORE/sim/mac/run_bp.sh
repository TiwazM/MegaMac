#!/bin/bash
# MegaMac 2026-12-12: the branch DIRECTION windows (move16_asm/bp.s on tb_move16.sv): CPU clocks a
# turn of each 1024-turn loop (the PERF line's CPU clocks / 1024).
#   run_bp.sh                      the fifteen windows
#   run_bp.sh PASS [FROM LEN]      + the front end clock by clock (TRACE=4) through window PASS
#   L1KB=4 run_bp.sh               the lifted 4 KB caches (default 16 = the board)
#   BPW=work/bp2 run_bp.sh         the sources copied under work/bp2 instead (a prototype edited there)
#   BP=0 run_bp.sh                 the island with the direction predictor off (parameter BP)
#   BPGH=6 run_bp.sh               ... with 6 bits of global history hashed into the index (default 0 = bimodal)
#   BPNT=0 run_bp.sh               ... the table in, the not-taken guess off (the board's 1983 since 2026-12-13)
# A private copy of the sources under work/bp/work/rtl (two benches must not hoist the same copy).
set -e
cd "$(dirname "$0")"
R=../../rtl_mac/ap040
W=${BPW:-work/bp}
if [ ! -d $W/work/rtl ] || [ -n "$FRESH" ]; then
mkdir -p $W/work/rtl
for f in $R/ap040_*.v $R/ap040_pipe_pkg.sv $R/*.svh $R/*.vh ../../rtl_mac/ap040_island.v ../../vhdl/mac_rammap.v; do cp "$f" $W/work/rtl/; done
sed -i.bak \
	-e "s/d.cls = (sh.form == F_PACK) ? CL_PACK : CL_UNPK;/d.cls = cls_t'((sh.form == F_PACK) ? CL_PACK : CL_UNPK);/" \
	-e "s/d.cls = (op\[11:8\] == 4'h1) ? CL_BSR : CL_BCC;/d.cls = cls_t'((op[11:8] == 4'h1) ? CL_BSR : CL_BCC);/" \
	$W/work/rtl/ap040_decode.v && rm -f $W/work/rtl/ap040_decode.v.bak
fi
( cd move16_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o bp.bin bp.s && python3 -c "
d = open('bp.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('bp.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')" )
TR=""; V=$W/tb_bp.vvp
[ -n "$1" ] && TR="-P tb_move16.TRACE=4 -P tb_move16.TRACE_PASS=$1" && V=$W/tb_bp_t$1.vvp
BPP=""; [ -n "$BP" ] && BPP="-P tb_move16.TB_BP=$BP" && V=${V%.vvp}_bp$BP.vvp
[ -n "$BPNT" ] && BPP="$BPP -P tb_move16.TB_BPNT=$BPNT" && V=${V%.vvp}_nt$BPNT.vvp
[ -n "$BPGH" ] && BPP="$BPP -P tb_move16.TB_BPGH=$BPGH" && V=${V%.vvp}_gh$BPGH.vvp
python3 hoist_iverilog13.py iverilog -g2012 -I $W/work/rtl -DSRC_ADDR=131072 -DDST_ADDR=131072 \
	-P tb_move16.P_L1_KB=${L1KB:-16} $TR $BPP -o $V tb_move16.sv esp_model.sv sdram_chip.sv dpram_stub.v ../../rtl_mac/sdram_ctrl.v ../../rtl_mac/cpu_cache_new.v $W/work/rtl/ap040_pipe_pkg.sv $W/work/rtl/*.v 2>&1 | grep -v "warning\|hoisted" | head -20
timeout 900 vvp $V +hex=move16_asm/bp.hex | python3 -c "
import sys, re
names = ['bare loop', 'beq never taken', 'beq always taken', 'alternating', 'period-32 pattern', 'taken 1 of 8',
         'taken 7 of 8', 'bsr/rts + beq never', 'span body, two skips', 'dbra', 'beq.W never taken',
         'jsr (a1)/rts + beq never', 'beq first in the body', 'if / else-if chain', 'phases 64 T / 64 NT']
for line in sys.stdin:
    m = re.match(r'PERF pass (\d+): .* \((\d+) CPU clocks', line)
    if m:
        p, c = int(m.group(1)), int(m.group(2))
        print('%2d %-26s %7.2f clocks a turn  (%d)' % (p, names[p - 1] if p <= len(names) else '', c / 1024.0, c))
    elif line.startswith(('PASS', 'FAIL', '  ')):
        sys.stdout.write(line)
"
