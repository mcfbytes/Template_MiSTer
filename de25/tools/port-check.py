# SPDX-License-Identifier: GPL-3.0-or-later
# A core's DE25 port (its de25/ files, de25/README.md) against the three things a port gets wrong without a word from
# Quartus: (a) a DE10 SDC_FILE silently left out, (b) an emu port list copied instead of included, (c) a PLL location
# assignment whose instance path names nothing, or a placed PLL of ours without one; and (d) a second SDRAM bus
# (MISTER_DUAL_SDRAM) whose core never reads SDRAM2_EN. Run from de25/tools/build.sh.
# usage: python3 -I de25/tools/port-check.py --pre REV | --post REV FIT_RPT STA_RPT
#   --pre   before the compile: (a), (b), and (c) against the sources (each path segment an instance or generate label
#           of the module above it, down to the IP_FILE's instance; below it is the IP's, checked after the fit)
#   --post  after it, also: each core SDC's get_clocks patterns against the STA report's Clocks panel, and (c) both
#           ways against the fit report's PLL Usage Summary. The PLL's site is lint-a5's (P) check, not this one.
# Exit 1 on any finding, one line each, prefixed "port-check:" ("port-check: info" lines are not). The file
# lists are de25/tools/qfiles.py's.
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'de25', 'tools'))
import qfiles  # noqa: E402

DE10_QIP = 'files.qip'                       # the core's DE10 file list (the Template's name, every core's)
DE25_QIP = 'de25/files_de25.qip'             # the core's DE25 file list
DISPOSITION = 'de25/sdc_disposition'         # what became of each DE10 SDC the DE25 build does not list
FRAMEWORK_SDC = 'de25/de25.sdc'              # with de25/de25.qip's SDC_FILEs: the framework's, not the core's
EMU_PORTS = 'sys/emu_ports.vh'

errors = []


def err(msg):
    errors.append(msg)
    print('port-check: ' + msg)


def finish():
    print('port-check: %s, %d finding%s' % ('FAILED' if errors else 'passed', len(errors),
                                            '' if len(errors) == 1 else 's'))
    sys.exit(1 if errors else 0)


def read(p):
    with open(os.path.join(ROOT, p), errors='replace') as fh:
        return fh.read()


def parse(p):
    try:
        return qfiles.parse(p, ROOT)
    except (qfiles.QFileError, OSError) as e:
        err('%s' % e)
        return None


# ---- a Verilog reader: comments out, `ifdef/`ifndef/`elsif/`else/`endif/`define/`undef evaluated ----
COMMENT = re.compile(r'"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*.*?\*/', re.S)
DIRECTIVE = re.compile(r'`(ifdef|ifndef|elsif|else|endif|define|undef|include)\b[ \t]*("[^"\n]*"|\w*)')
INCDIRS = ['.']                              # where an `include is looked for: the source list's directories
KEYWORDS = {'module', 'macromodule', 'endmodule', 'if', 'else', 'for', 'while', 'repeat', 'forever', 'case', 'casez',
            'casex', 'unique', 'priority', 'always', 'always_ff', 'always_comb', 'always_latch', 'assign', 'initial',
            'function', 'task', 'automatic', 'begin', 'end', 'return', 'input', 'output', 'inout', 'wire', 'reg',
            'logic', 'integer', 'int', 'bit', 'genvar', 'localparam', 'parameter', 'posedge', 'negedge', 'or', 'and',
            'not', 'signed', 'unsigned', 'typedef', 'struct', 'enum', 'void', 'wait', 'generate', 'endgenerate'}


def uncomment(text):
    return COMMENT.sub(lambda m: m.group(0) if m.group(0).startswith('"') else
                       ' ' + '\n' * m.group(0).count('\n'), text)


