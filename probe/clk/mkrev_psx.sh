#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes Probe_PLL_BA[U]_DE25: arrangement B with route A's swap, on de25-pll-probes 1d1677a + probe_clk_psx.patch.
# usage: probe/clk/mkrev_psx.sh [U] [PS]  (U: pll_pix on ungated V16 at X106_Y53_N346, pll_ddr at X1_Y3_N346;
#   PS: HDMI_TX_CLK's phase in ps, probe/pll/make-ip.sh's _TX<ps> revision suffix)
set -eu
cd "$(dirname "$0")/../.."
exec python3 -I - "${1:-}" "${2:-}" <<'PYEOF'
import sys
u = sys.argv[1] == 'U'
rev = 'Probe_PLL_BA%s%s_DE25' % ('U' if u else '', '_TX' + sys.argv[2] if sys.argv[2] else '')
pins = open('de25/de25_pins.tcl').read()
v16 = 'set_location_assignment PIN_V16 -to CLOCK1_50\n'
assert pins.count(v16) == 1
pins = pins.replace(v16, 'set_location_assignment PIN_BF23 -to CLOCK1_50\n') + '''
# probe/clk: V16 carries the pixel PLL's reference alone (manual table 3-6)
set_location_assignment PIN_V16 -to CLOCK_PIX
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK_PIX
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK_PIX
'''
open('probe/clk/probe_clk_pins.tcl', 'w').write('# Written by probe/clk/mkrev_psx.sh from de25/de25_pins.tcl: do not edit.\n' + pins)
b = open('Probe_PLL_B_DE25.qsf').read()
b = b[b.index('\nset_global_assignment') + 1:]
PINS = 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE de25/de25_pins.tcl\n'
SDC = 'set_global_assignment -name SDC_FILE de25/de25.sdc\n'
MAC = 'set_global_assignment -name VERILOG_MACRO "PROBE_PLL_B=1"\n'
for k in (PINS, SDC, MAC): assert b.count(k) == 1
b = b.replace(PINS, 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE probe/clk/probe_clk_pins.tcl\n')
b = b.replace(SDC, SDC + 'set_global_assignment -name SDC_FILE probe/clk/probe_clk.sdc\n')
b = b.replace(MAC, MAC + 'set_global_assignment -name VERILOG_MACRO "PROBE_CLK_SWAP=1"\n' +
              ('set_global_assignment -name VERILOG_MACRO "PROBE_CLK_PIX_UNGATED=1"\n' if u else ''))
if u:
    D = 'set_location_assignment IOPLL_X106_Y53_N346  -to "sys_top|pll_ddr|de25_pll_ddr|tennm_ph2_iopll"\n'
    P = 'set_location_assignment IOPLL_X1_Y3_N346     -to "sys_top|pll_pix|de25_pll_hdmi|tennm_ph2_iopll"\n'
    assert b.count(D) == 1 and b.count(P) == 1
    b = b.replace(D, D.replace('X106_Y53_N346', 'X1_Y3_N346   ')).replace(P, P.replace('X1_Y3_N346   ', 'X106_Y53_N346'))
open(rev + '.qsf', 'w').write('# SPDX-License-Identifier: GPL-3.0-or-later\n# %s: arrangement B (PSX clocks, LPDDR4B) '
    'with route A\'s pin swap.\n# Written by probe/clk/mkrev_psx.sh: do not edit. Build: de25/tools/build.sh --no-asm %s\n'
    % (rev, rev) + b)
q = open('Template_DE25.qpf').read()
if rev not in q:
    open('Template_DE25.qpf', 'w').write(q.replace('PROJECT_REVISION = "Template_DE25"',
        'PROJECT_REVISION = "%s"\nPROJECT_REVISION = "Template_DE25"' % rev))
print('wrote', rev + '.qsf')
PYEOF
