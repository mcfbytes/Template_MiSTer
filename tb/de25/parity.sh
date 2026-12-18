#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The two tops' command decode, side by side: sys/sys_top.v (the DE10) and sys/de25/sys_top_de25.sv, each
# preprocessed by iverilog -E under a macro set, give per command byte its arm (if(cmd == N)), each case(cnt) word
# (index to its statement), the arm's other statements, any other cmd == N test, and the strobe reply
# (if(io_din[7:0] == N)); and per top the MISTER_* macros its source tests. A difference fails unless
# tb/de25/parity.allow lists it. Pairs: DE10 stock, MISTER_DISABLE_YC and MISTER_DISABLE_ALSA against the DE25 with
# MISTER_DE25_VIDEO; DE10 MISTER_DEBUG_NOHDMI against the DE25 without it (the DE25 sets add MISTER_DE25, MISTER_LW).
# usage: tb/de25/parity.sh
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE as tb/de25/top.sh, when the host has no iverilog
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}
if [ -z "${DE25_TB_INNER:-}" ] && ! command -v iverilog >/dev/null; then
	[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/parity.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
	exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="$O" -v "$PWD:/w" -w /w \
		"$DE25_TB_IMAGE" sh tb/de25/parity.sh
fi
mkdir -p "$O/parity"
exec python3 -I - "$O/parity" tb/de25/parity.allow <<'EOF'
import os, re, subprocess, sys
O, ALLOW = sys.argv[1], sys.argv[2]
DE10, DE25 = 'sys/sys_top.v', 'sys/de25/sys_top_de25.sv'
B25 = ['MISTER_DE25', 'MISTER_LW']
PAIRS = [('stock / VIDEO', [], B25 + ['MISTER_DE25_VIDEO']),
         ('MISTER_DISABLE_YC / VIDEO', ['MISTER_DISABLE_YC'], B25 + ['MISTER_DE25_VIDEO']),
         ('MISTER_DISABLE_ALSA / VIDEO', ['MISTER_DISABLE_ALSA'], B25 + ['MISTER_DE25_VIDEO']),
         ('MISTER_DEBUG_NOHDMI / no VIDEO', ['MISTER_DEBUG_NOHDMI'], B25)]
TOK = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|`?[A-Za-z_$][\w$]*|\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|'
                 r'<=|==|!=|>=|&&|\|\||<<|>>|\S', re.S)
fails = 0
def fail(msg):
    global fails
    fails += 1; print('FAIL ' + msg)
def tokens(text):
    return [t for t in TOK.findall(text) if not t.startswith('//') and not t.startswith('/*')]
def pp(path, defs):
    tag = '%s-%s' % (os.path.basename(path).split('.')[0], '-'.join(d.lower() for d in defs) or 'stock')
    out = os.path.join(O, tag + '.pp')
    r = subprocess.run(['iverilog', '-E', '-I', '.', '-I', 'sys/de25', '-o', out] + ['-D%s=1' % d for d in defs] +
                       [path], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if r.returncode != 0:
        print('FAIL %s [%s]: preprocessor error %s' % (path, ' '.join(defs), r.stdout.strip())); sys.exit(1)
    return tokens(re.sub(r'^[ \t]*`line\b[^\n]*', '', open(out, errors='replace').read(), flags=re.M))
def num(s):
    m = re.fullmatch(r"(\d*)'[sS]?([bodhBODH])([0-9a-fA-F_xXzZ]+)|(\d+)", s)
    if not m:
        return None
    if m.group(4):
        return int(m.group(4))
    try:
        return int(m.group(3).replace('_', ''), {'b': 2, 'o': 8, 'd': 10, 'h': 16}[m.group(2).lower()])
    except ValueError:
        return None
def close(t, i, op, cl):                      # t[i] == op: the index after its matching cl
    d = 0
    for j in range(i, len(t)):
        d += (t[j] == op) - (t[j] == cl)
        if d == 0:
            return j + 1
    raise SystemExit('FAIL unbalanced %s at token %d' % (op, i))
def stmt(t, i):                               # the index after the statement that starts at t[i]
    if t[i] == 'begin':
        return close(t, i, 'begin', 'end')
    if t[i] in ('case', 'casez', 'casex'):
        d = 0
        for j in range(i, len(t)):
            d += (t[j] in ('case', 'casez', 'casex')) - (t[j] == 'endcase')
            if d == 0:
                return j + 1
    if t[i] == 'if':
        j = stmt(t, close(t, i + 1, '(', ')'))
        return stmt(t, j + 1) if j < len(t) and t[j] == 'else' else j
    d = 0
    for j in range(i, len(t)):
        d += (t[j] in '([{') - (t[j] in ')]}')
        if t[j] == ';' and d == 0:
            return j + 1
    raise SystemExit('FAIL no ; after token %d' % i)
def inner(t):                                 # a begin ... end block's statements
    return t[1:-1] if t and t[0] == 'begin' and t[-1] == 'end' else t
def words(b):                                 # an arm's case(cnt...) items, and its other statements
    w, rest, i = {}, [], 0
    while i < len(b):
        if b[i] in ('case', 'casez', 'casex') and b[i + 1:i + 3] == ['(', 'cnt']:
            end = stmt(b, i)
            j = close(b, i + 1, '(', ')')
            while b[j] != 'endcase':
                k = j
                d = 0
                while not (b[k] == ':' and d == 0):
                    d += (b[k] in '([{') - (b[k] in ')]}'); k += 1
                label = ','.join(str(num(x)) if num(x) is not None else x for x in b[j:k] if x != ',')
                e = stmt(b, k + 1)
                text = ' '.join(inner(b[k + 1:e]))
                w[label] = w[label] + ' | ' + text if label in w else text
                j = e
            rest.append('<case>'); i = end
        else:
            rest.append(b[i]); i += 1
    return w, ' '.join(rest)
def extract(t):
    arms, refs, replies, head = {}, {}, {}, set()
    for i in range(len(t) - 10):
        if t[i:i + 3] == ['if', '(', 'cmd'] and t[i + 3] == '==' and num(t[i + 4]) is not None and t[i + 5] == ')':
            c = num(t[i + 4]); head.add(i + 2)
            w, body = words(inner(t[i + 6:stmt(t, i + 6)]))
            if c in arms:
                for k, v in w.items():
                    arms[c][0][k] = arms[c][0][k] + ' | ' + v if k in arms[c][0] else v
                arms[c] = (arms[c][0], arms[c][1] + ' | ' + body)
            else:
                arms[c] = (w, body)
        if t[i:i + 9] == ['if', '(', 'io_din', '[', '7', ':', '0', ']', '=='] and num(t[i + 9]) is not None \
           and t[i + 10] == ')':
            c = num(t[i + 9])
            text = ' '.join(inner(t[i + 11:stmt(t, i + 11)]))
            replies[c] = replies[c] + ' | ' + text if c in replies else text
    for i in range(len(t) - 2):              # any other cmd == N: the if statement it sits in
        if t[i] == 'cmd' and t[i + 1] == '==' and num(t[i + 2]) is not None and i not in head:
            p = max((j for j in range(max(0, i - 64), i) if t[j] == 'if' and close(t, j + 1, '(', ')') > i),
                    default=None)
            c = num(t[i + 2]); text = ' '.join(t[p:stmt(t, p)] if p is not None else t[i:i + 3])
            refs[c] = refs[c] + ' | ' + text if c in refs else text
    return arms, refs, replies
def macros(path):
    return set(re.findall(r'`(?:ifdef|ifndef|elsif)\s+(MISTER_\w+)', open(path).read()))

allow, used = [], set()
for n, line in enumerate(open(ALLOW), 1):
    line = line.strip()
    if not line or line.startswith('#'):
        continue
    f = line.split('|', 3)
    if len(f) != 4 or not f[3].strip() or f[2] not in ('arm-absent', 'word', 'word-absent', 'body', 'ref', 'reply',
                                                       'macro', 'same'):
        fail('%s:%d: not cmd|word|kind|reason with a known kind: %s' % (ALLOW, n, line)); continue
    if (f[0] == '-') != (f[2] == 'macro') or (f[0] != '-' and not re.fullmatch(r'0[xX][0-9A-Fa-f]{1,2}', f[0])):
        fail('%s:%d: cmd is 0xNN, or - on a macro line alone: %s' % (ALLOW, n, line)); continue
    f[0] = f[0] if f[0] == '-' else '0x%02X' % int(f[0], 16)   # one spelling, as allowed() writes it
    allow.append((f[0], f[1], f[2], f[3].strip()))
def allowed(c, w, kind):
    cs = '0x%02X' % c if isinstance(c, int) else c
    for e in allow:
        if e[0] == cs and e[2] == kind and e[1] in ('*', w):
            used.add(e); return e[3]
    return None
def show(x):
    return '(none)' if x is None else "'%s'" % (x if len(x) < 160 else x[:157] + '...')
def diff(label, c, w, kind, a, b):
    r = allowed(c, w, kind)
    where = '[%s] 0x%02X %s%s' % (label, c, kind, '' if w == '-' else ' ' + w)
    if r:
        print('ok   %s: allowed (%s)' % (where, r))
    else:
        fail('%s: DE10 %s, DE25 %s' % (where, show(a), show(b)))

for label, d10, d25 in PAIRS:
    a_arms, a_refs, a_rep = extract(pp(DE10, d10))
    b_arms, b_refs, b_rep = extract(pp(DE25, d25))
    if not a_arms or not a_rep or not b_arms or not b_rep:
        fail('[%s]: no command arms or replies found (DE10 %d/%d, DE25 %d/%d): the extraction is broken' %
             (label, len(a_arms), len(a_rep), len(b_arms), len(b_rep))); continue
    for c in sorted(set(a_arms) | set(b_arms)):
        if (c in a_arms) != (c in b_arms):
            diff(label, c, '*', 'arm-absent', 'arm' if c in a_arms else None, 'arm' if c in b_arms else None)
            continue
        (aw, ab), (bw, bb) = a_arms[c], b_arms[c]
        for w in sorted(set(aw) | set(bw), key=lambda x: (len(x), x)):
            if w not in aw or w not in bw:
                diff(label, c, w, 'word-absent', aw.get(w), bw.get(w))
            elif aw[w] != bw[w]:
                diff(label, c, w, 'word', aw[w], bw[w])
        if ab != bb:
            diff(label, c, '-', 'body', ab, bb)
    for c in sorted(set(a_refs) | set(b_refs)):
        if a_refs.get(c) != b_refs.get(c):
            diff(label, c, '-', 'ref', a_refs.get(c), b_refs.get(c))
    for c in sorted(set(a_rep) | set(b_rep)):
        if a_rep.get(c) != b_rep.get(c):
            diff(label, c, '-', 'reply', a_rep.get(c), b_rep.get(c))
    for e in allow:                           # "same": the arm is on both tops, every word and statement equal
        if e[2] == 'same':
            c = int(e[0], 16)
            if c not in a_arms or c not in b_arms or a_arms[c] != b_arms[c]:
                fail('[%s] %s same: the allowlist has it identical on both tops, and it is not' % (label, e[0]))
            else:
                used.add(e); print('ok   [%s] %s: identical on both tops (%s)' % (label, e[0], e[3]))
    print('ok   [%s]: DE10 %d arms %d replies, DE25 %d arms %d replies' %
          (label, len(a_arms), len(a_rep), len(b_arms), len(b_rep)))
m10, m25 = macros(DE10), macros(DE25)
for m in sorted(m10 ^ m25):
    r = allowed('-', m, 'macro')
    if r:
        print('ok   macro %s (%s only): allowed (%s)' % (m, 'DE10' if m in m10 else 'DE25', r))
    else:
        fail('macro %s: tested by %s only' % (m, 'sys/sys_top.v' if m in m10 else 'sys/de25/sys_top_de25.sv'))
for e in allow:
    if e not in used:
        print('note %s: unused allowlist entry (no such difference now): %s' % (ALLOW, '|'.join(e[:3])))
print('%s: parity, %d failures' % ('PASSED' if not fails else 'FAILED', fails))
sys.exit(1 if fails else 0)
EOF
