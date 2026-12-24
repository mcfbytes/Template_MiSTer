#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Checks the DE25-Nano build's sources for the Agilex 5 / Quartus Prime Pro traps (de25/README.md, "Traps") and its
# pins for their I/O banks. No Quartus needed; python3 only.
#
# usage: de25/tools/lint-a5.sh [--strict] [--allow-missing] [--pin-report FILE] [--baseline-pin FILE] [--manual FILE]
#   --strict          a finding in the core is an error too (by default it is listed); (3) in a shared file likewise
#   --allow-missing   a listed file that does not exist yet, or a fetched baseline that is absent, is listed, not an
#                     error (before a unit is merged, or before de25/tools/fetch-baseline.sh)
#   --pin-report F    this build's Quartus .pin report (default output_files/Template_DE25.pin if present)
#   --baseline-pin F  the baseline's own .pin report (baseline_a55.pin; default $DE25_BASELINE_PIN): the HPS and
#                     EMIF assignments are proven equal to it, and our pins' banks and baseline signals read from it
#                     (without it, from de25/de25_banks.txt)
#   --fit-report F    this build's fit report (default output_files/Template_DE25.fit.rpt if present): every PLL and
#                     clock-control cell is printed with its site, its bank (the nearest placed pin's: a hint) and its
#                     output frequencies; a PLL of ours without a location assignment in the qsf, or fitted elsewhere,
#                     is an error; a design with no PLL passes. A report without the three lines every 26.3 fit report
#                     carries (its first line "Fitter report for ...", the "; Fitter Messages ;" header and "Info:
#                     Quartus Prime Fitter was successful."), or whose Total PLLs is not its PLL Usage Summary's row
#                     count, is an error
#   --syn-report F    this build's synthesis report (default: beside --fit-report as <rev>.syn.rpt, else
#                     output_files/Template_DE25.syn.rpt): its Warning 16754 lines are rule (1) after synthesis. A
#                     post-compile run (--syn-report or --fit-report given, or output_files/Template_DE25.fit.rpt
#                     present) needs it: missing, or without the three lines every Quartus Prime Pro synthesis report
#                     carries (its first line "Synthesis report", the "; Synthesis Messages ;" header and "Info: Quartus
#                     Prime Synthesis was successful."), is an error, so an empty or truncated report never passes
#   (a .pin older than de25/de25_pins.tcl lists, not fails, a port added since whose pin it shows unused)
#   --manual F        the board manual as text: each assigned pin's line in it is printed beside the pin
#
# The file list is the build's: every SYSTEMVERILOG_FILE, VERILOG_FILE and SOURCE_FILE of the project's qsf and the
# qips it lists (de25/de25.qip, de25/files_de25.qip), in that order, as de25/tools/qfiles.py reads them (a _FILE line
# it cannot read is an error), each read as the build reads it: preprocessed with the VERILOG_MACROs (MISTER_DE25
# among them) and the `define/`undef of the files before it. Ours = de25/ and sys/de25/; shared = the
# rest of sys/; core = everything else.
# Errors (exit 1): in OUR files and the SHARED sys/ files, (1) a register, integer or logic declared with an initial
# value inside an always or initial block, or inside a function or task that is not automatic, in the text the build
# reads (so a site whose DE10 declaration sits under `ifndef MISTER_DE25 does not count): Quartus Prime Pro applies
# such a value on every clock (Warning 16754); and after synthesis, a Warning 16754 in the synthesis report that names
# one of our or the shared files; in OUR files, (3) an array written under two or more clocks (a dual-clock
# true-dual-port RAM: Agilex 5 has none); in ANY file, (2) a Cyclone V or legacy atom or megafunction (altsyncram,
# altddio_*, cyclonev_*, altpll, altera_pll ...); (H) a project without HPS_INITIALIZATION "HPS FIRST" (the
# baseline's line, unchanged, through de25/baseline_hps.tcl) or with another HPS_INITIALIZATION anywhere; (D) the pin
# delta: de25/baseline_hps.tcl's pin lines not exactly the fetched baseline .qsf's HPS and EMIF lines, or (with a
# baseline .pin) not its pins and signals (each a port de25_top declares), or (with this build's .pin) an HPS or EMIF
# row that differs from the baseline's; (B) a pin WE add (de25/de25_pins.tcl, and de25/de25_sdram2_pins.tcl
# where the qsf sources it) in an HPS or EMIF bank, with an unknown bank, or one the baseline uses for a signal other than the one de25/de25_banks.txt declares our port takes over, or
# a .pin whose HPS and EMIF banks lack one de25_banks.txt records (hps-emif-banks: the floor); (S) de25/de25.sdc not
# listed once in the qsf before its first IP_FILE line, or listed by a qip too (clk_bf23 and clk_v16 must be on their
# pads before any IOPLL's SDC is read); (T) route A (docs/DE25-VIDEO-INTERFACE.md): de25/ip/make-ip.sh's PIX_TX_PS
# (HDMI_TX_CLK's phase) not one whole number of ps in 5400..6000 (V16's site IOPLL_X106_Y53_N346), not
# de25_map.vh's DE25_PIX_TX_PS (de25_pll_seq keeps it in every mode), or not what de25_pll_pix (M 297 N 5 C 20, the
# HVIO reconfiguration port) is made with, or (after a fit) that output not 148.5 MHz, its phase outside the window or
# more than half a VCO phase step (1/16 VCO period) from PIX_TX_PS, or (with MISTER_DE25_VIDEO, or when the qsf lists
# de25/ip/de25_pll_pix.ip) not exactly one de25_pll_pix PLL in the fit report, or (with MISTER_DE25_VIDEO) no pll_pix
# outclk1 in it; (P) pll_audio at an HVIO site on clk50 (it starts at the release), by the qsf's location line and
# again after a fit; after a fit, pll_pix anywhere but IOPLL_X106_Y53_N346, pll_ddr not at an HVIO site with the fabric
# memory, or a count of de25_clkgate instances placed at CLKGATE_ sites that is not the count the sources instantiate
# (as the build reads them); (U) de25/core_up, the macro MISTER_DE25_UP and the qsf's de25_pll_up.ip line not all three
# or none, de25/core_casc or MISTER_DE25_CASC (a core clock from pll_pix), or (after a fit) pll_up not at an IO96B site;
# de25/vid_casc with core_up, vid_mhz or no de25_pll_vid.ip, vid_alt2_mhz without its two IP lines, or (after a fit)
# vid_casc's two PLLs not at IO96B sites; (E) in ANY file, Verilog that Quartus Prime Pro refuses in elaboration
# (de25/tools/elab_rules.py: a variable with both kinds of assignment, Error 13361; an assignment outside an
# asynchronous reset's test, 13224; a net named NULL, 25542); (G) the macro MISTER_DUAL_SDRAM, the qsf's
# de25/de25_sdram2_pins.tcl and de25/de25_sdram2.sdc not all three or none.
# Listed, not errors: (1) in core files (the source and the synthesis report's), (3) in shared and core files, a
# finding of (E) under an if over a parameter, a Warning 16746 (an initial value or attribute dropped from a net
# declared after an implicit use) in the synthesis report, and (4) every NON-ZERO declaration initial value in the
# shared sys/ files.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
command -v python3 >/dev/null || { echo "lint-a5.sh: python3 not on PATH" >&2; exit 1; }
exec python3 -I - "$root" "$@" <<'PYEOF'
import os, re, sys

