# SPDX-License-Identifier: GPL-3.0-or-later
# The second SDRAM bus's pins in time (MISTER_DUAL_SDRAM; docs/DE25.md, "A second SDRAM bus"). A dual-SDRAM qsf lists this
# after de25/de25.qip and before the core's own SDC, which calls de25_sdram2_timing once for each clock its controller runs on.
#
#   de25_sdram2_timing RAM_CLOCK ?SDR_CLOCK?   returns the name of the clock it makes on SDRAM2_CLK, for the core's groups
#     RAM_CLOCK  the controller's clock (the I/O registers')
#     SDR_CLOCK  the PLL output that is SDRAM2_CLK; left out: SDRAM2_CLK is RAM_CLOCK inverted
#
# The limits are the module's (AS4C32M16SB-6): inputs 1.5 ns before and 0.8 ns after its clock; data from 2.5 to 5.4 ns after
# it at CAS latency 3, and 0.5 ns for the header and the traces both ways. The controller takes a word at the second edge of
# its clock after the module's edge (the DE10 controllers' CL + 1). These are the walls of the measured phase window: a fit
# that puts the clock outside it misses timing here, and must not be loaded.
set de25_s2_n 0
proc de25_sdram2_timing {ram {sdr {}}} {
	global de25_s2_n
	set port [get_ports -nowarn {SDRAM2_CLK}]
	set r [get_clocks -nowarn $ram]
	set m [expr {$sdr eq {} ? $r : [get_clocks -nowarn $sdr]}]
	if {[get_collection_size $port] == 0 || [get_collection_size $r] != 1 || [get_collection_size $m] != 1} {
		post_message -type error "de25_sdram2.sdc: no SDRAM2_CLK port, or '$ram' '$sdr' does not name one clock each: the second SDRAM bus is not timed"
		return {}
	}
	foreach_in_collection c $m { set mn [get_clock_info -name $c]; set src [get_clock_info -targets $c] }
	set gen "sdram2_clk_$de25_s2_n"
	incr de25_s2_n
	if {$sdr eq {}} {
		create_generated_clock -add -name $gen -source $src -master_clock $mn -invert $port
	} else {
		create_generated_clock -add -name $gen -source $src -master_clock $mn $port
	}
	set g [get_clocks $gen]
	set out [get_ports {SDRAM2_A[*] SDRAM2_BA[*] SDRAM2_DQ[*] SDRAM2_nCS SDRAM2_nWE SDRAM2_nRAS SDRAM2_nCAS}]
	set_output_delay -add_delay -clock $g -max 1.5  $out
	set_output_delay -add_delay -clock $g -min -0.8 $out
	set_input_delay  -add_delay -clock $g -max 5.9  [get_ports {SDRAM2_DQ[*]}]
	set_input_delay  -add_delay -clock $g -min 2.5  [get_ports {SDRAM2_DQ[*]}]
	set_multicycle_path -setup -end 2 -from $g -to $r
	return $gen
}

# SDRAM2_EN is a switch: it turns the pins on and off once, not a cycle's data
set de25_s2_en [get_registers -nowarn {*sys_top|sdr2_en}]
if {[get_collection_size $de25_s2_en] > 0} {
	set_false_path -from $de25_s2_en
} else {
	post_message -type critical_warning "de25_sdram2.sdc: no register *sys_top|sdr2_en: SDRAM2_EN is timed as data"
}
