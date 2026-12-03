#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the DE25 probes' revisions (docs/DE25-PROBES.md) from Template_DE25.qsf: each <rev>.qsf is the Template's,
# line for line, with its core qip (de25/files_de25.qip) replaced by the probe's and the probe's macros added after
# MISTER_DE25_VIDEO; de25/core_mhz.<rev> is the probe's CORE_MHZ (de25/ip/make-ip.sh); Template_DE25.qpf lists every
# revision, the Template's own last (the default). Run it after any change to Template_DE25.qsf.
# usage: probe/mkrev.sh [--check]   --check: change nothing; exit 1 naming each file that differs from what it writes
set -eu
cd "$(dirname "$0")/.."
exec python3 -I - "$@" <<'PYEOF'
import sys
check = sys.argv[1:] == ['--check']
# name, MHz as Quartus takes it, the label; in the order to compile (the clocks a core ships first). Each IOPLL carries
# F and F at 60, 120 and 180 degrees: with F itself, SDRAM_CLK's four phases (probe_clksel.sv). Four outputs only:
# the core IOPLL's site reaches the fabric with outclk_0..3 (docs/DE25.md)
SDRAM = [('101M6', '101.6', 'PSX'), ('114M55', '114.55', 'Saturn'), ('107M5', '107.5', 'Saturn'),
         ('062M5', '62.5', 'N64'), ('085M9', '85.909091', 'NES'), ('106M75', '106.75', 'Saturn'),
         ('113M75', '113.75', 'Saturn')]
tmpl = open('Template_DE25.qsf').read()
QIP = 'set_global_assignment -name QIP_FILE de25/files_de25.qip\n'
VID = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
assert tmpl.count(QIP) == 1 and tmpl.count(VID) == 1, 'Template_DE25.qsf: the core qip or the video macro line moved'
PLLIP = 'set_global_assignment -name IP_FILE de25/ip/de25_pll_core.ip\n'
assert tmpl.count(PLLIP) == 1, 'Template_DE25.qsf: the core PLL IP_FILE line moved'
head_end = tmpl.index('\nset_global_assignment')
out = {}
def rev(name, what, qip, macros, mhz, ips=()):
    body = tmpl[head_end + 1:].replace(QIP, 'set_global_assignment -name QIP_FILE %s\n' % qip)
    body = body.replace(PLLIP, PLLIP + ''.join('set_global_assignment -name IP_FILE %s\n' % i for i in ips))
    body = body.replace(VID, VID + '# the probe (docs/DE25-PROBES.md)\n' +
                        ''.join('set_global_assignment -name VERILOG_MACRO "%s"\n' % m for m in macros))
    out[name + '.qsf'] = ('# SPDX-License-Identifier: GPL-3.0-or-later\n'
        '# %s: a DE25-Nano measurement revision of the Template project (docs/DE25-PROBES.md).\n'
        '# Written by probe/mkrev.sh from Template_DE25.qsf: do not edit; change the Template or the script and rerun it.\n'
        '# Build: de25/tools/build.sh %s\n' % (what, name)) + body
    out['de25/core_mhz.' + name] = mhz + '\n'
revs = []
for tag, mhz, who in SDRAM:
    f = float(mhz)
    phases = ' '.join('%s@%dps' % (mhz, int(round(k * 1000000.0 / (6 * f)))) for k in (1, 2, 3))
    name = 'Probe_SDRAM_DE25_' + tag
    rev(name, 'PROBE 1, SDRAM memtest at %s MHz (%s)' % (mhz, who), 'probe/sdram/probe_sdram.qip',
        ['PROBE_SDRAM_MHZ=%d' % int(f), 'PROBE_SDRAM_TAG=%d' % int(round(f * 100))],
        '%s %s' % (mhz, phases), ['de25/ip/de25_clksel4.ip'])
    revs.append(name)
rev('Probe_F2S_DE25', 'PROBE 2, F2SDRAM ram1 and F2H OCRAM latency', 'probe/f2s/probe_f2s.qip',
    ['MISTER_OCRAM=1', 'MISTER_OCRAM_DIAG=1'], '125 62.5')
revs.append('Probe_F2S_DE25')
qpf = open('Template_DE25.qpf').read().split('\n')
keep = [l for l in qpf if not l.startswith('PROJECT_REVISION')]
while keep and keep[-1] == '': keep.pop()
out['Template_DE25.qpf'] = '\n'.join(keep + ['PROJECT_REVISION = "%s"' % r for r in revs + ['Template_DE25']]) + '\n'
bad = 0
for p, t in out.items():
    try: old = open(p).read()
    except OSError: old = None
    if old == t: continue
    if check: print('probe/mkrev.sh: %s is not what the script writes' % p); bad = 1
    else: open(p, 'w').write(t); print('probe/mkrev.sh: wrote %s' % p)
sys.exit(bad)
PYEOF
