#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE10 text of the shared files. Rule A (stock DE10, no MISTER_LW* or MISTER_OCRAM*, is upstream d6324f2's
# token stream) is tb/offstate.sh's job. Rule B: the DE10+LW/OCRAM stream differs from the base (fcdd6ff) only by
# an entry in tb/de25/de10_same.allow, each a correctness fix or a guard, the same text on both boards, with a
# bench case that fails before and passes after, the normal path unchanged and an owner signoff. Every Verilog file
# this branch changed outside de25/, sys/de25/ and tb/, preprocessed with MISTER_DE25 undefined, is compared with the
# base by tb/offstate.sh's method (iverilog -E, its tokenizer; comments and whitespace aside) under every macro set
# built from the names either revision tests (less the LW_ names the file defines, its locals): none, each alone,
# all, and all but each. "no macro" must give the base's stream (no entry admits it); another set that differs
# passes as a delta only if an entry for the file lists a macro the set defines. An entry no differing set uses, or
# whose file is not in the diff, is stale and fails. The control: a file with MISTER_DE25 code preprocesses to a
# different stream with MISTER_DE25 than without (the DE25 edits are live), unless its edits are comments alone.
# A file the base does not have is compared with an empty one. Macros added since the base (FEATURES below) have no base
# text, so every set holds them undefined: a build that sets none of them must read the base's stream, and a NOTE names
# the files that test one. A macro the base never names, not listed there and not MISTER_DE25*, fails: a change cannot
# hide behind a new name. tb/de25/de10_same_faults.sh plants changes that must fail.
# usage: tb/de25/de10_same.sh [BASE]   (default fcdd6ff, the revision the DE25 work was cut from)
# env:   DE25_TB_OUT (default tb/out/de25; two runs at once need one each, they share scratch files); DE25_TB_IMAGE as tb/de25/top.sh, when the host has no iverilog
set -eu
cd "$(dirname "$0")/../.."
BASE=${1:-fcdd6ff}
O=${DE25_TB_OUT:-tb/out/de25}
B="$O/base-$BASE"
if [ -z "${DE25_TB_INNER:-}" ]; then
	files=$(git diff --name-only "$BASE" -- '*.v' '*.sv' '*.vh' ':!de25' ':!sys/de25' ':!tb')
	rm -rf "$B" && mkdir -p "$B"
	# the base's whole sys/ and the changed files it has: their `include "sys/..." resolve in the base tree
	old=$(for f in $files; do git cat-file -e "$BASE:$f" 2>/dev/null && echo "$f"; done || :)
	# shellcheck disable=SC2086
	git archive "$BASE" sys $old | tar -x -C "$B"
	echo "$files" > "$B/.files"
	if ! command -v iverilog >/dev/null; then
		[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/de10_same.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
		exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="$O" -v "$PWD:/w" -w /w \
			"$DE25_TB_IMAGE" sh tb/de25/de10_same.sh "$BASE"
	fi
fi
mkdir -p "$O"; printf '`define BUILD_DATE "000000"' > "$O/build_id.v"
exec python3 -I - "$B" "$O" <<'EOF'
import os, re, subprocess, sys
B, O = sys.argv[1], sys.argv[2]
files = open(os.path.join(B, '.files')).read().split()
TOK = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|`?[A-Za-z_$][\w$]*|\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|\S', re.S)
def tokens(text):
    return [t for t in TOK.findall(text) if not t.startswith('//') and not t.startswith('/*')]
# the tree as `include sees it, less the generated, git-ignored build_id.v a Quartus build leaves (O's is read)
def tree_noid():
    d = os.path.abspath(os.path.join(O, 'tree_noid'))
    os.makedirs(d, exist_ok=True)
    top = os.path.relpath(d).split(os.sep)[0]   # O's own top directory: no link loop
    for e in os.listdir('.'):
        if e not in ('build_id.v', top) and not os.path.lexists(os.path.join(d, e)):
            os.symlink(os.path.abspath(e), os.path.join(d, e))
    return d
TREE = None
def pp(path, defs, cwd):
    global TREE
    if cwd == '.':
        TREE = TREE or tree_noid(); cwd = TREE
    out = os.path.abspath(os.path.join(O, 'de10_same.pp'))
    r = subprocess.run(['iverilog', '-E', '-I', os.path.abspath(O), '-o', out] + ['-D' + d for d in defs] + [path],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, cwd=cwd)
    return (tokens(open(out, errors='replace').read()), '') if r.returncode == 0 else (None, r.stdout.strip())
checks = fails = deltas = 0
def fail(msg):
    global fails; fails += 1; print('FAIL ' + msg)
# the allowlist: file|macros|id|commit|signoff|reason, one per line; '#' lines and blank lines are skipped
ALLOW = 'tb/de25/de10_same.allow'
entries = []
for ln, line in enumerate(open(ALLOW).read().split('\n') if os.path.exists(ALLOW) else [], 1):
    if not line.strip() or line.lstrip().startswith('#'):
        continue
    p = [x.strip() for x in line.split('|', 5)]
    checks += 1
    if len(p) != 6 or not all(p[k] for k in (0, 1, 2, 3, 5)) or \
       not all(re.match(r'\w+$', m) for m in p[1].split()):
        fail('%s:%d: malformed entry (file|macros|id|commit|signoff|reason): %s' % (ALLOW, ln, line)); continue
    if not p[4]:
        fail('%s:%d: entry %s has no signoff' % (ALLOW, ln, p[2])); continue
    if p[3] == '-':
        print('NOTE %s: commit not recorded (%s)' % (p[2], p[0]))
    entries.append({'file': p[0], 'macros': set(p[1].split()), 'id': p[2], 'line': ln, 'used': 0})
if not os.path.exists(ALLOW):
    fail('%s: no allowlist' % ALLOW)
if not files:
    print('de10_same: no shared Verilog file differs from the base'); files = []
# the framework's macros added since the base, each a tier or option a build leaves unset by default
FEATURES = {'MISTER_LW_WORDS', 'MISTER_LW_KBM_CODES', 'MISTER_OCRAM_FIO_SELS', 'MISTER_OCRAM_DISK', 'MISTER_OCRAM_DISK_GAP',
            'MISTER_OCRAM_DISK_WGAP'}
known = set()
for d, _, fs in os.walk(B):
    for x in fs:
        known |= set(re.findall(r'\b\w+\b', open(os.path.join(d, x), errors='replace').read()))
checks += 1
if FEATURES & known:
    fail('FEATURES lists what the base already names: ' + ' '.join(sorted(FEATURES & known)))
for f in files:
    bpath = os.path.join(B, f)
    if not os.path.exists(bpath):
        os.makedirs(os.path.dirname(bpath), exist_ok=True); open(bpath, 'w').close()
        print('NOTE %s: not in the base, compared with an empty file' % f)
    cur, base = open(f).read(), open(bpath).read()
    names, local = set(), set()
    for text in (cur, base):
        names |= set(re.findall(r'`(?:ifdef|ifndef|elsif)\s+(\w+)', text))
        local |= set(re.findall(r'`define\s+(LW_\w*)', text))   # a framework file's own macros begin with LW_
    names.discard('MISTER_DE25')
    names -= local
    checks += 1
    new = sorted(n for n in names - known - FEATURES if not n.startswith('MISTER_DE25'))
    if new:
        fail('%s: tests a macro the base never names, not in FEATURES: %s' % (f, ' '.join(new)))
    if names & FEATURES:
        print('NOTE %s: held undefined, no base to compare: %s' % (f, ' '.join(sorted(names & FEATURES))))
    names = sorted(names - FEATURES)
    mine_e = [e for e in entries if e['file'] == f]
    for e in mine_e:
        for m in sorted(e['macros'] - set(names)):
            checks += 1; fail('%s:%d: entry %s lists %s, which %s does not test' % (ALLOW, e['line'], e['id'], m, f))
    sets = [('no macro', [])] + [(n, [n]) for n in names] + [('all', names)] + \
           [('all but ' + n, [m for m in names if m != n]) for n in names]
    bad = nd = 0
    for label, defs in sets:
        mine, e1 = pp(os.path.abspath(f), defs, '.')
        theirs, e2 = pp(os.path.abspath(os.path.join(B, f)), defs, B)
        checks += 1
        if mine is None or theirs is None:
            bad += 1; fail('%s [%s]: preprocessor error %s%s' % (f, label, e1, e2)); continue
        if mine != theirs:
            # Rule B: a set is admitted by an entry naming a macro it defines; "no macro" (Rule A's floor) never is
            hit = [e for e in mine_e if e['macros'] & set(defs)]
            if hit:
                for e in hit:
                    e['used'] += 1
                deltas += 1; nd += 1
                print('delta %s [%s]: allowlisted (%s)' % (f, label, ', '.join(sorted({e['id'] for e in hit}))))
                continue
            n = next((i for i in range(min(len(mine), len(theirs))) if mine[i] != theirs[i]), min(len(mine), len(theirs)))
            bad += 1
            fail('%s [%s]: token %d differs: ... %s ... base: ... %s ...' %
                 (f, label, n, ' '.join(mine[max(0, n - 6):n + 6]), ' '.join(theirs[max(0, n - 6):n + 6])))
    print('%s %s: the base\'s token stream under %d of %d macro sets (%s), %d allowlisted' %
          ('ok  ' if not bad else 'FAIL', f, len(sets) - bad - nd, len(sets), ' '.join(names), nd))
    # the control: the file against itself, with MISTER_DE25 and without (a Rule B delta cannot make it pass)
    comments = not bad and tokens(cur) == tokens(base) and cur != base
    if 'MISTER_DE25' not in tokens(cur):   # a comment naming it is not DE25 text
        print('ok   %s: %s' % (f, 'comments only' if comments else 'no MISTER_DE25 text (a Rule B delta only)'))
        continue
    a, e1 = pp(os.path.abspath(f), names + ['MISTER_DE25'], '.')
    b, e2 = pp(os.path.abspath(f), names, '.')
    checks += 1
    if a is None or b is None:
        fail('%s: preprocessor error in the MISTER_DE25 control %s%s' % (f, e1, e2))
    elif a != b:
        print('ok   %s: differs with MISTER_DE25' % f)
    elif comments:
        print('ok   %s: comments only, the base\'s token stream under %d macro sets and with MISTER_DE25' %
              (f, len(sets)))
    else:
        fail('%s: identical with MISTER_DE25 (the DE25 edits are not live)' % f)
for e in entries:
    checks += 1
    if e['file'] not in files:
        fail('%s:%d: stale entry %s: %s is not in the diff' % (ALLOW, e['line'], e['id'], e['file']))
    elif not e['used']:
        fail('%s:%d: stale entry %s: no differing set of %s lists its macros (%s)' %
             (ALLOW, e['line'], e['id'], e['file'], ' '.join(sorted(e['macros']))))
print('%s: de10_same %d checks, %d allowlisted deltas, %d failures (base %s)' %
      ('PASSED' if not fails else 'FAILED', checks, deltas, fails, os.path.basename(B)[5:]))
sys.exit(1 if fails else 0)
EOF