def evaluate(text, defs, where, depth=0):
    # TEXT with its conditional directives applied under the macro names DEFS (a set this updates for `define); an
    # `include stays in the text, and the file it names is read for its `define/`undef alone
    out, stack, active, pos = [], [], True, 0
    for m in DIRECTIVE.finditer(text):
        if active:
            out.append(text[pos:m.start()])
        d, name = m.group(1), m.group(2)
        pos = m.end() if d not in ('else', 'endif') else m.start() + 1 + len(d)
        if d == 'include':
            if active:
                out.append(m.group(0))
                inc = name.strip('"')
                for base in [os.path.dirname(where)] + INCDIRS:
                    q = os.path.normpath(os.path.join(base, inc))
                    if depth < 8 and inc and os.path.isfile(os.path.join(ROOT, q)):
                        evaluate(uncomment(read(q)), defs, q, depth + 1)
                        break
        elif d in ('ifdef', 'ifndef'):
            cond = (name in defs) == (d == 'ifdef')
            stack.append([active, active and cond])
            active = active and cond
        elif not stack and d in ('elsif', 'else', 'endif'):
            err('%s: `%s without `ifdef' % (where, d))
            return ''.join(out)
        elif d == 'elsif':
            active = stack[-1][0] and not stack[-1][1] and name in defs
            stack[-1][1] = stack[-1][1] or active
        elif d == 'else':
            active = stack[-1][0] and not stack[-1][1]
            stack[-1][1] = True
        elif d == 'endif':
            active = stack.pop()[0]
        else:                                # `define NAME body (to the end of the line, \ continues it) / `undef
            if active:
                (defs.add if d == 'define' else defs.discard)(name)
            while d == 'define':
                e = text.find('\n', pos)
                line, pos = text[pos:e if e >= 0 else len(text)], e + 1 if e >= 0 else len(text)
                if e < 0 or not line.rstrip().endswith('\\'):
                    break
    if stack:
        err('%s: `ifdef without `endif' % where)
    if active:
        out.append(text[pos:])
    return ''.join(out)


def close(text, i, op, cl):
    # TEXT[i] == op: the index after its matching cl
    d = 0
    for j in range(i, len(text)):
        d += (text[j] == op) - (text[j] == cl)
        if d == 0:
            return j + 1
    return len(text)


MODULE = re.compile(r'\b(?:macro)?module\s+(\w+)')
INST = re.compile(r'\b([A-Za-z_]\w*)\s*(#\s*\()?')
INST_TAIL = re.compile(r'\s*([A-Za-z_]\w*)\s*(?:\[[^\]]*\]\s*)?\(')
LABEL = re.compile(r'\bbegin\s*:\s*(\w+)')
ENTITY = re.compile(r'^\s*entity\s+(\w+)\s+is\b', re.I | re.M)


def modules(files, defs):
    # {module: (file, {instance: module type}, {generate/block labels}, body)} of the Verilog FILES, read in order
    # as the build reads them: a `define of one file holds in the files after it
    mods, defs = {}, set(defs)
    for f in files:
        if not os.path.exists(os.path.join(ROOT, f)):
            err('%s: listed, and not there' % f)
            continue
        text = evaluate(uncomment(read(f)), defs, f)
        blank = re.sub(r'"(?:\\.|[^"\\\n])*"', lambda q: '"' + ' ' * (len(q.group(0)) - 2) + '"', text)
        for m in MODULE.finditer(blank):         # strings blanked (same offsets): no module or instance inside one
            end = blank.find('endmodule', m.end())
            body = text[m.end():end if end >= 0 else len(text)]
            scan = blank[m.end():end if end >= 0 else len(text)]
            insts, i = {}, 0
            while True:
                n = INST.search(scan, i)
                if not n:
                    break
                i = n.end()
                if n.group(1) in KEYWORDS:
                    continue
                j = close(scan, n.end() - 1, '(', ')') if n.group(2) else n.end()
                t = INST_TAIL.match(scan, j)
                if t and t.group(1) not in KEYWORDS:
                    insts[t.group(1)] = n.group(1)
            if m.group(1) in mods:
                err('%s: module %s is also in %s' % (f, m.group(1), mods[m.group(1)][0]))
            mods[m.group(1)] = (f, insts, set(LABEL.findall(scan)), body)
    return mods


