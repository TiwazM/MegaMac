#!/usr/bin/env bash
# MegaMac: the nvc benches of the I/O models (brew install nvc). Each prints PASS or FAILED.
# L1KB=16 run.sh: the island benches (tb_dmacoh, tb_vinv, tb_vrace) with 16 KB first-level caches (l1-size, 2026-12-11).
set -e
cd "$(dirname "$0")"
R=../../
W=$(mktemp -d)
nvc --std=2008 --work=work:"$W"/work -a $R/../M2M/vhdl/tdp_ram.vhd $R/vhdl/rtg_blitter.vhd $R/vhdl/mac_ramblit.vhd tb_blitter.vhd $R/rtl_mac/via6522.vhd $R/vhdl/mac_rtc.vhd $R/vhdl/mac_adb.vhd $R/vhdl/mac_esp.vhd $R/vhdl/mac_scsi.vhd $R/vhdl/mac_dafb.vhd $R/vhdl/mac_mouse.vhd $R/vhdl/mac_keyboard.vhd $R/vhdl/mac_vexp.vhd $R/vhdl/mac_scc.vhd $R/vhdl/mac_asc.vhd $R/vhdl/mac_pram_bridge.vhd $R/vhdl/rtg_vram.vhd $R/vhdl/mac_vramfp.vhd $R/vhdl/mac_sonic.vhd axi_fifo_sim.vhd $R/../M2M/vhdl/memory/avm_fifo.vhd $R/../M2M/vhdl/memory/avm_arbit.vhd $R/vhdl/rtg_wcomb.vhd tb_vchain.vhd tb_rtc.vhd tb_pram.vhd tb_adb.vhd tb_esp.vhd tb_scsi.vhd tb_dafb.vhd tb_vexp.vhd tb_scc.vhd tb_asc.vhd tb_vramfp.vhd tb_vstress.vhd tb_sonic.vhd tb_keyboard.vhd $R/vhdl/mac_romload.vhd tb_romload.vhd tb_mouse_ext.vhd tb_mouse_1351.vhd
for tb in tb_rtc tb_adb tb_esp tb_scsi tb_dafb tb_vexp tb_scc tb_asc tb_pram tb_vramfp tb_vchain tb_sonic tb_blitter tb_keyboard tb_romload tb_mac_mouse_ext tb_mouse_1351; do
    st=20ms; [ "$tb" = tb_romload ] && st=400ms      # the 1 MB load: 8.4 M clocks (2026-12-11)
    nvc --std=2008 --work=work:"$W"/work -e $tb
    nvc --std=2008 --work=work:"$W"/work -r --stop-time=$st $tb 2>&1 | grep -E 'PASS|FAIL' | sed 's/^.*Report //'
done
./run_perf.sh      # (perf, 2026-12-27) mac_trace's performance counters
# the random stress of the VRAM chain (2026-12-08): the expander at 1 bit with the blitter's busy bursts, and 8 bit
for cfg in "-gG_SEED=1 -gG_DEPTH=01" "-gG_SEED=2 -gG_DEPTH=00"; do
    nvc --std=2008 --work=work:"$W"/work -e tb_vstress -gG_ITER=4000 $cfg
    nvc --std=2008 --work=work:"$W"/work -r --stop-time=200ms tb_vstress 2>&1 | grep -E 'PASS|FAIL' | sed 's/^.*Report //'
done
iverilog -g2012 -o "$W"/tb_rammap.vvp $R/vhdl/mac_rammap.v tb_rammap.v && vvp "$W"/tb_rammap.vvp | grep -E "PASS|FAIL"
# the SDRAM controller against the chip model (lat3, 2026-12-24): burst writes, lines in two slots, every writer
iverilog -g2012 -o "$W"/tb_sdram_ctrl.vvp tb_sdram_ctrl.sv sdram_chip.sv dpram_stub.v $R/rtl_mac/sdram_ctrl.v $R/rtl_mac/cpu_cache_new.v 2>/dev/null && vvp "$W"/tb_sdram_ctrl.vvp | grep -E "^PASS|^FAIL"
iverilog -g2012 -o "$W"/tb_l2.vvp -I $R/rtl_mac/ap040 $R/rtl_mac/ap040/ap040_l2.v $R/rtl_mac/ap040/ap040_dpram.v tb_l2.v && vvp "$W"/tb_l2.vvp | grep -E "PASS|FAIL"
# the DMA coherency handshake on the whole island (sonic-coh): the program needs vasmm68k_mot
if command -v vasmm68k_mot > /dev/null; then
	./run_move16.sh prep > /dev/null && python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_dmacoh.P_L1_KB=$L1KB} -I $R/rtl_mac/ap040 -o "$W"/tb_dmacoh.vvp tb_dmacoh.sv $R/rtl_mac/ap040/ap040_pipe_pkg.sv $(ls work/rtl/*.v) 2>&1 | { grep -E "error" || true; } ; timeout 600 vvp "$W"/tb_dmacoh.vvp | grep -E "^PASS|^FAIL"
	# the blitter's VRAM sweep of the data cache (blit-sweep, 2026-11-14): the program vinv.s (move16_asm) must be assembled
	( cd move16_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o vinv.bin vinv.s && python3 -c "
d = open('vinv.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('vinv.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')" )
	python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_vinv.P_L1_KB=$L1KB} -I $R/rtl_mac/ap040 -o "$W"/tb_vinv.vvp tb_vinv.sv $R/rtl_mac/ap040/ap040_pipe_pkg.sv $(ls work/rtl/*.v) 2>&1 | { grep -E "error" || true; } ; timeout 600 vvp "$W"/tb_vinv.vvp | grep -E "^PASS|^FAIL"
	# the ROM's row end on the island (pf-coh, 2026-12-10): the last full longword stored, the edge longword of the same
	# line read and written, the first longword read back - 64 variants (vrace.s, generated; see tb_vrace.sv)
	( cd move16_asm && vasmm68k_mot -Fbin -m68040 -no-opt -quiet -o vrace.bin vrace.s && python3 -c "
d = open('vrace.bin', 'rb').read(); d += bytes(-len(d) % 4)
open('vrace.hex', 'w').write('\n'.join('%08x' % int.from_bytes(d[i:i+4], 'big') for i in range(0, len(d), 4)) + '\n')" )
	python3 hoist_iverilog13.py iverilog -g2012 ${L1KB:+-P tb_vrace.P_L1_KB=$L1KB} -I $R/rtl_mac/ap040 -o "$W"/tb_vrace.vvp tb_vrace.sv $R/rtl_mac/ap040/ap040_pipe_pkg.sv $(ls work/rtl/*.v) 2>&1 | { grep -E "error" || true; } ; timeout 600 vvp "$W"/tb_vrace.vvp | grep -E "^PASS|^FAIL"
fi
rm -rf "$W"
