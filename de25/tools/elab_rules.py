# SPDX-License-Identifier: GPL-3.0-or-later
# lint-a5.sh's rule (E): Verilog the DE10's Quartus builds and Quartus Prime Pro refuses in elaboration, one or two
# per run. Each rule is what 26.3 did with the 187 small modules of tb/de25/tools/elab.txt; its bench is
# tb/de25/tools.sh A5.
#   13361  "mixed blocking and nonblocking Procedural Assignments". The mix alone is accepted. Within one always block,
#          along its statements in order, the error comes where a variable with a nonblocking assignment so far gets a
#          blocking one, or one with both so far is read. "So far" joins the arms of every if and case above (their
#          conditions are not compared); the whole variable counts, whatever bit, element or field each statement
#          names; loops are unrolled; a branch a constant rules out does not count; a task or function called counts
#          as if written there. An array of the module that the block uses through variable indices only is a memory:
#          for it alone the rule is 17833, both kinds with the first of them under no condition.
#   13224  an assignment above, below or beside the reset test of an always block with two edges; 19544 that test names
#          none of the edges' signals; 22618 it is a case
#   25542  a one-bit net or register of a module, or an instance, named NULL
# A finding with .param set hangs on an if or case over a parameter (its value is the instance's) and may not apply.
# usage (a module): Reader(defines, root, include dirs).file(path) -> [Finding], file by file in the build's order; what
# it cannot read goes to .skipped. python3 only.
import collections
import os
import re

Finding = collections.namedtuple('Finding', 'file line var kind blk nb why param')   # blk, nb: lines assigning it so
Tok = collections.namedtuple('Tok', 't f n')                     # text, file, line
LEX = re.compile(r'''(?P<off>//[ \t]*(?:synopsys|synthesis|altera|pragma)[ \t]+translate_(?:off|on)\b[^\n]*|
    /\*[ \t]*(?:synopsys|synthesis|altera|pragma)[ \t]+translate_(?:off|on)\b.*?\*/)|(?P<c>//[^\n]*|/\*.*?\*/)|
    (?P<a>\(\*(?!\s*\)).*?\*\))|(?P<s>"(?:\\.|[^"\\])*")|(?P<nl>\n)|(?P<w>[ \t\r\f]+|\\\n)|
    (?P<n>(?:\d[\d_]*\s*)?'[sS]?[bBoOdDhH]\s*[0-9a-fA-FxXzZ?_]+|'[01xXzZ](?!\w)|\d[\d_]*(?:\.\d+)?(?:[eE]-?\d+)?)|
    (?P<i>`?[A-Za-z_$][\w$]*|\\\S+)|
    (?P<o><<<=|>>>=|<<=|>>=|===|!==|==\?|!=\?|<=|>=|==|!=|\+=|-=|\*=|/=|%=|&=|\|=|\^=|\+\+|--|&&|\|\||\*\*|<<<|>>>|<<|>>|->|::|\+:|-:|'\{|.)''',
                 re.S | re.X)
TYPES = set('reg logic bit integer int byte shortint longint time real realtime shortreal string genvar wire'.split())
OPEQ = {'<<<=', '>>>=', '<<=', '>>=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^='}
KEY = set('''begin do end if else case casex casez endcase for while repeat forever foreach unique unique0 priority inside
    posedge negedge or and not signed unsigned automatic static const return break continue default input output inout
    ref fork join join_any join_none disable wait assert assume cover void matches this null packed struct union enum
    var localparam parameter typedef'''.split()) | TYPES
DECLS = set('automatic static const var localparam parameter typedef input output inout struct enum union'.split())
UNREAD = {'$bits', '$size', '$high', '$low', '$left', '$right', '$display', '$write', '$clog2', '$error', '$fatal',
          '$warning', '$info', '$monitor', '$strobe', '$stop', '$finish', '$typename', '$dimensions'}


class Parse(Exception):
    pass


