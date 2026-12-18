# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's clock-IP list: the PLLs and clock IP this design adds, a hash-risk list (Altera's baseline
# places 2 PLLs of its own and no clock gate). By source: the IP files and the clock-gate and PLL instances in the
# build's files (the project's qsf and its qips, read by de25/tools/qfiles.py; each Verilog file as the build reads it,
# with the VERILOG_MACROs; VHDL files listed and scanned too); after a fit: what the fitter placed (its PLL Usage
# Summary and every clock gate at a CLKGATE_ site). Fails (exit 1) when the fit placed a different number of
# de25_clkgate instances than the sources instantiate.
# usage: python3 -I de25/tools/clock-ip.py DST FIT_REPORT QSF
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qfiles  # noqa: E402

dst, fit, qsf = sys.argv[1], sys.argv[2], sys.argv[3]
root = os.path.dirname(os.path.abspath(qsf))
out = ['# the PLLs and clock IP this design adds (hash-risk items: the baseline places 2 PLLs, no clock gate)']
try:
    entries = qfiles.parse(qsf, root)
except qfiles.QFileError as e:
    sys.exit('build.sh: FATAL: clock-ip.py: %s' % e)
defs = qfiles.macros(entries)
srcs = []
for e in entries:
    if e.kind in ('IP_FILE', 'QSYS_FILE'):
        out.append('ip file: %s' % e.value)
    elif e.kind in qfiles.HDL + ('VHDL_FILE',):
        srcs.append((e.kind, e.value))
CLOCKISH = re.compile(r'(clkgate|clkmux|clkctrl|clk_gate|iopll|_pll$|^pll$|altera_pll|fpll)', re.I)
INST = re.compile(r'^\s*(\w+)\s*(#\s*\(.*?\)\s*)?(\w+)\s*\(', re.M | re.S)
# a VHDL instance: `label : [entity lib.|component ]name generic map|port map`
VINST = re.compile(r'^\s*(\w+)\s*:\s*(?:entity\s+\w+\.|component\s+)?(\w+)\s+(?:generic|port)\s+map\b', re.M | re.I)
KEYWORDS = {'module', 'if', 'for', 'case', 'always', 'assign', 'initial', 'function', 'task', 'begin', 'else'}
gates = []   # the de25_clkgate instances the build reads: (instance, file)
for k, f in srcs:
    p = os.path.join(root, f)
    if not os.path.exists(p):
        continue
    t = open(p, errors='replace').read()
    if k == 'VHDL_FILE':
        out.append('vhdl file: %s' % f)
        for m in VINST.finditer(re.sub(r'--[^\n]*', '', t)):
            if CLOCKISH.search(m.group(2)):
                out.append('instance: %s %s in %s' % (m.group(2), m.group(1), f))
                if m.group(2).lower() == 'de25_clkgate':
                    gates.append((m.group(1), f))
        continue
    t = qfiles.preprocess(re.sub(r'//[^\n]*|/\*.*?\*/', '', t, flags=re.S), defs)
    for m in INST.finditer(t):
        if m.group(1) not in KEYWORDS and CLOCKISH.search(m.group(1)):
            out.append('instance: %s %s in %s' % (m.group(1), m.group(3), f))
            if m.group(1) == 'de25_clkgate':
                gates.append((m.group(3), f))
bad = None
if os.path.exists(fit):
    t = open(fit, errors='replace').read()
    m = re.search(r'^; Total PLLs\s*;\s*([^;]+);', t, re.M)
    out.append('fitter: Total PLLs %s' % (m.group(1).strip() if m else '(not reported)'))
    for m in re.finditer(r'^; (\S*\|(tennm_\w*pll\w*))\s', t, re.M):
        out.append('fitter: PLL %s' % m.group(1))
    for m in re.finditer(r'^;\s+-- IOPLL Reference Clock Frequency\s*;\s*([^;]+);', t, re.M):
        out.append('fitter:   reference %s' % m.group(1).strip())
    # a placed gate: a table row whose first cell is a clock-gate output and whose second is its CLKGATE_ site (the 26.3
    # report: gate_br|de25_clkgate|outclk at CLKGATE_X121_Y51_N104), by its de25_clkgate instance; and any
    # tennm_clk_gate/clkena atom named anywhere
    placed = {}
    for m in re.finditer(r'^;\s*(\S+?)\s*;\s*(CLKGATE_X\d+_Y\d+_N\d+)\s*;', t, re.M):
        g = re.match(r'(.*?\|de25_clkgate)\|', m.group(1))
        placed.setdefault(g.group(1) if g else m.group(1), set()).add(m.group(2))
    for m in re.finditer(r'(\S*\|tennm_clk_gate\w*|\S*\|tennm_clkena\w*)', t):
        placed.setdefault(m.group(1), set())
    out += ['fitter: clock gate %s%s' % (g, ' at ' + ' '.join(sorted(s)) if s else '') for g, s in sorted(placed.items())]
    ours = sorted(g for g in placed if g.endswith('|de25_clkgate'))
    out.append('fitter: %d de25_clkgate placed; the sources instantiate %d (%s)' % (
        len(ours), len(gates), ', '.join('%s in %s' % x for x in gates) or 'none'))
    if len(ours) != len(gates):
        bad = 'the fit placed %d de25_clkgate instance(s) (%s), the sources instantiate %d' % (
            len(ours), ', '.join(ours) or 'none', len(gates))
else:
    out.append('fitter: no %s (run after the fit)' % fit)
out = [x for i, x in enumerate(out) if x not in out[:i]]   # each fact once (the fitter repeats its tables)
open(dst, 'w').write('\n'.join(out) + '\n')
print('build.sh: %s:' % dst)
print('\n'.join('  ' + x for x in out[1:]))
if bad:
    sys.exit('build.sh: FATAL: clock-ip.py: %s' % bad)
