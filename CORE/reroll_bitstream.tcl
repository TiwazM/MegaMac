# Re-roll one board whose build only missed timing - normally called by
# build_all.sh after build_bitstream.tcl reported TIMING-FAILED:
#
#   vivado -mode batch -source reroll_bitstream.tcl -tclargs <board> <jobs> <wns> <whs>
#
# <wns> and <whs> are the slacks of the failed build. Every attempt continues
# from a checkpoint of that build, i.e. from the same synthesized and optimized
# netlist with the same constraints; only placement, routing and phys_opt are
# redone, with other directives. A hold miss is attacked with new placements
# first, because the placement decides for example the fabric route of the
# HyperRAM read strobe. A setup-only miss is attacked first with harder
# optimization and routing of the existing placement.
#
# The first attempt that meets setup and hold and passes the sign-off gates of
# build_bitstream.tcl replaces mega65_<board>.bit and mega65_<board>.mmi in
# CORE-<board>.runs/impl_1, and leaves mega65_<board>_reroll.dcp,
# mega65_<board>_reroll_timing.rpt and mega65_<board>_reroll.txt next to them.
# Prints one "REROLL <board> ..." line per attempt and one final
# "RESULT <board> ..." line. Exits 0 on success, 2 if no attempt met timing and
# 3 if a sign-off gate failed.

set board [lindex $argv 0]
set jobs  [expr {[llength $argv] > 1 ? [lindex $argv 1] : 4}]
set wns0  [lindex $argv 2]
set whs0  [lindex $argv 3]

set_param general.maxThreads $jobs

# Placement margin (IMPL_MARGIN, see impl_margin.tcl): on for a new placement,
# off before every route. The phys checkpoint of the first pass still carries
# the margin of its place hook, so "phys" attempts switch it off too.
source [file join [file dirname [file normalize [info script]]] impl_margin.tcl]

set b   [string tolower $board]
set run CORE-${board}.runs/impl_1
set ckpt(opt)    $run/mega65_${b}_opt.dcp
set ckpt(phys)   $run/mega65_${b}_physopt.dcp
set ckpt(routed) $run/mega65_${b}_postroute_physopt.dcp

foreach k {opt phys} {
    if {![file exists $ckpt($k)]} {
        puts "RESULT $board REROLL-FAILED $ckpt($k) not found"
        exit 2
    }
}
# (the post-route checkpoint feeds only the first, post-route-phys_opt attempt; a
# re-roll restarted by hand after an aborted one may not have it)
set have_routed [file exists $ckpt(routed)]

