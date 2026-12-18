# CPS+ fitter: dump the worst SETUP paths with full node detail.
#
# The harvested <rev>.sta.rpt is summary-only (per-clock worst slack, no
# source/destination registers), which made the jtcps1 cpsplus miss
# (-0.039 / -0.073 / -0.194 across runs) undiagnosable -- we could see the
# failing clock domain (the 96 MHz general[4] / SDRAM_CLK) but not the path.
# This emits the top-N setup paths node-by-node so the critical path can be
# targeted instead of guessed at.
#
# usage: quartus_sta -t sta_detail.tcl <project_dir> <revision> <out_file>

set pdir [lindex $quartus(args) 0]
set rev  [lindex $quartus(args) 1]
set out  [lindex $quartus(args) 2]

cd $pdir
project_open $rev

# Post-fit netlist + the project's own SDC.
if {[catch {create_timing_netlist -post_fit} err]} {
    if {[catch {create_timing_netlist} err2]} {
        puts "sta_detail: create_timing_netlist failed: $err2"
        exit 1
    }
}
read_sdc
update_timing_netlist

# Worst setup paths, full path detail. -multi_corner so we report the same
# corner the summary's worst-case number comes from.
if {[catch {
    report_timing -setup -npaths 30 -detail full_path -multi_corner -file $out
} err]} {
    puts "sta_detail: multi_corner report failed ($err); retrying single corner"
    catch { report_timing -setup -npaths 30 -detail full_path -file $out }
}

# Also a panel-free summary of which entities own the worst endpoints.
catch {
    report_timing -setup -npaths 100 -detail summary -multi_corner \
        -file [file rootname $out]_top100.rpt
}

# Every failing setup endpoint, its worst path only, so one run shows all
# the logic that misses timing rather than the top hundred paths of one.
catch {
    report_timing -setup -npaths 20000 -nworst 1 -less_than_slack 0 -detail summary \
        -multi_corner -file [file rootname $out]_endpoints.rpt
}

# One full path for each failing destination register group (its name
# without bit indices), so every family of failing logic is shown.
catch {
    set seen [dict create]
    set fam [file rootname $out]_families.rpt
    file delete -force $fam
    foreach_in_collection p [get_timing_paths -setup -npaths 20000 -nworst 1 -less_than_slack 0] {
        set to [get_node_info -name [get_path_info -to $p]]
        regsub -all {\[[0-9]+\]} $to {} key
        regsub -all {~[A-Za-z0-9_]+} $key {} key
        if {[dict exists $seen $key]} { continue }
        dict set seen $key 1
        if {[dict size $seen] > 120} { break }
        report_timing -setup -to [get_path_info -to $p] -npaths 1 -detail full_path \
            -multi_corner -append -file $fam
    }
}

# Report only. Keep the project constraints and clocks intact.
set report48 [file rootname $out]_48mhz.rpt
foreach_in_collection clk [get_clocks *] {
    set name [get_clock_info -name $clk]
    if {$name ne {emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}} {
        continue
    }
    puts "sta_detail: 48 MHz destination clock $name"
    report_timing -setup -to_clock $name -npaths 30 -detail full_path -multi_corner -file $report48
    break
}
if {![file exists $report48]} {
    error "Missing 48 MHz timing report"
}
report_timing -hold -npaths 30 -detail full_path -multi_corner -file [file rootname $out]_hold.rpt

project_close
