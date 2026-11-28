#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Checks the DE25-Nano build's sources for the Agilex 5 / Quartus Prime Pro traps (de25/README.md, "Traps") and its
# pins for their I/O banks. No Quartus needed; python3 only.
#
# usage: de25/tools/lint-a5.sh [--strict] [--allow-missing] [--pin-report FILE] [--baseline-pin FILE] [--manual FILE]
#   --strict          a finding in a shared sys/ file or in the core is an error too (by default it is listed)
#   --allow-missing   a listed file that does not exist yet, or a fetched baseline that is absent, is listed, not an
#                     error (before a unit is merged, or before de25/tools/fetch-baseline.sh)
#   --pin-report F    this build's Quartus .pin report (default output_files/Template_DE25.pin if present)
#   --baseline-pin F  the baseline's own .pin report (baseline_a55.pin; default $DE25_BASELINE_PIN): the HPS and
#                     EMIF assignments are proven equal to it, and our pins' banks and baseline signals read from it
#                     (without it, from de25/de25_banks.txt)
#   --manual F        the board manual as text: each assigned pin's line in it is printed beside the pin
#
# The file list is the build's: every SYSTEMVERILOG_FILE, VERILOG_FILE and SOURCE_FILE of de25/de25.qip and
# de25/files_de25.qip, in that order, each read as the build reads it: preprocessed with the qsf's VERILOG_MACROs
# (MISTER_DE25 among them) and the `define/`undef of the files before it. Ours = de25/ and sys/de25/; shared = the
# rest of sys/; core = everything else.
# Errors (exit 1): in OUR files, (1) a register, integer or logic declared with an initial value inside an always
# or initial block (Agilex 5 ignores it, Warning 16754), (3) an array written under two or more clocks (a dual-clock
# true-dual-port RAM: Agilex 5 has none); in ANY file, (2) a Cyclone V or legacy atom or megafunction (altsyncram,
# altddio_*, cyclonev_*, altpll, altera_pll ...); (H) a project without HPS_INITIALIZATION "HPS FIRST" (the
# baseline's line, unchanged, through de25/baseline_hps.tcl) or with another HPS_INITIALIZATION anywhere; (D) the pin
# delta: de25/baseline_hps.tcl's pin lines not exactly the fetched baseline .qsf's HPS and EMIF lines, or (with a
# baseline .pin) not its pins and signals, or (with this build's .pin) an HPS or EMIF row that differs from the
# baseline's; (B) a pin WE add (de25/de25_pins.tcl) in an HPS or EMIF bank, with an unknown bank, or one the baseline
# uses for a signal other than the one de25/de25_banks.txt declares our port takes over. Listed, not errors: (1) and
# (3) in shared and core files, and (4) every NON-ZERO declaration initial value in the shared sys/ files.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
command -v python3 >/dev/null || { echo "lint-a5.sh: python3 not on PATH" >&2; exit 1; }
exec python3 -I - "$root" "$@" <<'PYEOF'
import os, re, sys

root = sys.argv[1]
args = sys.argv[2:]
strict = allow_missing = False
pin_report = manual = None
base_pin = os.environ.get('DE25_BASELINE_PIN') or None
while args:
    a = args.pop(0)
    if a == '--strict': strict = True
    elif a == '--allow-missing': allow_missing = True
    elif a == '--pin-report': pin_report = args.pop(0)
    elif a == '--baseline-pin': base_pin = args.pop(0)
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

# the build's macros: the qsf's VERILOG_MACROs, then each file's `define and `undef in file-list order
DEFS = set()
for l in open(os.path.join(root, 'Template_DE25.qsf')):
    m = re.match(r'\s*set_global_assignment\s+-name\s+VERILOG_MACRO\s+"(\w+)(=[^"]*)?"', l)
    if m: DEFS.add(m.group(1))
def preprocess(src):
    # the lines a build reads: inactive `ifdef branches and every directive line blanked, line numbers kept
    out, stack = [], []          # stack: [parent active, a branch taken, this branch active]
    active = True
    for l in src.split('\n'):
        m = re.match(r'\s*`(ifdef|ifndef|elsif|else|endif|define|undef)\b\s*(\w*)', l)
        if not m:
            out.append(l if active else '')
            if active and re.match(r'\s*`(include|timescale|default_nettype|resetall|celldefine|endcelldefine)\b', l):
                out[-1] = ''
            continue
        d, n = m.group(1), m.group(2)
        if d in ('ifdef', 'ifndef'):
            c = (n in DEFS) == (d == 'ifdef')
            stack.append([active, c, active and c]); active = active and c
        elif d == 'elsif':
            t = stack[-1]; c = (not t[1]) and n in DEFS
            t[1] = t[1] or c; t[2] = t[0] and c; active = t[2]
        elif d == 'else':
            t = stack[-1]; c = not t[1]
            t[1] = True; t[2] = t[0] and c; active = t[2]
        elif d == 'endif':
            if stack: active = stack.pop()[0]
        elif active and d == 'define': DEFS.add(n)
        elif active and d == 'undef': DEFS.discard(n)
        out.append('')
    return '\n'.join(out)

