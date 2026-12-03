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
# (no run-time selection on the SDRAM_CLK path has fit, docs/DE25-PROBES.md). 85.9 MHz at the NES port's +90 degrees
# is the control.
CLK = {'101M6': ('101.6', 'PSX'), '114M55': ('114.55', 'Saturn'), '107M5': ('107.5', 'Saturn'),
       '062M5': ('62.5', 'N64'), '085M9': ('85.909091', 'NES, the control')}
ORDER = [('101M6', 60), ('101M6', 120), ('114M55', 60), ('114M55', 120), ('085M9', 90),
         ('107M5', 60), ('107M5', 120), ('062M5', 60), ('062M5', 120),
         ('101M6', 0), ('101M6', 180), ('114M55', 0), ('114M55', 180),
         ('107M5', 0), ('107M5', 180), ('062M5', 0), ('062M5', 180)]
# The fit-bisect revisions: 101M6_P060 with one thing changed each (docs/DE25-PROBES.md, "Fit bisect"): (suffix,
# what, extra macros, pin script). V3's pin script is de25_pins.tcl with no fast output or output-enable register on DQ.
PINS = 'set_global_assignment -name SOURCE_TCL_SCRIPT_FILE de25/de25_pins.tcl\n'
PINS_V3 = 'probe/sdram/pins_nodqreg.tcl'
BISECT = [('V2', 'SDRAM_CKE tied high', ['PROBE_SDRAM_CKE_HIGH=1'], None),
          ('V3', 'no fast output or output-enable register on SDRAM_DQ', [], PINS_V3),
          ('V4', 'every SDRAM pin a constant, the tester on no pin', ['PROBE_SDRAM_STUB=1'], None),
          ('V5', 'SDRAM_CLK a constant 0, no PLL clock to the pin', ['PROBE_SDRAM_NOCLK=1'], None)]
tmpl = open('Template_DE25.qsf').read()
QIP = 'set_global_assignment -name QIP_FILE de25/files_de25.qip\n'
VID = 'set_global_assignment -name VERILOG_MACRO "MISTER_DE25_VIDEO=1"\n'
assert tmpl.count(QIP) == 1 and tmpl.count(VID) == 1 and tmpl.count(PINS) == 1, \
    'Template_DE25.qsf: the core qip, the video macro or the pin script line moved'
head_end = tmpl.index('\nset_global_assignment')
out = {}
def rev(name, what, qip, macros, mhz, pins=None):
    body = tmpl[head_end + 1:].replace(QIP, 'set_global_assignment -name QIP_FILE %s\n' % qip)
    if pins: body = body.replace(PINS, PINS.replace('de25/de25_pins.tcl', pins))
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
for suf, what, extra, pins in BISECT:
    name = 'Probe_SDRAM_DE25_101M6_P060_' + suf
    rev(name, 'PROBE 1 fit bisect, 101M6_P060 with %s' % what, 'probe/sdram/probe_sdram.qip',
        ['PROBE_SDRAM_MHZ=101', 'PROBE_SDRAM_TAG=10160', 'PROBE_SDRAM_PHASE=60'] + extra, '101.6 101.6@1640ps', pins)
    revs.append(name)
pt = open('de25/de25_pins.tcl').read()
FOR = 'set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to SDRAM_*\n'
FOE = 'set_instance_assignment -name FAST_OUTPUT_ENABLE_REGISTER ON -to SDRAM_DQ[*]\n'
assert pt.count(FOR) == 1 and pt.count(FOE) == 1, 'de25/de25_pins.tcl: the SDRAM fast register lines moved'
pt = pt.replace(FOR, ''.join(FOR.replace('SDRAM_*', t) for t in
    ['SDRAM_A[*]', 'SDRAM_BA[*]', 'SDRAM_CKE', 'SDRAM_DQML', 'SDRAM_DQMH', 'SDRAM_nCS', 'SDRAM_nCS2', 'SDRAM_nRAS',
     'SDRAM_nCAS', 'SDRAM_nWE']) + FOR.replace(' ON ', ' OFF ').replace('SDRAM_*', 'SDRAM_DQ[*]'))
pt = pt.replace(FOE, FOE.replace(' ON ', ' OFF '))
out[PINS_V3] = ('# Written by probe/mkrev.sh from de25/de25_pins.tcl for Probe_SDRAM_DE25_101M6_P060_V3: do not edit.\n'
                + pt)
rev('Probe_F2S_DE25', 'PROBE 2, F2SDRAM ram1 and F2H OCRAM latency', 'probe/f2s/probe_f2s.qip',
    ['MISTER_OCRAM=1', 'MISTER_OCRAM_DIAG=1'], '125 62.5')
revs.append('Probe_F2S_DE25')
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
