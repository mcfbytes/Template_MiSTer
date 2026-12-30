#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE25 top level's static checks (no simulator; DE10's checker is tb/static.sh): read from the sources under each
# macro set the benches build (plain, video, OCRAM, DDRAM2, DDRAM2 with _CPU and _FB, LP4B_PROBE, DUAL_SDRAM, UART, the lanes together, UP).
#   1  pins: every bit of every de25_top fabric port has one set_location_assignment in de25/de25_pins.tcl (and
#      de25/de25_lp4b_pins.tcl where de25_top has the LPDDR4B ports, DE25_LP4B_PINS; de25/de25_sdram2_pins.tcl with
#      the SDRAM2 ports), every assignment there names
#      a port bit, and no pin takes two; the EMIF ports (emif_hps_*) against de25/baseline_hps.tcl when
#      fetch-baseline.sh has written it (the HPS's own I/O, hps_*, is placed by the HPS IP and in no assignment)
#   2  connections: the sys_top_de25 instance in de25_top connects every port of sys_top_de25 once, each to an
#      expression of the port's width (de25_top's declarations; sized literals, selects, concatenations, ~ | & ^)
#   3  mutants: each line of tb/de25/top_faults.txt and tb/de25/faults.txt changes its file (arm F's first check,
#      here without a build, so a source edit that strands a mutant shows at once)
# usage: tb/de25/static.sh   (python3 and sed on the host)
set -eu
cd "$(dirname "$0")/../.."
python3 -I - <<'PYEOF'
import os, re, subprocess, sys

fails = 0
checks = 0
def check(ok, msg):
    global fails, checks
    checks += 1
    if not ok:
        fails += 1
        print('FAIL ' + msg)
    return ok

def nocomment(s):
    s = re.sub(r'/\*.*?\*/', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), s, flags=re.S)
    return re.sub(r'//[^\n]*', '', s)

def pre(src, defs):
    # the `ifdef/`ifndef/`elsif/`else/`endif lines against defs, and the file's own `define/`undef where live
    defs, out, stack, live = set(defs), [], [], True   # stack: (this branch live, some branch taken, parent live)
    for l in src.split('\n'):
        m = re.match(r'\s*`(ifdef|ifndef|elsif|else|endif|define|undef)\b\s*(\w*)', l)
        if not m:
            out.append(l if live else '')
            continue
        k, name = m.groups()
        if k == 'define':
            if live: defs.add(name)
        elif k == 'undef':
            if live: defs.discard(name)
        elif k in ('ifdef', 'ifndef'):
            c = (name in defs) == (k == 'ifdef')
            stack.append((live and c, c, live)); live = live and c
        elif k == 'elsif':
            a, taken, par = stack.pop(); c = (not taken) and name in defs
            stack.append((par and c, taken or c, par)); live = par and c
        elif k == 'else':
            a, taken, par = stack.pop(); stack.append((par and not taken, True, par)); live = par and not taken
        else:
            a, taken, par = stack.pop(); live = par
        out.append('')
    if stack: sys.exit('static.sh: unbalanced `ifdef')
    return '\n'.join(out), defs

def close(s, i):
    # s[i] is an opening bracket: the index of its match
    depth = 0
    for j in range(i, len(s)):
        if s[j] in '([{': depth += 1
        elif s[j] in ')]}':
            depth -= 1
            if depth == 0: return j
    sys.exit('static.sh: unbalanced bracket at %d' % i)

def split_top(s, sep=','):
    parts, depth, cur = [], 0, ''
    for ch in s:
        if ch in '([{': depth += 1
        elif ch in ')]}': depth -= 1
        if ch == sep and depth == 0:
            parts.append(cur); cur = ''
        else:
            cur += ch
    parts.append(cur)
    return parts

def rng(r):
    # '[a:b]' with numbers: the width; None when not numeric
    m = re.match(r'\[\s*(\d+)\s*:\s*(\d+)\s*\]$', r.strip())
    return abs(int(m.group(1)) - int(m.group(2))) + 1 if m else None