def strip(src):
    src = re.sub(r'/\*.*?\*/', lambda m: re.sub(r'[^\n]', ' ', m.group(0)), src, flags=re.S)
    src = re.sub(r'//[^\n]*', '', src)
    src = re.sub(r'\(\*(?!\s*\))[^\n]*?\*\)', ' ', src)     # attributes, never @(*)
    src = preprocess(src)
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

# ---- (H) HPS first, the baseline's line
BQ = 'de25/baseline/terasic-de25-nano-devkit/baseline-a55/baseline_a55.qsf'
HPS_FIRST = 'set_global_assignment -name HPS_INITIALIZATION "HPS FIRST"'
qsf = open(os.path.join(root, 'Template_DE25.qsf')).read().splitlines()
def no_comment(ls): return [l.strip() for l in ls if l.strip() and not l.strip().startswith('#')]
if not any(re.fullmatch(r'set_global_assignment\s+-name\s+SOURCE_TCL_SCRIPT_FILE\s+de25/baseline_hps\.tcl', l)
           for l in no_comment(qsf)):
    err('(H) Template_DE25.qsf does not read de25/baseline_hps.tcl (SOURCE_TCL_SCRIPT_FILE)')
bh = os.path.join(root, 'de25/baseline_hps.tcl')
tcl = open(bh).read().splitlines() if os.path.exists(bh) else None
for name, ls in (('Template_DE25.qsf', qsf), ('de25/de25_pins.tcl', open(os.path.join(root, 'de25/de25_pins.tcl')).read().splitlines())):
    for l in no_comment(ls):
        if 'HPS_INITIALIZATION' in l: err('(H) %s sets HPS_INITIALIZATION itself: %s' % (name, l))
if tcl is None:
    (note if allow_missing else err)('(H) no de25/baseline_hps.tcl (run de25/tools/fetch-baseline.sh)')
else:
    hl = [l for l in no_comment(tcl) if 'HPS_INITIALIZATION' in l]
    if hl != [HPS_FIRST]: err('(H) de25/baseline_hps.tcl sets HPS_INITIALIZATION as %r, not once as %r' % (hl, HPS_FIRST))
    if os.path.exists(os.path.join(root, BQ)):
        if HPS_FIRST not in [l.strip() for l in open(os.path.join(root, BQ))]:
            err('(H) the fetched baseline .qsf has no %s' % HPS_FIRST)
    print('lint-a5: (H) HPS_INITIALIZATION "HPS FIRST": %s' % ('the baseline\'s line, once' if hl == [HPS_FIRST] else 'NO'))

# ---- (D) the pin delta: the HPS and EMIF assignments are the baseline's
def is_hps(sig): return re.match(r'(hps_|emif_hps_)', sig) is not None
def pinrows(path):
    rows = {}
    for l in open(path, errors='replace'):
        p = [x.strip() for x in l.split(' : ')]
        if len(p) >= 6 and p[1] and re.fullmatch(r'[A-Z]+\d+', p[1]):
            rows[p[1]] = {'sig': p[0], 'dir': p[2], 'std': p[3], 'vcc': p[4], 'bank': p[5]}
    return rows
base = pinrows(base_pin) if base_pin and os.path.exists(base_pin) else None
if base_pin and base is None: err('(D) no baseline .pin report at %s' % base_pin)
proved = []
if tcl is not None:
    mine = [l.strip() for l in tcl if re.match(r'\s*set_(location|instance)_assignment\b', l)]
    if os.path.exists(os.path.join(root, BQ)):
        theirs = [l.strip().replace(' -entity baseline_a55', ' -entity de25_top') for l in open(os.path.join(root, BQ))
                  if re.match(r'\s*set_(location|instance)_assignment\b', l) and re.search(r' -to (hps_|emif_hps_)', l)
                  and not l.strip().startswith('#')]
        if mine != theirs:
            err('(D) de25/baseline_hps.tcl\'s %d pin lines are not the baseline .qsf\'s %d HPS and EMIF lines' %
                (len(mine), len(theirs)))
        else:
            proved.append('the %d HPS and EMIF pin lines equal the fetched baseline .qsf\'s, in order' % len(mine))
        if any(not re.search(r' -to (hps_|emif_hps_)', l) for l in mine):
            err('(D) de25/baseline_hps.tcl assigns a pin that is not an HPS or EMIF pin')
    else:
        (note if allow_missing else err)('(D) no fetched baseline .qsf at %s' % BQ)
    if base is not None:
        locs = {}
        for l in mine:
            m = re.match(r'set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', l)
            if m: locs[m.group(1)] = m.group(2)
        bad = [(p, s_, base.get(p, {}).get('sig')) for p, s_ in locs.items() if base.get(p, {}).get('sig') != s_]
        for b_ in bad: err('(D) PIN_%s: baseline_hps.tcl assigns %s, the baseline .pin has %s' % b_)
        top = open(os.path.join(root, 'de25/de25_top.sv')).read()
        sigs = sorted(set(re.sub(r'(\[\d+\]|\(n\))$', '', r['sig']) for r in base.values() if is_hps(r['sig'])))
        miss = [x for x in sigs if not re.search(r'\b%s\b' % re.escape(x), top)]
        for x in miss: err('(D) the baseline\'s %s is not a port of de25_top' % x)
        if not bad and not miss:
            proved.append('every location equals the baseline .pin\'s signal (%d), and its %d HPS/EMIF signals are de25_top '
                          'ports' % (len(locs), len(sigs)))
    else:
        note('(D) not proven against the baseline .pin report (give --baseline-pin or DE25_BASELINE_PIN)')