# ---- (a) SDC disposition ----
def sdc_disposition(e10, e25, eq):
    # E10: the DE10 files.qip's entries; E25: the qsf's (its qips read in place); EQ: de25/files_de25.qip's
    de10 = [(x.value, '%s:%d' % (x.src, x.line)) for x in e10 if x.kind == 'SDC_FILE']
    listed = set(x.value for x in e25 + eq if x.kind == 'SDC_FILE')
    disp = {}
    if os.path.exists(os.path.join(ROOT, DISPOSITION)):
        for n, line in enumerate(read(DISPOSITION).split('\n'), 1):
            s = line.strip()
            if not s or s.startswith('#'):
                continue
            f = [x.strip() for x in s.split('|', 2)]   # a reason may hold a |
            path = os.path.normpath(f[0]) if f[0] else ''
            if len(f) == 3 and f[1] == 'dropped' and path and f[2]:
                what = ('dropped', None)
            elif len(f) == 2 and path and re.fullmatch(r'ported as \S+', f[1]):
                what = ('ported', os.path.normpath(f[1][len('ported as '):]))
            else:
                err('%s:%d: not "<path>|dropped|<reason>" or "<path>|ported as <de25 path>": %s' % (DISPOSITION, n, s))
                continue
            if path in disp:
                err('%s:%d: %s has a second line' % (DISPOSITION, n, path))
            disp[path] = what + ('%s:%d' % (DISPOSITION, n),)
    names = set(p for p, _ in de10)
    for path, (what, to, at) in sorted(disp.items()):
        if path not in names:
            err('%s: %s is not an SDC_FILE of %s (a stale line)' % (at, path, DE10_QIP))
        elif what == 'dropped' and path in listed:
            err('%s: %s is marked dropped, and the DE25 build lists it' % (at, path))
        elif what == 'ported' and to not in listed:
            err('%s: %s is ported as %s, which neither %s nor its qsf lists as an SDC_FILE' % (at, path, to, DE25_QIP))
    for path, at in de10:
        if path not in listed and path not in disp:
            err('%s (%s): a DE10 SDC_FILE the DE25 build does not list and %s does not name: list it in %s after '
                'de25.sdc, or add "%s|dropped|<reason>" or "%s|ported as <de25 path>"' %
                (path, at, DISPOSITION, DE25_QIP, path, path))
    framework = {FRAMEWORK_SDC} | set(x.value for x in parse('de25/de25.qip') or [] if x.kind == 'SDC_FILE')
    core = [x.value for x in e25 + eq if x.kind == 'SDC_FILE' and x.value not in framework]
    core = [x for i, x in enumerate(core) if x not in core[:i]]
    print('port-check: info (a) %d DE10 SDC file%s: %s; the DE25 core SDCs: %s' %
          (len(de10), '' if len(de10) == 1 else 's', ', '.join(
              '%s %s' % (p, 'listed' if p in listed else disp[p][0] if p in disp else 'MISSING') for p, _ in de10)
              or 'none', ', '.join(core) or 'none'))
    return core


def glob_re(pat):
    # a get_clocks pattern: * and ? are wildcards, \c is c; brackets are literal, as in a bus index (sys_top.sdc's
    # *[0].* matches general[0].gpll), not Tcl string match's [set]
    out, i = [], 0
    while i < len(pat):
        c = pat[i]
        if c == '\\' and i + 1 < len(pat):
            out.append(re.escape(pat[i + 1]))
            i += 2
            continue
        out.append('.*' if c == '*' else '.' if c == '?' else re.escape(c))
        i += 1
    return re.compile(''.join(out) + r'\Z', re.S)


def sta_clocks(sta):
    # the clock names of every "Clocks" panel in the STA report
    names, state = [], 0
    with open(sta, errors='replace') as fh:
        for line in fh:
            f = line.split(';')
            if state == 0 and line.startswith(';') and len(f) >= 3 and f[1].strip() == 'Clocks':
                state = 1
            elif state == 1 and line.startswith(';') and len(f) >= 3 and f[1].strip() == 'Clock Name':
                state = 2
            elif state == 2 and line.startswith('+'):
                state = 3
            elif state == 3 and line.startswith(';') and len(f) >= 3:
                if f[1].strip():
                    names.append(f[1].strip())
            elif state == 3:
                state = 0
    return names


GET_CLOCKS = re.compile(r'\bget_clocks\s+((?:-\w+\s+)*)(\{[^}]*\}|"[^"]*"|[^\s\]\[;]+)')