root = sys.argv[1]
args = sys.argv[2:]
strict = allow_missing = False
pin_report = manual = fit_report = syn_report = None
base_pin = os.environ.get('DE25_BASELINE_PIN') or None
while args:
    a = args.pop(0)
    if a == '--strict': strict = True
    elif a == '--allow-missing': allow_missing = True
    elif a == '--pin-report': pin_report = args.pop(0)
    elif a == '--baseline-pin': base_pin = args.pop(0)
    elif a == '--fit-report': fit_report = args.pop(0)
    elif a == '--syn-report': syn_report = args.pop(0)
    elif a == '--manual': manual = args.pop(0)
    else: sys.exit('lint-a5.sh: unknown argument ' + a)

errors, notes = [], []
def rel(x): return os.path.relpath(x, root) if os.path.abspath(x).startswith(root) else x
def err(m): errors.append(m)
def note(m): notes.append(m)

# ---- the file list and the macros: the project's qsf, its QIP_FILEs read in place (de25/tools/qfiles.py, the one
# reader of qip/qsf lines: a _FILE line it cannot read is an error)
sys.path.insert(0, root + '/de25/tools')
sys.dont_write_bytecode = True
import qfiles
import glob as _glob
_q = [q for q in _glob.glob(os.path.join(root, '*_DE25.qpf')) if not q.endswith('_DS_DE25.qpf')]
# the one *_DE25.qpf, as build.sh, or the one named (a dual-SDRAM revision, <core>_DS_DE25)
PROJ = os.environ.get('DE25_PROJECT') or (os.path.basename(_q[0])[:-4] if len(_q) == 1 else 'Template_DE25')
try:
    QF = qfiles.parse(os.path.join(root, PROJ + '.qsf'), root)
except (qfiles.QFileError, OSError) as e:
    print('lint-a5: FAIL: the file list: %s' % e); sys.exit(1)
files = [e.value for e in QF if e.kind in qfiles.HDL]
def kind(f):
    if f.startswith(('de25/', 'sys/de25/')): return 'ours'
    if f.startswith('sys/'): return 'shared'
    return 'core'

# the build's macros: the qsf's VERILOG_MACROs (QMACROS), then each file's `define and `undef in file-list order
QMACROS = frozenset(qfiles.macros(QF))
DEFS = set(QMACROS)
def preprocess(src): return qfiles.preprocess(src, DEFS)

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
    # the shell's clock gates as the build reads them: after a fit, each must be placed (P)
    for m in re.finditer(r'^[ \t]*de25_clkgate\s+(?:#\s*\([^;]*?\)\s*)?(\w+)\s*\(', text, re.M):
        gate_insts.append('%s:%d %s' % (f, text.count('\n', 0, m.start(1)) + 1, m.group(1)))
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
        # a block label (`begin : name`, `end : name`) heads the next statement: drop it
        mL = re.match(r':\s*\w+\s*', st)
        if mL: ln, st = ln + mL.group(0).count('\n'), st[mL.end():]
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
                (err if (k in ('ours', 'shared') or strict) else note)(msg)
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
    # (1) in a function or task that is not automatic: its variables are static, and an initial value there is the
    # same trap (a declaration that says automatic is initialised on each call, as written)
    for m in re.finditer(r'\b(function|task)\b(.*?)\b(endfunction|endtask)\b', text, re.S):
        if re.match(r'\s*automatic\b', m.group(2)): continue
        for d in re.finditer(r'(?:^|;)([^;]*)', m.group(2)):
            st = d.group(1)
            if DECL.match(st) and not re.match(r'\s*automatic\b', st) and re.search(r'[^=!<>]=[^=]', st):
                ln = text.count('\n', 0, m.start(2) + d.start(1) + len(st) - len(st.lstrip())) + 1
                msg = '%s:%d: (1) declared with an initial value inside a static %s: %s' % (
                    f, ln, m.group(1), ' '.join(st.split())[:90])
                (err if (k in ('ours', 'shared') or strict) else note)(msg)
    # (3) arrays written under two clocks
    for a, clks in sorted(writes.items()):
        if len(clks) > 1:
            msg = '%s: (3) array %s is written under %d clocks (%s): a dual-clock true-dual-port RAM' % (
                f, a, len(clks), ', '.join(sorted(clks)))
            (err if (k == 'ours' or strict) else note)(msg)

gate_insts = []
for f in files:
    scan(f)

# ---- (E) what Quartus Prime Pro refuses in elaboration, one or two sites a run (de25/tools/elab_rules.py)
import elab_rules
rd = elab_rules.Reader([e.value for e in QF if e.kind == 'VERILOG_MACRO'], root, ['.', 'sys', 'sys/de25'])
def at(ns): return ', '.join(map(str, ns[:4])) + (' ...' if len(ns) > 4 else '')
E_TEXT = {
    13361: lambda x: '%s has = (line %s) and <= (line %s) in one always block and is %s here' % (
        x.var, at(x.blk), at(x.nb), 'read' if x.why == 'read' else 'assigned with = after <='),
    17833: lambda x: 'the memory %s is written with = (line %s) and with <= (line %s) in one always block' % (x.var, at(x.blk), at(x.nb)),
    13224: lambda x: '%s is assigned outside the reset test of an always block with two edges' % x.var,
    19544: lambda x: 'if (%s) does not test an edge of its always block, which has two' % x.var,
    22618: lambda x: 'a case, not an if, heads an always block with two edges',
    25542: lambda x: 'a net, register or instance named NULL',
}
for f in files:
    if os.path.exists(os.path.join(root, f)):
        try: found = rd.file(f)
        except (elab_rules.Parse, IndexError, KeyError, RecursionError) as e:
            found = []; rd.skipped.append('%s: a file it cannot read (%s)' % (f, type(e).__name__))
        for x in found:
            (note if x.param else err)('%s:%d: (E) %s: Quartus Prime Pro\'s Error %d%s' % (
                x.file, x.line, E_TEXT[x.kind](x), x.kind, ', if the parameter in an if above it allows it' if x.param else ''))