own = pin_report or os.path.join(root, 'output_files', 'Template_DE25.pin')
if os.path.exists(own) and base is not None:
    ours_rows = pinrows(own)
    diff = [p for p in sorted(set(base) | set(ours_rows))
            if (is_hps(base.get(p, {}).get('sig', '')) or is_hps(ours_rows.get(p, {}).get('sig', '')))
            and base.get(p) != ours_rows.get(p)]
    for p in diff: err('(D) PIN_%s: this build %s, the baseline %s' % (p, ours_rows.get(p), base.get(p)))
    if not diff: proved.append('this build\'s HPS and EMIF .pin rows equal the baseline\'s')
for x in proved: print('lint-a5: (D) ' + x)

# ---- (B) the pins we add
pins, stds = {}, {}
for l in open(os.path.join(root, 'de25/de25_pins.tcl')):
    m = re.match(r'\s*set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', l)
    if m: pins[m.group(2)] = m.group(1)
    m = re.match(r'\s*set_instance_assignment\s+-name\s+IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)', l)
    if m: stds[m.group(2)] = m.group(1)
def std_of(port):
    return stds.get(port, stds.get(re.sub(r'\[\d+\]$', '[*]', port), '?'))
table, forbidden = {}, set()
for l in open(os.path.join(root, 'de25/de25_banks.txt')):
    f = l.split('#')[0].split()
    if not f: continue
    if f[0] == 'hps-emif-banks': forbidden.update(f[1:])
    else: table[f[0]] = {'bank': f[1], 'vcc': f[2], 'sig': f[3], 'ours': f[4]}
if base is not None:
    forbidden = set(r['bank'] for r in base.values() if is_hps(r['sig']))
    src = os.path.relpath(base_pin, root) if os.path.abspath(base_pin).startswith(root) else base_pin
else:
    src = 'de25/de25_banks.txt'
if not forbidden: err('(B) %s names no HPS or EMIF bank' % src)
man = open(manual, errors='replace').read().split('\n') if manual else []
print('lint-a5: (B) the pins we add (facts from %s; HPS/EMIF banks: %s)' % (src, ' '.join(sorted(forbidden))))
print('  %-10s %-5s %-6s %-6s %-14s %s' % ('port', 'pin', 'bank', 'VCCIO', 'I/O standard', 'the baseline\'s signal there / manual'))
for port, p in sorted(pins.items(), key=lambda x: x[1]):
    row = (base or {}).get(p) if base is not None else table.get(p)
    t = table.get(p)
    sig = None if row is None else row['sig']
    if sig is not None and re.match(r'(RESERVED|GND|VCC)', sig): sig = '-'
    ref = 'baseline: %s' % (sig if sig is not None else '?')
    if man:
        ml = [x.strip() for x in man if re.search(r'\bPIN_%s\b' % p, x)]
        ref += ' | manual: ' + (' '.join(ml[0].split()) if ml else 'NOT FOUND')
    print('  %-10s %-5s %-6s %-6s %-14s %s' % (port, p, row['bank'] if row else '?', row['vcc'] if row else '?',
                                              std_of(port), ref))
    if row is None: err('(B) %s (PIN_%s): bank unknown in %s' % (port, p, src)); continue
    if row['bank'] in forbidden: err('(B) %s (PIN_%s) is in bank %s, an HPS or EMIF bank' % (port, p, row['bank']))
    if sig != '-':
        if t is None or t['ours'] != port or t['sig'] != sig:
            err('(B) %s (PIN_%s): the baseline uses the pin for %s, and de25/de25_banks.txt does not declare %s takes it '
                'over' % (port, p, sig, port))
        elif base is not None and row['std'] != std_of(port):
            err('(B) %s (PIN_%s): I/O standard %s, the baseline\'s %s' % (port, p, std_of(port), row['std']))

print('lint-a5: %d files (%d ours, %d shared, %d core)' % (len(files), sum(kind(f) == 'ours' for f in files),
      sum(kind(f) == 'shared' for f in files), sum(kind(f) == 'core' for f in files)))
for n in notes: print('  LIST ' + n)
for e in errors: print('  ERROR ' + e)
if errors:
    print('lint-a5: FAIL (%d errors)' % len(errors)); sys.exit(1)
print('lint-a5: PASS (%d listed)' % len(notes))
PYEOF
