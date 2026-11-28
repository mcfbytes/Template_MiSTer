# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano shell's clocks and its own constraints (Quartus Prime Pro). Read first; sys/lw_bridge.sdc (the LW
# crossings) follows, then de25/de25_lw.sdc with the asynchronous clock groups, last.

set_time_format -unit ns -decimal_places 3

# The board's clock pins (manual table 3-6: three 50 MHz inputs). V16 (CLOCK1_50) is 50 MHz by the manual and
# 100 MHz by Altera's baseline; it is constrained at 10 ns, which is safe for either, and no RTL depends on it.
# Each pin reaches the fabric through a clock gate (de25_clkgate), which the timing analyser propagates the clock
# through: the gated networks keep these clocks' names.
create_clock -name clk_br_pin -period 10.000 [get_ports {CLOCK1_50}]
create_clock -name clk50_pin  -period 20.000 [get_ports {CLOCK2_50}]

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
