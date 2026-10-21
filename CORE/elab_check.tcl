# MegaMac: a quick RTL elaboration of one board's project (no synthesis): catches
# missing files, port and type mismatches in minutes.
#   vivado -mode batch -source elab_check.tcl -tclargs R6
set board [lindex $argv 0]
open_project CORE-${board}.xpr
if {[catch {synth_design -rtl -name rtl_1} err]} {
    puts "ELAB $board FAILED: $err"
    exit 1
}
puts "ELAB $board OK"
exit 0
