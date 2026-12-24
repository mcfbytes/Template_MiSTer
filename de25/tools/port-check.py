# SPDX-License-Identifier: GPL-3.0-or-later
# A core's DE25 port (its de25/ files, de25/README.md) against the things a port gets wrong without a word from Quartus:
# (a) a DE10 SDC_FILE or VERILOG_MACRO silently left out, or a listed SDC file that is not there, (b) an emu port list
# copied instead of included, (c) a PLL location assignment whose instance path names nothing or whose site is in bank
# 3A, or a placed PLL of ours without one; and after the fit (d) a PLL output that is not the frequency or phase asked
# for, (e) an SDRAM pin without its registers in the I/O cell, (f) a DDRAM_CLK or DDRAM2_CLK above what the port's
# clock crossings are bounded for. Before the compile also (g): a second SDRAM bus (MISTER_DUAL_SDRAM) whose core never
# reads SDRAM2_EN. Run from de25/tools/build.sh.
# usage: python3 -I de25/tools/port-check.py --pre REV | --post REV FIT_RPT STA_RPT [SYN_RPT]
#   --pre   before the compile: (a), (b), and (c) against the sources (each path segment an instance or generate label
#           of the module above it, down to the IP_FILE's instance; below it is the IP's, checked after the fit)
#   --post  after it, also: each core SDC's get_clocks patterns against the STA report's Clocks panel, (c) both ways
#           against the fit report's PLL Usage Summary, and (d) to (f). SYN_RPT (default: FIT_RPT's, .syn.rpt) names
#           the constant and the disabled pins. That a PLL sits where the qsf puts it is lint-a5's (P) check.
# The core's files it reads, beside the build's: de25/de10_revision (the DE10 project whose SDC files and macros (a)
# compares), de25/sdc_disposition, and where they are needed de25/macro_disposition (<MACRO>|not set|<reason>, or
# <MACRO>|other value|<reason>), de25/pll_accept (<IP>|<output>|<MHz>|<reason>), de25/sdram_io.allow (<pin>|<reason>).
# Exit 1 on any finding, one line each, prefixed "port-check:" ("port-check: info" lines are not). The file
# lists are de25/tools/qfiles.py's.
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'de25', 'tools'))
import qfiles  # noqa: E402

DE10_REV = 'de25/de10_revision'              # one line: the DE10 project's revision, "NES" for NES.qsf
DE25_QIP = 'de25/files_de25.qip'             # the core's DE25 file list
DISPOSITION = 'de25/sdc_disposition'         # what became of each DE10 SDC the DE25 build does not list
MACROS = 'de25/macro_disposition'            # what became of each DE10 VERILOG_MACRO the DE25 qsf does not set alike
PLL_ACCEPT = 'de25/pll_accept'               # the PLL outputs whose nearest frequency the core accepts
SDRAM_ALLOW = 'de25/sdram_io.allow'          # the SDRAM pins the core drives or reads without an I/O register
SYS_QIP = 'sys/sys.qip'                      # the DE10 framework's file list: its SDC files are not the core's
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


# ---- (a) what the DE10 project builds with ----
SOURCE = re.compile(r'^\s*source\s+(?:"([^"]*)"|\{([^{}]*)\}|(\S+))\s*(?:;\s*#.*)?$')


def rows(path, forms):
    # the lines of a core's disposition file as cell lists: comments and blank lines out, FORMS its help text
    out = []
    if os.path.exists(os.path.join(ROOT, path)):
        for n, line in enumerate(read(path).split('\n'), 1):
            if line.strip() and not line.strip().startswith('#'):
                f = [x.strip() for x in line.strip().split('|', forms.count('|'))]
                if len(f) != forms.count('|') + 1 or not all(f):
                    err('%s:%d: not "%s": %s' % (path, n, forms, line.strip()))
                else:
                    out.append((f, '%s:%d' % (path, n)))
    return out