DECL = re.compile(r'^\s*(input|output|inout)?\s*(wire|reg|logic)?\s*(signed\s+)?(\[[^\]]*\])?\s*([A-Za-z_]\w*)\s*$')
def ports(text, module):
    # the ANSI port list of module: [(name, width or None, [msb, lsb] or None)]
    m = re.search(r'\bmodule\s+%s\b' % module, text)
    i = m.end()
    while text[i].isspace(): i += 1
    if text[i] == '#':
        i = text.index('(', i); i = close(text, i) + 1
    i = text.index('(', i)
    j = close(text, i)
    res, width, bits = [], 1, None
    for item in split_top(text[i + 1:j]):
        item = re.sub(r'`\w+(\([^)]*\))?', '', item).strip()
        if not item: continue
        d = DECL.match(item)
        if not d: sys.exit('static.sh: cannot read port "%s" of %s' % (item, module))
        if d.group(1):   # a new direction: its own range; a bare name takes the previous one
            width, bits = 1, None
            if d.group(4):
                width = rng(d.group(4))
                n = re.match(r'\[\s*(\d+)\s*:\s*(\d+)\s*\]', d.group(4))
                bits = (int(n.group(1)), int(n.group(2))) if n else None
        res.append((d.group(5), width, bits))
    return res, j

def decls(body):
    # the module body's wire/reg/logic declarations: name -> width
    tab = {}
    for m in re.finditer(r'\b(?:wire|reg|logic)\b([^;]*);', body):
        t = re.sub(r'`\w+(\([^)]*\))?', '', m.group(1)).strip()
        t = re.sub(r'^signed\b', '', t).strip()
        w = 1
        r = re.match(r'(\[[^\]]*\])\s*', t)
        if r:
            w = rng(r.group(1)); t = t[r.end():]
        for item in split_top(t):
            n = re.match(r'\s*([A-Za-z_]\w*)', item)
            if n and n.group(1) not in tab: tab[n.group(1)] = w
    return tab

def width(e, tab):
    e = e.strip()
    while e.startswith('(') and close(e, 0) == len(e) - 1: e = e[1:-1].strip()
    if not e: return None
    flat, depth = '', 0   # the expression with every bracketed part blanked: depth-0 operators only
    for ch in e:
        if ch in '([{': depth += 1
        flat += ch if depth == 0 else ' '
        if ch in ')]}': depth -= 1
    if '?' in flat: return None
    if re.search(r'\|\||&&|==|!=|<|>', flat): return 1
    for op in '|^&+-':
        cut = [i for i, ch in enumerate(flat) if ch == op and i > 0 and flat[:i].strip()
               and flat[:i].rstrip()[-1] not in '~!|^&+-']
        if cut:
            parts, k = [], 0
            for i in cut:
                parts.append(e[k:i]); k = i + 1
            parts.append(e[k:])
            ws = [width(p, tab) for p in parts]
            return None if None in ws else max(ws)
    if e[0] == '~': return width(e[1:], tab)
    if e[0] == '!' or e[0] in '|&^': return 1
    m = re.match(r"(\d+)\s*'[sS]?[bBoOdDhH][0-9a-fA-FxXzZ_?]+$", e)
    if m: return int(m.group(1))
    if e[0] == '{':
        inner = e[1:close(e, 0)].strip()
        r = re.match(r'(\d+)\s*\{(.*)\}$', inner, re.S)
        if r:
            w = width(r.group(2), tab); return None if w is None else int(r.group(1)) * w
        ws = [width(p, tab) for p in split_top(inner)]
        return None if None in ws else sum(ws)
    m = re.match(r'([A-Za-z_]\w*)\s*(\[(.*)\])?$', e, re.S)
    if not m: return None
    if not m.group(2): return tab.get(m.group(1))
    sel = m.group(3)
    r = re.match(r'\s*(\d+)\s*:\s*(\d+)\s*$', sel)
    if r: return abs(int(r.group(1)) - int(r.group(2))) + 1
    r = re.match(r'.*[+-]:\s*(\d+)\s*$', sel)
    if r: return int(r.group(1))
    return 1 if ':' not in sel else None

