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

# DDR_STAT's crossing sources (sys_top_de25, the video macro): the bits' clk_ddr register dstat_lwx (an *_lwx* net
# for lw_bridge.sdc) and the oob count's lw_xfer hold register doob_xfer|lwsrc_d (*|lwsrc_*). Each one found or said.
# This file's own patterns name the shell's instances (*sys_top|...): a core may hold a ddr_axi4 of its own under emu,
# which is not the shell's and is not counted or grouped here.
if {[get_collection_size [get_keepers -nowarn {*sys_top|ddr_axi4|*|lws0_*}]] > 0} {
	foreach k {*sys_top|dstat_lwx* *sys_top|doob_xfer|lwsrc_d*} {
		if {[get_collection_size [get_registers -nowarn $k]] == 0} {
			post_message -type critical_warning "de25_lw.sdc: DDR_STAT's crossing source $k not found"
		}
	}
}

# The scan-out block's ADV7513 words (sys_top_de25's de25_hdmi_out, the video macro): two lw_xfer cells, x_ctl (HDMI_CTL,
# clk_lw to clk_audio) and x_st (HDMI_ST, back), bounded by lw_bridge.sdc's *|lwsrc_* to *|lwq_* net delay and false path
# and its *|lwtg_* to *|lws0_* net delay; and pin_sync, the INT and SDA pins' synchroniser (the false path to *|lws0_*,
# and this file's from those ports). Each one found or said.
if {[get_collection_size [get_registers -nowarn {*sys_top|hdmi_out|*}]] > 0} {
	foreach k {*sys_top|hdmi_out|x_ctl|lwsrc_d* *sys_top|hdmi_out|x_st|lwsrc_d* *sys_top|hdmi_out|pin_sync|lws0_q*} {
		if {[get_collection_size [get_registers -nowarn $k]] == 0} {
			post_message -type critical_warning "de25_lw.sdc: the ADV7513 words' crossing $k not found"
		}
	}
}

# The scan-out block's crossings (sys_top_de25's de25_fb_scan, the video macro): its read-error event, an lw_xfer
# (ev_xfer: clk_ddr to clk_lw) whose data is a constant 1 with d_q unused, so only its toggle crosses (lwtg_r,
# lw_bridge.sdc's *|lwtg_*), found or said; its vsync sample is bounded below with de25_vadj's two.
if {[get_collection_size [get_registers -nowarn {*sys_top|fb_scan|*}]] > 0} {
	foreach k {*sys_top|fb_scan|ev_xfer|lwtg_r*} {
		if {[get_collection_size [get_registers -nowarn $k]] == 0} {
			post_message -type critical_warning "de25_lw.sdc: the scan-out block's crossing source $k not found"
		}
	}
}

# Three single-bit lw_syncs whose source has no *_lwx name, so lw_bridge.sdc cuts the path to their first stage
# (*|lws0_*) but sets no net delay: fb_scan's vs_sync (the top's HDMI vsync, de25_hdmi_out's HDMI_TX_VS register),
# and de25_vadj's ivs_sync (its i_clk register i_vss_delay) and ovs_sync (lltune[4], ascal's o_vss). Each first stage
# gets lw_bridge.sdc's 8 ns net delay from its named source; a block that is built with either end missing is said.
foreach {de25_b de25_s de25_d} {
	*sys_top|fb_scan|*    {*sys_top|hdmi_out|HDMI_TX_VS *sys_top|hdmi_out|HDMI_TX_VS~*}  *sys_top|fb_scan|vs_sync|lws0_q*
	*sys_top|pclk|*vadj|* {*sys_top|pclk|*vadj|i_vss_delay *sys_top|pclk|*vadj|i_vss_delay~*} *sys_top|pclk|*vadj|ivs_sync|lws0_q*
	*sys_top|pclk|*vadj|* {*sys_top|ascal|o_vss *sys_top|ascal|o_vss~*}                    *sys_top|pclk|*vadj|ovs_sync|lws0_q*
} {
	if {[get_collection_size [get_registers -nowarn $de25_b]] == 0} { continue }
	set src [get_registers -nowarn $de25_s]
	set dst [get_keepers -nowarn $de25_d]
	if {[get_collection_size $src] > 0 && [get_collection_size $dst] > 0} {
		set_net_delay -max 8.0 -from $src -to $dst
	} else {
		post_message -type critical_warning "de25_lw.sdc: the vsync crossing to $de25_d is unbounded: [get_collection_size $src] source(s) for {$de25_s}, [get_collection_size $dst] first stage(s)"
	}
}