def de10_entries():
    # the SDC_FILE and VERILOG_MACRO entries of the DE10 revision's qsf and all it sources or lists, without sys/sys.qip
    if not os.path.exists(os.path.join(ROOT, DE10_REV)):
        err('(a) no %s: one line, the revision the DE10 release is built from (one of: %s)' % (DE10_REV, ', '.join(
            sorted(f[:-4] for f in os.listdir(ROOT) if f.endswith('.qsf') and not re.search(r'_(DE25|Q13)\w*\.qsf$', f)))))
        return None
    lines = [x.strip() for x in read(DE10_REV).split('\n') if x.strip() and not x.strip().startswith('#')]
    more = [x.split(None, 1)[1] for x in lines[1:] if re.match(r'source\s+\S', x)]
    if not lines or not re.fullmatch(r'[\w.+-]+', lines[0]) or len(more) != len(lines) - 1:
        err('(a) %s: not one revision name, then only "source <file>" lines' % DE10_REV)
        return None
    if not os.path.exists(os.path.join(ROOT, lines[0] + '.qsf')) or lines[0].endswith('_DE25'):
        err('(a) %s: %s.qsf is not there, or is the DE25 project' % (DE10_REV, lines[0]))
        return None
    out, seen = [], set()

    def visit(path, at):
        path = os.path.normpath(path)
        if path in seen or path == SYS_QIP:
            return
        seen.add(path)
        if not os.path.isfile(os.path.join(ROOT, path)):
            err('(a) %s: reads %s, which is not there: its SDC files and macros are not compared' % (at, path))
            return
        try:
            entries = qfiles.parse(path, ROOT, only={'SDC_FILE', 'VERILOG_MACRO', 'QIP_FILE', 'SOURCE_TCL_SCRIPT_FILE'})
        except qfiles.QFileError as e:
            err('(a) %s' % e)
            return
        todo = [(e.line, e) for e in entries]
        for n, line in enumerate(read(path).split('\n'), 1):
            m = SOURCE.match(line)
            if m:
                todo.append((n, m.group(1) or m.group(2) or m.group(3)))
            elif re.match(r'\s*source\b', line) or re.match(
                    r'\s*[^#\s].*\bset_global_assignment\b.*\b(SDC_FILE|VERILOG_MACRO|QIP_FILE)\b', line):
                err('(a) %s:%d: a line this cannot read: %s' % (path, n, line.strip()))
        for n, e in sorted(todo, key=lambda x: x[0]):      # in file order: a macro's last value stands
            where = '%s:%d' % (path, n)
            if isinstance(e, str) and re.search(r'[$\[]', e):
                if more:
                    visit(more.pop(0), DE10_REV)
                else:
                    err('(a) %s: "source %s" names a file this cannot work out: add "source <that file>" to %s' %
                        (where, e, DE10_REV))
            elif isinstance(e, str):
                visit(e, where)
            elif e.kind in ('QIP_FILE', 'SOURCE_TCL_SCRIPT_FILE'):
                visit(e.value, where)
            elif e.kind == 'VERILOG_MACRO' or e.value not in [x.value for x in out if x.kind == 'SDC_FILE']:
                out.append(e)
    visit(lines[0] + '.qsf', DE10_REV)
    print('port-check: info (a) the DE10 project: %s.qsf, %d files read' % (lines[0], len(seen)))
    return out


def macro_disposition(e10, e25):
    def table(entries):
        # NAME alone is NAME=1's twin here: an `ifdef cannot tell them apart
        t = {}
        for e in entries:
            if e.kind == 'VERILOG_MACRO':
                name, _, v = e.value.partition('=')
                t[name] = (v or '1', '%s:%d' % (e.src, e.line))
        return t
    old, new, disp = table(e10), table(e25), {}
    for (name, what, _), at in rows(MACROS, '<MACRO>|not set or other value|<reason>'):
        if what not in ('not set', 'other value'):
            err('%s: "%s" is neither "not set" nor "other value"' % (at, what))
        elif name in disp:
            err('%s: %s has a second line' % (at, name))
        disp[name] = (what, at)
    said = []
    for name, (v, at) in sorted(old.items()):
        now = 'not set' if name not in new else 'other value' if new[name][0] != v else None
        want = disp.pop(name, (None, None))
        if now == want[0]:
            said.append('%s %s' % (name, now or 'set'))
        elif now is None:
            err('%s: %s is set alike in both projects (a stale line)' % (want[1], name))
        else:
            err('(a) %s: the DE10 build sets the macro %s=%s, the DE25 build %s: set it in the DE25 qsf, or add '
                '"%s|%s|<reason>" to %s' % (at, name, v, 'does not' if now == 'not set' else 'sets ' + new[name][0],
                                            name, now, MACROS))
    for name, (_, at) in sorted(disp.items()):
        err('%s: %s is not a macro of the DE10 project (a stale line)' % (at, name))
    print('port-check: info (a) %d DE10 macro%s: %s' % (len(old), '' if len(old) == 1 else 's', ', '.join(said) or 'none'))