def pins(path):
    # set_location_assignment targets of a tcl file: [(pin, target)]
    res = []
    for l in open(path, encoding='utf-8', errors='replace'):
        m = re.match(r'\s*set_location_assignment\s+(\S+)\s+-to\s+(\S+)', l)
        if m: res.append((m.group(1), m.group(2).strip('"{}')))
    return res

BASE = {'MISTER_DE25', 'MISTER_LW', 'MISTER_LW_PAD', 'MISTER_LW_EVT'}
VIDEO = BASE | {'MISTER_DE25_VIDEO', 'MISTER_DE25_SI5332'}
CFGS = [('plain', BASE), ('video', VIDEO),
        ('genlock', VIDEO | {'MISTER_DE25_GENLOCK'}),
        ('ocram', VIDEO | {'MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_POLL', 'MISTER_OCRAM_SECTOR_SLOT',
                           'MISTER_OCRAM_FIO', 'MISTER_OCRAM_UIO'}),
        ('ddram2', VIDEO | {'MISTER_DE25_DDRAM2'}),
        ('ddram2cpufb', VIDEO | {'MISTER_DE25_DDRAM2', 'MISTER_DE25_DDRAM2_CPU', 'MISTER_DE25_DDRAM2_FB'}),
        ('ddrll', VIDEO | {'MISTER_DE25_DDRAM_LL', 'MISTER_DE25_DDRAM2', 'MISTER_DE25_DDRAM2_LL',
                           'MISTER_DE25_DDRAM2_FAST', 'MISTER_DE25_DDRAM2_AP'}),
        ('lp4bprobe', VIDEO | {'MISTER_DE25_LP4B_PROBE'}),
        ('dual', VIDEO | {'MISTER_DUAL_SDRAM'}),
        ('uart', VIDEO | {'MISTER_DE25_UART'}),
        ('lanes', VIDEO | {'MISTER_DE25_UART', 'MISTER_DE25_RATES', 'MISTER_DUAL_SDRAM', 'MISTER_DE25_DDRAM2',
                           'MISTER_OCRAM', 'MISTER_OCRAM_OSD', 'MISTER_OCRAM_FIO', 'MISTER_OCRAM_UIO', 'MISTER_OCRAM_DISK'}),
        ('up', VIDEO | {'MISTER_DE25_UP'})]
TOP, SYS = 'de25/de25_top.sv', 'sys/de25/sys_top_de25.sv'
FAB, LP4B, HPS = 'de25/de25_pins.tcl', 'de25/de25_lp4b_pins.tcl', 'de25/baseline_hps.tcl'
S2 = 'de25/de25_sdram2_pins.tcl'
top_src = nocomment(open(TOP, encoding='utf-8', errors='replace').read())
sys_src = nocomment(open(SYS, encoding='utf-8', errors='replace').read())
if not os.path.exists(HPS):
    print('note: no %s (de25/tools/fetch-baseline.sh writes it): the emif_hps_* pins are not checked' % HPS)