for m in rd.skipped: note('%s: (E) not checked' % m)

# ---- (1) after synthesis: Warning 16754 in the synthesis report. It names the file by its path (File: ...), or by
# its name only in the summary table; a path under sys/de25/ or de25/ is ours, the rest of sys/ shared, else the core.
syn = syn_report or (re.sub(r'\.fit\.rpt$', '.syn.rpt', fit_report) if fit_report else
                     os.path.join(root, 'output_files', PROJ + '.syn.rpt'))
post = bool(syn_report or fit_report) or os.path.exists(os.path.join(root, 'output_files', PROJ + '.fit.rpt'))
SYN_ANCHORS = ('Synthesis report', '; Synthesis Messages ;', 'Info: Quartus Prime Synthesis was successful.')
syn_ok = False
if not os.path.exists(syn):
    if post: err('(1) no synthesis report at %s: a post-compile run needs it' % rel(syn))
    else: print('lint-a5: (1) no synthesis report: a pre-compile run, the source scan only')
else:
    lines = open(syn, errors='replace').read().splitlines()
    missing = [a for k_, a in enumerate(SYN_ANCHORS)
               if not (lines and lines[0].strip() == a if k_ == 0 else any(l.startswith(a) for l in lines))]
    if missing:
        err('(1) %s (%d bytes) is not a whole Quartus Prime Pro synthesis report: no line %s' % (
            rel(syn), os.path.getsize(syn), ', no line '.join(repr(a) for a in missing)))
    else: syn_ok = True
if syn_ok:
    byname = {}
    for f in files: byname.setdefault(os.path.basename(f), f)
    def synkind(path, name):
        p = (path or '').replace('\\', '/')
        if p and os.path.abspath(p).startswith(root + os.sep): rel_ = os.path.relpath(p, root)
        else:
            m = re.search(r'(?:^|/)((?:de25|sys|rtl)/[^ ]*)$', p)
            rel_ = m.group(1) if m else byname.get(name)
        if not rel_: return 'core', name
        return kind(rel_), rel_
    sites = {}
    for l in open(syn, errors='replace'):
        m = re.search(r'Warning \((16754|16746)\): Verilog HDL warning at ([^()\s]+)\((\d+)\): (.*?)(?:\s+File: (\S+) Line: \d+)?\s*$', l)
        if not m:
            m2 = re.match(r';\s+(16754|16746)\s+;[^;]*;[^;]*; Verilog HDL warning at ([^()\s]+)\((\d+)\): ([^;]*?)\s*;', l)
            if not m2: continue
            num, name, line, what, path = m2.group(1), m2.group(2), m2.group(3), m2.group(4), None
        else:
            num, name, line, what, path = m.group(1), m.group(2), m.group(3), m.group(4), m.group(5)
        key = (num, name, line)
        if key not in sites or (path and not sites[key][1]): sites[key] = (what, path)
    n16754 = ncore = 0
    for (num, name, line), (what, path) in sorted(sites.items(), key=lambda x: (x[0][0], x[0][1], int(x[0][2]))):
        k, rel_ = synkind(path, name)
        if num == '16754':
            n16754 += 1
            ncore += k == 'core'
            msg = '%s:%s: (1) Warning 16754 in %s: %s' % (rel_, line, rel(syn), what)
            (err if (k in ('ours', 'shared') or strict) else note)(msg)
        else:
            note('%s:%s: (1) Warning 16746 in %s: %s' % (rel_, line, rel(syn), what))
    print('lint-a5: (1) %s: %d Warning 16754 site(s), %d of them in core files (listed); %d bytes, the three anchor '
          'lines found' % (rel(syn), n16754, ncore, os.path.getsize(syn)))

# ---- (H) HPS first, the baseline's line
BQ = 'de25/baseline/terasic-de25-nano-devkit/baseline-a55/baseline_a55.qsf'
HPS_FIRST = 'set_global_assignment -name HPS_INITIALIZATION "HPS FIRST"'
qsf = open(os.path.join(root, PROJ + '.qsf')).read().splitlines()
def no_comment(ls): return [l.strip() for l in ls if l.strip() and not l.strip().startswith('#')]
if not any(re.fullmatch(r'set_global_assignment\s+-name\s+SOURCE_TCL_SCRIPT_FILE\s+de25/baseline_hps\.tcl', l)
           for l in no_comment(qsf)):
    err('(H) ' + PROJ + '.qsf does not read de25/baseline_hps.tcl (SOURCE_TCL_SCRIPT_FILE)')
bh = os.path.join(root, 'de25/baseline_hps.tcl')
tcl = open(bh).read().splitlines() if os.path.exists(bh) else None
# the pin scripts: de25_pins.tcl, and the second SDRAM bus's where the qsf sources it
S2 = 'de25/de25_sdram2_pins.tcl'
S2SRC = r'set_global_assignment\s+-name\s+SOURCE_TCL_SCRIPT_FILE\s+de25/de25_sdram2_pins\.tcl'
s2_n = sum(1 for l in no_comment(qsf) if re.fullmatch(S2SRC, l))
PIN_TCL = ['de25/de25_pins.tcl'] + ([S2] if s2_n else [])
pin_tcl = []
for f in PIN_TCL: pin_tcl += open(os.path.join(root, f)).read().splitlines()
for name, ls in ((PROJ + '.qsf', qsf), (' '.join(PIN_TCL), pin_tcl)):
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

# ---- (W) no unconstrained pin: the baseline's PROMOTE_WARNING_TO_ERROR 12677 is in effect
if not any(re.fullmatch(r'set_global_assignment\s+-name\s+PROMOTE_WARNING_TO_ERROR\s+12677', l) for l in no_comment(qsf)):
    err('(W) ' + PROJ + '.qsf does not set PROMOTE_WARNING_TO_ERROR 12677 (a pin without a location must be an error)')
else:
    print('lint-a5: (W) PROMOTE_WARNING_TO_ERROR 12677: set')
# the qsf carries no CLOCK_SPINE line (DESIGN.md 2.2): a PLL of ours is kept out of the HPS I/O banks by its location
sp = [l for l in no_comment(qsf) if re.search(r'-name\s+CLOCK_SPINE\b', l)]
for l in sp: err('(W) ' + PROJ + '.qsf carries a CLOCK_SPINE line (a PLL of ours is placed by a location assignment '
                 'outside the HPS I/O banks instead): %s' % l)

