# MegaMac: a hierarchical utilisation report from a routed checkpoint (2026-12-04)
#   BUILD_CMD='vivado -mode batch -source hier_util.tcl -tclargs /builds/<build>/fw/routed.dcp /builds/<build>/hier.rpt' CORE/docker-build.sh
set dcp [lindex $argv 0]
set out [lindex $argv 1]
open_checkpoint $dcp
report_utilization -hierarchical -hierarchical_depth 6 -file $out
puts "HIER OK $out"
exit 0
