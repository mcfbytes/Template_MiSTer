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
if {[get_collection_size [get_keepers -nowarn {*|ddr_axi4|*|lws0_*}]] > 0} {
	foreach k {*|dstat_lwx* *|doob_xfer|lwsrc_d*} {
		if {[get_collection_size [get_registers -nowarn $k]] == 0} {
			post_message -type critical_warning "de25_lw.sdc: DDR_STAT's crossing source $k not found"
		}
	}
}

# ddr_axi4's twelve Gray pointer buses (its header): each bus its own set_max_skew of 5 ns, one group per bus, from
# the pointer register to its first synchroniser stage; lw_bridge.sdc's *_lwgray* net delay (8 ns) and the false
# path to *|lws0_* already cover them. A bus that matches nothing is reported (the video macro off, or a renamed cell).
set de25_ddr_s0 [get_keepers -nowarn {*|ddr_axi4|*|lws0_*}]
if {[get_collection_size $de25_ddr_s0] > 0} {
	foreach p {p_ram1 p_ram2} {
		foreach f {f_cmd f_wr f_rd} {
			foreach d {w r} {
				set src [get_registers -nowarn "*|ddr_axi4|${p}|${f}|g_x.ddrf_${d}_lwgray*"]
				set dst [get_keepers -nowarn "*|ddr_axi4|${p}|${f}|g_x.${d}_sync|lws0_q*"]
				if {[get_collection_size $src] > 0 && [get_collection_size $dst] > 0} {
					set_max_skew -from $src -to $dst 5.0
				} else {
					post_message -type critical_warning "de25_lw.sdc: ddr_axi4 Gray bus ${p}|${f} ${d} not found"
				}
			}
		}
	}
}

# The HDMI output (with the video macro): HDMI_TX_CLK is pll_pix's 180-degree output forwarded to DJ24; the pixel
# bus, DE and syncs leave I/O-cell registers on the 0-degree output. The ADV7513 samples on HDMI_TX_CLK's rising
# edge: its setup and hold (ADV7513 datasheet, 1.0 ns and 0.7 ns, UNVERIFIED here) as output delays against the
# forwarded clock. The I2C, the interrupt and the audio pins are slow or asynchronous to it.
set de25_txclk [get_clocks -nowarn {*pll_pix*outclk1*}]
if {[get_collection_size $de25_txclk] > 0 && [get_collection_size [get_ports -nowarn {HDMI_TX_CLK}]] > 0} {
	create_generated_clock -name hdmi_tx_clk -source [get_clock_info -targets $de25_txclk] [get_ports {HDMI_TX_CLK}]
	set_output_delay -clock hdmi_tx_clk -max  1.0 [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]
	set_output_delay -clock hdmi_tx_clk -min -0.7 [get_ports {HDMI_TX_D[*] HDMI_TX_DE HDMI_TX_HS HDMI_TX_VS}]
} else {
	post_message -type warning "de25_lw.sdc: no pll_pix 180-degree clock; the HDMI pixel bus has no output delays"
}
set_false_path -to   [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_MCLK HDMI_SCLK HDMI_LRCLK HDMI_I2S}]
set_false_path -from [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_TX_INT}]

# sys_top.sdc's same-clock rules for the shared video blocks (the cross-clock reads they also list are cut by the
# groups below)
set de25_osdv [get_registers -nowarn {*hdmi_osd|osd_vcnt*}]
if {[get_collection_size $de25_osdv] > 0} {
	set_multicycle_path -to $de25_osdv -setup 2
	set_multicycle_path -to $de25_osdv -hold 1
}

# The clock groups, asynchronous to one another:
#  - the pin clock clk_v16 (the bridge side, the core reset, and a core that runs on CLK_50M directly);
#  - the clocks derived inside emu (a core's PLL outputs, matched by wildcard), when there are any;
#  - the HPS internal oscillator (created by the HPS IP's own constraints), as the baseline separates it;
#  - with the video macro, each PLL of ours: clk_ddr, clk_hdmi (with its 180-degree output and the forwarded
#    hdmi_tx_clk), clk_audio (created by the IOPLL IP's own constraints, matched by instance name).
set de25_v16  [get_clocks -nowarn {clk_v16}]
set de25_core [get_clocks -nowarn {*emu|*}]
set de25_osc  [get_clocks -nowarn {hps_internal_osc}]
set de25_ddr  [get_clocks -nowarn {*pll_ddr*}]
set de25_pix  [get_clocks -nowarn {*pll_pix* hdmi_tx_clk}]
set de25_aud  [get_clocks -nowarn {*pll_audio*}]
set de25_groups [list -group $de25_v16]
if {[get_collection_size $de25_core] > 0} { lappend de25_groups -group $de25_core }
foreach g [list $de25_ddr $de25_pix $de25_aud] {
	if {[get_collection_size $g] > 0} { lappend de25_groups -group $g }
}
if {[get_collection_size $de25_osc] > 0} {
	lappend de25_groups -group $de25_osc
} else {
	post_message -type warning "de25_lw.sdc: no hps_internal_osc clock"
}
if {[llength $de25_groups] > 2} {
	set_clock_groups -asynchronous {*}$de25_groups
}