# ddr_axi4's twelve Gray pointer buses (its header): each bus its own set_max_skew of 5 ns, one group per bus, from
# the pointer register to its first synchroniser stage; lw_bridge.sdc's *_lwgray* net delay (8 ns) and the false
# path to *|lws0_* already cover them, and the handshake codes (*_lwx: net delay and false path only, no skew group).
# A bus is in the netlist only where its pointer moves and both its sides are clocked: synthesis sweeps a Gray
# register whose pointer is constant or whose first stage is gone (preserve does not keep it), and a first stage on
# a constant clock (ram1's client side when a core ties DDRAM_CLK to 0, as the Template does). So a bus or code with
# no end, or with one end only, is listed in one warning: there is no crossing to bound. What sweeping cannot explain
# is a critical warning: a Gray register or first stage under ddr_axi4 that no pattern here covers (a renamed cell,
# or a bus this file does not know), or no bus bound at all although ddr_axi4's first stages are built.
# Each ddr_axi4 by itself (a skew group never spans two instances): the HPS one, and the bench probe's on the
# fabric-side LPDDR4 (de25_lp4b_probe).
foreach {de25_n de25_i} {ddr_axi4 *sys_top|ddr_axi4 lp4b|b_axi *sys_top|lp4b|b_axi} {
	set de25_ddr_s0 [get_keepers -nowarn "${de25_i}|*|lws0_*"]
	if {[get_collection_size $de25_ddr_s0] > 0} {
		set de25_bound {}
		set de25_unbound {}
		set de25_nsrc 0
		set de25_ndst 0
		foreach p {p_ram1 p_ram2} {
			set de25_x {}
			foreach f {f_cmd f_wr f_rd} {
				foreach d {w r} {
					lappend de25_x "${f} ${d}" "${f}|g_x.ddrf_${d}_lwgray*" "${f}|g_x.${d}_sync|lws0_q*"
				}
			}
			lappend de25_x "g_hs c" "g_hs.ddrh_c_lwx*" "g_hs.c2k|lws0_q*" "g_hs k" "g_hs.ddrh_k_lwx*" "g_hs.k2c|lws0_q*"
			foreach {what s d} $de25_x {
				set src [get_registers -nowarn "${de25_i}|${p}|${s}"]
				set dst [get_keepers -nowarn "${de25_i}|${p}|${d}"]
				set ns [get_collection_size $src]
				set nd [get_collection_size $dst]
				incr de25_nsrc $ns
				incr de25_ndst $nd
				if {$ns > 0 && $nd > 0} {
					if {[string match {g_hs *} $what]} { continue }
					set_max_skew -from $src -to $dst 5.0
					lappend de25_bound "${p}|${what}"
				} elseif {$ns > 0} {
					lappend de25_unbound "${p}|${what} (source only)"
				} elseif {$nd > 0} {
					lappend de25_unbound "${p}|${what} (first stage only)"
				} else {
					lappend de25_unbound "${p}|${what} (swept)"
				}
			}
		}
		set de25_asrc [get_collection_size [get_registers -nowarn "${de25_i}|*_lwgray* ${de25_i}|*_lwx*"]]
		set de25_adst [get_collection_size $de25_ddr_s0]
		if {$de25_asrc != $de25_nsrc || $de25_adst != $de25_ndst} {
			post_message -type critical_warning "de25_lw.sdc: $de25_n holds $de25_asrc Gray/handshake sources and $de25_adst first stages, the bus patterns cover $de25_nsrc and $de25_ndst (a renamed cell, or a crossing this file does not know)"
		}
		# a port the core leaves idle keeps first stages that nothing drives: no crossing, so nothing to bound
		set de25_fed 0
		foreach_in_collection r $de25_ddr_s0 {
			incr de25_fed [get_collection_size [get_fanins -synch -no_logic $r]]
		}
		if {[llength $de25_bound] == 0 && $de25_fed > 0} {
			post_message -type critical_warning "de25_lw.sdc: no $de25_n Gray bus bound although its first stages are built"
		}
		post_message -type info "de25_lw.sdc: $de25_n Gray buses bound (5 ns skew): [expr {[llength $de25_bound] ? [join $de25_bound {, }] : {none}}]"
		if {[llength $de25_unbound] > 0} {
			post_message -type warning "de25_lw.sdc: $de25_n crossings not in this build's netlist, nothing to bound: [join $de25_unbound {, }]"
		}
	}
}

