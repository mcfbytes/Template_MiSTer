#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the Probe_PLL_* revisions (docs/DE25-PLL-PROBES.md) from Template_DE25.qsf: the Template's lines, its core qip
# replaced by probe/pll/probe_pll.qip, its PLL sites by the revision's, plus the fabric LPDDR4 and the probe's macros.
# Run after any change to Template_DE25.qsf or the table below; it rewrites Template_DE25.qpf's revision list.
set -eu
cd "$(dirname "$0")/../.."
exec python3 -I - <<'PYEOF'
DDR, UPC, UPB = 'sys_top|pll_ddr|de25_pll_ddr', 'sys_top|pll_up|de25_pll_casc', 'sys_top|pll_up|de25_pll_up'
PIX, AUD = 'sys_top|pll_pix|de25_pll_hdmi', 'sys_top|pll_audio|de25_pll_audio'
CORE, VID, ALT = 'sys_top|emu|pll|pll_core|de25_pll_core', 'sys_top|emu|pll2|pll_vid|de25_pll_vid', \
    'sys_top|emu|pll2|pll_vid_alt|de25_pll_vid_alt'
BASE = {DDR: 'IOPLL_X106_Y53_N346', CORE: 'IOPLL_X63_Y0_N91', AUD: 'IOPLL_X121_Y6_N846', VID: 'IOPLL_X106_Y2_N346',
        ALT: 'IOPLL_X121_Y31_N846', PIX: 'IOPLL_X1_Y3_N346'}
# name: (what, upstream instance, its site, other sites over BASE; None = no location assignment)
REVS = {
    'Probe_PLL_C_DE25': ('C: pll_pix fixed at IO96B as the upstream, a reconfigurable HVIO HDMI PLL', UPC,
                         'IOPLL_X63_Y0_N0', {}),
    'Probe_PLL_B_DE25': ('B: a free-VCO IO96B upstream, the HDMI PLL reconfigurable at HVIO', UPB,
                         'IOPLL_X63_Y0_N0', {}),
}
tmpl = open('Template_DE25.qsf').read()
QIP = 'set_global_assignment -name QIP_FILE de25/files_de25.qip\n'
VID_M = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
GATE = 'set_global_assignment -name IP_FILE de25/ip/de25_clkgate.ip\n'
assert tmpl.count(QIP) == 1 and tmpl.count(VID_M) == 1 and tmpl.count(GATE) == 1
body = ''.join(l for l in tmpl[tmpl.index('\nset_global_assignment') + 1:].splitlines(True)
               if not l.startswith('set_location_assignment IOPLL_') and 'de25/ip/de25_pll_pix.ip' not in l)
for name, (what, up, upsite, over) in REVS.items():
    sites = dict(BASE, **{up: upsite}); sites.update(over)
    macros = ['MISTER_DE25_DDRAM2_CPU=1', 'MISTER_DE25_CASC=1', 'PROBE_PLL=1', 'PROBE_PLL_HV=1']
    if up == UPB: macros.append('PROBE_PLL_B=1')
    ips = ['de25_pll_up' if up == UPB else 'de25_pll_casc', 'de25_pll_hdmi', 'de25_pll_vid', 'de25_pll_vid_alt',
           'de25_clkmux', 'de25_emif_b']
    mac = '# the probe (docs/DE25-PLL-PROBES.md)\n' + \
        ''.join('set_global_assignment -name VERILOG_MACRO "%s"\n' % m for m in macros)
    add = '# the probe\'s IP and PLL sites, after de25.sdc (lint-a5.sh (S))\n' + \
        ''.join('set_global_assignment -name IP_FILE de25/ip/%s.ip\n' % i for i in ips) + \
        'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE de25/de25_lp4b_pins.tcl\n' + \
        ''.join('set_location_assignment %-20s -to "%s|tennm_ph2_iopll"\n' % (s, i) for i, s in sites.items() if s)
    b = body.replace(QIP, 'set_global_assignment -name QIP_FILE probe/pll/probe_pll.qip\n').replace(VID_M, VID_M + mac).replace(GATE, GATE + add)
    open(name + '.qsf', 'w').write('# SPDX-License-Identifier: GPL-3.0-or-later\n# %s: %s.\n'
        '# Written by probe/pll/mkrev.sh from Template_DE25.qsf: do not edit. Build: de25/tools/build.sh --no-asm %s\n'
        % (name, what, name) + b)
    print('wrote', name + '.qsf')
qpf = [l for l in open('Template_DE25.qpf').read().split('\n') if not l.startswith('PROJECT_REVISION')]
while qpf and qpf[-1] == '': qpf.pop()
open('Template_DE25.qpf', 'w').write('\n'.join(qpf + ['PROJECT_REVISION = "%s"' % r for r in list(REVS) + ['Template_DE25']]) + '\n')
PYEOF
