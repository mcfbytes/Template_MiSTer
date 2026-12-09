# SPDX-License-Identifier: GPL-3.0-or-later
# probe/clk: the two extra pads. V16 at the top of route A's +-2000 ppm trim window (DE25-SI5332.md 5.4); DJ35 at 50 MHz.
create_clock -name clk_pix_pad -period 19.960 [get_ports {CLOCK_PIX}]
create_clock -name clk_dj_pad -period 20.000 [get_ports {CLOCK0_50}]
set_clock_groups -asynchronous -group [get_clocks {clk_pix_pad}] -group [get_clocks {clk_dj_pad}]
