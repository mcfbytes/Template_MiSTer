#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes Probe_CLK_A_DE25 (docs/DE25-CLOCKS-INVENTORY.md, the route-A pin swap) from Template_DE25.qsf and
# de25/de25_pins.tcl, and lists it in the qpf. Apply probe/clk/probe_clk.patch (the PROBE_CLK_SWAP hooks) first.
set -eu
cd "$(dirname "$0")/../.."
exec python3 -I - <<'PYEOF'
pins = open('de25/de25_pins.tcl').read()
v16 = 'set_location_assignment PIN_V16 -to CLOCK1_50\n'
assert pins.count(v16) == 1
pins = pins.replace(v16, 'set_location_assignment PIN_BF23 -to CLOCK1_50\n')
pins += '''
# probe/clk: V16 carries the pixel PLL's reference alone; DJ35 a spare PLL's (manual table 3-6)
set_location_assignment PIN_V16 -to CLOCK_PIX
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK_PIX
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK_PIX
set_location_assignment PIN_DJ35 -to CLOCK0_50
set_instance_assignment -name IO_STANDARD "1.1-V" -to CLOCK0_50
'''
open('probe/clk/probe_clk_pins.tcl', 'w').write('# Written by probe/clk/mkrev.sh from de25/de25_pins.tcl: do not edit.\n' + pins)
SITES = {'sys_top|pll_ddr|de25_pll_ddr': 'IOPLL_X106_Y53_N346', 'sys_top|pll_pix|de25_pll_pix': 'IOPLL_X1_Y3_N346',
         'sys_top|pll_audio|de25_pll_audio': 'IOPLL_X121_Y6_N846', 'sys_top|emu|pll|pll_core|de25_pll_core':
         'IOPLL_X63_Y0_N91', 'pll_dj|de25_pll_ddr': 'IOPLL_X106_Y2_N346'}
t = open('Template_DE25.qsf').read()
PINS = 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE de25/de25_pins.tcl\n'
SDC = 'set_global_assignment -name SDC_FILE de25/de25.sdc\n'
VID = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
for k in (PINS, SDC, VID): assert t.count(k) == 1
body = ''.join(l for l in t[t.index('\nset_global_assignment') + 1:].splitlines(True)
               if not l.startswith('set_location_assignment IOPLL_'))
body = body.replace(PINS, 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE probe/clk/probe_clk_pins.tcl\n')
body = body.replace(VID, VID + 'set_global_assignment -name VERILOG_MACRO "PROBE_CLK_SWAP=1"\n')
body = body.replace(SDC, SDC + 'set_global_assignment -name SDC_FILE probe/clk/probe_clk.sdc\n')
body += ''.join('set_location_assignment %-20s -to "%s|tennm_ph2_iopll"\n' % (s, i) for i, s in SITES.items())
open('Probe_CLK_A_DE25.qsf', 'w').write('# SPDX-License-Identifier: GPL-3.0-or-later\n# Probe_CLK_A_DE25: route A\'s '
    'pin swap: the shell, pll_ddr, pll_audio and the core on BF23, pll_pix alone on V16, a spare PLL on DJ35.\n'
    '# Written by probe/clk/mkrev.sh from Template_DE25.qsf: do not edit. Build: de25/tools/build.sh --no-asm '
    'Probe_CLK_A_DE25\n' + body)
q = open('Template_DE25.qpf').read()
if 'Probe_CLK_A_DE25' not in q:
    q = q.replace('PROJECT_REVISION = "Template_DE25"', 'PROJECT_REVISION = "Probe_CLK_A_DE25"\nPROJECT_REVISION = "Template_DE25"')
    open('Template_DE25.qpf', 'w').write(q)
print('wrote Probe_CLK_A_DE25.qsf')
PYEOF