def sdc_disposition(e10, e25, eq):
    # E10: de10_entries(); E25: the qsf's (its qips read in place); EQ: de25/files_de25.qip's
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
            err('%s: %s is not an SDC_FILE of the DE10 project (a stale line)' % (at, path))
        elif what == 'dropped' and path in listed:
            err('%s: %s is marked dropped, and the DE25 build lists it' % (at, path))
        elif what == 'ported' and to not in listed:
            err('%s: %s is ported as %s, which neither %s nor its qsf lists as an SDC_FILE' % (at, path, to, DE25_QIP))
    for path, at in de10:
        if path not in listed and path not in disp:
            err('%s (%s): a DE10 SDC_FILE the DE25 build does not list and %s does not name: list it in %s after '
                'de25.sdc, or add "%s|dropped|<reason>" or "%s|ported as <de25 path>"' %
                (path, at, DISPOSITION, DE25_QIP, path, path))
    gone = set()
    for x in e25 + eq:
        if x.kind == 'SDC_FILE' and x.value not in gone and not os.path.isfile(os.path.join(ROOT, x.value)):
            gone.add(x.value)
            err('(a) %s:%d: lists the SDC file %s, which is not there: Quartus builds on without its constraints' %
                (x.src, x.line, x.value))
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
            continue                             # sdc_disposition() has said so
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
        # (g) the shell lets go of the module's clock, address and command pins; SDRAM2_DQ only the core can release
        if not re.search(r'\bSDRAM2_EN\b', re.sub(r'\b(?:input|output|inout)\b[^;]*;', ' ', body[body.find(';'):])):
            err('(g) %s: MISTER_DUAL_SDRAM, and emu never reads SDRAM2_EN: with no module declared (SW[3] down) nothing '
                'stops the core driving SDRAM2_DQ into JP2' % f)
        else:
            print('port-check: info (g) emu (%s) reads SDRAM2_EN' % f)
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


# bank 3A's IOPLLs: the HPS memory's controller has one, and a PLL of ours at the other changes the HPS IO hash
BANK_3A = ('IOPLL_X63_Y53_N0', 'IOPLL_X63_Y53_N84')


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


def panel(path, title):
    # the rows of the report's panel TITLE as cell lists, its header row first (the cells' outer blanks removed)
    out, on = [], False
    with open(path, errors='replace') as fh:
        for line in fh:
            if line.startswith(';'):
                f = line.rstrip().strip(';').split(';')
                if on:
                    out.append([x.strip() for x in f])
                elif len(f) == 1:
                    on = f[0].strip() == title
            elif on and not line.startswith('+'):
                break
    return out


# ---- (d) each PLL output of ours against the files make-ip.sh reads ----
REF_MHZ = 50.0                               # BF23, the one reference make-ip.sh accepts


def numbers(path):
    p = os.path.join(ROOT, path)
    return read(path).split() if os.path.exists(p) and read(path).strip() else None


def outputs(tokens, f):
    # "X" or "X@Pps" per output: [(MHz, ps)], MHz = F(X)
    out = []
    for t in tokens:
        x, _, ph = t.partition('@')
        out.append((f(float(x)), float(ph[:-2] if ph else 0)))
    return out