# ddr_ll's crossings (the HPS port's ddr_ll, the fabric EMIF's lp4b|b_ll): Gray buses 3 ns of skew, and a data delay
# from its unregistered FIFOs' entries, through their read muxes, to every register (docs/DE25-DDR-LATENCY.md, Timing).
foreach {de25_n de25_i} {ddr_ll *sys_top|ddr_ll lp4b|b_ll *sys_top|lp4b|b_ll} {
	set de25_s0 [get_keepers -nowarn "${de25_i}|*|lws0_*"]
	if {[get_collection_size $de25_s0] == 0} { continue }
	set de25_nsrc 0
	set de25_ndst 0
	set de25_bound 0
	foreach {s d g} {
		f_wr|g_x.ddrf_w_lwgray* f_wr|g_x.w_sync|lws0_q* 1    f_wr|g_x.ddrf_r_lwgray* f_wr|g_x.r_sync|lws0_q* 1
		f_ar|ddrf_w_lwgray*     f_ar|w_sync|lws0_q*     1    f_ar|ddrf_r_lwgray*     f_ar|r_sync|lws0_q*     1
		f_aw|ddrf_w_lwgray*     f_aw|w_sync|lws0_q*     1    f_aw|ddrf_r_lwgray*     f_aw|r_sync|lws0_q*     1
		f_rd|ddrf_w_lwgray*     f_rd|w_sync|lws0_q*     1    f_rd|ddrf_r_lwgray*     f_rd|r_sync|lws0_q*     1
		ddrf_b_lwgray*          b_sync|lws0_q*          1    ddrf_o_lwgray*          o_sync|lws0_q*          1
		g_hs|ddrh_c_lwx*        g_hs|c2k|lws0_q*        0    g_hs|ddrh_k_lwx*        g_hs|k2c|lws0_q*        0
	} {
		set src [get_registers -nowarn "${de25_i}|${s}"]
		set dst [get_keepers -nowarn "${de25_i}|${d}"]
		set ns [get_collection_size $src]
		set nd [get_collection_size $dst]
		incr de25_nsrc $ns
		incr de25_ndst $nd
		if {$ns > 0 && $nd > 0} {
			if {$g} { set_max_skew -from $src -to $dst 3.0; incr de25_bound }
		} else {
			post_message -type warning "de25_lw.sdc: $de25_n crossing $s not in this build's netlist ($ns source(s), $nd first stage(s))"
		}
	}
	set de25_asrc [get_collection_size [get_registers -nowarn "${de25_i}|*_lwgray* ${de25_i}|*_lwx*"]]
	if {$de25_asrc != $de25_nsrc || [get_collection_size $de25_s0] != $de25_ndst || $de25_bound == 0} {
		post_message -type critical_warning "de25_lw.sdc: $de25_n holds $de25_asrc Gray/handshake sources and [get_collection_size $de25_s0] first stages, the patterns cover $de25_nsrc and $de25_ndst, $de25_bound bound"
	}
	set dst [get_registers -nowarn "${de25_i}|*"]
	set de25_fifos {}
	foreach f {f_ar f_aw f_rd} {
		set src [get_keepers -nowarn "${de25_i}|${f}|*mem*"]
		if {[get_collection_size $src] > 0} {
			set_data_delay -from $src -to $dst 5.0
			lappend de25_fifos $f
		} else {
			post_message -type critical_warning "de25_lw.sdc: $de25_n FIFO $f has no entries; its read path is unbounded"
		}
	}
	post_message -type info "de25_lw.sdc: $de25_n: $de25_bound Gray buses bound (3 ns skew), FIFO reads bound (5 ns data delay): $de25_fifos"
}

