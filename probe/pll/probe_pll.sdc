# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pll: the toggles on the core clocks only keep those clocks alive; their path to LED_USER is not timed.
set_false_path -from [get_registers -nowarn {*|emu|probe_t*}]
# The PSX core's own rules (its PSX_DE25.sdc): core clocks asynchronous to the video clock; NTSC and PAL exclusive.
set_clock_groups -asynchronous -group [get_clocks -nowarn {*|emu|pll|pll_core|de25_pll_core_outclk*}] \
	-group [get_clocks -nowarn {*|emu|pll2|pll_vid*|de25_pll_vid*_outclk*}]
set_clock_groups -logically_exclusive -group [get_clocks -nowarn {*|emu|pll2|pll_vid|de25_pll_vid_outclk*}] \
	-group [get_clocks -nowarn {*|emu|pll2|pll_vid_alt|de25_pll_vid_alt_outclk*}]