# ---- (S) de25/de25.sdc (clk_v16 on V16's pad) is read before any IP's SDC: the qsf lists it, once, before its first
# IP_FILE, and no qip lists it again (an IOPLL's SDC puts its own clock on the pad when none is there yet)
qn = no_comment(qsf)
sdc_at = [i for i, l in enumerate(qn) if re.fullmatch(r'set_global_assignment\s+-name\s+SDC_FILE\s+("?)de25/de25\.sdc\1', l)]
ip_at = [i for i, l in enumerate(qn) if re.match(r'set_global_assignment\s+-name\s+(VDS_)?IP_FILE\b', l)]
in_qip = [q for q in ('de25/de25.qip', 'de25/files_de25.qip')
          if any(re.search(r'-name\s+SDC_FILE\s+.*\bde25\.sdc\b', l) for l in no_comment(open(os.path.join(root, q)).read().splitlines()))]
if len(sdc_at) != 1:
    err('(S) ' + PROJ + '.qsf lists de25/de25.sdc %d times, not once' % len(sdc_at))
elif ip_at and sdc_at[0] > ip_at[0]:
    err('(S) ' + PROJ + '.qsf lists de25/de25.sdc after an IP_FILE line: an IOPLL\'s SDC would put its own clock on '
        'CLOCK2_50 or CLOCK1_50 first')
if in_qip:
    err('(S) %s lists de25.sdc too: it is read once, from ' + PROJ + '.qsf' % ', '.join(in_qip))
if len(sdc_at) == 1 and not in_qip and not (ip_at and sdc_at[0] > ip_at[0]):
    print('lint-a5: (S) de25/de25.sdc: once, in ' + PROJ + '.qsf, before its first IP_FILE line')

# ---- (M) the manifest fixture has exactly schema 1's keys (DESIGN.md 2.9)
import subprocess
r = subprocess.run([sys.executable, '-I', os.path.join(root, 'de25/tools/manifest.py'), '--check',
                    os.path.join(root, 'de25/manifest.example.json')], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                   text=True)
if r.returncode != 0:
    err('(M) de25/manifest.example.json is not manifest schema 1: ' + r.stdout.strip().replace('\n', '; '))
else:
    print('lint-a5: (M) de25/manifest.example.json: manifest schema 1')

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
import hashlib
tsha = [l.split()[1] for l in open(os.path.join(root, 'de25/de25_banks.txt')) if l.startswith('baseline-pin-sha256 ')]
if len(tsha) != 1: err('(D) de25/de25_banks.txt records no single baseline-pin-sha256')
if base is not None and tsha:
    bsha = hashlib.sha256(open(base_pin, 'rb').read()).hexdigest()
    if bsha != tsha[0]:
        err('(D) --baseline-pin %s has SHA-256 %s, not the %s de25/de25_banks.txt was transcribed from' %
            (base_pin, bsha, tsha[0]))
def top_ports():
    # the names de25_top's port list declares (each ANSI declaration's last identifier), whatever `ifdef holds them;
    # a mention elsewhere (a comment, a connection) is not a port
    t = open(os.path.join(root, 'de25/de25_top.sv'), errors='replace').read()
    t = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', ' ', t, flags=re.S))
    t = re.sub(r'^[ \t]*`[^\n]*', '', t, flags=re.M)
    m = re.search(r'\bmodule\s+de25_top\b\s*(?:#\s*\((?:[^()]|\([^()]*\))*\)\s*)?\((.*?)\)\s*;', t, re.S)
    if not m:
        err('(D) de25/de25_top.sv: no ANSI port list for module de25_top'); return set()
    ports = set()
    for item in m.group(1).split(','):
        d = re.fullmatch(r'\s*(?:(?:input|output|inout)\b[^,]*?)?\b(\w+)\s*(?:\[[^\]]*\]\s*)*', item, re.S)
        if d: ports.add(d.group(1))
        elif item.strip(): err('(D) de25/de25_top.sv: a port declaration lint-a5 cannot read: %s' % ' '.join(item.split()))
    return ports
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
            proved.append('exact by construction: the %d HPS and EMIF pin lines equal the fetched baseline .qsf\'s, in '
                          'order' % len(mine))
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
        sigs = sorted(set(re.sub(r'(\[\d+\]|\(n\))$', '', r['sig']) for r in base.values() if is_hps(r['sig'])))
        tports = top_ports()
        miss = [x for x in sigs if x not in tports]
        for x in miss: err('(D) the baseline\'s %s is not a port of de25_top' % x)
        if not bad and not miss:
            proved.append('PROOF against the baseline .pin: every location carries its signal there (%d), and its %d '
                          'HPS/EMIF signals are de25_top ports' % (len(locs), len(sigs)))
    else:
        note('(D) the locations are not proven against a .pin (give --baseline-pin or DE25_BASELINE_PIN)')
own = pin_report or os.path.join(root, 'output_files', PROJ + '.pin')
ours_rows = pinrows(own) if os.path.exists(own) else None
if pin_report and ours_rows is None: err('(D) no .pin report at %s' % pin_report)
if ours_rows is not None and base is not None:
    diff = [p for p in sorted(set(base) | set(ours_rows))
            if (is_hps(base.get(p, {}).get('sig', '')) or is_hps(ours_rows.get(p, {}).get('sig', '')))
            and base.get(p) != ours_rows.get(p)]
    for p in diff: err('(D) PIN_%s: this build %s, the baseline %s' % (p, ours_rows.get(p), base.get(p)))
    if not diff: proved.append('PROOF from this build\'s .pin: every HPS and EMIF row (location, I/O standard, bank, '
                               'signal) equals the baseline .pin\'s')
elif ours_rows is not None:
    note('(D) this build\'s .pin is not compared with the baseline\'s (give --baseline-pin)')
for x in proved: print('lint-a5: (D) ' + x)

# ---- (B) the pins we add
pins, stds = {}, {}
for l in pin_tcl:
    m = re.match(r'\s*set_location_assignment\s+PIN_(\w+)\s+-to\s+(\S+)', l)
    if m: pins[m.group(2)] = m.group(1)
    m = re.match(r'\s*set_instance_assignment\s+-name\s+IO_STANDARD\s+"([^"]+)"\s+-to\s+(\S+)', l)
    if m: stds[m.group(2)] = m.group(1)
def std_of(port):
    return stds.get(port, stds.get(re.sub(r'\[\d+\]$', '[*]', port), '?'))
table, recorded = {}, set()
for l in open(os.path.join(root, 'de25/de25_banks.txt')):
    f = l.split('#')[0].split()
    if not f: continue
    if f[0] == 'baseline-pin-sha256': continue
    if f[0] == 'hps-emif-banks': recorded.update(f[1:])
    else: table[f[0]] = {'bank': f[1], 'vcc': f[2], 'sig': f[3], 'ours': f[4]}