# The HDMI output (with the video macro): HDMI_TX_CLK is pll_pix's outclk1 forwarded to DJ24; the pixel bus, DE and
# syncs leave I/O-cell registers on outclk0. hdmi_tx_clk takes outclk1's waveform, so its phase is the IP's, set by
# de25/ip/make-ip.sh's PIX_TX_PS (nothing here states it; lint-a5.sh (T) checks it). The ADV7513 samples on its rising
# edge: setup 1.8 ns and hold 1.3 ns (tVSU, tVHLD) as output delays against the forwarded clock. The figures are
# another project's reading of the ADV7513 datasheet, paired there with a board sweep of 0xBA (de25-nano-debian,
# MIT: fpga/constraints/hdmi_io.sdc:4-6,13-14; packages/fpga-tools/de25-hdmi-init:58-60); we do not hold the sheet.
# The I2C, the interrupt and the audio pins are slow or asynchronous to it. A missing outclk1 is a critical warning: a
# plain SDC cannot see MISTER_DE25_VIDEO, under which lint-a5.sh makes it an error.
set de25_txclk [get_clocks -nowarn {*pll_pix*outclk1*}]
if {[get_collection_size $de25_txclk] > 0 && [get_collection_size [get_ports -nowarn {HDMI_TX_CLK}]] > 0} {
	create_generated_clock -name hdmi_tx_clk -source [get_clock_info -targets $de25_txclk] [get_ports {HDMI_TX_CLK}]
	set_output_delay -clock hdmi_tx_clk -max  1.8 [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]
	set_output_delay -clock hdmi_tx_clk -min -1.3 [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]
} else {
	post_message -type critical_warning "de25_lw.sdc: no pll_pix outclk1 clock; the HDMI pixel bus has no output delays (with the video macro, a fault)"
}
set_false_path -to   [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_MCLK HDMI_SCLK HDMI_LRCLK HDMI_I2S}]
set_false_path -from [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_TX_INT}]
# the ADC (sys/ltc2308.sv): SDO is taken 40 ns or more after the SCK edge that sends it, and the chip needs 16
set_false_path -to   [get_ports -nowarn {ADC_BUS[*]}]
set_false_path -from [get_ports -nowarn {ADC_BUS[*]}]
# the Si5332's I2C (de25_pclk): open-drain pulls and synchronised samples; the PLLs' locked levels into its lw_syncs
set_false_path -to   [get_ports -nowarn {CAM_I2C_SCL CAM_I2C_SDA}]
set_false_path -from [get_ports -nowarn {CAM_I2C_SCL CAM_I2C_SDA}]
set_false_path -to [get_keepers -nowarn {*sys_top|pclk|*lk_sync|lws0_q* *sys_top|pclk|seq|lock_sync|lws0_q*}]
set_false_path -to [get_keepers -nowarn {*sys_top|ddr_guard|lock_sync|lws0_q* *sys_top|oth_lock_sync|lws0_q*}]

# sys_top.sdc's same-clock rules for the shared video blocks (the cross-clock reads they also list are cut by the
# groups below)
set de25_osdv [get_registers -nowarn {*hdmi_osd|osd_vcnt*}]
if {[get_collection_size $de25_osdv] > 0} {
	set_multicycle_path -to $de25_osdv -setup 2
	set_multicycle_path -to $de25_osdv -hold 1
}

