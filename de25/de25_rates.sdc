# SPDX-License-Identifier: GPL-3.0-or-later
# The two clock sets behind de25_rates' selectors never run in the fabric at once (docs/DE25-RATES.md, "Timing").
# Outputs beyond the rows' (a fixed clock on home's PLL that every rate uses) stay timed against both sets.
# With a parking clock, home has no set. The spare PLL's outputs are then asynchronous to every other clock: de25_lw.sdc
# parts emu from CLK_50M, not the spare PLL from the core's other PLLs. Clocks a core's SDC creates must exist by then.
set de25_rt_home {}
set de25_rt_n 0
if {[file exists de25/rate_rows]} {
	set de25_rt_f [open de25/rate_rows]
	foreach de25_rt_l [split [read $de25_rt_f] "\n"] {
		set de25_rt_w [regexp -all -inline {\S+} [lindex [split $de25_rt_l "#"] 0]]
		if {[lindex $de25_rt_w 0] eq "home"} { set de25_rt_home [lindex $de25_rt_w 1] }
		if {[lindex $de25_rt_w 0] in {- T}} { set de25_rt_n [expr {[llength $de25_rt_w] - 5}] }
	}
	close $de25_rt_f
} else {
	post_message -type critical_warning "de25_rates.sdc: no de25/rate_rows: the two clock sets are timed against each other"
}
set de25_rt_h {}
set de25_rt_a {}
for {set de25_rt_k 0} {$de25_rt_k < $de25_rt_n} {incr de25_rt_k} {
	lappend de25_rt_h "*|de25_pll_${de25_rt_home}_outclk${de25_rt_k}"
	lappend de25_rt_a "*|de25_pll_rate_outclk${de25_rt_k}"
}
if {$de25_rt_n > 0} {
	set de25_rt_ac [get_clocks -nowarn $de25_rt_a]
	if {[get_collection_size $de25_rt_ac] != $de25_rt_n} {
		post_message -type critical_warning "de25_rates.sdc: [get_collection_size $de25_rt_ac] clocks match $de25_rt_a, $de25_rt_n expected"
	}
	if {$de25_rt_home in {core vid}} {
		set de25_rt_hc [get_clocks -nowarn $de25_rt_h]
		if {[get_collection_size $de25_rt_hc] != $de25_rt_n} {
			post_message -type critical_warning "de25_rates.sdc: [get_collection_size $de25_rt_hc] clocks match $de25_rt_h, $de25_rt_n expected"
		} elseif {[get_collection_size $de25_rt_ac] > 0} {
			set_clock_groups -logically_exclusive -group $de25_rt_hc -group $de25_rt_ac
		}
	} elseif {[get_collection_size $de25_rt_ac] > 0} {
		set de25_rt_an {}
		foreach_in_collection de25_rt_c $de25_rt_ac { lappend de25_rt_an [get_clock_info -name $de25_rt_c] }
		set de25_rt_on {}
		foreach_in_collection de25_rt_c [all_clocks] {
			set de25_rt_x [get_clock_info -name $de25_rt_c]
			if {[lsearch -exact $de25_rt_an $de25_rt_x] < 0} { lappend de25_rt_on $de25_rt_x }
		}
		if {[llength $de25_rt_on] > 0} {
			set_clock_groups -asynchronous -group $de25_rt_ac -group [get_clocks $de25_rt_on]
		}
		if {$de25_rt_home eq "other"} {
			post_message -type warning "de25_rates.sdc: home other: the parked domain is also timed on the parking clock (docs/DE25-RATES.md, Sites and timing)"
		}
	}
}
