# MegaMac: synthesise mac_io.vhd with its chips, out of context (a crash hunt, 2026-10-25)
foreach f {../M2M/vhdl/tdp_ram.vhd rtl_mac/via6522.vhd vhdl/mac_rtc.vhd vhdl/mac_adb.vhd vhdl/mac_esp.vhd vhdl/mac_scsi.vhd vhdl/mac_scc.vhd vhdl/mac_asc.vhd vhdl/mac_io.vhd} { read_vhdl -vhdl2008 $f }
synth_design -top mac_io -part xc7a200tfbg484-2 -mode out_of_context
report_utilization -hierarchical -hierarchical_depth 2
puts "IO OOC OK"
