#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Checks the DE25-Nano build's sources for the Agilex 5 / Quartus Prime Pro traps (de25/README.md, "Traps") and its
# pins for their I/O banks. No Quartus needed; python3 only.
#
# usage: de25/tools/lint-a5.sh [--strict] [--allow-missing] [--pin-report FILE] [--manual FILE]
#   --strict         a finding in a shared sys/ file or in the core is an error too (by default it is listed)
#   --allow-missing  a listed file that does not exist yet is listed, not an error (before a unit is merged)
#   --pin-report F   a Quartus .pin report to read the banks from (default: output_files/<rev>.pin if present,
#                    else de25/de25_banks.txt)
#   --manual F       the board manual as text: each assigned pin's line in it is printed beside the pin
#
# The file list is the build's: every SYSTEMVERILOG_FILE, VERILOG_FILE and SOURCE_FILE of de25/de25.qip and
# de25/files_de25.qip. Ours = de25/ and sys/de25/; shared = the rest of sys/; core = everything else.
# Errors (exit 1): in OUR files, (1) a register, integer or logic declared with an initial value inside an always
# or initial block (Agilex 5 ignores it, Warning 16754), (3) an array written under two or more clocks (a dual-clock
# true-dual-port RAM: Agilex 5 has none); in ANY file, (2) a Cyclone V or legacy atom or megafunction (altsyncram,
# altddio_*, cyclonev_*, altpll, altera_pll ...); and (B) a pin of de25/de25_pins.tcl in an HPS or EMIF bank, or a
# pin whose bank is unknown. Listed, not errors: (1) and (3) in shared and core files, and (4) every NON-ZERO
# declaration initial value in the shared sys/ files (the values a register would lose if Agilex 5 did not keep it).
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
command -v python3 >/dev/null || { echo "lint-a5.sh: python3 not on PATH" >&2; exit 1; }
exec python3 -I - "$root" "$@" <<'PYEOF'
import os, re, sys

root = sys.argv[1]
args = sys.argv[2:]
strict = allow_missing = False
pin_report = manual = None
while args:
    a = args.pop(0)
    if a == '--strict': strict = True
    elif a == '--allow-missing': allow_missing = True
    elif a == '--pin-report': pin_report = args.pop(0)
    elif a == '--manual': manual = args.pop(0)
    else: sys.exit('lint-a5.sh: unknown argument ' + a)

errors, notes = [], []
def err(m): errors.append(m)
def note(m): notes.append(m)

# ---- the file list
files = []
for qip in ('de25/de25.qip', 'de25/files_de25.qip'):
    d = os.path.dirname(qip)
    for l in open(os.path.join(root, qip)):
        m = re.match(r'\s*set_global_assignment\s+-name\s+(SYSTEMVERILOG_FILE|VERILOG_FILE|SOURCE_FILE)\s+'
                     r'\[file join \$::quartus\(qip_path\)\s+(\S+)\s*\]', l)
        if m:
            files.append(os.path.normpath(os.path.join(d, m.group(2))))
def kind(f):
    if f.startswith(('de25/', 'sys/de25/')): return 'ours'
    if f.startswith('sys/'): return 'shared'
    return 'core'

def strip(src):
    src = re.sub(r'/\*.*?\*/', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), src, flags=re.S)
    src = re.sub(r'//[^\n]*', '', src)
    src = re.sub(r'\(\*(?!\s*\))[^\n]*?\*\)', ' ', src)     # attributes, never @(*)
    src = re.sub(r'(?m)^[ \t]*`.*$', '', src)       # preprocessor lines: every branch is linted
    return re.sub(r'"(\\.|[^"\\\n])*"', '""', src)

ATOMS = re.compile(r'\b(altsyncram|altdpram|altddio_\w+|cyclonev_\w+|altpll|altera_pll|altlvds_\w+|altiobuf_\w+|'
                   r'altshift_taps|altclkctrl|stratixv_\w+|arriav_\w+)\b')
LEGACY = re.compile(r'\b(lcell|carry_sum|cascade|soft|opndrn|exp)\s+\w+\s*\(')
DECL = re.compile(r'^\s*(reg|integer|logic|bit|int|byte|shortint|longint)\b')
TOK = re.compile(r'\b(always\w*|initial|begin|end|fork|join\w*|function|endfunction|task|endtask|module|endmodule)\b|;')
CLK = re.compile(r'always\w*\s*@\s*\(\s*(posedge|negedge)\s+(\w+)')

