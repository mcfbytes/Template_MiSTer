# SPDX-License-Identifier: GPL-3.0-or-later
# PROBE 1's own constraints, read after the shell's. The SDRAM pins are not timed: the probe's purpose is to find
# by measurement the SDRAM_CLK phase and capture cycle a static I/O analysis would assume, and it selects one of four
# phases at run time (de25_clksel4), so no one phase is the one to analyse. de25_pins.tcl puts every SDRAM_*
# register in its I/O cell, so the fabric's part of each path is fixed whatever the fit.
set_false_path -to   [get_ports -nowarn {SDRAM_A[*] SDRAM_BA[*] SDRAM_DQ[*] SDRAM_DQML SDRAM_DQMH SDRAM_nCS SDRAM_nCS2 SDRAM_nRAS SDRAM_nCAS SDRAM_nWE SDRAM_CKE SDRAM_CLK}]
set_false_path -from [get_ports -nowarn {SDRAM_DQ[*]}]
# the PLL's locked output into the reset flops (an asynchronous level; emu's rst_sr is reset by it, not timed)
set_false_path -to [get_registers -nowarn {*|emu|rst_sr[*]}]
# de25_clksel4 (intelclkctrl, glitch-free): each input's first enable flop synchronises the select (clk_mem) and the
# other inputs' enables (same PLL, but phase pairs 120 or 180 degrees apart leave no window worth analysing)
set_false_path -to [get_registers -nowarn {*|emu|clksel|*ena_r0[*]}]
