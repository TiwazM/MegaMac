#!/bin/bash
# MegaMac (perf, 2026-12-27): mac_trace's performance counters - tb_perf (nvc): the sixteen 48-bit
# counters, the window-4 snapshot and the word order.
set -e
cd "$(dirname "$0")"
R=../..; W=work/perf; mkdir -p $W
nvc --std=2008 --work=work:$W/work -a $R/../M2M/vhdl/tdp_ram.vhd $R/../M2M/vhdl/2port2clk_ram.vhd $R/../M2M/vhdl/cdc_stable.vhd \
	$R/vhdl/mac_trace.vhd tb_perf.vhd 2>&1 | grep -E "^\*\* (Error|Fatal)" || true
nvc --std=2008 --work=work:$W/work -e tb_perf
nvc --std=2008 --work=work:$W/work -r --stop-time=20ms tb_perf 2>&1 | grep -E "PASS|FAIL" | sed 's/^.*Report //'
