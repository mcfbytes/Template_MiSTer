#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Integer-N counters for a core's IOPLL on the DE25-Nano, and their error in ppm (docs/DE25_PLL.md, "For a porter").
# Prints a de25/core_mhz line, or with --up a de25/core_up line (the core's pll cascaded from de25_pll_up on BF23).
"""usage: pll-search.py [--ref MHZ] [--up] [--free] [--top N] F0[@Pps] [F1[@Pps] ...]

The targets are the DE10 PLL's output frequencies in MHz, in outclk order, all from one VCO. A phase is carried to
the line printed. Without --free the outputs keep the targets' ratios exactly (one error for all); with it each
output takes its nearest counter. Limits: M 4..320, N 1..110, C 1..510, VCO 600..3200 MHz, phase detector
10..325 MHz. The IP generator has the last word: run the build's ipgen step and read what it reports."""
import sys
from fractions import Fraction

M_RANGE, N_MAX, C_MAX = range(4, 321), 110, 510
VCO_MIN, VCO_MAX, PFD_MIN, PFD_MAX = 600, 3200, 10, 325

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

def up_refs(ref):
    # every frequency de25_pll_up makes for the core IOPLL's reference: {f: (UM, UN, UC)}, the smallest UN first
    out = {}
    for n in range(1, N_MAX + 1):
        pfd = ref / n
        if pfd < PFD_MIN:
            break
        if pfd > PFD_MAX:
            continue
        for m in M_RANGE:
            vco = pfd * m
            if VCO_MIN <= vco <= VCO_MAX:
                for c in range(max(1, -(-vco // PFD_MAX)), min(C_MAX, vco // PFD_MIN) + 1):
                    out.setdefault(vco / c, (m, n, c))
    return out

def search_up(ref, targets, ratios, top):
    # two stages: floats rank every (reference, core counters) pair, exact fractions for the ones kept
    t0, best = float(targets[0]), {}
    bases = [c for c in range(1, C_MAX + 1) if VCO_MIN <= t0 * c <= VCO_MAX
             and (ratios is None or all((c * r).denominator == 1 and c * r <= C_MAX for r in ratios))]
    for f, up in up_refs(ref).items():
        ff = float(f)
        for c0 in bases:
            for m in {int(t0 * c0 / ff), int(t0 * c0 / ff) + 1} & set(M_RANGE):
                if VCO_MIN <= ff * m <= VCO_MAX:
                    k = round((ff * m / c0 - t0) / t0 * 1e9)
                    if k not in best or (up[1], -ff) < (best[k][0][1], -float(best[k][1])):
                        best[k] = (up, f, m, c0)
    found = {}
    for k in sorted(best, key=abs)[:top * 4]:
        up, f, m, c0 = best[k]
        cs = counters(f * m, targets, ratios)
        if cs and (ratios is None or cs[0] == c0):
            found.setdefault(tuple(f * m / c for c in cs), []).append((m, 1, cs, f * m, f, up))
    return found

def main(argv):
    ref, up, free, top, words = Fraction(50), False, False, 5, []
    args = argv[1:]
    while args:
        a = args.pop(0)
        if a == '--ref': ref = Fraction(args.pop(0))
        elif a == '--top': top = int(args.pop(0))
        elif a == '--up': up = True
        elif a == '--casc': sys.exit('pll-search.py: --casc (a reference from pll_pix) is refused on route A: use --up')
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
    found = search_up(ref, targets, ratios, top) if up else search(ref, targets, ratios)
    if not found:
        sys.exit('pll-search.py: no counters make these outputs from one VCO (try --free, or a second PLL)')
    worst = lambda outs: max(abs(ppm(f, t)) for f, t in zip(outs, targets))
    for outs in sorted(found, key=worst)[:top]:
        print('outputs ' + ' '.join('%.6f' % float(f) for f in outs) + ' MHz')
        print('    ppm ' + ' '.join('%+.3f' % ppm(f, t) for f, t in zip(outs, targets)))
        if up:
            m, n, cs, vco, r, (um, un, uc) = found[outs][0]
            print('    pll_up %s MHz x %d / %d = VCO %.3f MHz, / %d = %.6f MHz; x %d = VCO %.6f MHz' % (
                ref, um, un, float(ref * um / un), uc, float(r), m, float(vco)))
            print('    de25/core_up: %d %d %d %d %d ' % (um, un, uc, m, n) + ' '.join('%d%s' % (c, p) for c, p in zip(cs, phases)))
        else:
            # one set per result: the smallest N, then the highest VCO
            m, n, cs, vco, r = min(found[outs], key=lambda x: (x[1], -x[3]))
            cstr = ' '.join(map(str, cs))
            print('    e.g. M %d, N %d, C %s, VCO %.6f MHz (the IP picks its own)' % (m, n, cstr, float(vco)))
            print('    de25/core_mhz:  ' + ' '.join('%.6f%s' % (float(f), p) for f, p in zip(outs, phases)))
    return 0

if __name__ == '__main__':
    sys.exit(main(sys.argv))
