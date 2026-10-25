# MegaMac: synthesise mac_asc.vhd alone, out of context (a crash hunt / resource check, 2026-10-25)
read_vhdl -vhdl2008 ../M2M/vhdl/tdp_ram.vhd
read_vhdl -vhdl2008 vhdl/mac_asc.vhd
synth_design -top mac_asc -part xc7a200tfbg484-2 -mode out_of_context
report_utilization
puts "ASC OOC OK"
