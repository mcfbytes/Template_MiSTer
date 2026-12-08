#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Integer-N counters for a core's IOPLL on the DE25-Nano, and their error in ppm (docs/DE25_PLL.md, "For a porter").
# Prints a de25/core_mhz line, or with --casc a de25/core_casc line (the reference is pll_pix's 2970 MHz VCO / D).
"""usage: pll-search.py [--ref MHZ] [--casc] [--free] [--top N] F0[@Pps] [F1[@Pps] ...]

The targets are the DE10 PLL's output frequencies in MHz, in outclk order, all from one VCO. A phase is carried to
the line printed. Without --free the outputs keep the targets' ratios exactly (one error for all); with it each
output takes its nearest counter. Limits: M 4..320, N 1..110, C 1..510, VCO 600..3200 MHz, phase detector
10..325 MHz. The IP generator has the last word: run the build's ipgen step and read what it reports."""
import sys
from fractions import Fraction

M_RANGE, N_MAX, C_MAX = range(4, 321), 110, 510
VCO_MIN, VCO_MAX, PFD_MIN, PFD_MAX = 600, 3200, 10, 325
PIX_VCO = 2970

def ppm(f, t):
    return float((f - t) / t * 1000000)

def counters(vco, targets, ratios):
    # the output counters for one VCO, or None: exact ratios (ratios set) or each output's nearest
    if ratios is None:
        cs = [max(1, round(vco / t)) for t in targets]
    else:
        c0 = max(1, round(vco / targets[0]))
        cs = [c0 * r for r in ratios]
        if any(c.denominator != 1 for c in cs):
            return None
        cs = [int(c) for c in cs]
    return cs if all(1 <= c <= C_MAX for c in cs) else None

def search(ref, targets, ratios, n_max=N_MAX):
    # every (M, N) of one IOPLL on `ref`: {outputs: [(M, N, counters, VCO, ref), ...]}
    out = {}
    for n in range(1, n_max + 1):
        pfd = ref / n
        if pfd < PFD_MIN:
            break
        if pfd > PFD_MAX:
            continue
        for m in M_RANGE:
            vco = pfd * m
            if not VCO_MIN <= vco <= VCO_MAX:
                continue
            cs = counters(vco, targets, ratios)
            if cs:
                out.setdefault(tuple(vco / c for c in cs), []).append((m, n, cs, vco, ref))
    return out

def main(argv):
    ref, casc, free, top, words = Fraction(50), False, False, 5, []
    args = argv[1:]
    while args:
        a = args.pop(0)
        if a == '--ref': ref = Fraction(args.pop(0))
        elif a == '--top': top = int(args.pop(0))
        elif a == '--casc': casc = True
        elif a == '--free': free = True
        elif a in ('-h', '--help'): print(__doc__); return 0
        else: words.append(a)
    if not words:
        print(__doc__, file=sys.stderr); return 1
    targets, phases = [], []
    for w in words:
        f, _, p = w.partition('@')
        targets.append(Fraction(f)); phases.append('@' + p if p else '')
    ratios = None if free else [(targets[0] / t).limit_denominator(1000) for t in targets]
    found = {}
    if casc:
        if ref != 50:
            sys.exit('pll-search.py: --casc needs the 50 MHz reference (pll_pix at 2970 MHz)')
        # N 1 loses nothing: D takes every divisor the phase detector's 10 MHz floor allows
        for d in range(1, C_MAX + 1):
            for outs, sets in search(Fraction(PIX_VCO, d), targets, ratios, 1).items():
                found.setdefault(outs, []).extend(sets)
    else:
        found = search(ref, targets, ratios)
    if not found:
        sys.exit('pll-search.py: no counters make these outputs from one VCO (try --free, or a second PLL)')
    worst = lambda outs: max(abs(ppm(f, t)) for f, t in zip(outs, targets))
    for outs in sorted(found, key=worst)[:top]:
        # one set per result: the reference nearest 50 MHz (--casc) or the smallest N, then the highest VCO
        m, n, cs, vco, r = min(found[outs], key=lambda x: (abs(x[4] - 50), x[1], -x[3]))
        print('outputs ' + ' '.join('%.6f' % float(f) for f in outs) + ' MHz')
        print('    ppm ' + ' '.join('%+.2f' % ppm(f, t) for f, t in zip(outs, targets)))
        if casc:
            d = PIX_VCO / r
            print('    pll_pix VCO %d / %d = %.6f MHz, x %d = VCO %.6f MHz' % (PIX_VCO, d, float(r), m, float(vco)))
            print('    de25/core_casc: %d %d %d ' % (d, m, n) + ' '.join('%d%s' % (c, p) for c, p in zip(cs, phases)))
        else:
            cstr = ' '.join(map(str, cs))
            print('    e.g. M %d, N %d, C %s, VCO %.6f MHz (the IP picks its own)' % (m, n, cstr, float(vco)))
            print('    de25/core_mhz:  ' + ' '.join('%.6f%s' % (float(f), p) for f, p in zip(outs, phases)))
    return 0

if __name__ == '__main__':
    sys.exit(main(sys.argv))
