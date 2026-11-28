# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano shell's clocks and its own constraints (Quartus Prime Pro). Read first; sys/lw_bridge.sdc (the LW
# crossings) follows, then de25/de25_lw.sdc with the asynchronous clock groups, last.

set_time_format -unit ns -decimal_places 3

# The board's one clock pin in this revision, V16 (CLOCK1_50; manual table 3-6: a 50 MHz input). It is 50 MHz by
# the manual and 100 MHz by Altera's baseline, and nothing measured it yet (the host does, by the shell's TICKS,
# before it releases the fabric). The 10 ns constraint is the conservative one for either value: it holds at 100 MHz,
# so it holds at 50; no RTL depends on the frequency. V16 reaches the fabric through two clock gates
# (de25_clkgate), which the timing analyser propagates the clock through: gate_br (stage 1, clk_br: the bridges,
# the shell) and gate_fab (stage 2, clk_fab: the LW window's bridge side as clk_lw, the core's CLK_50M as clk50,
# every PLL's reference). Both are this one clock, so the shell, the window and a core clocked straight from CLK_50M
# are one clock domain here; a core's PLL outputs are grouped apart in de25_lw.sdc.
create_clock -name clk_v16 -period 10.000 [get_ports {CLOCK1_50}]

derive_clock_uncertainty

# The keys and switches are asynchronous inputs, debounced or sampled on their clock; the LEDs are static outputs.
set_false_path -from [get_ports {KEY[*]}]
set_false_path -from [get_ports {SW[*]}]
set_false_path -to   [get_ports {LED[*]}]

# The warm-reset handshake is looped back to the HPS, as Altera's baseline loops it; its multicycle, on the HPS
# IP's own register, as the baseline sets it.
set de25_intosc [get_registers -nowarn {*|u_agilex_hps|intel_agilex_5_soc_inst|sm_hps|sundancemesa_hps_inst~intosc_clk.reg}]
if {[get_collection_size $de25_intosc] > 0} {
	set_multicycle_path 2 -setup -from $de25_intosc -to $de25_intosc
	set_multicycle_path 1 -hold  -from $de25_intosc -to $de25_intosc
}

# The command arms' registers that sys_top.v cuts: static between the commands that write them.
set_false_path -to   [get_registers -nowarn {*sys_top|cfg[*]}]
set_false_path -from [get_registers -nowarn {*sys_top|cfg[*]}]
set_false_path -from [get_registers -nowarn {*sys_top|vs_line[*]}]
set_false_path -to   [get_registers -nowarn {*sys_top|led_overtake[*] *sys_top|led_state[*]}]
set_false_path -from [get_registers -nowarn {*sys_top|led_overtake[*] *sys_top|led_state[*]}]