def lex(text, name):
    # the tokens of a source text, less comments, attributes and translate_off regions; '\n' kept for the preprocessor
    out, n, on = [], 1, True
    for m in LEX.finditer(text):
        k, t = m.lastgroup, m.group(0)
        if k == 'off': on = 'translate_on' in t[:60]
        elif k in ('s', 'n', 'i', 'o'):
            if on or t in ('`ifdef', '`ifndef', '`else', '`elsif', '`endif'):
                out.append(Tok(re.sub(r'\s', '', t) if k == 'n' else t, name, n))
        elif k == 'nl': out.append(Tok('\n', name, n))
        elif k == 'w' and t == '\\\n': out.append(Tok('\\\n', name, n))
        elif '\n' in t: out += [Tok('\n', name, n)] if k == 'c' and t.startswith('//') else []
        n += t.count('\n')
    return out


class Reader:
    # reads a project's Verilog files in list order; DEFINES (name -> tokens) goes on from file to file, as Quartus's does
    def __init__(self, defines=(), root='.', dirs=()):
        self.d = {}
        for x in defines:
            k, _, v = x.partition('=')
            self.d[k] = (None, lex(v, '-D'))
        self.root, self.dirs, self.skipped = root, list(dirs), []

    def pp(self, toks, depth=0):
        # `define, `undef, conditionals, `include and macro uses; the result has no '\n'
        out, st, on, i, d = [], [], True, 0, self.d

        def line(i):
            j = i
            while j < len(toks) and toks[j].t != '\n': j += 1
            return j
        while i < len(toks):
            t = toks[i]; w = t.t; i += 1
            if w[0] != '`':
                if on and w not in ('\n', '\\\n'): out.append(t)
                continue
            w = w[1:]
            if w in ('ifdef', 'ifndef'):
                c = (toks[i].t in d) == (w == 'ifdef'); i += 1
                st.append([on, c]); on = on and c
            elif w == 'elsif':
                c = toks[i].t in d and not st[-1][1]; i += 1
                st[-1][1] |= c; on = st[-1][0] and c
            elif w == 'else':
                on = st[-1][0] and not st[-1][1]; st[-1][1] = True
            elif w == 'endif':
                on = st.pop()[0]
            elif w == 'define':
                j = line(i)
                body = [x for x in toks[i + 1:j] if x.t != '\\\n']; name = toks[i].t; args = None
                if body and body[0].t == '(' and self.adj(toks[i], body[0]):
                    k = self.close(body, 0); args = [x.t for x in body[1:k] if x.t != ',']; body = body[k + 1:]
                if on: d[name] = (args, body)
                i = j
            elif w == 'undef':
                if on: d.pop(toks[i].t, None)
                i += 1
            elif w == 'include':
                p = toks[i].t.strip('"'); i += 1
                if on and depth < 20:
                    for x in [os.path.dirname(t.f)] + self.dirs + ['.']:
                        q = os.path.normpath(os.path.join(x, p))
                        if os.path.isfile(os.path.join(self.root, q)):
                            out += self.pp(lex(open(os.path.join(self.root, q), errors='replace').read(), q), depth + 1)
                            break
            elif w in ('timescale', 'default_nettype', 'resetall', 'celldefine', 'endcelldefine', 'line', 'pragma'):
                i = line(i)
            elif on and w in d and depth < 40:
                args, body = d[w]
                body = [Tok(x.t, t.f, t.n) for x in body]
                if args is not None:
                    while i < len(toks) and toks[i].t == '\n': i += 1
                    if i < len(toks) and toks[i].t == '(':
                        k = self.close(toks, i); a = dict(zip(args, self.split(toks[i + 1:k]))); i = k + 1
                        body = [y for x in body for y in (a.get(x.t) if x.t in a else [x])]
                out += self.pp([Tok(x.t, t.f, t.n) for x in body if x.t != '\n'], depth + 1)
        return out

    @staticmethod
    def adj(a, b):   # a macro's '(' belongs to its name only when nothing is between them: the lexer keeps no columns
        return a.n == b.n and re.search(r'`define\s+%s\(' % re.escape(a.t), Reader.src(a)) is not None

    texts = {}

    @staticmethod
    def src(t):
        return Reader.texts.get(t.f, [''] * t.n + [''])[t.n - 1] if t.n <= len(Reader.texts.get(t.f, [])) else ''

    @staticmethod
    def close(t, i):
        d = 0
        for j in range(i, len(t)):
            if t[j].t in ('(', '[', '{', "'{"): d += 1
            elif t[j].t in (')', ']', '}'):
                d -= 1
                if d == 0: return j
        raise Parse('no closing bracket')

    @staticmethod
    def split(t, sep=','):
        out, d = [[]], 0
        for x in t:
            if x.t in ('(', '[', '{', "'{"): d += 1
            elif x.t in (')', ']', '}'): d -= 1
            if x.t == sep and d == 0: out.append([])
            else: out[-1].append(x)
        return out

    def file(self, path):
        # the findings of one file of the list
        text = open(os.path.join(self.root, path), errors='replace').read()
        Reader.texts[path] = text.split('\n')
        toks = self.pp(lex(text, path))
        out, i = [], 0
        while i < len(toks):
            if toks[i].t in ('module', 'macromodule', 'interface', 'program') and (i == 0 or toks[i - 1].t != 'virtual'):
                j = i
                while j < len(toks) and toks[j].t not in ('endmodule', 'endinterface', 'endprogram'): j += 1
                out += Module(self, toks[i:j]).findings(); i = j
            i += 1
        return out


