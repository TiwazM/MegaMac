# MegaMac: synthesise the video model alone, out of context (resource check, 2026-10-25)
read_vhdl -vhdl2008 vhdl/mac_dafb.vhd
synth_design -top mac_dafb -part xc7a200tfbg484-2 -mode out_of_context
report_utilization
puts "DAFB OOC OK"