# a .pin written before the pin script's last change cannot name a port added since; it still gives each pin's bank
stale_pin = ours_rows is not None and os.path.getmtime(own) < max(os.path.getmtime(os.path.join(root, f)) for f in PIN_TCL)
# the HPS and EMIF banks from a .pin (this build's, else the baseline's) are a floor of the recorded ones: a .pin that
# lacks a recorded bank (a stale or partial one) fails, and the set used is both
forbidden = set(recorded)
if ours_rows is not None or base is not None:
    rows_, src = ((ours_rows, 'PROOF from this build\'s .pin, %s' % rel(own)) if ours_rows is not None else
                  (base, 'PROOF against the baseline .pin, %s' % rel(base_pin)))
    derived = set(r['bank'] for r in rows_.values() if is_hps(r['sig']))
    lost = sorted(recorded - derived)
    if lost: err('(B) %s has no HPS or EMIF pin in bank(s) %s, which de25/de25_banks.txt records (hps-emif-banks)' %
                 (src.split(', ', 1)[1], ' '.join(lost)))
    forbidden |= derived
else:
    src = 'TRANSCRIPTION, de25/de25_banks.txt (from a .pin of SHA-256 %s...)' % (tsha[0][:12] if tsha else '?')
if not forbidden: err('(B) %s names no HPS or EMIF bank' % src)
man = open(manual, errors='replace').read().split('\n') if manual else []
print('lint-a5: (B) the pins we add (banks: %s; HPS/EMIF banks: %s)' % (src, ' '.join(sorted(forbidden))))
print('  %-10s %-5s %-6s %-6s %-14s %s' % ('port', 'pin', 'bank', 'VCCIO', 'I/O standard', 'the baseline\'s signal there / manual'))
for port, p in sorted(pins.items(), key=lambda x: x[1]):
    row = (ours_rows.get(p) if ours_rows is not None else base.get(p) if base is not None else table.get(p))
    t = table.get(p)
    # the signal the BASELINE gives the pin (our own .pin names our port there)
    sig = (base.get(p, {}).get('sig') if base is not None else t['sig'] if t else None) if row is not None else None
    if sig is not None and re.match(r'(RESERVED|GND|VCC)', sig): sig = '-'
    ref = 'baseline: %s' % (sig if sig is not None else '?')
    if man:
        ml = [x.strip() for x in man if re.search(r'\bPIN_%s\b' % p, x)]
        ref += ' | manual: ' + (' '.join(ml[0].split()) if ml else 'NOT FOUND')
    print('  %-10s %-5s %-6s %-6s %-14s %s' % (port, p, row['bank'] if row else '?', row['vcc'] if row else '?',
                                              std_of(port), ref))
    if row is None: err('(B) %s (PIN_%s): bank unknown in %s' % (port, p, src)); continue
    if ours_rows is not None and row['sig'] != port:
        if stale_pin and re.match(r'(RESERVED|GND)', row['sig']):
            note('(B) %s (PIN_%s): unused in %s, which is older than de25/de25_pins.tcl (its bank and VCCIO stand; '
                 'the next compile\'s .pin proves the port is there)' % (port, p, rel(own)))
        else:
            err('(B) %s (PIN_%s): this build\'s .pin has %s there' % (port, p, row['sig']))
    if row['bank'] in forbidden: err('(B) %s (PIN_%s) is in bank %s, an HPS or EMIF bank' % (port, p, row['bank']))
    if sig != '-':
        if t is None or t['ours'] != port or t['sig'] != sig:
            err('(B) %s (PIN_%s): the baseline uses the pin for %s, and de25/de25_banks.txt does not declare %s takes it '
                'over' % (port, p, sig, port))
        elif (ours_rows is not None or base is not None) and row['std'] != std_of(port):
            err('(B) %s (PIN_%s): I/O standard %s, the baseline\'s %s' % (port, p, std_of(port), row['std']))

# ---- (G) the second SDRAM bus: the macro, its pin script and its constraints go together, or 36 pins of JP2 are
# driven with no location, no I/O registers or no timing
s2 = ['MISTER_DUAL_SDRAM' in DEFS, s2_n == 1, any(e.kind == 'SDC_FILE' and e.value == 'de25/de25_sdram2.sdc' for e in QF)]
if len(set(s2)) != 1:
    err('(G) the macro MISTER_DUAL_SDRAM (%s), the qsf\'s one line sourcing %s (%s) and its SDC_FILE '
        'de25/de25_sdram2.sdc (%s) do not go together' % ((('present' if s2[0] else 'absent'), S2) + tuple(
        'present' if x else 'absent' for x in s2[1:])))
elif s2[0]:
    regs = [l for l in pin_tcl if re.match(r'set_instance_assignment\s+-name\s+FAST_(OUTPUT|INPUT|OUTPUT_ENABLE)_REGISTER\s+ON\s+-to\s+SDRAM2_', l)]
    if len(regs) != 3: err('(G) %s: %d of the 3 I/O register assignments on SDRAM2_*' % (S2, len(regs)))
    print('lint-a5: (G) the second SDRAM bus on JP2: macro, pins, I/O registers and constraints')

# ---- (T) HDMI_TX_CLK's phase: pll_pix outclk1 PIX_TX_PS after clk_hdmi, inside route A's window (make-ip.sh)
TX_HALF_PS, TX_LO_PS, TX_HI_PS = 3367, 5400, 6000
PIX_SITE = 'IOPLL_X106_Y53_N346'
mk = open(os.path.join(root, 'de25/ip/make-ip.sh')).read().splitlines()
tx_defs = [l for l in mk if re.match(r'\s*PIX_TX_PS=', l)]
tx_ps = None
if len(tx_defs) != 1 or not re.fullmatch(r'\s*PIX_TX_PS=(\d+)\s*', tx_defs[0]):
    err('(T) de25/ip/make-ip.sh: PIX_TX_PS must be set once, to whole ps (found %s)' % (tx_defs or 'none'))
else:
    tx_ps = int(tx_defs[0].split('=')[1])
    if not TX_LO_PS <= tx_ps <= TX_HI_PS:
        err('(T) de25/ip/make-ip.sh: PIX_TX_PS %d ps is outside %d..%d (route A\'s window)' % (tx_ps, TX_LO_PS, TX_HI_PS))
    mp = re.findall(r'^`define\s+DE25_PIX_TX_PS\s+(\d+)\s*$', open(os.path.join(root, 'sys/de25/de25_map.vh')).read(), re.M)
    if mp != [str(tx_ps)]:
        err('(T) sys/de25/de25_map.vh: DE25_PIX_TX_PS %s, not make-ip.sh\'s PIX_TX_PS %d (de25_pll_seq\'s phase)' % (mp or 'missing', tx_ps))
