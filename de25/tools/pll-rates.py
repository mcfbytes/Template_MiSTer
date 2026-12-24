#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# The rows of a core's reconfigurable IOPLL (docs/DE25-RATES.md): de25/rate_rows checked and turned into register
# words, de25/rtl/rates_table.vh, which the core's pll.sv includes. Commit the table; --check compares it.
"""usage: pll-rates.py [--check]     run from the project root (python3 -I)

de25/rate_rows, one item per line, '#' starts a comment:
  home core|vid|clk50       the fixed PLL: de25_pll_core (de25/core_up, core_mhz), de25_pll_vid (de25/vid_mhz), or
  home other MHZ            CLK_50M as a parking clock; `other` is any clock, with its frequency
  ratios free               the rows' outputs need not keep one another's ratios
  - NAME MHZ M N C0 [C1 [C2 [C3]]]      a row: wanted frequency of clock 0, counters from 50 MHz, C or C@Pps
  T NAME MHZ M N C0 ...                 the timed row, the one de25_pll_rate is generated with: the fastest
Rows are numbered from 0 in the order of their lines. Limits: M 4..320, N 1..5, C 1..510, VCO 600..3200 MHz."""
import os
import re
import sys
from fractions import Fraction

SRC, OUT, REF = 'de25/rate_rows', 'de25/rtl/rates_table.vh', Fraction(50)
CP = ((2, 0b000111010111111), (7, 0b000111000111010), (10, 0b000101000011000), (15, 0b000100110010010),
      (23, 0b000010100101110), (43, 0b000000100001100), (64, 0b000000011001001), (85, 0b000000011000110),
      (124, 0b000000010100101), (160, 0b000000001100011), (320, 0b000000001000010))    # de25_pll_seq's cp_for_m


def die(msg):
    sys.exit('pll-rates.py: ' + msg)