class Module:
    def __init__(self, rd, t):
        self.rd, self.t, self.subs, self.const, self.param, self.arrays = rd, t, {}, {}, set(), set()
        self.found, self.name = [], t[1].t if len(t) > 1 else '?'
        self.scan()

    def scan(self):
        # constants (localparams of numbers), parameters, arrays with an unpacked dimension, functions and tasks
        t, i = self.t, 0
        while i < len(t):
            w = t[i].t
            if w in ('localparam', 'parameter'):
                j = i + 1; d = 0
                while j < len(t) and not (d == 0 and t[j].t in (';', ')')) and not (d == 0 and t[j].t in ('parameter', 'localparam')):
                    d += (t[j].t in ('(', '[', '{', "'{")) - (t[j].t in (')', ']', '}')); j += 1
                for p in self.rd.split(t[i + 1:j]):
                    e = [k for k, x in enumerate(p) if x.t == '=']
                    n = next((x.t for x in reversed(p[:e[0]]) if re.match(r'[A-Za-z_]', x.t)), None) if e else None
                    if not n: continue
                    v = self.value(p[e[0] + 1:]) if w == 'localparam' else None
                    if v is None: self.param.add(n)
                    else: self.const[n] = v
                i = j; continue
            if w in ('function', 'task'):
                e = 'end' + w; j = i
                while j < len(t) and t[j].t != e: j += 1
                try: self.sub(t[i + 1:j])
                except (Parse, IndexError): pass
                i = j
            elif re.match(r'[A-Za-z_]', w) and i + 1 < len(t) and t[i + 1].t == '[' and i and (t[i - 1].t in (']', ',', 'signed') or
                    re.match(r'[A-Za-z_]\w*$', t[i - 1].t) and t[i - 1].t not in KEY - TYPES):
                try: k = self.rd.close(t, i + 1)
                except Parse: k = i
                while k + 1 < len(t) and t[k + 1].t == '[': k = self.rd.close(t, k + 1)
                if k + 1 < len(t) and t[k + 1].t in (';', ',', '='): self.arrays.add(w)
            i += 1

    def sub(self, t):
        # a function or task: its name, its arguments' names and directions in order, its body
        d = 0; h = None
        for j, x in enumerate(t):
            d += (x.t in ('(', '[')) - (x.t in (')', ']'))
            if x.t == ';' and d == 0: h = j; break
        if h is None: return
        p = next((j for j, x in enumerate(t[:h]) if x.t == '('), h)
        name = t[p - 1].t; args, dirn = [], 'input'
        if p < h:
            for a in self.rd.split(t[p + 1:self.rd.close(t, p)]):
                w = [x.t for x in a]
                if not w: continue
                if w[0] in ('input', 'output', 'inout', 'ref'): dirn = w[0]
                s = w[:w.index('=')] if '=' in w else w
                while s and s[-1] == ']':
                    k = len(s) - 1; b = 0
                    while True:
                        b += (s[k] == ']') - (s[k] == '['); k -= 1
                        if b == 0: break
                    s = s[:k + 1]
                if s: args.append((s[-1], dirn))
        body = Tok('begin', t[0].f, t[0].n), *t[h + 1:], Tok('end', t[0].f, t[-1].n)
        P = Stmts(self, list(body)); s = P.stmt()
        for x in s[2]:       # non-ANSI port declarations in the body
            if x[0] == 'port': args += x[1]
        self.subs[name] = (args, s, name)

    def value(self, t):
        # the value of an expression of numbers and localparams, or None
        s = ''
        for x in t:
            w = x.t
            if w in self.const: s += ' (%d) ' % self.const[w]
            elif re.fullmatch(r'\d[\d_]*', w): s += ' %d ' % int(w.replace('_', ''))
            elif re.fullmatch(r"\d*'[sS]?[bodhBODH][0-9a-fA-F_]+", w):
                m = re.fullmatch(r"\d*'[sS]?(\w)(\w+)", w); b = {'b': 2, 'o': 8, 'd': 10, 'h': 16}[m.group(1).lower()]
                try: s += ' %d ' % int(m.group(2).replace('_', ''), b)
                except ValueError: return None
            elif w in ("'0", "'1"): s += ' %s ' % w[1]
            elif w in ('+', '-', '*', '(', ')', '==', '!=', '<', '>', '>=', '<=', '<<', '>>', '&', '|', '^'): s += w
            elif w == '&&': s += ' and '
            elif w == '||': s += ' or '
            elif w == '!': s += ' not '
            elif w == '/': s += '//'
            else: return None
        try: return int(eval(s, {'__builtins__': {}})) if s.strip() else None
        except Exception: return None

    def findings(self):
        t, i, s0 = self.t, 0, 0
        while i < len(t):
            if t[i].t in (';', 'begin', 'end', '('): s0 = i + 1          # where the statement at i starts
            elif t[i].t in ('endgenerate', 'endfunction', 'endtask') or t[i - 1].t in ('end', 'endfunction', 'endtask'): s0 = i
            if t[i].t == 'NULL':
                p = t[s0].t if s0 < i else ''
                if (p in ('reg', 'wire', 'bit', 'logic', 'tri', 'input', 'output', 'inout') and all(x.t != '[' for x in t[s0:i + 2])
                        or i + 1 < len(t) and t[i + 1].t == '(' and re.match(r'[A-Za-z_)]', t[i - 1].t)):
                    self.found.append(Finding(t[i].f, t[i].n, 'NULL', 25542, [], [], 'name', False))
            if t[i].t in ('function', 'task'):
                e = 'end' + t[i].t
                while i < len(t) and t[i].t != e: i += 1
            elif t[i].t in ('always', 'always_ff', 'always_comb', 'always_latch'):
                P = Stmts(self, t, i + 1)
                try:
                    k = i + 1; e = set()
                    if t[k].t == '@' and t[k + 1].t == '(':
                        ev = t[k + 2:self.rd.close(t, k + 1)]; n = sum(x.t in ('posedge', 'negedge') for x in ev)
                        if n > 1: e = {x.t for x in ev if re.match(r'[A-Za-z_]', x.t)} - KEY
                    Flow(self, e).run(P.stmt()); i = P.i - 1
                except (Parse, IndexError, RecursionError) as e:
                    self.rd.skipped.append('%s:%d: an always block it cannot read (%s)' % (t[i].f, t[i].n, e or type(e).__name__))
            i += 1
        return self.found