pix = [l for l in no_comment(mk) if re.search(r'\bmkpll(_adv)?\s+de25_pll_pix\b', l)]
if len(pix) != 1 or not re.search(r'mkpll_adv\s+de25_pll_pix\s+50\s+297\s+5\s+"20 20@\$\{?PIX_TX_PS\}?ps"\s+'
                                   r'--component-parameter=gui_en_hvio_reconf=true\s*$', pix[0]):
    err('(T) de25/ip/make-ip.sh: de25_pll_pix is not made once as mkpll_adv 50 297 5 "20 20@${PIX_TX_PS}ps" with '
        'gui_en_hvio_reconf (found %s)' % (pix or 'none'))
if tx_ps is not None:
    print('lint-a5: (T) HDMI_TX_CLK: pll_pix outclk1 at %d ps (%.2f degrees), window %d..%d ps' % (
        tx_ps, tx_ps * 360.0 / (2 * TX_HALF_PS), TX_LO_PS, TX_HI_PS))

# ---- (U) a core's cascaded pll: de25/core_up, MISTER_DE25_UP and de25_pll_up.ip go together; pll_pix's is refused
up_file = os.path.exists(os.path.join(root, 'de25/core_up'))
IPS = set(e.value for e in QF if e.kind == 'IP_FILE')    # the project's IP_FILEs, as qfiles.py reads them
up_ip = 'de25/ip/de25_pll_up.ip' in IPS
if len(set([up_file, up_ip, 'MISTER_DE25_UP' in DEFS])) != 1:
    err('(U) de25/core_up (%s), the macro MISTER_DE25_UP (%s) and the qsf\'s de25/ip/de25_pll_up.ip line (%s) do not '
        'go together' % tuple('present' if x else 'absent' for x in (up_file, 'MISTER_DE25_UP' in DEFS, up_ip)))
if 'MISTER_DE25_UP' in DEFS and 'MISTER_DE25_VIDEO' not in DEFS:
    err('(U) MISTER_DE25_UP without MISTER_DE25_VIDEO: pll_up is built with the shell\'s PLLs')
if os.path.exists(os.path.join(root, 'de25/core_casc')) or 'MISTER_DE25_CASC' in DEFS:
    err('(U) de25/core_casc or MISTER_DE25_CASC: a core clock from pll_pix is refused on route A (de25/core_up)')
# a video PLL cascaded from the core's pll (de25/vid_casc), and a third video rate (de25/vid_alt2_mhz)
casc_file = os.path.exists(os.path.join(root, 'de25/vid_casc'))
if casc_file and (up_file or os.path.exists(os.path.join(root, 'de25/vid_mhz'))):
    err('(U) de25/vid_casc with de25/core_up or de25/vid_mhz: one cascade per project, and one second PLL')
if casc_file and 'de25/ip/de25_pll_vid.ip' not in IPS:
    err('(U) de25/vid_casc without the qsf\'s de25/ip/de25_pll_vid.ip line')
alt2 = [os.path.exists(os.path.join(root, 'de25/vid_alt2_mhz')), 'de25/ip/de25_pll_vid_alt2.ip' in IPS,
        'de25/ip/de25_clkmux4.ip' in IPS]
if len(set(alt2)) != 1:
    err('(U) de25/vid_alt2_mhz (%s), the qsf\'s de25/ip/de25_pll_vid_alt2.ip (%s) and de25/ip/de25_clkmux4.ip (%s) '
        'lines do not go together' % tuple('present' if x else 'absent' for x in alt2))
# a core with several clock rates (docs/DE25-RATES.md): the file, the IP, the qip and, with more than one row, the macro
rate = [os.path.exists(os.path.join(root, 'de25/rate_rows')), 'de25/ip/de25_pll_rate.ip' in IPS, 'de25/ip/de25_clksel.ip' in IPS,
        re.search(r'^\s*set_global_assignment\s+-name\s+QIP_FILE\s+"?(\./)?de25/de25_rates\.qip', '\n'.join(no_comment(qsf)), re.M) is not None]
if len(set(rate)) != 1:
    err('(U) de25/rate_rows (%s) and the qsf\'s lines for de25_pll_rate.ip (%s), de25_clksel.ip (%s) and de25_rates.qip (%s) '
        'do not go together' % tuple('present' if x else 'absent' for x in rate))
rate_n = sum(l.split('#')[0].split()[:1] in (['-'], ['T']) for l in open(os.path.join(root, 'de25/rate_rows'))) if rate[0] else 0
if (rate_n > 1) != ('MISTER_DE25_RATES' in DEFS):
    err('(U) de25/rate_rows has %d rows and MISTER_DE25_RATES is %s: the macro goes with more than one row' % (
        rate_n, 'set' if 'MISTER_DE25_RATES' in DEFS else 'not set'))

# ---- (P) pll_audio's location line: an HVIO IOPLL locks only on a reference that runs from user mode, and sys_top_de25
# gives it one (clk_br) only with the fabric memory built (docs/DE25.md, "The fabric-side LPDDR4"). Every IO96B site is
# at X63 (docs/DE25_PLL.md); the check after a fit is below
AUD_CLK_BR = {'MISTER_DE25_DDRAM2', 'MISTER_DE25_DDRAM2_CPU', 'MISTER_DE25_LP4B_PROBE'}
for l in no_comment(qsf):
    m = re.match(r'set_location_assignment\s+(IOPLL_\w+)\s+-to\s+(.*)', l)
    if m and re.search(r'\bpll_audio\b|de25_pll_audio', m.group(2)) and not m.group(1).startswith('IOPLL_X63_') and not DEFS & AUD_CLK_BR:
        err('(P) %s.qsf places pll_audio at %s, an HVIO IOPLL, and without the fabric memory (%s) its reference is '
            'CLK_50M\'s, which starts at the release: it does not lock. Use a free IO96B site (IOPLL_X63_Y0_N0, N84, N91)' % (
                PROJ, m.group(1), ', '.join(sorted(AUD_CLK_BR))))