def wanted_plls():
    # {IP: [(MHz, ps)]} of the PLLs a core's files ask for (make-ip.sh's rules, which has checked them)
    w = {}
    up, casc = numbers('de25/core_up'), numbers('de25/vid_casc')
    core = numbers('de25/core_mhz') or ['20']
    if up:
        um, un, uc, m, n = [float(x) for x in up[:5]]
        ref = REF_MHZ * um / un / uc
        w['de25_pll_up'] = [(ref, 0.0)]
        w['de25_pll_core'] = outputs(up[5:], lambda c: ref * m / n / c)
    else:
        w['de25_pll_core'] = outputs(core, float)
    if casc:
        s, m, n = int(casc[0]), float(casc[1]), float(casc[2])
        w['de25_pll_vid'] = outputs(casc[3:], lambda c: float(core[s]) * m / n / c)
    for name in ('vid', 'vid_alt', 'vid_alt2'):
        v = numbers('de25/%s_mhz' % name)
        if v:
            w['de25_pll_' + name] = outputs(v, float)
    if os.path.exists(os.path.join(ROOT, 'de25/rate_rows')):      # the timed row (docs/DE25-RATES.md)
        rows = [x.split('#')[0].split() for x in read('de25/rate_rows').split('\n')]
        rows = [x for x in rows if x and x[0] in ('-', 'T')]
        t = next(x for x in rows if x[0] == 'T' or len(rows) == 1)
        w['de25_pll_rate'] = outputs(t[5:], lambda c: REF_MHZ * float(t[3]) / float(t[4]) / c)
    w['de25_pll_ddr'] = [(100.0, 0.0)] + outputs(numbers('de25/ddr_fast_mhz') or [], float)
    return w


def hz(v):
    m = re.fullmatch(r'([\d.]+)\s*(G|M|k|)Hz', v)
    return float(m.group(1)) * {'G': 1e9, 'M': 1e6, 'k': 1e3, '': 1.0}[m.group(2)] if m else None


def pll_outputs(fit, ipf):
    try:
        want = wanted_plls()
    except (ValueError, IndexError, ZeroDivisionError) as e:
        err('(d) a PLL file of de25/ cannot be read (%s): make-ip.sh has the forms' % e)
        return
    accept = {}
    for (ip, n, mhz, _), at in rows(PLL_ACCEPT, '<IP>|<output>|<MHz>|<reason>'):
        if ip not in want or not n.isdigit() or int(n) >= len(want[ip]) or not re.fullmatch(r'\d+(\.\d+)?', mhz):
            err('%s: no output %s of %s, or %s is not a frequency in MHz' % (at, n, ip, mhz))
            continue
        accept[ip, int(n)] = float(mhz)
    plls, cur = [], None
    for r in panel(fit, 'PLL Usage Summary'):
        if r[0] and not r[0].startswith('--'):
            m = re.search(r'\|(de25_pll_\w+)\|[^|]*$', r[0])
            cur = {'ip': m.group(1) if m else None, 'vco': None, 'out': []}
            plls.append(cur)
        elif cur is not None and len(r) > 1:
            if r[0] == '-- IOPLL VCO Frequency':
                cur['vco'] = hz(r[1])
            elif r[0] == '-- Output Clock Frequency':
                cur['out'].append([hz(r[1]), None])
            elif r[0] == '-- Phase Shift (ps)' and cur['out'] and re.fullmatch(r'\d+', r[1]):
                cur['out'][-1][1] = float(r[1])
    n = 0
    for pll in plls:
        ip, got, vco = pll['ip'], pll['out'], pll['vco']
        if ip not in want or ip not in ipf:
            continue                                 # the EMIFs', pll_pix's and pll_audio's: lint-a5's (T), the shell's
        outs = want[ip]
        if len(got) > len(outs) or not got or not vco:
            err('(d) %s: %s has %d outputs in the fit report, de25/ asks for %d' % (fit, ip, len(got), len(outs)))
            continue
        k = 0
        for g, ph in got:                            # an output nothing uses may be left out: the next that fits
            first, ask = k, accept.get((ip, k), outs[k][0])
            while True:
                f, p = accept.get((ip, k), outs[k][0]) * 1e6, outs[k][1]
                period = 1e12 / f
                off = abs((ph or 0) - p) % period
                good = (g is not None and ph is not None and abs(g - f) <= f * 1e-6 + 2 and
                        min(off, period - off) <= 1e12 / vco / 16 + 1)
                if good or len(got) == len(outs) or k + 1 >= len(outs):
                    break
                k += 1
            if not good:
                err('(d) %s: %s output %d is %s MHz at %s ps, de25/ asks for %.6f MHz at %.0f ps: a core clock at '
                    'another speed (the nearest one is accepted with "%s|%d|<MHz>|<reason>" in %s)' %
                    (fit, ip, first, '%.6f' % (g / 1e6) if g else '?', '%.0f' % ph if ph is not None else '?',
                     ask, outs[first][1], ip, first, PLL_ACCEPT))
                k = first
            n += 1
            k = min(k + 1, len(outs) - 1)
    print('port-check: info (d) %d PLL outputs compared with de25/\'s files' % n)


