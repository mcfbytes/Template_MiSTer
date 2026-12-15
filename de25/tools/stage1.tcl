# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's second listing for stage1.py: BF23's worst paths without stage 2's launch registers (those
# gate_fab and gate_ddr clock), which fill the report's ten in a full device. usage: quartus_sta -t stage1.tcl REV OUT
lassign $::quartus(args) rev out
project_open $rev -revision $rev
create_timing_netlist
read_sdc
update_timing_netlist
set bf23 {}
foreach_in_collection c [get_clocks -nowarn *] {
	if {[catch {get_clock_info -targets $c} t]} { continue }
	foreach_in_collection p $t { if {[get_node_info -name $p] eq "CLOCK2_50"} { lappend bf23 [get_clock_info -name $c] } }
}
if {[llength $bf23] != 1} { post_message -type error "stage1.tcl: [llength $bf23] clocks on CLOCK2_50, not one"; exit 1 }
set gates [get_pins -compatibility_mode -nowarn {*gate_fab|*|outclk *gate_ddr|*|outclk}]
set names {}
foreach_in_collection n [get_fanouts -stop_at_clocks $gates] { lappend names [get_node_info -name $n] }
if {[llength $names] == 0} { post_message -type error "stage1.tcl: no register behind gate_fab or gate_ddr"; exit 1 }
set s1 [remove_from_collection [all_registers] [get_registers -nowarn $names]]
puts "stage1.tcl: [get_collection_size $gates] gate outputs, [llength $names] fan-outs left out, [get_collection_size $s1] registers kept"
file delete -force $out
report_clocks -file $out
foreach kind {setup recovery} {
	report_timing -$kind -append -file $out -from $s1 -to_clock [get_clocks $bf23] -npaths 10 -detail full_path
}
project_close
