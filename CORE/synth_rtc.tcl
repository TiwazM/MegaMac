# MegaMac: synthesise the RTC/PRAM model alone, out of context (resource check, 2026-10-25)
read_vhdl -vhdl2008 ../M2M/vhdl/tdp_ram.vhd
read_vhdl -vhdl2008 vhdl/mac_rtc.vhd
synth_design -top mac_rtc -part xc7a200tfbg484-2 -mode out_of_context
report_utilization
puts "RTC OOC OK"