def sdc_clocks(core, sta):
    if not os.path.exists(sta):
        err('%s: no STA report' % sta)
        return
    clocks = sta_clocks(sta)
    if not clocks:
        err('%s: no clock in a "Clocks" panel' % sta)
        return
    n = 0
    for sdc in core:
        if not os.path.exists(os.path.join(ROOT, sdc)):
            err('%s: listed for the DE25, and not there' % sdc)
            continue
        # comments out line by line, then the whole file: a braced pattern list may run over lines
        text = '\n'.join(re.sub(r'(^|;)\s*#.*$', r'\1', x) for x in read(sdc).split('\n'))
        for m in GET_CLOCKS.finditer(text):
            k = text.count('\n', 0, m.start()) + 1
            arg = m.group(2)
            pats = arg[1:-1].replace('\\\n', ' ').split() if arg[0] in '{"' else [arg]
            for p in pats:
                if p.startswith('-') or '$' in p or (arg[0] != '{' and '[' in p):
                    continue                     # an option (-nowarn alone), or a substitution: not a literal
                n += 1
                if not any(glob_re(p).match(c) for c in clocks):
                    err('%s:%d: get_clocks pattern %s matches no clock of %s\'s Clocks panel (%d clocks): an '
                        'IOPLL clock has another name than the Cyclone V PLL\'s (de25/README.md)' %
                        (sdc, k, p, sta, len(clocks)))
    print('port-check: info (a) %d literal get_clocks pattern%s in the core SDCs, against %d clocks' %
          (n, '' if n == 1 else 's', len(clocks)))


# ---- (b) emu's ports against sys/emu_ports.vh ----
DIRECTION = re.compile(r'^(input|output|inout)\b')
TYPEWORD = re.compile(r'^(wire|reg|logic|var|tri|signed|unsigned)\b')


def width(rng):
    # a packed range's width, from its text (or the text itself when its bounds are not plain integers)
    if not rng:
        return 1
    m = re.fullmatch(r'\[(.*):(.*)\]', rng)
    try:
        if m and all(re.fullmatch(r'[\d\s+\-*()]+', x) for x in m.groups()):
            return abs(eval(m.group(1)) - eval(m.group(2))) + 1
    except SyntaxError:
        pass
    return re.sub(r'\s+', '', rng)


def split_top(text, sep):
    out, d, s = [], 0, 0
    for i, c in enumerate(text):
        d += (c in '([{') - (c in ')]}')
        if c == sep and d == 0:
            out.append(text[s:i])
            s = i + 1
    out.append(text[s:])
    return [x.strip() for x in out if x.strip()]


def decls(items):
    # {port: (direction, width)} of ANSI declarations ITEMS; a bare name takes the one before it's direction and range
    ports, last = {}, (None, None)
    for it in items:
        s = it
        m = DIRECTION.match(s)
        d = m.group(1) if m else None
        s = s[m.end():].strip() if m else s
        while TYPEWORD.match(s):
            s = s[TYPEWORD.match(s).end():].strip()
        r = re.match(r'(\[[^\]]*\]\s*)+', s)
        rng = re.sub(r'\s+', '', r.group(0)) if r else ''
        s = s[r.end():].strip() if r else s
        name = re.match(r'(\w+)', s)
        if not name:
            continue
        if d is None:
            d, rng = last[0], (rng or last[1] or '')
        last = (d, rng)
        ports[name.group(1)] = (d, width(rng) if rng.count('[') <= 1 else rng)
    return ports


