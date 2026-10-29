#!/bin/bash
# MegaMac (2026-10-29): the disk chain on a fragmented image and the SONIC under a flood,
# nvc benches (brew install nvc). Each prints PASS or FAILED.
#   tb_ideng       ide_engine alone: the 33-piece extent map of Steve's card, random READ/WRITE
#                  SECTORS, preempted transfers, every sector checked against its SD block
#   tb_fragdisk    mac_esp -> mac_scsi -> ide_board (engine, rings, map) -> an SD engine-port
#                  model, driven by SCSI READ/WRITE(10) as the Mac's driver does them
#   tb_sonicflood  the SONIC with the ROM driver's setup under a burst of broadcasts with no
#                  host service, every DMA write checked against the host's structures
set -e
cd "$(dirname "$0")"
R=../..; W=work/frag; mkdir -p $W
nvc --std=2008 --work=work:$W/work -a $R/../M2M/vhdl/tdp_ram.vhd $R/../M2M/vhdl/cdc_stable.vhd qnice_csr_sim.vhd \
	$R/vhdl/ide_engine.vhd $R/vhdl/ide_board.vhd $R/vhdl/mac_esp.vhd $R/vhdl/mac_scsi.vhd $R/vhdl/mac_sonic.vhd \
	tb_ideng.vhd tb_fragdisk.vhd tb_sonicflood.vhd 2>&1 | grep -E "^\*\* (Error|Fatal)" || true
for tb in tb_ideng tb_sonicflood tb_fragdisk; do
	nvc --std=2008 --work=work:$W/work -e $tb
	nvc --std=2008 --work=work:$W/work -r --stop-time=4000ms $tb 2>&1 | grep -E "PASS|FAILED" | sed 's/^.*Report //'
done