# The clock groups, asynchronous to one another:
#  - the pad clock: clk_bf23, or the clock an IP's SDC put on CLOCK2_50 before de25.sdc was read (de25.sdc says so).
#    It is found by its target, never by its name, and kept out of every other group: an IOPLL's own base clock is
#    named after its instance (<instance>|de25_pll_<name>_refclk) and would otherwise fall into that PLL's group, so
#    the shell, the window and a core on CLK_50M would be timed against that PLL's outputs as one clock. It holds the
#    bridge side, the core reset, and a core that runs on CLK_50M directly;
#  - the clocks derived inside emu (a core's PLL outputs, matched by wildcard), when there are any, with pll_up's
#    (de25/core_up: the reference of a core's cascaded pll, which clocks nothing else);
#  - the HPS internal oscillator (created by the HPS IP's own constraints), as the baseline separates it;
#  - with the video macro, each PLL of ours: clk_ddr, clk_hdmi (with its outclk1, HDMI_TX_CLK's, the forwarded
#    hdmi_tx_clk and V16's clk_v16, its reference alone), clk_audio (created by the IOPLL IP's own constraints);
#  - bench (de25_lp4b_probe): the fabric EMIF's own clocks; its AXI4 side is on clk_ddr, its AXI4-Lite side on BF23.
set de25_pad {}
foreach_in_collection de25_c [get_clocks -nowarn] {
	if {![is_clock_defined $de25_c]} { continue }
	foreach_in_collection de25_t [get_clock_info -targets $de25_c] {
		if {[get_node_info -name $de25_t] eq {CLOCK2_50}} { lappend de25_pad [get_clock_info -name $de25_c] }
	}
}
set de25_groups {}
set de25_grouped $de25_pad
if {[llength $de25_pad] > 0} {
	lappend de25_groups -group [get_clocks $de25_pad]
} else {
	post_message -type critical_warning "de25_lw.sdc: no clock on CLOCK2_50 (de25.sdc's clk_bf23); BF23's domains are in no clock group"
}
foreach de25_pats [list {*emu|* *pll_up*} {*pll_ddr*} {*pll_pix* hdmi_tx_clk clk_v16} {*pll_audio*} {*lp4b|emif_b*}] {
	set de25_names {}
	foreach_in_collection de25_c [get_clocks -nowarn $de25_pats] {
		set de25_n [get_clock_info -name $de25_c]
		if {[lsearch -exact $de25_pad $de25_n] < 0} { lappend de25_names $de25_n }
	}
	if {[llength $de25_names] > 0} {
		lappend de25_groups -group [get_clocks $de25_names]
		lappend de25_grouped {*}$de25_names
	}
}
set de25_osc [get_clocks -nowarn {hps_internal_osc}]
if {[get_collection_size $de25_osc] > 0} {
	lappend de25_groups -group $de25_osc
	foreach_in_collection de25_c $de25_osc { lappend de25_grouped [get_clock_info -name $de25_c] }
} else {
	post_message -type warning "de25_lw.sdc: no hps_internal_osc clock"
}
if {[llength $de25_groups] > 2} {
	set_clock_groups -asynchronous {*}$de25_groups
}
# A clock in no group (virtual clocks aside: they have no target) is timed against every other as synchronous: a
# clock this file does not know (a core's outside emu), listed in one critical warning. The HPS EMIF's own clocks
# (hps|u_emif_hps|*, timed by Altera's IP SDC) and the device's internal_clk are the baseline's, not listed.
set de25_ungrouped {}
foreach_in_collection de25_c [all_clocks] {
	if {![is_clock_defined $de25_c]} { continue }
	if {[get_collection_size [get_clock_info -targets $de25_c]] == 0} { continue }
	set de25_n [get_clock_info -name $de25_c]
	if {[string match {hps|u_emif_hps|*} $de25_n] || $de25_n eq "internal_clk"} { continue }
	if {[lsearch -exact $de25_grouped $de25_n] < 0} { lappend de25_ungrouped $de25_n }
}
if {[llength $de25_ungrouped] > 0} {
	post_message -type critical_warning "de25_lw.sdc: clocks in no clock group (timed as synchronous to every other): [join $de25_ungrouped {, }]"
}

# An upstream IOPLL's locked to the downstream's permit_cal (de25/core_up or de25/vid_casc) only orders their
# calibrations: a level. The analyser would time it between the two PLLs' clocks, 0.2 ns apart (the PSX core).
set de25_pc [get_pins -nowarn -compatibility_mode {*|tennm_ph2_iopll|permit_cal}]
if {[get_collection_size $de25_pc] > 0} { set_false_path -through $de25_pc }