class Stmts:
    # a recursive-descent reader of procedural statements
    def __init__(self, mod, t, i=0): self.m, self.t, self.i = mod, t, i

    def w(self, k=0): return self.t[self.i + k].t

    def paren(self):
        if self.w() != '(': raise Parse('( expected, not ' + self.w())
        j = self.m.rd.close(self.t, self.i); r = self.t[self.i + 1:j]; self.i = j + 1
        return r

    def to(self, sep=';'):
        d, s = 0, self.i
        while True:
            x = self.w()
            if d == 0 and x == sep: break
            if x in ('begin', 'end', 'endcase', 'endmodule', 'module'): raise Parse('%s inside an expression, line %d' % (x, self.t[self.i].n))
            d += (x in ('(', '[', '{', "'{")) - (x in (')', ']', '}')); self.i += 1
        r = self.t[s:self.i]; self.i += 1
        return r

    def decl(self):
        # is this the start of a declaration in a block?
        x, y = self.w(), self.w(1)
        if x in TYPES or x in DECLS: return True
        if not re.match(r'[A-Za-z_]\w*$', x) or x in KEY: return False
        if y == '::' and re.match(r'[A-Za-z_]', self.w(3)): return self.w(3) not in KEY
        return re.match(r'[A-Za-z_]\w*$', y) is not None and y not in KEY

    def names(self, t):
        # the names a declaration declares, with the initial values' tokens; ports with their direction
        dirn = next((x.t for x in t if x.t in ('input', 'output', 'inout', 'ref')), None); out = []; ini = []
        for p in self.m.rd.split(t):
            e = next((k for k, x in enumerate(p) if x.t == '='), len(p)); q = p[:e]
            while q and q[-1].t == ']':
                b, k = 0, len(q) - 1
                while True:
                    b += (q[k].t == ']') - (q[k].t == '['); k -= 1
                    if b == 0: break
                q = q[:k + 1]
            if q: out.append(q[-1].t)
            ini += p[e + 1:]
        return ('port', [(n, dirn) for n in out]) if dirn else ('decl', out, ini)

    def stmt(self):
        t0 = self.t[self.i]; x = t0.t
        while x in ('@', '#', 'unique', 'unique0', 'priority', "##"):
            self.i += 1
            if x == '@' or x == '#':
                if self.w() == '(': self.paren()
                else: self.i += 1
            x = self.w()
        if re.match(r'[A-Za-z_]\w*$', x) and self.w(1) == ':' and x not in KEY and x != 'default': self.i += 2; x = self.w()
        t0 = self.t[self.i]
        if x == ';': self.i += 1; return ('nop',)
        if x in ('begin', 'fork'):
            self.i += 1; ds, ss = [], []
            if self.w() == ':': self.i += 2
            while self.w() not in ('end', 'join', 'join_any', 'join_none'):
                if self.decl():
                    if 'typedef' == self.w() or 'struct' in (self.w(), self.w(1)): raise Parse('a type declared in a block')
                    ds.append(self.names(self.to()))
                else: ss.append(self.stmt())
            self.i += 1
            if self.i < len(self.t) and self.w() == ':': self.i += 2
            return ('block', ss, ds)
        if x == 'if':
            self.i += 1; c = self.paren(); a = self.stmt(); b = ('nop',)
            if self.i < len(self.t) and self.w() == 'else': self.i += 1; b = self.stmt()
            return ('if', c, a, b)
        if x in ('case', 'casex', 'casez'):
            self.i += 1; e = self.paren(); items = []
            if self.w() in ('inside', 'matches'): self.i += 1
            while self.w() != 'endcase':
                if self.w() == 'default':
                    self.i += 1; lab = None
                    if self.w() == ':': self.i += 1
                else: lab = self.label()
                items.append((lab, self.stmt()))
            self.i += 1
            return ('case', e, items, x == 'case')
        if x == 'for':
            self.i += 1; h = self.m.rd.split(self.paren(), ';'); return ('for', h, self.stmt())
        if x in ('while', 'repeat', 'foreach', 'wait'):
            self.i += 1; h = self.paren(); return ('loop', h, self.stmt(), x)
        if x == 'forever': self.i += 1; return ('loop', [], self.stmt(), x)
        if x == 'do': raise Parse('do ... while')
        if x in ('assert', 'assume', 'cover'):       # not synthesised
            self.i += 1
            while self.w() != '(':
                self.i += 1
            self.paren()
            if self.w() != 'else': self.stmt()
            if self.i < len(self.t) and self.w() == 'else': self.i += 1; self.stmt()
            return ('nop',)
        s = self.to()
        return self.simple(s) if s else ('nop',)

    def label(self):
        # a case item's label up to its ':' (the one no '?' owns)
        d, q, s = 0, 0, self.i
        while True:
            x = self.w()
            if x == ':' and d == 0:
                if q == 0: break
                q -= 1
            if x == '?' and d == 0: q += 1
            if x in (';', 'endcase', 'begin', 'end'): raise Parse('a case label, line %d' % self.t[self.i].n)
            d += (x in ('(', '[', '{', "'{")) - (x in (')', ']', '}')); self.i += 1
        r = self.t[s:self.i]; self.i += 1
        return r

    def simple(self, s):
        d = 0
        if s[0].t in ('return', 'break', 'continue', 'disable', '->', 'void', 'force', 'release', 'assign', 'deassign'):
            return ('expr', s[1:]) if s[0].t in ('return', 'void') else ('nop',)
        for k, x in enumerate(s):
            if d == 0 and (x.t in ('=', '<=', '++', '--') or x.t in OPEQ):
                if x.t in ('++', '--'): return ('asg', s[:k] or s[1:], '=', s[:k] or s[1:], x)
                return ('asg', s[:k], '<=' if x.t == '<=' else '=', (s[:k] if x.t in OPEQ else []) + s[k + 1:], x)
            d += (x.t in ('(', '[', '{', "'{")) - (x.t in (')', ']', '}'))
        return ('expr', s)