# The gates of build_bitstream.tcl. A board that misses timing never reaches
# them there, so they have to be checked here.
proc signoff_gates {} {
    set gate {}
    # A500+ mode: the core clock is pinned to native (no flicker-free fast leg), and the
    # chipset -> SDRAM multicycle constraints need the controller's instance name.
    if {[llength [get_pins -quiet {CORE/clk_gen/i_bufgmux/S}]] == 0} {
        lappend gate "set_case_analysis target CORE/clk_gen/i_bufgmux/S missing"
    }
    if {[llength [get_cells -quiet {CORE/i_mac_sdram/i_sdram_ctrl/*}]] == 0} {
        lappend gate "multicycle target CORE/i_mac_sdram/i_sdram_ctrl missing"
    }
    # MegaMac: the CPU -> SDRAM multicycle (CORE.xdc) names the AP68040 island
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
    return $gate
}

proc signoff_failed {board gate why} {
    foreach g $gate { puts "GATE $board: $g" }
    puts "RESULT $board SIGNOFF-FAILED $why"
    exit 3
}

# Worst slack over both corners, or "" if there is no such path.
proc worst_slack {args} {
    set p [get_timing_paths -max_paths 1 -nworst 1 {*}$args]
    if {[llength $p] == 0} { return "" }
    return [get_property SLACK $p]
}

proc is_num {x} { return [string is double -strict $x] }

# MegaMac 2026-11-01 (hr-hold): the HyperRAM read capture's hold slack (path group
# hr_rwds) must reach HR_HOLD_MIN too - see build_bitstream.tcl, which sends a build
# below it here as a timing miss.
set ::hr_min [expr {[info exists ::env(HR_HOLD_MIN)] ? $::env(HR_HOLD_MIN) : 0.050}]
proc hr_hold {} {
    set p [get_timing_paths -quiet -hold -max_paths 1 -nworst 1 -to [get_clocks -quiet hr_rwds]]
    if {[llength $p] == 0} { return "" }
    return [get_property SLACK $p]
}
proc met {wns whs} {
    set h [hr_hold]
    return [expr {[is_num $wns] && [is_num $whs] && $wns >= 0 && $whs >= 0 &&
                  (![is_num $h] || $h >= $::hr_min)}]
}

proc describe {start place route} {
    switch $start {
        opt    { return "place_design $place, route_design $route" }
        phys   { return "placement kept, route_design $route" }
        routed { return "placement and routing kept, phys_opt_design AggressiveExplore" }
    }
}

# Placer directives that aim at timing come first, closest to the Explore of
# the project strategy; the block-placement ones come last because the block
# RAM is full.
set placements {
    ExtraPostPlacementOpt ExtraTimingOpt ExtraNetDelay_high ExtraNetDelay_low
    Default AltSpreadLogic_low AltSpreadLogic_medium AltSpreadLogic_high
    EarlyBlockPlacement WLDrivenBlockPlacement
}
# (MegaMac 2026-10-22: NoTimingRelaxation went last - under the congestion of the
# 68040 island it ground for 3 h on one placement while a new placement takes
# 13-22 min, so the setup-only ladder now tries the placements before the
# route-only directives, right after the cheap post-route phys_opt.)
set routes {
    AggressiveExplore MoreGlobalIterations HigherDelayCost AdvancedSkewModeling
    NoTimingRelaxation
}

# {start place route}: "opt" places anew, "phys" keeps the placement and
# re-routes, "routed" keeps both and only runs post-route phys_opt harder.
set new_placement {}
foreach p $placements { lappend new_placement [list opt $p Explore] }
set new_routing {}
foreach r $routes { lappend new_routing [list phys - $r] }

if {[is_num $whs0] && $whs0 < 0} {
    set attempts [concat $new_placement $new_routing]
} else {
    if {$have_routed} {
        set attempts [concat [list {routed - -}] $new_placement $new_routing]
    } else {
        set attempts [concat $new_placement $new_routing]
    }
}
set total [llength $attempts]

# No attempt can repair a gate, so check them once before spending hours.
open_checkpoint $ckpt(opt)
set gate [signoff_gates]
close_design
if {[llength $gate] > 0} {
    signoff_failed $board $gate "before the first re-roll attempt (first pass WNS=$wns0 WHS=$whs0)"
}

set n 0
foreach a $attempts {
    incr n
    lassign $a start place route
    set what [describe $start $place $route]
    set t0 [clock seconds]
    set rc [catch {
        open_checkpoint $ckpt($start)
        switch $start {
            opt {
                impl_margin on
                place_design    -directive $place
                phys_opt_design -directive Explore
                impl_margin off
                route_design    -directive $route
                phys_opt_design -directive Explore
            }
            phys {
                impl_margin off
                route_design    -directive $route
                phys_opt_design -directive Explore
            }
            routed {
                impl_margin off
                phys_opt_design -directive AggressiveExplore
            }
        }
        set wns [worst_slack -setup]
        set whs [worst_slack -hold]
        # A pure setup miss often yields to one more, harder phys_opt pass.
        if {$start ne "routed" && ![met $wns $whs] && [is_num $whs] && $whs >= 0} {
            phys_opt_design -directive AggressiveExplore
            append what ", phys_opt_design AggressiveExplore"
            set wns [worst_slack -setup]
            set whs [worst_slack -hold]
        }
    } err]
    set mins [expr {([clock seconds] - $t0 + 30) / 60}]
    set tag "REROLL $board $n/$total $what:"

    if {$rc} {
        puts "$tag ERROR ($mins min): [string map {\n " "} $err]"
        catch {close_design}
        continue
    }
    if {![met $wns $whs]} {
        puts "$tag fail WNS=$wns WHS=$whs hr_rwds-hold=[hr_hold] ($mins min)"
        close_design
        continue
    }

    set gate [signoff_gates]
    if {[llength $gate] > 0} {
        signoff_failed $board $gate "on the design of attempt $n/$total ($what)"
    }
    set rc [catch {
        write_checkpoint -force $run/mega65_${b}_reroll.dcp
        report_timing_summary -max_paths 10 -report_unconstrained \
            -file $run/mega65_${b}_reroll_timing.rpt
        catch {write_mem_info -force -no_partial_mmi $run/mega65_${b}_reroll.mmi}
        write_bitstream -force $run/mega65_${b}_reroll.bit
    } err]
    if {$rc} {
        puts "$tag met timing, but writing the results failed ($mins min): [string map {\n " "} $err]"
        catch {close_design}
        continue
    }

    # Only a complete result replaces the files of the failed first pass.
    file rename -force $run/mega65_${b}_reroll.bit $run/mega65_${b}.bit
    if {[file exists $run/mega65_${b}_reroll.mmi]} {
        file rename -force $run/mega65_${b}_reroll.mmi $run/mega65_${b}.mmi
    }
    set fh [open $run/mega65_${b}_reroll.txt w]
    puts $fh "mega65_${b}.bit and mega65_${b}.mmi were written by a build_all.sh re-roll on [clock format [clock seconds]]."
    puts $fh "The first pass with the strategy of CORE-${board}.xpr missed timing: WNS=$wns0 WHS=$whs0."
    puts $fh "Winning attempt $n of $total: $what."
    puts $fh "Result: WNS=$wns WHS=$whs. Details: mega65_${b}_reroll_timing.rpt and mega65_${b}_reroll.dcp."
    puts $fh "All other reports in this folder describe the failed first pass."
    close $fh

    puts "$tag PASS WNS=$wns WHS=$whs hr_rwds-hold=[hr_hold] ($mins min)"
    puts "RESULT $board OK after re-roll $n/$total ($what) WNS=$wns WHS=$whs bit=$run/mega65_${b}.bit"
    exit 0
}

puts "RESULT $board REROLL-FAILED none of $total attempts met timing (first pass WNS=$wns0 WHS=$whs0)"
exit 2