def stmts(text):
    # the statements, with begin/end/fork/join as their own items, each with the line it starts on
    nl = [i for i, c in enumerate(text) if c == '\n']
    import bisect
    lineof = lambda pos: bisect.bisect_left(nl, pos) + 1
    out, pos = [], 0
    for m in re.finditer(r';|\b(begin|end|fork|join\w*)\b', text):
        chunk = text[pos:m.start()]
        if m.group(0) == ';':
            chunk += ';'
            if chunk.strip():
                out.append((lineof(pos + len(chunk) - len(chunk.lstrip())), chunk))
        else:
            if chunk.strip():
                out.append((lineof(pos + len(chunk) - len(chunk.lstrip())), chunk))
            out.append((lineof(m.start()), m.group(0)))
        pos = m.end()
    if text[pos:].strip():
        out.append((lineof(pos), text[pos:]))
    return out

def scan(f):
    path = os.path.join(root, f)
    if not os.path.exists(path):
        (note if allow_missing else err)('%s: MISSING (listed in the build, not in the tree)' % f)
        return
    k = kind(f)
    text = strip(open(path, errors='replace').read())
    # (2) atoms, in every file
    for n, l in enumerate(text.split('\n'), 1):
        m = ATOMS.search(l)
        if m: err('%s:%d: (2) %s: a Cyclone V or legacy atom/megafunction' % (f, n, m.group(1)))
        m = LEGACY.search(l)
        if m: (err if k == 'ours' else note)('%s:%d: (2) %s: a legacy primitive; check Quartus Prime Pro accepts it' % (
            f, n, m.group(1)))
    # walk the statements: process blocks, their depth, their clock
    depth, inproc, proc_clk, pending = 0, False, None, False
    writes = {}       # array -> set of clocks
    arrays = set()
    for ln, s in stmts(text):
        st = s.strip()
        if not st: continue
        mA = re.search(r'\b(always\w*|initial)\b', st)
        if not inproc and mA:
            m = CLK.search(st)
            proc_clk = m.group(2) if m else None
            pending, inproc, depth = True, True, 0
            body = st[mA.end():]
            # a single-statement block ends at its ';'
            if st.endswith(';'):
                for a in re.findall(r'\b(\w+)\s*\[[^\]]*\]\s*(?:\[[^\]]*\]\s*)?<?=', body):
                    if a in arrays and proc_clk: writes.setdefault(a, set()).add(proc_clk)
                inproc = pending = False
            continue
        if inproc:
            if st in ('begin', 'fork'):
                depth += 1; pending = False; continue
            if st == 'end' or st.startswith('join'):
                depth -= 1
                if depth <= 0: inproc = False
                continue
            if DECL.match(st) and re.search(r'[^=!<>]=[^=]', st):
                msg = '%s:%d: (1) declared with an initial value inside an always/initial block: %s' % (
                    f, ln, ' '.join(st.split())[:90])
                (err if (k == 'ours' or strict) else note)(msg)
            if proc_clk:
                for a in re.findall(r'\b(\w+)\s*\[[^\]]*\]\s*(?:\[[^\]]*\]\s*)?<=', st):
                    if a in arrays: writes.setdefault(a, set()).add(proc_clk)
            if pending and depth == 0 and st.endswith(';'):
                inproc = pending = False
            continue
        # module scope
        m = re.match(r'^\s*(reg|logic|bit)\b\s*(?:signed\s*)?(\[[^\]]*\]\s*)?(.*)$', st, re.S)
        if m:
            for decl in re.split(r',(?![^\[]*\])', m.group(3).rstrip(';')):
                dm = re.match(r'\s*(\w+)\s*((?:\[[^\]]*\]\s*)+)?\s*(?:=\s*(.+))?$', decl, re.S)
                if not dm: continue
                name, dims, init = dm.group(1), dm.group(2), dm.group(3)
                if dims: arrays.add(name)
                if init is not None and k == 'shared':
                    v = ' '.join(init.split())
                    zero = re.fullmatch(r"(\d+)?'?[sS]?[bBdDhHoO]?0+|'0|\{\s*\w*\s*\{\s*1'b0\s*\}\s*\}|0", v)
                    if not zero:
                        note('%s:%d: (4) non-zero initial value: %s = %s' % (f, ln, name, v))
    # (3) arrays written under two clocks
    for a, clks in sorted(writes.items()):
        if len(clks) > 1:
            msg = '%s: (3) array %s is written under %d clocks (%s): a dual-clock true-dual-port RAM' % (
                f, a, len(clks), ', '.join(sorted(clks)))
            (err if (k == 'ours' or strict) else note)(msg)

