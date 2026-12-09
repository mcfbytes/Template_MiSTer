# SPDX-License-Identifier: GPL-3.0-or-later
# probe/pll: the toggles on the core clocks only keep those clocks alive; their path to LED_USER is not timed.
set_false_path -from [get_registers -nowarn {*|emu|probe_t*}]
