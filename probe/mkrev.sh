#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Writes the DE25 probes' revisions (docs/DE25-PROBES.md) from Template_DE25.qsf: each <rev>.qsf is the Template's,
# line for line, with its core qip (de25/files_de25.qip) replaced by the probe's and the probe's macros added after
# MISTER_DE25_VIDEO; de25/core_mhz.<rev> is the probe's CORE_MHZ (de25/ip/make-ip.sh); Template_DE25.qpf lists every
# revision, the Template's own last (the default). Run it after any change to Template_DE25.qsf. A Probe_SDRAM_DE25_*
# qsf or core_mhz file of a revision no longer listed is deleted (--check: named, exit 1).
# usage: probe/mkrev.sh [--check]   --check: change nothing; exit 1 naming each file that differs from what it writes
set -eu
cd "$(dirname "$0")/.."
exec python3 -I - "$@" <<'PYEOF'
import glob, os, sys
check = sys.argv[1:] == ['--check']
# The SDRAM revisions, in the order to compile (most informative first): (tag, MHz as Quartus takes it, the label,
# SDRAM_CLK's phase in degrees). Each IOPLL carries F and F at that one phase, wired to the pin: a phase is a bitstream
# (run-time selection on the SDRAM_CLK path stops the Fitter, docs/DE25-PROBES.md). 85.9 MHz at the NES port's +90
# degrees is the control.
CLK = {'101M6': ('101.6', 'PSX'), '114M55': ('114.55', 'Saturn'), '107M5': ('107.5', 'Saturn'),
       '062M5': ('62.5', 'N64'), '085M9': ('85.909091', 'NES, the control')}
ORDER = [('101M6', 60), ('101M6', 120), ('114M55', 60), ('114M55', 120), ('085M9', 90),
         ('107M5', 60), ('107M5', 120), ('062M5', 60), ('062M5', 120),
         ('101M6', 0), ('101M6', 180), ('114M55', 0), ('114M55', 180),
         ('107M5', 0), ('107M5', 180), ('062M5', 0), ('062M5', 180)]
tmpl = open('Template_DE25.qsf').read()
QIP = 'set_global_assignment -name QIP_FILE de25/files_de25.qip\n'
VID = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
assert tmpl.count(QIP) == 1 and tmpl.count(VID) == 1, 'Template_DE25.qsf: the core qip or the video macro line moved'
head_end = tmpl.index('\nset_global_assignment')
out = {}
def rev(name, what, qip, macros, mhz, edits=()):
    body = tmpl[head_end + 1:].replace(QIP, 'set_global_assignment -name QIP_FILE %s\n' % qip)
    for a, b in edits:
        assert body.count(a) == 1, 'Template_DE25.qsf: ' + a.strip() + ' moved'
        body = body.replace(a, b)
    body = body.replace(VID, VID + '# the probe (docs/DE25-PROBES.md)\n' +
                        ''.join('set_global_assignment -name VERILOG_MACRO "%s"\n' % m for m in macros))
    out[name + '.qsf'] = ('# SPDX-License-Identifier: GPL-3.0-or-later\n'
        '# %s: a DE25-Nano measurement revision of the Template project (docs/DE25-PROBES.md).\n'
        '# Written by probe/mkrev.sh from Template_DE25.qsf: do not edit; change the Template or the script and rerun it.\n'
        '# Build: de25/tools/build.sh %s\n' % (what, name)) + body
    out['de25/core_mhz.' + name] = mhz + '\n'
revs = []
for tag, deg in ORDER:
    mhz, who = CLK[tag]
    f = float(mhz)
    ps = int(round(deg / 360.0 * 1000000.0 / f))
    name = 'Probe_SDRAM_DE25_%s_P%03d' % (tag, deg)
    rev(name, 'PROBE 1, SDRAM memtest at %s MHz (%s), SDRAM_CLK at %d degrees (%d ps)' % (mhz, who, deg, ps),
        'probe/sdram/probe_sdram.qip',
        ['PROBE_SDRAM_MHZ=%d' % int(f), 'PROBE_SDRAM_TAG=%d' % int(round(f * 100)), 'PROBE_SDRAM_PHASE=%d' % deg],
        '%s %s@%dps' % (mhz, mhz, ps))
    revs.append(name)
rev('Probe_F2S_DE25', 'PROBE 2, F2SDRAM ram1 and F2H OCRAM latency', 'probe/f2s/probe_f2s.qip',
    ['MISTER_OCRAM=1', 'MISTER_OCRAM_DIAG=1'], '125 62.5')
revs.append('Probe_F2S_DE25')
# E1 (SCOPE.md, section 4): the pixel IOPLL with HVIO reconfiguration (de25/ip/make-ip.Template_DE25_E1.sh) and an idle master on its
# core_avl_* port (de25/files_e1.qip); pll_pix has no location assignment, so the Fitter picks its HVIO site
PIXIP = 'set_global_assignment -name IP_FILE de25/ip/de25_pll_pix.ip\n'
PIXLOC = 'set_location_assignment IOPLL_X63_Y0_N84    -to "sys_top|pll_pix|de25_pll_pix|tennm_ph2_iopll"\n'
CQIP = 'set_global_assignment -name QIP_FILE de25/files_de25.qip\n'
rev('Template_DE25_E1', 'EXPERIMENT E1, a reconfigurable HVIO pixel IOPLL (de25/ip/make-ip.Template_DE25_E1.sh) at a Fitter-chosen site',
    'de25/files_de25.qip', ['MISTER_DE25_E1=1'], '20',
    [(PIXIP, 'set_global_assignment -name IP_FILE de25/ip/de25_pll_pix_e1.ip\n'),
     (PIXLOC, '# E1: pll_pix has no location assignment; the fit report names its site\n'),
     (CQIP, CQIP + 'set_global_assignment -name QIP_FILE de25/files_e1.qip\n')])
revs.append('Template_DE25_E1')
qpf = open('Template_DE25.qpf').read().split('\n')
keep = [l for l in qpf if not l.startswith('PROJECT_REVISION')]
while keep and keep[-1] == '': keep.pop()
out['Template_DE25.qpf'] = '\n'.join(keep + ['PROJECT_REVISION = "%s"' % r for r in revs + ['Template_DE25']]) + '\n'
bad = 0
for p in sorted(glob.glob('Probe_SDRAM_DE25_*.qsf') + glob.glob('de25/core_mhz.Probe_SDRAM_DE25_*')):
    if p in out: continue
    if check: print('probe/mkrev.sh: %s is a revision no longer listed' % p); bad = 1
    else: os.remove(p); print('probe/mkrev.sh: deleted %s' % p)
for p, t in out.items():
    try: old = open(p).read()
    except OSError: old = None
    if old == t: continue
    if check: print('probe/mkrev.sh: %s is not what the script writes' % p); bad = 1
    else: open(p, 'w').write(t); print('probe/mkrev.sh: wrote %s' % p)
sys.exit(bad)
PYEOF