def emu_ports(mods, defs):
    emus = [m for m in mods if m == 'emu']
    if not emus:
        err('(b) no module emu in the DE25 source list (%s)' % DE25_QIP)
        return
    f, _, _, body = mods['emu']
    if 'MISTER_DUAL_SDRAM' in defs:
        # (d) the shell lets go of the module's clock, address and command pins; SDRAM2_DQ only the core can release
        if not re.search(r'\bSDRAM2_EN\b', re.sub(r'\b(?:input|output|inout)\b[^;]*;', ' ', body[body.find(';'):])):
            err('(d) %s: MISTER_DUAL_SDRAM, and emu never reads SDRAM2_EN: with no module declared (SW[3] down) nothing '
                'stops the core driving SDRAM2_DQ into JP2' % f)
        else:
            print('port-check: info (d) emu (%s) reads SDRAM2_EN' % f)
    i = re.match(r'\s*(#\s*\()?', body)
    j = close(body, i.end() - 1, '(', ')') if i.group(1) else 0
    k = body.find('(', j)
    plist = body[k + 1:close(body, k, '(', ')') - 1] if k >= 0 else ''
    if re.search(r'`include\s+"(?:[^"]*/)?emu_ports\.vh"', plist):
        print('port-check: info (b) module emu (%s) includes %s' % (f, EMU_PORTS))
        return
    want = decls(split_top(re.sub(r'`\w+', ' ', evaluate(uncomment(read(EMU_PORTS)), set(defs), EMU_PORTS)), ','))
    items = split_top(plist, ',')
    if items and not any(DIRECTION.match(x) for x in items):     # non-ANSI: the declarations are in the body
        names = set(re.match(r'\w+', x).group(0) for x in items if re.match(r'\w+', x))
        have = {}
        for m in re.finditer(r'\b(?:input|output|inout)\b[^;]*;', body):
            have.update(decls(split_top(m.group(0)[:-1], ',')))
        have = {n: v for n, v in have.items() if n in names}
        for n in sorted(names - set(have)):
            err('(b) %s: emu port %s has no input/output/inout declaration' % (f, n))
    else:
        have = decls(items)
    for n in sorted(set(want) | set(have)):
        if n not in have:
            err('(b) %s: emu has no port %s (%s: %s %s)' % (f, n, EMU_PORTS, want[n][0], want[n][1]))
        elif n not in want:
            err('(b) %s: emu port %s is not in %s under this qsf\'s macros' % (f, n, EMU_PORTS))
        elif have[n] != want[n]:
            err('(b) %s: emu port %s is %s %s, %s has %s %s%s' %
                (f, n, have[n][0], have[n][1], EMU_PORTS, want[n][0], want[n][1],
                 ' (HPS_BUS is [383:0] under MISTER_LW: a [45:0] copy leaves the LW window unconnected)'
                 if n == 'HPS_BUS' else ''))
    print('port-check: info (b) module emu (%s) declares its own ports: %d compared with %s' %
          (f, len(want), EMU_PORTS))


# ---- (c) PLL location assignments ----
LOCATION = re.compile(r'^\s*set_location_assignment\s+(\S+)\s+-to\s+("([^"]*)"|\{([^{}]*)\}|(\S+))\s*(?:;\s*#.*)?$')


def pll_targets(qsf):
    out = []
    for n, line in enumerate(read(qsf).split('\n'), 1):
        s = line.strip()
        if not s.startswith('set_location_assignment'):
            continue
        m = LOCATION.match(s)
        if not m:
            err('%s:%d: a set_location_assignment this check cannot read: %s' % (qsf, n, s))
            continue
        target = m.group(3) or m.group(4) or m.group(5)
        if m.group(1).startswith('IOPLL_') or re.search(r'iopll', target.split('|')[-1], re.I):
            out.append((target, m.group(1), '%s:%d' % (qsf, n)))
    return out


def walk(path, top, mods, ips, vhdl):
    # PATH from module TOP: ('ip', type, rest) at an IP_FILE's instance, ('opaque', type, rest) at a VHDL entity,
    # ('missing', piece, module) at a segment that names nothing, ('unknown', type, rest), or ('source', module, '')
    cur = top
    segs = path.split('|')
    for k, seg in enumerate(segs):
        f, insts, labels, _ = mods[cur]
        pieces = [re.sub(r'\[[^\]]*\]$', '', x) for x in seg.split('.')]
        for g in pieces[:-1]:
            if g not in labels and not re.fullmatch(r'genblk\d+', g):
                return ('missing', g, cur)
        leaf = pieces[-1]
        if leaf not in insts:
            return ('missing', leaf, cur)
        t = insts[leaf]
        rest = '|'.join(segs[k + 1:])
        if t in ips:
            return ('ip', t, rest)
        if t in vhdl:
            return ('opaque', t, rest)
        if t not in mods:
            return ('unknown', t, rest)
        cur = t
    return ('source', cur, '')


def is_iopll(ip_file):
    # an IP_FILE written by make-ip.sh as altera_iopll (before it is written: by its name)
    p = os.path.join(ROOT, ip_file)
    if os.path.exists(p):
        return 'altera_iopll' in read(ip_file)
    return 'pll' in os.path.basename(ip_file)


def placed_plls(fit):
    names, state = [], 0
    with open(fit, errors='replace') as fh:
        for line in fh:
            f = line.split(';')
            if state == 0 and line.startswith(';') and len(f) >= 3 and f[1].strip() == 'PLL Usage Summary':
                state = 1
            elif state in (1, 2) and line.startswith('+'):
                state += 1
            elif state == 3 and line.startswith('+'):
                state = 0
            elif state == 3 and line.startswith(';') and len(f) >= 3:
                n = f[1].strip()
                if n and not n.startswith('--') and n not in names:
                    names.append(n)
    return names


