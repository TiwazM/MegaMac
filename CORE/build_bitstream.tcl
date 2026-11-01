# Build one board bitstream in Vivado batch mode - normally called by
# build_all.sh:
#
#   vivado -mode batch -source build_bitstream.tcl -tclargs <R3|R4|R5|R6> [jobs]
#
# Prints one machine-readable "RESULT <board> ..." line and exits non-zero on
# any failure. After the bitstream is written, the routed design is opened and
# the sign-off gates of CORE.xdc are checked explicitly, because those
# constraints silently no-op when instance names drift.

set board [lindex $argv 0]
set jobs  [expr {[llength $argv] > 1 ? [lindex $argv 1] : 4}]

open_project CORE-${board}.xpr

reset_run synth_1               ;# force a clean rebuild (invalidates impl_1)
# Incremental synthesis from the reference build (REF_SYNTH_DCP, set by
# build_all.sh from REF_DIR): where Vivado reuses the reference netlist,
# unchanged logic keeps its cell names and the incremental implementation can
# keep more of the reference placement (a fresh synthesis renamed ~10% of the
# cells for three changed menu-bit ranges in mega65.vhd: hmenu-f, 84.5% reuse).
# Vivado itself decides: for a large change ("Change is too high", e.g. hmenu-h,
# an edit of mega65.vhd) it falls back to a normal synthesis, which is
# accepted. Cleared afterwards, like the hooks.
set synth_ref ""
if {[info exists ::env(REF_SYNTH_DCP)] && $::env(REF_SYNTH_DCP) ne ""} {
    set synth_ref $::env(REF_SYNTH_DCP)
    puts "REF_SYNTH_DCP: incremental synthesis from $synth_ref"
    set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs synth_1]
    set_property INCREMENTAL_CHECKPOINT $synth_ref [get_runs synth_1]
} else {
    # A project file saved after an incremental build can still name that
    # build's checkpoint (CORE-R6.xpr carried M4-ram60's, under the Mac's
    # builds folder, from 2026-10-25 until a fresh clone on the PC failed on
    # it, 2026-10-31): without a reference, synthesize from the sources.
    set_property INCREMENTAL_CHECKPOINT "" [get_runs synth_1]
}
launch_runs synth_1 -jobs $jobs
wait_on_run synth_1
if {$synth_ref ne ""} {
    set_property INCREMENTAL_CHECKPOINT "" [get_runs synth_1]
    catch {remove_files -quiet -fileset utils_1 [get_files -quiet -of_objects [get_filesets utils_1] $synth_ref]}
}
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    puts "RESULT $board FAILED synth_1: [get_property STATUS [get_runs synth_1]]"
    exit 1
}
# MegaMac 2026-11-01: a combinational loop is a CRITICAL WARNING here (Synth 8-295,
# "found timing loop") and an ERROR an hour later, in write_bitstream's DRC (LUTLP-1),
# after a complete implementation (fpu3's first build). Stop now instead.
set synth_log [file join [get_property DIRECTORY [get_runs synth_1]] runme.log]
if {[file exists $synth_log]} {
    set fh [open $synth_log r]
    set loops [regexp -all -inline -line {Synth 8-295\] found timing loop\. \[[^\]]*\]} [read $fh]]
    close $fh
    if {[llength $loops] > 0} {
        foreach l $loops { puts "LOOP $l" }
        puts "RESULT $board FAILED synth_1: [llength $loops] timing loop(s) (Synth 8-295)"
        exit 1
    }
}

# Placement margin + optional reference checkpoint (impl_margin.tcl), as step
# hooks of this run only: cleared again afterwards, so the .xpr is unchanged.
set here [file normalize [file dirname [info script]]]
set hooks [list STEPS.PLACE_DESIGN.TCL.PRE [file join $here impl_pre_place.tcl] \
                STEPS.ROUTE_DESIGN.TCL.PRE [file join $here impl_pre_route.tcl]]
