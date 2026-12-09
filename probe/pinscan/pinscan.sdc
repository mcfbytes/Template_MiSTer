# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pinscan: each PSCAN pin clocks its own 4-bit prescaler, timed at 200 MHz and asynchronous to every other clock.
foreach_in_collection pscan_p [get_ports -nowarn {PSCAN[*]}] {
	regsub -all {[\[\]]} [get_port_info -name $pscan_p] {_} pscan_c
	create_clock -name pscan_$pscan_c -period 5.000 $pscan_p
	set_clock_groups -asynchronous -group [get_clocks pscan_$pscan_c]
}
