#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes Probe_CLK_<V>_DE25 (DE25-CLOCKS-INVENTORY.md 2.3) after probe/clk/probe_clk.patch; one build per worktree.
# usage: probe/clk/mkrev.sh A|A3|A3U|A1|A1U|RU  (A: DJ35 spare; 3: 297/5; 1: M 60 N 1 C 20 at 49.5 MHz;
#   R: 297/5 at 50 MHz, reconfigurable through Retro25's sequencer; U: V16 ungated)
set -eu
cd "$(dirname "$0")/../.."
v=${1:?usage: probe/clk/mkrev.sh A|A3|A3U|A1|A1U|RU}
case $v in A|A3|A3U|A1|A1U|RU) ;; *) echo "mkrev.sh: unknown variant $v" >&2; exit 1;; esac
# HDMI_TX_CLK: 5261 ps closes at X1_Y3_N346 (DE25-PLL-PROBES.md); 5260 missed by 0.119 ns at X106_Y53_N346 (fit 6)
case $v in RU) echo '50 297 5 20 5555 reconf' > probe/clk/pix_counters;;
	A1U) echo '49.5 60 1 20 5500' > probe/clk/pix_counters;; A1) echo '49.5 60 1 20 5261' > probe/clk/pix_counters;;
	*) rm -f probe/clk/pix_counters;; esac
exec python3 -I - "$v" <<'PYEOF'
import sys
v = sys.argv[1]
dj, ungated = v == 'A', v.endswith('U')
pins = open('de25/de25_pins.tcl').read()
v16 = 'set_location_assignment PIN_V16 -to CLOCK1_50\n'
assert pins.count(v16) == 1
pins = pins.replace(v16, 'set_location_assignment PIN_BF23 -to CLOCK1_50\n')
pins += '''
# probe/clk: V16 carries the pixel PLL's reference alone (manual table 3-6)
set_location_assignment PIN_V16 -to CLOCK_PIX
set_instance_assignment -name IO_STANDARD "3.3-V LVCMOS" -to CLOCK_PIX
set_instance_assignment -name INPUT_TERMINATION OFF -to CLOCK_PIX
'''
if dj:
    pins += '''set_location_assignment PIN_DJ35 -to CLOCK0_50
set_instance_assignment -name IO_STANDARD "1.1-V" -to CLOCK0_50
'''
open('probe/clk/probe_clk_pins.tcl', 'w').write('# Written by probe/clk/mkrev.sh from de25/de25_pins.tcl: do not edit.\n' + pins)
SITES = {'sys_top|pll_ddr|de25_pll_ddr': 'IOPLL_X121_Y31_N846' if ungated else 'IOPLL_X106_Y53_N346',
         'sys_top|pll_pix|de25_pll_pix': 'IOPLL_X106_Y53_N346' if ungated else 'IOPLL_X1_Y3_N346',
         # pll_audio's reference, clk50, starts at the release: an HVIO site would not lock (de25/CLAUDE.md)
         'sys_top|pll_audio|de25_pll_audio': 'IOPLL_X63_Y0_N0' if v.startswith('R') else 'IOPLL_X121_Y6_N846',
         'sys_top|emu|pll|pll_core|de25_pll_core': 'IOPLL_X63_Y0_N91'}
if dj: SITES['pll_dj|de25_pll_ddr'] = 'IOPLL_X106_Y2_N346'
t = open('Template_DE25.qsf').read()
PINS = 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE de25/de25_pins.tcl\n'
SDC = 'set_global_assignment -name SDC_FILE de25/de25.sdc\n'
VID = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
for k in (PINS, SDC, VID): assert t.count(k) == 1
body = ''.join(l for l in t[t.index('\nset_global_assignment') + 1:].splitlines(True)
               if not l.startswith('set_location_assignment IOPLL_'))
body = body.replace(PINS, 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE probe/clk/probe_clk_pins.tcl\n')
reconf = v.startswith('R')
macros = ['PROBE_CLK_SWAP'] + ['PROBE_CLK_DJ'] * dj + ['PROBE_CLK_PIX_UNGATED'] * ungated + ['PROBE_CLK_RECONF'] * reconf
body = body.replace(VID, VID + ''.join('set_global_assignment -name VERILOG_MACRO "%s=1"\n' % m for m in macros))
body = body.replace(SDC, SDC + 'set_global_assignment -name SDC_FILE probe/clk/probe_clk.sdc\n')
if reconf:
    body += ''.join('set_global_assignment -name VERILOG_FILE probe/clk/retro25/%s.v\n' % f for f in ('pll_cfg_de25', 'sync_2ff'))
body += ''.join('set_location_assignment %-20s -to "%s|tennm_ph2_iopll"\n' % (s, i) for i, s in SITES.items())
rev = 'Probe_CLK_%s_DE25' % v
open(rev + '.qsf', 'w').write('# SPDX-License-Identifier: GPL-3.0-or-later\n# %s: route A\'s pin swap (variant %s, '
    'probe/clk/mkrev.sh): the shell, pll_ddr, pll_audio and the core on BF23, pll_pix alone on V16.\n'
    '# Written by probe/clk/mkrev.sh from Template_DE25.qsf: do not edit. Build: de25/tools/build.sh --no-asm '
    '%s\n' % (rev, v, rev) + body)
q = open('Template_DE25.qpf').read()
if rev not in q:
    q = q.replace('PROJECT_REVISION = "Template_DE25"', 'PROJECT_REVISION = "%s"\nPROJECT_REVISION = "Template_DE25"' % rev)
    open('Template_DE25.qpf', 'w').write(q)
print('wrote %s.qsf' % rev)
PYEOF
