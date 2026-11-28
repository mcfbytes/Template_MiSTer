# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano shell's crossings and clock groups (Quartus Prime Pro), read LAST.
#
# The LW crossings: every crossing in the shell is a cell of sys/lw_cdc.sv (in lw_gp, lw_sys_window, hps_io's LW
# taps and the resets), and sys/lw_bridge.sdc, read before this file, bounds them by their register names, which
# carry no hierarchy: its patterns (*|lws0_*, *|lwa?_*, *|lwq_*, *|lwsrc_*, *_lwx*, *_lwgray*) find the same cells
# under de25_top|sys_top|... as under the DE10's sys_top, so the bounds apply unchanged. If none is found, the LW
# floor was not built or a name changed: say so, since every crossing would then be timed as asynchronous only.
if {[get_collection_size [get_keepers -nowarn {*|lws0_*}]] == 0} {
	post_message -type critical_warning "de25_lw.sdc: no lw_cdc.sv first stage (*|lws0_*) found; the LW crossings are unbounded"
}

# The clock groups, asynchronous to one another:
#  - the pin clock clk_v16 (the bridge side, the core reset, and a core that runs on CLK_50M directly);
#  - the clocks derived inside emu (a core's PLL outputs, matched by wildcard), when there are any;
#  - the HPS internal oscillator (created by the HPS IP's own constraints), as the baseline separates it.
set de25_v16  [get_clocks -nowarn {clk_v16}]
set de25_core [get_clocks -nowarn {*emu|*}]
set de25_osc  [get_clocks -nowarn {hps_internal_osc}]
set de25_groups [list -group $de25_v16]
if {[get_collection_size $de25_core] > 0} { lappend de25_groups -group $de25_core }
if {[get_collection_size $de25_osc] > 0} {
	lappend de25_groups -group $de25_osc
} else {
	post_message -type warning "de25_lw.sdc: no hps_internal_osc clock"
}
if {[llength $de25_groups] > 2} {
	set_clock_groups -asynchronous {*}$de25_groups
}