def main():
    a = sys.argv[1:]
    if not ((len(a) == 2 and a[0] == '--pre') or (len(a) == 4 and a[0] == '--post')):
        print('usage: port-check.py --pre REV | --post REV FIT_RPT STA_RPT', file=sys.stderr)
        sys.exit(2)
    post, rev = a[0] == '--post', a[1]
    qsf = rev + '.qsf'
    for f in (qsf, DE10_QIP, DE25_QIP):
        if not os.path.exists(os.path.join(ROOT, f)):
            err('%s: not there (the per-core DE25 files: de25/README.md)' % f)
    if errors:
        finish()
    e25, e10, eq = parse(qsf), parse(DE10_QIP), parse(DE25_QIP)
    if e25 is None or e10 is None or eq is None:
        finish()
    defs = qfiles.macros(e25)

    core = sdc_disposition(e10, e25, eq)
    if post:
        sdc_clocks(core, a[3])

    src = [x.value for x in e25 if x.kind in ('SYSTEMVERILOG_FILE', 'VERILOG_FILE')]
    INCDIRS.extend(sorted(set(os.path.dirname(x) or '.' for x in src)))
    vhdl = set()
    for x in e25:
        if x.kind == 'VHDL_FILE' and os.path.exists(os.path.join(ROOT, x.value)):
            vhdl |= set(ENTITY.findall(read(x.value)))
    mods = modules(src, defs)
    emu_ports(mods, defs)

    ipf = {os.path.splitext(os.path.basename(x.value))[0]: x.value for x in e25 if x.kind == 'IP_FILE'}
    m = re.search(r'^\s*set_global_assignment\s+-name\s+TOP_LEVEL_ENTITY\s+"?(\w+)"?', read(qsf), re.M)
    top = m.group(1) if m else None
    if top not in mods:
        err('(c) %s: TOP_LEVEL_ENTITY %s is not a module of the source list' % (qsf, top))
        finish()
    targets = pll_targets(qsf)
    for path, site, at in targets:
        r = walk(path, top, mods, ipf, vhdl)
        if r[0] == 'missing':
            err('(c) %s: %s -> %s: no instance or generate label %s in module %s (%s)' %
                (at, site, path, r[1], r[2], mods[r[2]][0]))
        elif r[0] == 'unknown':
            print('port-check: info (c) %s: %s -> %s: reaches %s, neither a module of the source list nor an IP_FILE: '
                  'not resolved below it (--post checks the name)' % (at, site, path, r[1]))
        elif r[0] == 'source':
            err('(c) %s: %s -> %s: ends in module %s, not inside a PLL IP' % (at, site, path, r[1]))
        elif r[0] == 'ip' and not r[2]:
            err('(c) %s: %s -> %s: ends at the IP instance; a PLL target names its IOPLL atom inside it' %
                (at, site, path))
        elif r[0] == 'ip' and not is_iopll(ipf[r[1]]):
            err('(c) %s: %s -> %s: reaches %s, which is not an IOPLL (%s)' % (at, site, path, r[1], ipf[r[1]]))
    print('port-check: info (c) %d PLL location assignment%s checked against the source hierarchy' %
          (len(targets), '' if len(targets) == 1 else 's'))
    if post:
        fit = a[2]
        if not os.path.exists(fit):
            err('(c) %s: no fit report' % fit)
            finish()
        placed = placed_plls(fit)
        if not placed:
            err('(c) %s: no PLL Usage Summary rows' % fit)
        ours = [p for p in placed if walk(p, top, mods, ipf, vhdl)[0] == 'ip' and
                is_iopll(ipf[walk(p, top, mods, ipf, vhdl)[1]])]
        tset = set(t for t, _, _ in targets)
        for path, site, at in targets:
            if path not in placed:
                err('(c) %s: %s -> %s: no PLL of that name in %s\'s PLL Usage Summary' % (at, site, path, fit))
        for p in ours:
            if p not in tset:
                err('(c) %s: placed PLL %s has no location assignment in %s' % (fit, p, qsf))
        print('port-check: info (c) after the fit: %d placed PLLs, %d of ours (an IOPLL IP_FILE of the qsf)' %
              (len(placed), len(ours)))
    finish()


main()