# the hooks run in the impl_1 child process, which inherits the environment
set ::env(IMPL_TCL_DIR) $here
foreach {prop file} $hooks { set_property $prop $file [get_runs impl_1] }
launch_runs impl_1 -to_step write_bitstream -jobs $jobs
wait_on_run impl_1
# MegaMac (Vivado 2026.1): read the status BEFORE the hooks are cleared below -
# clearing a run property marks the run "Out-of-date" there, which the 2022.2
# flow never saw (M0, 2026-10-21: bitstream written, timing missed by 14 ps,
# but the script reported FAILED impl_1: Out-of-date and skipped the re-roll).
set impl_status [get_property STATUS [get_runs impl_1]]
foreach {prop file} $hooks {
    set_property $prop "" [get_runs impl_1]
    # Vivado also lists a hook script in the utils_1 fileset.
    catch {remove_files -quiet -fileset utils_1 [get_files -quiet -of_objects [get_filesets utils_1] $file]}
}
if {$impl_status ne "write_bitstream Complete!"} {
    puts "RESULT $board FAILED impl_1: $impl_status"
    exit 1
}

set wns [get_property STATS.WNS [get_runs impl_1]]
set whs [get_property STATS.WHS [get_runs impl_1]]
if {$wns eq "" || $whs eq "" || $wns < 0 || $whs < 0} {
    puts "RESULT $board TIMING-FAILED WNS=$wns WHS=$whs"
    exit 2
}

open_run impl_1
# MegaMac 2026-11-01 (hr-hold): the HyperRAM read capture - the hr_d pads into the IDDRs
# clocked by RWDS, path group hr_rwds - closes hold by 12 ps in some placements (trapcc,
# l2pace, fpu3: the I/O placement is inherited along a REF chain) and by 36..123 ps in
# others; the 12 ps builds showed sparkles on the picture while the ROM's RAM test
# hammers the SDRAM and at resolution switches, the others not (unproven, 2026-11-01).
# A build below HR_HOLD_MIN (default 0.050 ns) is reported as a timing miss, so
# build_all.sh re-rolls it like a setup miss (reroll_bitstream.tcl checks the same).
set hr_min [expr {[info exists ::env(HR_HOLD_MIN)] ? $::env(HR_HOLD_MIN) : 0.050}]
set hrp [get_timing_paths -quiet -hold -max_paths 1 -nworst 1 -to [get_clocks -quiet hr_rwds]]
if {[llength $hrp] > 0} {
    set hrh [get_property SLACK $hrp]
    puts "HOLD $board hr_rwds read-capture hold slack $hrh ns (HR_HOLD_MIN $hr_min)"
    if {$hrh < $hr_min} {
        puts "RESULT $board TIMING-FAILED WNS=$wns WHS=$whs hr_rwds-hold=$hrh"
        close_project
        exit 2
    }
}
set gate {}
# A500+ mode: the core clock is pinned to native (no flicker-free fast leg), and the
# chipset -> SDRAM multicycle constraints need the controller's instance name.
if {[llength [get_pins -quiet {CORE/clk_gen/i_bufgmux/S}]] == 0} {
    lappend gate "set_case_analysis target CORE/clk_gen/i_bufgmux/S missing"
}
if {[llength [get_cells -quiet {CORE/i_mac_sdram/i_sdram_ctrl/*}]] == 0} {
    lappend gate "multicycle target CORE/i_mac_sdram/i_sdram_ctrl missing"
}
# MegaMac: the CPU -> SDRAM multicycle (CORE.xdc) names the AP68040 island as
# CORE/i_main/i_cpu_wrapper/*cpu_inst_p; make sure it is there under that name
set isl [get_cells -quiet -hierarchical -filter {NAME =~ CORE/i_main/i_cpu_wrapper/cpu_inst_p/*}]
if {[llength $isl] == 0} {
    lappend gate "no AP68040 island at CORE/i_main/i_cpu_wrapper/cpu_inst_p (CPU -> SDRAM multicycle check)"
}
foreach {clk want} {main_clk 35.242} {
    set c [get_clocks -quiet $clk]
    if {[llength $c] == 0} {
        lappend gate "generated clock $clk missing"
    } elseif {[expr {abs([get_property PERIOD $c] - $want)}] > 0.05} {
        lappend gate "$clk period [get_property PERIOD $c] ns, expected ~$want ns (native 28.375 MHz)"
    }
}
if {[llength $gate] > 0} {
    foreach g $gate { puts "GATE $board: $g" }
    puts "RESULT $board SIGNOFF-FAILED WNS=$wns WHS=$whs"
    exit 3
}

puts "RESULT $board OK WNS=$wns WHS=$whs bit=CORE-${board}.runs/impl_1/mega65_[string tolower $board].bit"
close_project
