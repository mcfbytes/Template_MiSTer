# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25-Nano shell's clocks and its own constraints (Quartus Prime Pro). Read first, before the IP's SDC files
# (Template_DE25.qsf); sys/lw_bridge.sdc (the LW crossings) follows them, then de25/de25_lw.sdc with the asynchronous
# clock groups, last (de25.qip).

set_time_format -unit ns -decimal_places 3

# Route A (docs/DE25-VIDEO-INTERFACE.md): the shell's clock pin is BF23 (CLOCK2_50; manual table 3-6: a 50 MHz input,
# the Si5332's HSDIV1, never trimmed). V16 (CLOCK1_50) feeds pll_pix alone and is clk_v16 below. BF23 is constrained at the frequency the PLLs were generated for,
# de25/ip/refclk_mhz (make-ip.sh's REF_MHZ, DE25_REFCLK_MHZ, the manifest's refclk_hz), never at a fixed "safe"
# value: every IOPLL output clock is derived from this constraint by the PLL's own ratios, so a faster constraint
# than the generation's would time pll_ddr and pll_audio at a multiple of their frequency. The host measures
# BF23 (the shell's TICKS) before it releases the fabric and refuses an image whose refclk_hz it does not match, so
# the constraint is the pin's frequency wherever the image runs. BF23 reaches the fabric through two clock gates
# (de25_clkgate), which the timing analyser propagates the clock through: gate_br (stage 1, clk_br: the bridges,
# the shell) and gate_fab (stage 2, clk_fab: the LW window's bridge side as clk_lw, the core's CLK_50M as clk50,
# the core's pll's reference). Both are this one clock, so the shell, the window and a core clocked straight from
# CLK_50M are one clock domain here; a core's PLL outputs are grouped apart in de25_lw.sdc.
#
# Read order: Template_DE25.qsf lists this file before its IP_FILE lines. Each IOPLL's own SDC traces its reference
# back through the gate to CLOCK2_50 and creates a base clock there (<instance>|de25_pll_<name>_refclk) unless a
# clock is already on the pad, in which case it derives its clocks from that one. So clk_bf23 must exist first. If an
# SDC read earlier has already put a clock on the pad, create_clock would be refused (332049) and every group naming
# clk_bf23 would be empty: that clock is adopted instead (de25_lw.sdc finds the pad's clock by its target, never by
# its name), its period is checked against the generation's, and the read-order fault is a critical warning.
set de25_ref_mhz ""
if {[catch {set de25_f [open de25/ip/refclk_mhz r]; set de25_ref_mhz [string trim [read $de25_f]]; close $de25_f}]
    || ![string is double -strict $de25_ref_mhz] || $de25_ref_mhz <= 0} {
	post_message -type critical_warning "de25.sdc: no frequency in de25/ip/refclk_mhz (make-ip.sh writes it); BF23 constrained at 100 MHz"
	set de25_ref_mhz 100
}
set de25_ref_period [format %.3f [expr {1000.0 / $de25_ref_mhz}]]
set de25_pad_clocks {}
foreach_in_collection de25_c [get_clocks -nowarn] {
	if {![is_clock_defined $de25_c]} { continue }
	foreach_in_collection de25_t [get_clock_info -targets $de25_c] {
		if {[get_node_info -name $de25_t] eq {CLOCK2_50}} { lappend de25_pad_clocks [get_clock_info -name $de25_c] }
	}
}
if {[llength $de25_pad_clocks] == 0} {
	create_clock -name clk_bf23 -period $de25_ref_period [get_ports {CLOCK2_50}]
} else {
	post_message -type critical_warning "de25.sdc: CLOCK2_50 already carries [join $de25_pad_clocks {, }] (an SDC read before this one; Template_DE25.qsf lists de25.sdc before its IP_FILE lines): clk_bf23 is not created, and that clock times BF23's domains"
	foreach de25_n $de25_pad_clocks {
		set de25_p [get_clock_info -period [get_clocks $de25_n]]
		if {abs($de25_p - $de25_ref_period) > 0.001} {
			post_message -type critical_warning "de25.sdc: $de25_n on CLOCK2_50 has period $de25_p ns, not the generation's $de25_ref_period ns (de25/ip/refclk_mhz)"
		}
	}
}
# V16, pll_pix's reference alone: at the top of the Si5332 trim's +-2000 ppm window, so pll_pix's clocks are timed
# at their fastest (148.8 MHz for 148.5). The pll_pix IP's SDC derives them from this clock.
if {[get_collection_size [get_ports -nowarn {CLOCK1_50}]] > 0} {
	create_clock -name clk_v16 -period [format %.3f [expr {$de25_ref_period / 1.002}]] [get_ports {CLOCK1_50}]
}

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

# The command arms' registers that sys_top.v cuts: static between the commands that write them. cfg has no reader on
# this board (audio_96k is fixed with the video macro and unread without it; csync_en drives nothing), so synthesis
# sweeps it: cut only if present, silently otherwise.
set de25_cfg [get_registers -nowarn {*sys_top|cfg[*]}]
if {[get_collection_size $de25_cfg] > 0} {
	set_false_path -to   $de25_cfg
	set_false_path -from $de25_cfg
}
set_false_path -from [get_registers -nowarn {*sys_top|vs_line[*]}]
set_false_path -to   [get_registers -nowarn {*sys_top|led_overtake[*] *sys_top|led_state[*]}]
set_false_path -from [get_registers -nowarn {*sys_top|led_overtake[*] *sys_top|led_state[*]}]

# The asynchronous reset sources (DESIGN.md 2.2): ninit_done (the reset-release IP), h2f_reset (the HPS) and
# FABRIC_CTRL.RELEASE reach only the asynchronous presets of de25_rst_sync's chains (de25rs_q) and the
# asynchronous clear of de25_top's fab_clk_en. Their assertion is asynchronous by design and their release is
# re-timed by the chain, so these paths are cut (no recovery/removal check), as Altera's baseline cuts its own
# reset synchronisers' sources. A pattern that matches nothing is reported, never silently dropped.
set de25_rs [get_registers -nowarn {*|de25rs_q[*]}]
if {[get_collection_size $de25_rs] > 0} {
	set_false_path -to [get_pins -nowarn -compatibility_mode {*|de25rs_q[*]|clrn}]
} else {
	post_message -type critical_warning "de25.sdc: no de25_rst_sync chain (de25rs_q) found"
}
set de25_fce [get_pins -nowarn -compatibility_mode {fab_clk_en|clrn *|fab_clk_en|clrn}]
if {[get_collection_size $de25_fce] > 0} {
	set_false_path -to $de25_fce
} else {
	post_message -type warning "de25.sdc: no fab_clk_en|clrn pin found (its asynchronous clear is not cut)"
}