# ---- (e) the SDRAM pins' registers in the I/O cells ----
def sdram_io(fit, syn):
    # these pins have no timing constraint (de25_pins.tcl): their timing is the I/O cell register's, or unknown
    allow = {}
    for (pin, _), at in rows(SDRAM_ALLOW, '<pin>|<reason>'):
        allow[pin] = at
    if not os.path.exists(syn):
        err('(e) %s: no synthesis report, which names the constant pins' % syn)
        return
    const, off = set(), set()
    with open(syn, errors='replace') as fh:
        for line in fh:
            m = re.match(r'\s*Warning \(13410\): Pin "(\w+)(?:\[(\d+)(?:\.\.(\d+))?\])?" is stuck at', line)
            if m and m.group(2) is None:
                const.add(m.group(1))
            elif m:
                lo, hi = sorted((int(m.group(2)), int(m.group(3) or m.group(2))))
                const |= set('%s[%d]' % (m.group(1), i) for i in range(lo, hi + 1))
            m = re.match(r'\s*Warning \(13010\): Node "sys_top\|emu\|(SDRAM_[\w\[\]]+)(?:~synth)?"', line)
            if m:
                off.add(m.group(1))              # tied to 'Z: "buffers permanently disabled"
    pins = {}
    for title in ('Input Pins', 'Output Pins', 'Bidir Pins'):
        t = panel(fit, title)
        for r in t[1:]:
            if r[0].startswith('SDRAM_') and len(r) == len(t[0]):
                pins[r[0]] = dict(zip(t[0], r))
    dq = sorted(p for p in pins if p.startswith('SDRAM_DQ['))
    if len(dq) != 16 or 'SDRAM_CLK' not in pins:
        err('(e) %s: %d SDRAM_DQ pins and %s SDRAM_CLK in its pin tables, not 16 and one' %
            (fit, len(dq), 'one' if 'SDRAM_CLK' in pins else 'no'))
        return
    regs = {'Input Register': 'input', 'Output Register': 'output', 'Output Enable Register': 'output enable'}
    unused = all(not any(pins[p].get(c) == 'yes' for c in regs) and pins[p].get('Output Enable Source', '-') == '-' and
                 pins[p].get('Registered Fan-Out', '0') == pins[p].get('Combinational Fan-Out', '0') == '0' for p in dq)
    # no clock: a constant, or 'Z in both reports. While the clock runs, a pin left at 'Z floats and is reported below
    clk = pins['SDRAM_CLK']
    stopped = 'SDRAM_CLK' in const or ('SDRAM_CLK' in off and clk.get('TRI Primitive') == 'yes' and
                                       clk.get('Output Register') == 'no')
    if unused and stopped:
        print('port-check: info (e) this core does not use the SDRAM')
        return
    n, used = 0, set()
    for p in sorted(pins):
        if p in ('SDRAM_CLK', 'SDRAM_CKE') or p in const:
            continue
        need = regs if p in dq else {'Output Register': 'output'}
        miss = [need[c] for c in need if pins[p].get(c) != 'yes']
        n += 1
        if miss and p in allow:
            used.add(p)
        elif miss:
            err('(e) %s: %s has no %s register in its I/O cell: its delay, and the capture phase that works, change from '
                'fit to fit (register it in the core, or "%s|<reason>" in %s)' % (fit, p, ' and no '.join(miss), p, SDRAM_ALLOW))
    for p in sorted(set(allow) - used):
        err('%s: %s has its registers, or is no driven SDRAM pin (a stale line)' % (allow[p], p))
    print('port-check: info (e) %d driven SDRAM pins, %d without a register and allowed; %d constant' %
          (n, len(used), len([p for p in pins if p in const])))