for f in files:
    scan(f)

# ---- (B) the bank check
pins = {}
stds = {}
for l in open(os.path.join(root, 'de25/de25_pins.tcl')):
    m = re.match(r'\s*set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', l)
    if m: pins[m.group(2)] = m.group(1)
    m = re.match(r'\s*set_instance_assignment\s+-name\s+IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)', l)
    if m: stds[m.group(2)] = m.group(1)
def std_of(port):
    if port in stds: return stds[port]
    base = re.sub(r'\[\d+\]$', '[*]', port)
    return stds.get(base, '?')

bank, vcc, forbidden, src = {}, {}, set(), None
cands = [pin_report] if pin_report else []
rev_pin = os.path.join(root, 'output_files', 'Template_DE25.pin')
if not pin_report and os.path.exists(rev_pin): cands.append(rev_pin)
for c in cands:
    for l in open(c, errors='replace'):
        p = [x.strip() for x in l.split(' : ')]
        if len(p) >= 6 and p[1]:
            bank[p[1]] = p[5]; vcc[p[1]] = p[4]
            if re.match(r'(hps_|emif_hps_)', p[0]): forbidden.add(p[5])
    src = os.path.relpath(c, root) if c.startswith(root) else c
    break
if src is None:
    src = 'de25/de25_banks.txt'
    for l in open(os.path.join(root, src)):
        l = l.split('#')[0].split()
        if not l: continue
        if l[0] == 'hps-emif-banks': forbidden.update(l[1:])
        else: bank[l[0]] = l[1]; vcc[l[0]] = l[2] if len(l) > 2 else '?'
if not forbidden:
    err('(B) %s names no HPS or EMIF bank' % src)

# the baseline's own assignment of the same pin, when the baseline is fetched
base_std = {}
bq = os.path.join(root, 'de25/baseline/terasic-de25-nano-devkit/baseline-a55/baseline_a55.qsf')
if os.path.exists(bq):
    loc = {}
    for l in open(bq):
        m = re.match(r'\s*set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', l)
        if m: loc[m.group(2)] = m.group(1)
    for l in open(bq):
        m = re.match(r'\s*set_instance_assignment\s+-name\s+IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)', l)
        if m and m.group(2) in loc: base_std[loc[m.group(2)]] = (m.group(2), m.group(1))
man = open(manual, errors='replace').read().split('\n') if manual else []

print('lint-a5: bank check (banks from %s; HPS/EMIF banks: %s)' % (src, ' '.join(sorted(forbidden))))
print('  %-10s %-5s %-6s %-6s %-14s %s' % ('port', 'pin', 'bank', 'VCCIO', 'I/O standard', 'baseline / manual'))
for port, p in sorted(pins.items(), key=lambda x: x[1]):
    b = bank.get(p)
    bs = base_std.get(p)
    ref = ('baseline: %s %s' % bs) if bs else 'baseline: not assigned'
    if man:
        ml = [x.strip() for x in man if re.search(r'\bPIN_%s\b' % p, x)]
        ref += ' | manual: ' + (' '.join(ml[0].split()) if ml else 'NOT FOUND')
    print('  %-10s %-5s %-6s %-6s %-14s %s' % (port, p, b or '?', vcc.get(p, '?'), std_of(port), ref))
    if b is None: err('(B) %s (PIN_%s): bank unknown in %s' % (port, p, src))
    elif b in forbidden: err('(B) %s (PIN_%s) is in bank %s, an HPS or EMIF bank' % (port, p, b))
    if bs and bs[1] != std_of(port):
        err('(B) %s (PIN_%s): I/O standard %s, the baseline assigns %s' % (port, p, std_of(port), bs[1]))

print('lint-a5: %d files (%d ours, %d shared, %d core)' % (len(files), sum(kind(f) == 'ours' for f in files),
      sum(kind(f) == 'shared' for f in files), sum(kind(f) == 'core' for f in files)))
for n in notes: print('  LIST ' + n)
for e in errors: print('  ERROR ' + e)
if errors:
    print('lint-a5: FAIL (%d errors)' % len(errors)); sys.exit(1)
print('lint-a5: PASS (%d listed)' % len(notes))
PYEOF