def divider(t):
    # (high, low, bypass, odd) of a total count
    return (0, 0, 1, 0) if t == 1 else ((t + 1) // 2, t // 2, 0, t & 1)


def r40(m, n):
    hi, lo, byp, odd = divider(n)
    return m << 20 | odd << 17 | lo << 9 | byp << 8 | hi


def r44(m):
    return next(v for top, v in CP if m <= top) << 1


def cword(c, steps):
    hi, lo, byp, odd = divider(c)
    p = 8 + steps                                # every output starts at preset 1, as the IP compiles pll_pix's
    return odd << 31 | lo << 23 | (p & 7) << 19 | (p >> 3) << 11 | byp << 8 | hi


def first_line(path):
    if not os.path.exists(path):
        return None
    with open(path) as f:
        return f.read().split()


def home_clocks(kind, arg):
    # the fixed PLL's frequencies, or None where there is nothing to compare with
    if kind == 'other':
        return [Fraction(arg)], False
    if kind == 'clk50':
        return [REF], False
    if kind == 'core' and first_line('de25/core_up'):
        um, un, uc, m, n, *cs = first_line('de25/core_up')
        vco = REF * int(um) / int(un) / int(uc) * int(m) / int(n)
        return [vco / int(c.split('@')[0]) for c in cs], True
    path = 'de25/core_mhz' if kind == 'core' else 'de25/vid_mhz'
    if not first_line(path):
        die('home %s: no %s' % (kind, path + (' or de25/core_up' if kind == 'core' else '')))
    return [Fraction(f.split('@')[0]) for f in first_line(path)], True


def parse():
    if not os.path.exists(SRC):
        die('no %s (run from the project root)' % SRC)
    home, free, rows = None, False, []
    for no, line in enumerate(open(SRC), 1):
        w = line.split('#')[0].split()
        at = '%s:%d: ' % (SRC, no)
        if not w:
            continue
        if w[0] == 'home':
            if home or len(w) != (3 if w[1:2] == ['other'] else 2) or w[1] not in ('core', 'vid', 'clk50', 'other'):
                die(at + 'one line `home core|vid|clk50` or `home other MHZ`')
            home = (w[1], w[2] if len(w) == 3 else None)
        elif w == ['ratios', 'free']:
            free = True
        elif w[0] in ('-', 'T'):
            if not 6 <= len(w) <= 9 or not re.fullmatch(r'[a-z][a-z0-9_]*', w[1]) or not re.fullmatch(r'\d+(\.\d+)?', w[2]):
                die(at + 'a row is `-|T NAME MHZ M N C0 [C1 [C2 [C3]]]`, the name in lower case')
            cs = [re.fullmatch(r'(\d+)(?:@(\d+)ps)?', c) for c in w[5:]]
            if not all(cs) or not w[3].isdigit() or not w[4].isdigit():
                die(at + 'M, N and the counters are whole numbers; a counter may be C@Pps')
            rows.append({'at': at, 't': w[0] == 'T', 'name': w[1], 'want': Fraction(w[2]), 'm': int(w[3]),
                         'n': int(w[4]), 'c': [int(c.group(1)) for c in cs], 'ps': [int(c.group(2) or 0) for c in cs]})
        else:
            die(at + 'not a line this file has: %s' % line.strip())
    if not home:
        die('%s has no `home` line' % SRC)
    if not rows or len(rows) > 126:
        die('%s has %d rows; 1 to 126 are possible' % (SRC, len(rows)))
    if len(rows) == 1:
        rows[0]['t'] = True
    if sum(r['t'] for r in rows) != 1:
        die('%s: exactly one row is the timed one (T)' % SRC)
    if len(set(r['name'] for r in rows)) != len(rows) or 'home' in [r['name'] for r in rows]:
        die('%s: a row name is used twice, or is `home`' % SRC)
    return home, free, rows


def check(home, free, rows):
    hz, pll = home_clocks(*home)
    timed = next(r for r in rows if r['t'])
    nout = len(timed['c'])
    if pll and len(hz) < nout:
        die('home has %d outputs, the rows %d' % (len(hz), nout))
    for r in rows:
        at = r['at']
        if len(r['c']) != nout:
            die(at + '%d outputs, the timed row has %d' % (len(r['c']), nout))
        if not 4 <= r['m'] <= 320 or not 1 <= r['n'] <= 5 or not all(1 <= c <= 510 for c in r['c']):
            die(at + 'outside M 4..320, N 1..5, C 1..510')
        r['vco'] = vco = REF * r['m'] / r['n']
        if not 600 <= vco <= 3200:
            die(at + 'VCO %.3f MHz, outside 600..3200' % vco)
        r['f'] = [vco / c for c in r['c']]
        r['steps'] = [round(Fraction(p) * 8 * vco / 1000000) for p in r['ps']]
        for k, (c, s) in enumerate(zip(r['c'], r['steps'])):
            if s >= 8 * c or (8 + s) >> 3 > min(c, 255):
                die(at + 'output %d: the phase does not fit its counter (under one period, preset at most 255)' % k)
    for r in rows:
        for k in range(nout):
            if r['f'][k] > timed['f'][k]:
                die(r['at'] + 'output %d is faster than the timed row\'s: only that row is seen by the timing analyser' % k)
            if not free and Fraction(r['c'][k], r['c'][0]) != Fraction(timed['c'][k], timed['c'][0]):
                die(r['at'] + 'output %d: another ratio to output 0 than the timed row\'s (`ratios free` allows it)' % k)
    if pll and not free:
        for k in range(nout):
            a, b = hz[0] / hz[k], Fraction(timed['c'][k], timed['c'][0])
            if abs(a / b - 1) > Fraction(1, 500000):          # core_mhz has six decimals
                die('home output %d: another ratio to output 0 than the rows\' (`ratios free` allows it)' % k)
    # the IP rounds a phase to an eighth of a VCO period; half way between two, its choice and ours may differ
    for k, p in enumerate(timed['ps']):
        x = Fraction(p) * 8 * timed['vco'] / 1000000
        if abs(x - round(x)) > Fraction(3, 10):
            die(timed['at'] + 'output %d: %d ps is %.2f steps of the VCO; choose a whole step' % (k, p, x))
    return hz, nout


def text(hz, nout, rows):
    n, rw = len(rows), 4 if len(rows) <= 14 else 7
    o = ['// Generated by de25/tools/pll-rates.py from de25/rate_rows: do not edit. Row: 0x40, 0x44, C0 on, hertz of clock 0.',
         'localparam integer RATES_NOUT = %d, RATES_ROWS = %d, RATES_RW = %d, RATES_TIMED = %d, RATES_RECONF = %d;' % (
             nout, n, rw, [r['t'] for r in rows].index(True), n > 1),
         "localparam [27:0] RATES_HOME_HZ = 28'd%d;" % round(hz[0] * 1000000),
         "localparam [%d:0] RATE_HOME = {%d{1'b1}};" % (rw - 1, rw)]
    o += ["localparam [%d:0] RATE_%s = %d'd%d;" % (rw - 1, r['name'].upper(), rw, k) for k, r in enumerate(rows)]
    o.append('localparam [%d:0] RATES_TABLE = {' % (n * 32 * (3 + nout) - 1))
    for k in range(n - 1, -1, -1):
        r = rows[k]
        words = [round(r['f'][0] * 1000000)] + [cword(c, s) for c, s in list(zip(r['c'], r['steps']))[::-1]] + [
            r44(r['m']), r40(r['m'], r['n'])]
        o.append('\t%s%s // %s' % (', '.join("32'h%08X" % w for w in words), ',' if k else '};', r['name']))
    return '\n'.join(o) + '\n'


def main():
    if sys.argv[1:] not in ([], ['--check']):
        sys.exit(__doc__)
    home, free, rows = parse()
    hz, nout = check(home, free, rows)
    print('home %-8s %12.6f MHz' % (home[0], hz[0]))
    for k, r in enumerate(rows):
        print('%2d %s %-10s wanted %11.6f made %11.6f MHz %+8.2f ppm  VCO %8.2f%s' % (
            k, 'T' if r['t'] else ' ', r['name'], r['want'], r['f'][0], (r['f'][0] / r['want'] - 1) * 1000000, r['vco'],
            ''.join('  out%d %.0f ps' % (i, Fraction(s) * 1000000 / 8 / r['vco']) for i, s in enumerate(r['steps']) if s)))
    new = text(hz, nout, rows)
    old = open(OUT).read() if os.path.exists(OUT) else None
    if sys.argv[1:]:
        if old != new:
            die('%s is not what %s gives: run pll-rates.py and commit it' % (OUT, SRC))
        print('%s is up to date' % OUT)
    elif old != new:
        with open(OUT, 'w') as f:
            f.write(new)
        print('%s written' % OUT)


main()