# ---- (f) the DDR ports' client clocks ----
# the ports' Gray pointers are bounded to 0.8 of a period of these (de25_lw.sdc): ddr_axi4 5 ns, ddr_ll 3 ns
DDR_LIMITS = ((r'ddr_axi4\|p_ram1\|f_cmd\|', 'DDRAM_CLK', 160.0), (r'lp4b\|b_axi\|p_ram1\|f_cmd\|', 'DDRAM2_CLK', 160.0),
              (r'ddr_ll\|f_ar\|', 'DDRAM_CLK (ddr_ll)', 266.67), (r'b_ll\|f_ar\|', 'DDRAM2_CLK (ddr_ll)', 266.67))


def ddr_clocks(sta):
    if not os.path.exists(sta):
        return                                       # sdc_clocks() has said so
    mhz = {}
    t = panel(sta, 'Clocks')
    for r in t[1:]:
        f = dict(zip(t[0], r))
        if hz(f.get('Frequency', '')):
            mhz[f['Clock Name']] = hz(f['Frequency']) / 1e6
    clock, built, said = {}, set(), []
    with open(sta, errors='replace') as fh:
        for line in fh:
            if 'ddrf_w_lwgray' not in line or not line.startswith(';'):
                continue
            f = [x.strip() for x in line.strip().strip(';').split(';')]
            for pat, name, _ in DDR_LIMITS:
                if re.search(pat, line):
                    # a Design Assistant CDC row: source, synchroniser, its two clocks; else an exception's own row
                    if re.search(pat + r'(g_x\.)?ddrf_w_lwgray\S*\Z', f[0]) and len(f) > 3:
                        # a port behind a clock switch has all its clocks in the one cell, blanks between them
                        clock.setdefault(name, set()).update([f[2]] if f[2] in mhz else f[2].split())
                    built.add(name)
    for _, name, limit in DDR_LIMITS:
        for c in sorted(clock.get(name, ())):
            if c not in mhz:
                err('(f) %s: %s is %s in the CDC row, which the Clocks panel does not list' % (sta, name, c))
                continue
            said.append('%s %.2f MHz' % (name, mhz[c]))
            if mhz[c] > limit + 0.005:
                err('(f) %s: %s is %s at %.2f MHz: above %g MHz the port\'s clock crossings are not bounded tightly enough' %
                    (sta, name, c, mhz[c], limit))
        if name in built and not clock.get(name):
            err('(f) %s: %s\'s port is built, and no CDC row of the Design Assistant names its clock' % (sta, name))
    print('port-check: info (f) %s' % (', '.join(said) or 'no DDR port of the core is built'))


def main():
    a = sys.argv[1:]
    if not ((len(a) == 2 and a[0] == '--pre') or (len(a) in (4, 5) and a[0] == '--post')):
        print('usage: port-check.py --pre REV | --post REV FIT_RPT STA_RPT [SYN_RPT]', file=sys.stderr)
        sys.exit(2)
    post, rev = a[0] == '--post', a[1]
    qsf = rev + '.qsf'
    for f in (qsf, DE25_QIP):
        if not os.path.exists(os.path.join(ROOT, f)):
            err('%s: not there (the per-core DE25 files: de25/README.md)' % f)
    if errors:
        finish()
    e25, eq = parse(qsf), parse(DE25_QIP)
    if e25 is None or eq is None:
        finish()
    defs = qfiles.macros(e25)

    if os.path.exists(os.path.join(ROOT, 'de25/rate_rows')):      # the row table is what the file gives
        r = subprocess.run([sys.executable, '-I', os.path.join(ROOT, 'de25/tools/pll-rates.py'), '--check'], cwd=ROOT,
                           capture_output=True, text=True)
        if r.returncode:
            err('(d) de25/rate_rows: %s' % r.stderr.strip())
    e10 = de10_entries()
    core = sdc_disposition([x for x in e10 or [] if x.kind == 'SDC_FILE'], e25, eq) if e10 is not None else []
    if e10 is not None:
        macro_disposition(e10, e25)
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
        if site in BANK_3A:
            err('(c) %s: %s -> %s: a site in bank 3A, the HPS\'s: the image would not pair with the boot image' %
                (at, site, path))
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
        pll_outputs(fit, ipf)
        sdram_io(fit, a[4] if len(a) == 5 else re.sub(r'\.fit\.rpt$', '.syn.rpt', fit))
        ddr_clocks(a[3])
    finish()


main()
