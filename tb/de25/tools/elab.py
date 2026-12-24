# SPDX-License-Identifier: GPL-3.0-or-later
# elab.py TOOLS TABLE: de25/tools/elab_rules.py on each module of elab.txt alone, against the line above it
import os
import re
import sys
sys.path.insert(0, sys.argv[1])
import elab_rules
root, name = os.path.split(os.path.abspath(sys.argv[2]))
text = open(sys.argv[2]).read()
rd = elab_rules.Reader(root=root)
found = rd.file(name)
n = bad = 0
for m in re.finditer(r'^//! (\w+):([ \d]*)(?:(lint)([ \d?]*))?\n(.*?\nendmodule)', text, re.M | re.S):
    want = sorted((m.group(4) if m.group(3) else m.group(2)).split())
    a = text.count('\n', 0, m.start(5)) + 1
    b = a + m.group(5).count('\n')
    have = sorted(set('%d%s' % (x.kind, '?' if x.param else '') for x in found if a <= x.line <= b))
    n += 1
    if have != want:
        bad += 1
        print('%s: %s, the table has %s' % (m.group(1), have, want))
print(*rd.skipped, sep='\n')
print('%d modules, %d wrong' % (n, bad))
sys.exit(bad != 0 or bool(rd.skipped))
