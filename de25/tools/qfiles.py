# SPDX-License-Identifier: GPL-3.0-or-later
# The one reader of a Quartus project's file list, for lint-a5.sh and clock-ip.py: every `set_global_assignment
# -name KIND VALUE` line of a qsf or qip whose KIND ends in _FILE, and VERILOG_MACRO, in file order, with QIP_FILE
# read in place (recursively). A path is one of
#   [file join $::quartus(qip_path) X]   X (or X Y ..., joined) relative to the qip (or qsf) that names it
#   "X" or {X}, or a plain X              X relative to the project directory (the qsf's)
# and the result is that path relative to the project directory (an absolute path stays absolute). The kinds the
# DE25 tools use: SYSTEMVERILOG_FILE, VERILOG_FILE, VHDL_FILE, SOURCE_FILE, SDC_FILE, IP_FILE, QIP_FILE and
# VERILOG_MACRO ("NAME" or "NAME=VALUE"). Options a line may carry (-library, -entity, -hdl_version, -section_id,
# -tag) are skipped. A _FILE or VERILOG_MACRO line it cannot read is an error naming file:line, never a skipped line.
# usage (a module): sys.path.insert(0, root + '/de25/tools'); import qfiles; qfiles.parse(root + '/X_DE25.qsf')
# preprocess(): the text a build reads of one Verilog file, given the macros defined so far (lint-a5's reader).
import collections
import os
import re

Entry = collections.namedtuple('Entry', 'kind value src line')   # value: a path, or a macro's NAME[=VALUE]
KINDS = ('SYSTEMVERILOG_FILE', 'VERILOG_FILE', 'VHDL_FILE', 'SOURCE_FILE', 'SDC_FILE', 'IP_FILE', 'QIP_FILE',
         'VERILOG_MACRO')
HDL = ('SYSTEMVERILOG_FILE', 'VERILOG_FILE', 'SOURCE_FILE')     # what a Verilog reader takes, in order


class QFileError(Exception):
    pass


ARG = r'(?:"[^"]*"|\{[^{}]*\}|[^\s"{}\[\]]+)'
OPT = re.compile(r'(?:^|\s)-(?:library|entity|hdl_version|section_id|tag)\s+' + ARG)
NAME = re.compile(r'(?:^|\s)-name\s+(\w+)')
JOIN = re.compile(r'\[\s*file\s+join\s+\$::quartus\(qip_path\)\s+(' + ARG + r'(?:\s+' + ARG + r')*)\s*\]')
PLAIN = re.compile(ARG)
MACRO = re.compile(r'\w+(=\S*)?')


def _unquote(v):
    return v[1:-1] if v[:1] in '"{' else v


def macros(entries):
    # the macro names the entries define (VERILOG_MACRO "NAME=1" defines NAME)
    return set(e.value.split('=', 1)[0] for e in entries if e.kind == 'VERILOG_MACRO')


def parse(path, root=None, _seen=None, only=None):
    # the entries of PATH (a qsf or qip), QIP_FILE ones followed by the entries of the qip they name. ONLY, a set of
    # kinds: PATH's own lines of those kinds alone, no qip read in place (port-check.py's DE10 reader)
    root = os.path.dirname(os.path.abspath(path)) if root is None else root
    _seen = set() if _seen is None else _seen
    ap = os.path.abspath(path if os.path.isabs(path) else os.path.join(root, path))
    if ap in _seen:
        raise QFileError('%s: read twice (a QIP_FILE loop)' % path)
    _seen.add(ap)
    here = os.path.relpath(os.path.dirname(ap), root)
    out = []
    with open(ap, errors='replace') as fh:
        lines = fh.read().split('\n')
    for n, l in enumerate(lines, 1):
        s = l.strip()
        if not s or s.startswith('#'):
            continue
        s = re.sub(r'\s*;\s*#.*$', '', s)          # a trailing Tcl comment
        if not re.match(r'set_global_assignment\b', s):
            continue
        rest = s[len('set_global_assignment'):]
        k = NAME.search(rest)
        if not k:
            if re.search(r'_FILE\b|VERILOG_MACRO', rest):
                raise QFileError('%s:%d: no -name KIND: %s' % (path, n, s))
            continue
        kind = k.group(1)
        if not (kind.endswith('_FILE') or kind == 'VERILOG_MACRO') or (only is not None and kind not in only):
            continue
        v = rest[:k.start()] + ' ' + rest[k.end():]
        v = OPT.sub(' ', v).strip()
        if kind == 'VERILOG_MACRO':
            mv = _unquote(v) if PLAIN.fullmatch(v) else None
            if mv is None or not MACRO.fullmatch(mv):
                raise QFileError('%s:%d: a VERILOG_MACRO that is not "NAME" or "NAME=VALUE": %s' % (path, n, s))
            out.append(Entry(kind, mv, path, n))
            continue
        j = JOIN.fullmatch(v)
        if j:
            p = os.path.join(here, *[_unquote(x) for x in PLAIN.findall(j.group(1))])
        elif PLAIN.fullmatch(v):
            p = _unquote(v)
        else:
            raise QFileError('%s:%d: a %s line whose path is not [file join $::quartus(qip_path) X], "X" or X: %s'
                             % (path, n, kind, s))
        if not p.strip():
            raise QFileError('%s:%d: a %s line with an empty path: %s' % (path, n, kind, s))
        p = os.path.normpath(p) if os.path.isabs(p) else os.path.normpath(os.path.join('.', p))
        out.append(Entry(kind, p, path, n))
        if kind == 'QIP_FILE' and only is None:
            if not os.path.exists(os.path.join(root, p)):
                raise QFileError('%s:%d: QIP_FILE %s does not exist' % (path, n, p))
            out += parse(p, root, _seen)
    return out


def preprocess(src, defs):
    # the lines a build reads: inactive `ifdef branches and every directive line blanked, line numbers kept; DEFS (a
    # set) is the macros defined before this file, and takes this file's active `define and `undef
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
            c = (n in defs) == (d == 'ifdef')
            stack.append([active, c, active and c]); active = active and c
        elif d == 'elsif':
            t = stack[-1]; c = (not t[1]) and n in defs
            t[1] = t[1] or c; t[2] = t[0] and c; active = t[2]
        elif d == 'else':
            t = stack[-1]; c = not t[1]
            t[1] = True; t[2] = t[0] and c; active = t[2]
        elif d == 'endif':
            if stack: active = stack.pop()[0]
        elif active and d == 'define': defs.add(n)
        elif active and d == 'undef': defs.discard(n)
        out.append('')
    return '\n'.join(out)
