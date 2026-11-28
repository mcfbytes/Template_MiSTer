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
#  - the bridge clock (clk_br_pin: the firewall, the pair's bridge side, the LW window, the core reset);
#  - the core's clocks: clk50_pin and every clock derived inside emu (a core's PLL, matched by wildcard);
#  - the HPS internal oscillator (created by the HPS IP's own constraints), as the baseline separates it.
set de25_br   [get_clocks -nowarn {clk_br_pin}]
set de25_core [get_clocks -nowarn {clk50_pin *emu|*}]
set de25_osc  [get_clocks -nowarn {hps_internal_osc}]
if {[get_collection_size $de25_osc] > 0} {
	set_clock_groups -asynchronous -group $de25_br -group $de25_core -group $de25_osc
} else {
	post_message -type warning "de25_lw.sdc: no hps_internal_osc clock; grouping clk_br and the core's clocks only"
	set_clock_groups -asynchronous -group $de25_br -group $de25_core
}
