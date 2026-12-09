# SPDX-License-Identifier: GPL-3.0-or-later
# probe/clk: V16 at the top of route A's +-2000 ppm window (DE25-SI5332.md 5.4), or at A1's nominal (pix_counters).
set pclk_period 19.960
if {![catch {set pclk_f [open probe/clk/pix_counters r]; set pclk_ref [lindex [read $pclk_f] 0]; close $pclk_f}]} {
	set pclk_period [format %.3f [expr {1000.0 / $pclk_ref}]]
}
create_clock -name clk_pix_pad -period $pclk_period [get_ports {CLOCK_PIX}]
if {[get_collection_size [get_ports -nowarn {CLOCK0_50}]] > 0} {
	create_clock -name clk_dj_pad -period 20.000 [get_ports {CLOCK0_50}]
	set_clock_groups -asynchronous -group [get_clocks {clk_pix_pad}] -group [get_clocks {clk_dj_pad}]
}