for cfg, defs in CFGS:
    t, _ = pre(top_src, defs)
    s, _ = pre(sys_src, defs)
    # 1. the pins
    tp, end = ports(t, 'de25_top')
    want = {}   # a port bit -> its port, for every pin-assigned port
    # de25_top `undef's DE25_LP4B_PINS at its end, so the LPDDR4B ports themselves say whether that file applies
    lp4b = any(n.startswith('LPDDR4B_') for n, w, b in tp)
    files = [FAB] + ([LP4B] if lp4b else []) + ([S2] if any(n.startswith('SDRAM2_') for n, w, b in tp) else []) + ([HPS] if os.path.exists(HPS) else [])
    for name, w, b in tp:
        if name.startswith('hps_'): continue                                  # the HPS IP places these
        if name.startswith('emif_hps_') and not os.path.exists(HPS): continue
        check(w is not None, '%s: de25_top port %s has no numeric width' % (cfg, name))
        if b is None: want[name] = name
        else:
            for k in range(min(b), max(b) + 1): want['%s[%d]' % (name, k)] = name
    got, where = {}, {}
    for f in files:
        for pin, tgt in pins(f):
            check(tgt not in got, '%s: %s is assigned twice (%s, %s)' % (cfg, tgt, got.get(tgt), pin))
            check(pin not in where, '%s: %s carries two ports (%s, %s)' % (cfg, pin, where.get(pin), tgt))
            got[tgt] = pin; where[pin] = tgt
            check(tgt in want, '%s: %s assigns %s to %s, which is no de25_top port bit' % (cfg, f, pin, tgt))
    for bit in sorted(want):
        check(bit in got, '%s: de25_top port bit %s has no pin in %s' % (cfg, bit, ' '.join(files)))
    # 2. the sys_top_de25 instance
    sp, _ = ports(s, 'sys_top_de25')
    pw = dict((n, w) for n, w, b in sp)
    tab = dict((n, w) for n, w, b in tp)
    body = t[end + 1:]
    for k, v in decls(body).items(): tab.setdefault(k, v)
    m = re.search(r'\bsys_top_de25\b', body)
    if not check(m is not None, '%s: no sys_top_de25 instance in de25_top' % cfg): continue
    i = m.end()
    while body[i].isspace(): i += 1
    if body[i] == '#': i = close(body, body.index('(', i)) + 1
    i = body.index('(', i)
    conn, seen = body[i + 1:close(body, i)], set()
    for c in split_top(conn):
        c = c.strip()
        if not c: continue
        n = re.match(r'\.([A-Za-z_]\w*)\s*\(', c)
        if not check(n is not None and close(c, n.end() - 1) == len(c) - 1, '%s: cannot read connection "%s"' % (cfg, c)):
            continue
        p, e = n.group(1), c[n.end():-1]
        check(p not in seen, '%s: sys_top_de25 port %s connected twice' % (cfg, p))
        seen.add(p)
        if not check(p in pw, '%s: de25_top connects %s, which is no sys_top_de25 port' % (cfg, p)): continue
        we = width(e, tab)
        if check(we is not None, '%s: .%s(%s): cannot size the expression' % (cfg, p, e.strip())):
            check(we == pw[p], '%s: .%s(%s) is %d bits, the port %s' % (cfg, p, e.strip(), we, pw[p]))
    for p in pw:
        check(p in seen, '%s: sys_top_de25 port %s is not connected' % (cfg, p))
    print('read %s: %d de25_top ports, %d pinned bits; %d sys_top_de25 ports, %d connections' %
          (cfg, len(tp), len(want), len(pw), len(seen)))

# 3. the mutants still apply
for lst, root in (('tb/de25/top_faults.txt', ''), ('tb/de25/faults.txt', 'sys/')):
    n = 0
    for l in open(lst, encoding='utf-8'):
        l = l.rstrip('\n')
        if not l or l.startswith('#'): continue
        name, run, f, scr = l.split('|', 3)
        src = open(root + f, 'rb').read()
        r = subprocess.run(['sed', '-e', scr, root + f], capture_output=True)
        check(r.returncode == 0 and r.stdout != src, '%s: mutant %s does not change %s%s' % (lst, name, root, f))
        n += 1
    print('read %s: %d mutants' % (lst, n))

print('%s tb/de25/static.sh: %d checks, %d failures' % ('PASS' if not fails else 'FAIL', checks, fails))
sys.exit(1 if fails else 0)
PYEOF
