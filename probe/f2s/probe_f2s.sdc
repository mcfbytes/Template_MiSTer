# SPDX-License-Identifier: GPL-3.0-or-later
# PROBE 2's own constraints, read after the shell's: the PLL's locked output into the reset flops (an asynchronous
# level; emu's rst_sr is reset by it, not timed).
set_false_path -to [get_registers -nowarn {*|emu|rst_sr[*]}]
# the PLL's locked output into the pages' two-flop synchroniser (locked_sr): the first flop samples it
set_false_path -to [get_registers -nowarn {*|emu|locked_sr[0]}]
