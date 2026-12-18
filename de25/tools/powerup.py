# SPDX-License-Identifier: GPL-3.0-or-later
# de25/tools/build.sh's power-up report: every register whose initial or power-up value Quartus Prime Pro reports
# ignored, don't-care or not implemented (Warning 16754 and its relatives), from the reports named (build.sh: the
# synthesis report and the flow report), to one text file. A register listed must not depend on its value
# (CORRECTIONS-r2 C2); the one that does, de25/rtl/pll.sv's por, listed is a failure, and so is a report named that
# does not exist (no DST is written then, and an old one is removed), or none named.
# usage: python3 -I de25/tools/powerup.py DST REPORT...
import os
import re
import sys

if len(sys.argv) < 3:
    sys.exit('usage: powerup.py DST REPORT...')
dst, srcs = sys.argv[1], sys.argv[2:]
gone = [p for p in srcs if not os.path.isfile(p)]
if gone:
    if os.path.exists(dst):
        os.remove(dst)
    sys.exit('build.sh: FATAL: the power-up report needs %s (no such file)' % ', '.join(gone))
# the message text of 16754's relatives: a power-up level ignored or don't-care, an initial value or condition
# ignored or not implemented, a register's power-up changed by retiming or duplication
WORDS = re.compile(r"power[- ]?up|initial (value|condition)|don'?t[- ]care|not implemented", re.I)
IDS = {'16754'}
MSG = re.compile(r'\s*(Critical Warning|Warning|Info|Error) \((\d+)\):\s*(.*)')
# a report table about ignored power-up settings or initial values (not the settings table, which names options)
SECT = re.compile(r'; (.*(Power-Up|Initial Value|Initial Condition).*?) +;\s*$', re.I)
rows, seen = [], set()
for p in srcs:
    sect = None
    for line in open(p, errors='replace'):
        m = MSG.match(line)
        if m:
            sect = None
            if m.group(2) in IDS or WORDS.search(m.group(3)):
                k = (m.group(2), m.group(3).strip())
                if k not in seen:
                    seen.add(k)
                    rows.append('%s (%s): %s' % (m.group(1), k[0], k[1]))
            continue
        h = SECT.match(line)
        if h and not re.search(r'Setting|Option|Number of', h.group(1)) and line.count(';') == 2:
            sect = h.group(1).strip()
            continue
        if sect and line.startswith(';'):
            v = re.sub(r'\s*;\s*', ' ; ', line.strip().strip(';')).strip(' ;')
            if v and not re.match(r'(Register|Name|Node)\b', v) and (sect, v) not in seen:
                seen.add((sect, v))
                rows.append('[%s] %s' % (sect, v))
        elif sect and not line.strip():
            sect = None
with open(dst, 'w') as f:
    f.write("# registers whose initial or power-up value synthesis reports ignored, don't-care or not implemented\n")
    f.write('# sources: %s\n' % ' '.join(srcs))
    for r in rows:
        f.write(r + '\n')
print('build.sh: %s: %d lines%s' % (dst, len(rows), '' if not rows else
      ' (read them: a register listed here must not depend on its value, CORRECTIONS-r2 C2)'))
# the one register of ours that rests on its power-up value (de25/rtl/pll.sv's por, 4'hF: its clock has no edge
# before the release): listed here, the core's PLL may never leave reset or never be held, so the build stops
# named by its hierarchy (...|pll|por, ...|pll|por[3]) or by its own name beside its file ("por" ... pll.sv)
POR_HIER = re.compile(r'(^|[|\s"])pll\|por(\[|\b)')
POR_NAME = re.compile(r'(?<![\w|])por(\[\d+\])?(?![\w|])')
dep = [r for r in rows if POR_HIER.search(r) or (POR_NAME.search(r) and re.search(r'\bpll\.sv\b', r))]
if dep:
    print('build.sh: FATAL: the power-up value of de25/rtl/pll.sv por is not implemented:\n  ' + '\n  '.join(dep))
    sys.exit(1)
