# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's clock-IP list: the PLLs and clock IP this design adds, a hash-risk list (Altera's baseline
# places 2 PLLs of its own and no clock gate). By source: the IP files and the clock-gate and PLL instances in the
# build's files; after a fit: what the fitter placed (its PLL Usage Summary and every clock-gate cell).
# usage: python3 -I de25/tools/clock-ip.py DST FIT_REPORT QIP...
import os
import re
import sys

dst, fit, qips = sys.argv[1], sys.argv[2], sys.argv[3:]
out = ['# the PLLs and clock IP this design adds (hash-risk items: the baseline places 2 PLLs, no clock gate)']
srcs = []
FILE = re.compile(r'-name\s+(\w+)\s+\[file join \$::quartus\(qip_path\)\s+(\S+)\s*\]')
for q in qips:
    for line in open(q):
        m = FILE.search(line)
        if not m:
            continue
        path = os.path.normpath(os.path.join(os.path.dirname(q), m.group(2)))
        if m.group(1) in ('IP_FILE', 'QSYS_FILE'):
            out.append('ip file: %s' % path)
        elif m.group(1) in ('SYSTEMVERILOG_FILE', 'VERILOG_FILE'):
            srcs.append(path)
CLOCKISH = re.compile(r'(clkgate|clkmux|clkctrl|clk_gate|iopll|_pll$|^pll$|altera_pll|fpll)', re.I)
INST = re.compile(r'^\s*(\w+)\s*(#\s*\(.*?\)\s*)?(\w+)\s*\(', re.M | re.S)
KEYWORDS = {'module', 'if', 'for', 'case', 'always', 'assign', 'initial', 'function', 'task', 'begin', 'else'}
for f in srcs:
    if not os.path.exists(f):
        continue
    t = re.sub(r'//[^\n]*|/\*.*?\*/', '', open(f, errors='replace').read(), flags=re.S)
    for m in INST.finditer(t):
        if m.group(1) not in KEYWORDS and CLOCKISH.search(m.group(1)):
            out.append('instance: %s %s in %s' % (m.group(1), m.group(3), f))
if os.path.exists(fit):
    t = open(fit, errors='replace').read()
    m = re.search(r'^; Total PLLs\s*;\s*([^;]+);', t, re.M)
    out.append('fitter: Total PLLs %s' % (m.group(1).strip() if m else '(not reported)'))
    for m in re.finditer(r'^; (\S*\|(tennm_\w*pll\w*))\s', t, re.M):
        out.append('fitter: PLL %s' % m.group(1))
    for m in re.finditer(r'^;\s+-- IOPLL Reference Clock Frequency\s*;\s*([^;]+);', t, re.M):
        out.append('fitter:   reference %s' % m.group(1).strip())
    gates = sorted(set(m.group(1) for m in re.finditer(r'(\S*\|tennm_clk_gate\w*|\S*\|tennm_clkena\w*)', t)))
    out += ['fitter: clock gate %s' % g for g in gates]
else:
    out.append('fitter: no %s (run after the fit)' % fit)
out = [x for i, x in enumerate(out) if x not in out[:i]]   # each fact once (the fitter repeats its tables)
open(dst, 'w').write('\n'.join(out) + '\n')
print('build.sh: %s:' % dst)
print('\n'.join('  ' + x for x in out[1:]))