# ---- (P) after a fit: every PLL and clock-control cell, its site and bank; BR's hash-preservation rule
fit = fit_report or os.path.join(root, 'output_files', PROJ + '.fit.rpt')
if fit_report and not os.path.exists(fit_report): err('(P) no fit report at %s' % fit_report)
# the lines every Quartus Prime Pro 26.3 fit report carries: its first line, the messages' header and the verdict
FIT_ANCHORS = ('Fitter report for ', '; Fitter Messages ;', 'Info: Quartus Prime Fitter was successful.')
if os.path.exists(fit):
    ft = open(fit, errors='replace').read().split('\n')
    missing = [a for k_, a in enumerate(FIT_ANCHORS)
               if not (ft and ft[0].startswith(a) if k_ == 0 else any(l.startswith(a) for l in ft))]
    if missing:
        err('(P) %s (%d bytes) is not a whole Quartus Prime Pro fit report: no line %s' % (
            rel(fit), os.path.getsize(fit), ', no line '.join(repr(a) for a in missing)))
    def table(title):
        # the data rows of the report table whose title row is `; <title> ;`, as lists of cells
        rows, i = [], next((k for k, l in enumerate(ft) if re.fullmatch(r';\s*%s\s*;' % re.escape(title), l.strip())), None)
        if i is None: return rows
        rules = 0
        for l in ft[i + 1:]:
            if l.startswith('+'):
                rules += 1
                if rules >= 3: break
                continue
            if not l.startswith(';'): break
            rows.append([c.strip() for c in l.strip().strip(';').split(';')])
        return rows
    def hz(v):
        # a fit report frequency ("2970.0 MHz", "148500.0 kHz", "24576271 Hz") in Hz, or None
        m = re.fullmatch(r'\s*([\d.]+)\s*(G|M|k|)Hz\s*', v or '')
        return float(m.group(1)) * {'G': 1e9, 'M': 1e6, 'k': 1e3, '': 1.0}[m.group(2)] if m else None
    def coord(site):
        m = re.search(r'_X(\d+)_Y(\d+)', site)
        return (int(m.group(1)), int(m.group(2))) if m else None
    iopins = []                                   # (name, bank, x, y): every placed I/O pin
    for t in ('Input Pins', 'Output Pins', 'Bidir Pins'):
        for r in table(t):
            if len(r) > 4 and r[0] != 'Name' and re.fullmatch(r'\d+', r[3] or '') and re.fullmatch(r'\d+', r[4] or ''):
                iopins.append((r[0], r[2], int(r[3]), int(r[4])))
    hps_banks = set(b for n, b, x, y in iopins if is_hps(n))
    def bank_at(xy):
        # the bank of the nearest placed I/O pin: an ESTIMATE, the fit report names no PLL's bank
        if not xy or not iopins: return '?', None
        d = sorted(((x - xy[0]) ** 2 + (y - xy[1]) ** 2, b) for n, b, x, y in iopins)
        near = sorted(set(b for dd, b in d if dd == d[0][0]))
        return '/'.join(near), d[0][0] ** 0.5
    plls, name = [], None
    for r in table('PLL Usage Summary'):
        if r and r[0] and not r[0].startswith('--'):
            name = r[0]; plls.append({'name': name})
        elif name and len(r) > 1 and r[0].startswith('-- IOPLL Location'): plls[-1]['site'] = r[1]
        elif name and len(r) > 1 and r[0].startswith('-- IOPLL Type'): plls[-1]['type'] = r[1]
        elif name and len(r) > 1 and r[0].startswith('-- IOPLL Reference Clock Frequency'): plls[-1]['ref'] = r[1]
        elif name and len(r) > 1 and r[0].startswith('-- IOPLL VCO Frequency'): plls[-1]['vco'] = r[1]
        elif name and len(r) > 1 and r[0].startswith('-- Output Clock Frequency'): plls[-1].setdefault('outs', []).append([r[1], '?'])
        elif name and len(r) > 1 and r[0].startswith('-- Phase Shift') and plls[-1].get('outs'): plls[-1]['outs'][-1][1] = r[1] + ' ps'
    # the location assignments of the project (the qsf and the pin script it sources), as (site, target)
    import fnmatch
    plocs = []
    for l in no_comment(qsf) + no_comment(pin_tcl):
        m = re.match(r'set_location_assignment\s+(\S+)\s+-to\s+(\S+)', l)
        if m: plocs.append((m.group(1), m.group(2).strip('{}"')))
    def placed(name):
        return [s_ for s_, t in plocs if fnmatch.fnmatchcase(name, t) or name.startswith(t + '|')]
    own_ip = re.compile(r'(^|\|)(hps|u_hps_subsys|u_emif_hps|emif\w*)\|')
    print('lint-a5: (P) after the fit (%s): PLLs and clock control; each bank is the nearest placed I/O pin\'s, a hint '
          'and not the proof (the hash is); HPS I/O banks %s' % (rel(fit), ' '.join(sorted(hps_banks)) or '?'))
    for q in plls:
        b, dist = bank_at(coord(q.get('site', '')))
        mine = not own_ip.search(q['name'])
        la = placed(q['name'])
        print('  PLL %s\n      site %s, bank %s (hint: nearest pin %.1f away), type %s, reference %s, %s' % (
            q['name'], q.get('site', '?'), b, dist or -1, q.get('type', '?'), q.get('ref', '?'),
            ('ours, location assigned %s' % ' '.join(la) if la else 'ours, NO location assignment') if mine
            else 'the HPS/EMIF IP\'s own (exempt)'))
        # the achieved output frequencies (148.5 MHz and 24.576 MHz are exact only if the fitter says so)
        print('      outputs %s' % (', '.join('%s at %s' % (f_, ph) for f_, ph in q.get('outs', [])) or '(not reported)'))
        # an HVIO IOPLL locks only on a reference that runs from user mode (de25/CLAUDE.md, Clocks and resets)
        if mine and q.get('type', '').startswith('HVIO'):
            if re.search(r'(^|\|)pll_audio\|', q['name']) and not DEFS & AUD_CLK_BR:
                err('(P) PLL %s fitted at %s, an HVIO IOPLL, and its reference is CLK_50M\'s (it starts at the release): '
                    'such an IOPLL does not lock' % (q['name'], q.get('site', '?')))
            elif re.search(r'(^|\|)emu\|', q['name']):
                print('      an HVIO IOPLL: the core gives it PLL_REFCLK and PLL_REFRST, not CLK_50M, and gates its outputs')
        # with the fabric memory de25_pll_guard recalibrates pll_ddr, and only an HVIO IOPLL has that port
        if (mine and re.search(r'(^|\|)pll_ddr\|', q['name']) and not q.get('type', '').startswith('HVIO')
                and DEFS & {'MISTER_DE25_DDRAM2', 'MISTER_DE25_DDRAM2_CPU', 'MISTER_DE25_LP4B_PROBE'}):
            err('(P) PLL %s fitted at %s (%s): with the fabric memory it needs an HVIO site (its reconfiguration port)' % (
                q['name'], q.get('site', '?'), q.get('type', '?')))
        if mine and rate_n > 1 and re.search(r'\|de25_pll_rate(\||$)', q['name']) and not q.get('type', '').startswith('HVIO'):
            err('(P) %s fitted at %s (%s): only an HVIO IOPLL has the reconfiguration port' % (
                q['name'], q.get('site', '?'), q.get('type', '?')))
        if mine and re.search(r'(^|\|)pll_up\|', q['name']) and not q.get('type', '').startswith('IO96B'):
            err('(U) pll_up fitted at %s (%s): a cascade\'s upstream needs an IO96B site' % (q.get('site', '?'), q.get('type', '?')))
        if (mine and casc_file and re.search(r'\|de25_pll_(core|vid)(\||$)', q['name'])
                and not q.get('type', '').startswith('IO96B')):
            err('(U) %s fitted at %s (%s): both ends of de25/vid_casc need an IO96B site' % (
                q['name'], q.get('site', '?'), q.get('type', '?')))
        if mine and re.search(r'(^|\|)pll_pix\|', q['name']) and q.get('site') != PIX_SITE:
            err('(P) pll_pix fitted at %s, not V16\'s own %s (route A: its reference is the ungated pad)' % (q.get('site', '?'), PIX_SITE))
        if mine and la and q.get('site') not in la:
            err('(P) PLL %s fitted at %s, not at its location assignment %s' % (q['name'], q.get('site', '?'), ' '.join(la)))
        if mine and re.search(r'(^|\|)de25_pll_pix\|', q['name']) and tx_ps is not None:
            outs, vco = q.get('outs', []), hz(q.get('vco', ''))
            ph = re.fullmatch(r'(\d+) ps', outs[1][1]) if len(outs) > 1 else None
            if not ph or abs((hz(outs[1][0]) or 0) - 148.5e6) > 1 or not vco:
                err('(T) %s: no second output at 148.5 MHz with a phase in ps, or no VCO frequency, in the fit report '
                    '(outputs %s, VCO %s)' % (q['name'], outs, q.get('vco', '?')))
            elif not TX_LO_PS <= int(ph.group(1)) <= TX_HI_PS:
                err('(T) %s: HDMI_TX_CLK fitted at %s ps, outside %d..%d (route A\'s window)' % (
                    q['name'], ph.group(1), TX_LO_PS, TX_HI_PS))
            elif abs(int(ph.group(1)) - tx_ps) > 1e12 / vco / 16:
                err('(T) %s: HDMI_TX_CLK fitted at %s ps, not PIX_TX_PS %d ps to the nearest step of %.1f ps (VCO %s): '
                    'the IP was not regenerated from de25/ip/make-ip.sh' % (q['name'], ph.group(1), tx_ps, 1e12 / vco / 8,
                                                                            q['vco']))
        if mine and not la:
            err('(P) PLL %s (fitted at %s) has no location assignment in the qsf (DESIGN.md 2.2: every PLL of ours is '
                'placed outside the HPS I/O banks)' % (q['name'], q.get('site', '?')))
    # the Fitter Summary's PLL count against the PLL Usage Summary's rows: a renamed or partial table never passes
    tp = [re.fullmatch(r';\s*Total PLLs\s*;\s*(\d+)\s*/[^;]*;', l.strip()) for l in ft if l.startswith('; Total PLLs')]
    if len(tp) < 1 or not tp[0]:
        err('(P) %s has no readable "; Total PLLs ; N / M" line in its Fitter Summary' % rel(fit))
    elif int(tp[0].group(1)) != len(plls):
        err('(P) %s: Total PLLs %s, but its PLL Usage Summary gives %d PLL row(s) (%s)' % (
            rel(fit), tp[0].group(1), len(plls), ', '.join(q['name'] for q in plls) or 'none'))
    # pll_pix: exactly one with the video macro (the qsf's macros, however its lines are written) or its IP listed;
    # and its outclk1, HDMI_TX_CLK, placed (de25_lw.sdc times the pixel bus against it)
    pix_wanted = 'MISTER_DE25_VIDEO' in QMACROS or 'de25/ip/de25_pll_pix.ip' in IPS
    pix_plls = [q['name'] for q in plls if re.search(r'(^|\|)de25_pll_pix\|', q['name'])]
    if pix_wanted and len(pix_plls) != 1:
        err('(T) MISTER_DE25_VIDEO or the qsf\'s de25/ip/de25_pll_pix.ip, but the fit report\'s PLL Usage Summary has %d '
            'de25_pll_pix PLLs (%s), not one: HDMI_TX_CLK\'s phase is not shown' % (len(pix_plls), ', '.join(pix_plls) or 'none'))
    if 'MISTER_DE25_VIDEO' in QMACROS and not any(re.search(r'\bpll_pix\|[^\s;]*(~O_OUT_CLK1|pll_pix_outclk1)\b', l) for l in ft):
        err('(T) MISTER_DE25_VIDEO, but %s shows no pll_pix outclk1 (~O_OUT_CLK1 or _outclk1): HDMI_TX_CLK is not driven by '
            'pll_pix, and the pixel bus has no output delays' % rel(fit))
    gl = [r for r in table('Global & Other Fast Signals Summary') if len(r) > 1 and r[0] != 'Name']
    for r in gl:
        if re.search(r'(clk_gate|clkctrl|clkena|de25_clkgate|CLKGATE_|IOPLL|PLL)', r[0] + r[1], re.I):
            b, dist = bank_at(coord(r[1]))
            print('  clock %s\n      site %s, bank %s (nearest pin %.1f away), region %s' %
                  (r[0], r[1], b, dist or -1, r[3] if len(r) > 3 else '?'))
    # the clock gates: every de25_clkgate the sources instantiate (as the build reads them) placed at a CLKGATE_ site
    placed_gates = {}
    for l in ft:
        m = re.match(r';\s*(\S+?\|de25_clkgate)\|\S*\s*;\s*(CLKGATE_X\d+_Y\d+_N\d+)\s*;', l)
        if m: placed_gates.setdefault(m.group(1), set()).add(m.group(2))
    for g, sites in sorted(placed_gates.items()):
        print('  clock gate %s at %s' % (g, ' '.join(sorted(sites))))
        if len(sites) != 1: err('(P) clock gate %s placed at %d sites (%s)' % (g, len(sites), ' '.join(sorted(sites))))
    if len(placed_gates) != len(gate_insts):
        err('(P) %d de25_clkgate instance(s) placed (%s), but the sources instantiate %d (%s)' % (
            len(placed_gates), ', '.join(sorted(placed_gates)) or 'none', len(gate_insts), ', '.join(gate_insts) or 'none'))
    if not plls: note('(P) the fit report lists no PLL: nothing to place')
else:
    note('(P) no fit report yet (%s): PLL sites are checked after a compile' % rel(fit))

print('lint-a5: %d files (%d ours, %d shared, %d core)' % (len(files), sum(kind(f) == 'ours' for f in files),
      sum(kind(f) == 'shared' for f in files), sum(kind(f) == 'core' for f in files)))
for n in notes: print('  LIST ' + n)
for e in errors: print('  ERROR ' + e)
if errors:
    print('lint-a5: FAIL (%d errors)' % len(errors)); sys.exit(1)
print('lint-a5: PASS (%d listed)' % len(notes))
PYEOF