class Flow:
    # state: variable -> 1 a blocking assignment so far, 2 a nonblocking one, 4 and 8 the same under no condition,
    # 16 and 32 the same outside every branch over a parameter. An array of the module that the block reads and writes
    # through variable indices only, outside loops, is a memory: only 17833 holds for it. The first pass finds the others.
    def __init__(self, mod, edges=()):       # EDGES: the signals of an event control with two edges
        self.m, self.plain, self.survey, self.edges = mod, set(), True, edges

    def start(self):
        self.scopes, self.said, self.where = [], set(), {}
        self.uid = self.calls = self.under = self.cond = self.loop = 0       # depths, and a counter for local names
        self.header = self.edged = False

    def run(self, s):
        self.start(); self.stmt(s, {}); self.survey = False
        self.start(); self.stmt(s, {})

    def memory(self, v): return v in self.m.arrays and v not in self.plain

    def variable(self, t, i):
        # does t[i], an array's name, carry an index that is not a constant, outside every loop?
        if self.loop or i + 1 >= len(t) or t[i + 1].t != '[': return False
        k = self.m.rd.close(t, i + 1)
        return any(y.t not in self.m.const and y.t not in self.m.param for _, y in self.roots(t[i + 2:k]))

    def name(self, n):
        for s in reversed(self.scopes):
            if n in s: return s[n]
        return n

    def hit(self, v, tok, why, sure):
        if self.survey or v in self.said: return
        self.said.add(v)
        b, n = self.where.get((v, 1), []), self.where.get((v, 2), [])
        self.m.found.append(Finding(tok.f, tok.n, v.split('@')[0], 17833 if why == 'array' else 13361,
                                    sorted(set(b)), sorted(set(n)), why, not sure))

    def edge(self, tok, kind, name):
        # 13224, 19544 or 22618, once in a block
        if self.survey or self.edged: return
        self.edged = True
        self.m.found.append(Finding(tok.f, tok.n, name, kind, [], [], 'edges', bool(self.under)))

    def roots(self, t):
        # the identifiers of an expression that name a variable, a function or a parameter: (index, token)
        d = []
        for i, x in enumerate(t):
            p = t[i - 1].t if i else ''; n = t[i + 1].t if i + 1 < len(t) else ''
            if x.t in ('(', '[', '{', "'{"): d.append(x.t)
            elif x.t in (')', ']', '}'): d and d.pop()
            if not re.match(r'[A-Za-z_$\\]', x.t) or x.t in KEY or p in ('.', '::', '#') or n in ('::', "'"): continue
            if n == ':' and d and d[-1] == "'{" and p in ("'{", ','): continue
            yield i, x

    def read(self, t, st):
        skip = -1
        for i, x in self.roots(t):
            if i <= skip: continue
            n = t[i + 1].t if i + 1 < len(t) else ''
            if x.t in UNREAD and n == '(': skip = self.m.rd.close(t, i + 1); continue
            if x.t in self.m.subs and n == '(' and self.name(x.t) == x.t:
                j = self.m.rd.close(t, i + 1); self.call(x, self.m.rd.split(t[i + 2:j]), st); skip = j; continue
            v = self.name(x.t)
            if self.survey and v in self.m.arrays and not self.variable(t, i): self.plain.add(v)
            if st.get(v, 0) & 3 == 3 and not self.memory(v): self.hit(v, x, 'read', st[v] & 48 == 48 and not self.under)

    def lhs(self, t):
        # the variables an assignment's left side writes, and the tokens of its indices: ([(token, variable index?)], reads)
        w, r, d = [], [], 0
        roots = dict(self.roots(t))
        for i, x in enumerate(t):
            if x.t == '[': d += 1
            if d: r.append(x)
            elif i in roots:
                w.append((x, self.variable(t, i)))
            if x.t == ']': d -= 1
        return w, r

    def assign(self, tok, var, nb, st):
        v = self.name(tok.t); f = st.get(v, 0)
        if self.edges and not (self.cond or self.header or self.calls): self.edge(tok, 13224, tok.t)
        self.where.setdefault((v, 2 if nb else 1), []).append(tok.n)
        if self.survey and v in self.m.arrays and not var: self.plain.add(v)
        if self.memory(v):
            if f & (4 if nb else 8): self.hit(v, tok, 'array', f & (16 if nb else 32) and not self.under)
        elif not nb and f & 2: self.hit(v, tok, 'blocking after nonblocking', f & 32 and not self.under)
        st[v] = f | (2 if nb else 1) | (0 if self.cond else 8 if nb else 4) | (0 if self.under else 32 if nb else 16)

    def call(self, tok, args, st):
        ports, body, _ = self.m.subs[tok.t]
        dirs = [ports[i][1] if i < len(ports) else 'input' for i in range(len(args))]
        for a, d in zip(args, dirs):
            if d in ('input', 'inout', 'ref'): self.read(a, st)
        if self.calls < 6:
            self.calls += 1; self.uid += 1
            keep = self.scopes; self.scopes = [{n: '%s@%d' % (n, self.uid) for n in [p[0] for p in ports] + [tok.t]}]
            self.stmt(body, st); self.scopes = keep; self.calls -= 1
        for a, d in zip(args, dirs):
            if d in ('output', 'inout', 'ref'):
                for x, var in self.lhs(a)[0]: self.assign(x, var, False, st)

    @staticmethod
    def join(st, arms):
        for a in arms:
            for v, f in a.items(): st[v] = st.get(v, 0) | f

    def stmt(self, s, st):
        k = s[0]
        if k == 'block':
            self.uid += 1; sc = {}
            for d in s[2]:
                if d[0] == 'decl':
                    for n in d[1]: sc[n] = '%s@%d' % (n, self.uid)
            self.scopes.append(sc)
            for x in s[1]: self.stmt(x, st)
            self.scopes.pop()
        elif k == 'if':
            c = self.m.value(s[1]); self.read(s[1], st)
            if c is not None: self.stmt(s[2] if c else s[3], st); return
            p = self.onparam(s[1])
            if self.edges and not (self.cond or p or self.calls) and s[1]:
                named = any(x.t in self.edges for _, x in self.roots(s[1]))
                if self.assigns(s) and (not named or any(len(self.m.rd.split(s[1], x)) > 1 for x in ('&', '&&'))):
                    self.edge(s[1][0], 19544, ' '.join(x.t for x in s[1])[:40])
            a, b = dict(st), dict(st); self.under += p; self.cond += 1
            self.stmt(s[2], a); self.stmt(s[3], b); self.under -= p; self.cond -= 1; self.join(st, (a, b))
        elif k == 'case':
            e = self.m.value(s[1]); self.read(s[1], st); arms = []
            for lab, _ in s[2]:
                if lab: self.read(lab, st)
            if e is not None and s[3]:
                vals = [[self.m.value(x) for x in self.m.rd.split(l)] if l else [] for l, _ in s[2]]
                if all(x is not None for v in vals for x in v):
                    k = [i for i, v in enumerate(vals) if e in v] or [i for i, (l, _) in enumerate(s[2]) if l is None]
                    if k: self.stmt(s[2][k[0]][1], st)
                    return
            if self.edges and not (self.cond or self.calls) and s[1]: self.edge(s[1][0], 22618, 'case')
            self.cond += 1
            for _, x in s[2]: arms.append(dict(st)); self.stmt(x, arms[-1])
            self.cond -= 1
            self.join(st, arms)
        elif k == 'for':
            h = s[1] + [[]] * (3 - len(s[1])); self.uid += 1; sc = {}
            i0 = h[0]
            if len(i0) > 1 and (i0[0].t in TYPES or i0[0].t == 'automatic'):
                n = next(x.t for i, x in self.roots(i0)); sc[n] = '%s@%d' % (n, self.uid)
                e = next((i for i, x in enumerate(i0) if x.t == '='), len(i0)); i0 = i0[e - 1:]
            self.scopes.append(sc); P = Stmts(self.m, [])
            keep = self.header; self.header = True
            if i0: self.stmt(P.simple(i0), st)
            self.header = keep
            self.loop += 1
            for _ in range(1 if self.once(h) else 2):
                self.read(h[1], st); self.stmt(s[2], st)
                self.header = True
                for q in self.m.rd.split(h[2]):
                    if q: self.stmt(P.simple(q), st)
                self.header = keep
            self.loop -= 1; self.scopes.pop()
        elif k == 'loop':
            self.loop += 1
            for _ in range(2 if s[3] != 'wait' else 1): self.read(s[1] if s[3] != 'foreach' else [], st); self.stmt(s[2], st)
            self.loop -= 1
        elif k == 'asg':
            if len(s[1]) and not s[1][0].t.startswith('$'):
                w, r = self.lhs(s[1]); self.read(s[3], st); self.read(r, st)
                for x, var in w: self.assign(x, var, s[2] == '<=', st)
        elif k == 'expr':
            t = s[1]
            if t and t[0].t in self.m.subs and len(t) == 1: self.call(t[0], [], st)
            else: self.read(t, st)

    @staticmethod
    def assigns(s):
        # does the statement hold an assignment?
        if isinstance(s, Tok) or not isinstance(s, (tuple, list)): return False
        return s[:1] == ('asg',) or any(Flow.assigns(x) for x in s)

    def onparam(self, t):
        r = [x.t for _, x in self.roots(t)]
        return bool(r) and any(x in self.m.param for x in r) and all(x in self.m.param or x in self.m.const for x in r)

    def once(self, h):
        # for (i = A; i < B; i = i + 1) with B - A = 1
        a = [x.t for x in h[0]]; b = [x.t for x in h[1]]
        if '=' not in a or '<' not in b: return False
        x, y = self.m.value(h[0][a.index('=') + 1:]), self.m.value(h[1][b.index('<') + 1:])
        return x is not None and y is not None and y - x == 1
