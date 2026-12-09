#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Does route A1 need large moves of V16? (docs/DE25-CLOCKS-INVENTORY.md 4.4)
# Three questions, each with V16 held inside a small window around 50 MHz:
#   1. a fixed pll_pix with K outputs: how many of Main's modes does it reach?
#   2. counter sets that make 148.5 MHz with the phase detector off its floor (N <= 4)
#   3. counters chosen per mode (option R) with route A trimming the rest: how far must V16 move?
# IOPLL limits (docs/DE25-PIXEL-CLOCK.md 6.1): M 4-320, N with fPFD >= 10 MHz, C 1-510, VCO 600-3200 MHz.
from fractions import Fraction as F
from itertools import combinations

VCO_LO, VCO_HI, PFD_LO, V0 = 600.0, 3200.0, 10.0, 50.0
MODES = [  # Main's vmodes[] and tvmodes[] (video.cpp), plus the /1.001 rates: as probe/clk/a1_modes.py
    ('720p60/50', 74.25), ('720p59.94', 74.25 / 1.001), ('1024x768', 65.0),
    ('480p60/576p50', 27.0), ('480p59.94', 27.0 / 1.001), ('1280x1024', 108.0),
    ('800x600', 40.0), ('640x480@59.94', 25.175), ('640x480@60', 25.2),
    ('1080p60/50', 148.5), ('1080p59.94', 148.5 / 1.001), ('1366x768', 85.5),
    ('1024x600', 48.96), ('1920x1440', 185.203), ('2048x1536', 209.318),
    ('2560x1440 (pr)', 120.75), ('15 kHz', 12.587)]
ADV = [m for m in MODES if m[1] <= 165.0]      # the ADV7513's limit (UM 3.7.3): 15 of the 17 rows

def ppm(v): return (v / V0 - 1) * 1e6

def fixed(K, w, nmax=4):
    """Most rows of ADV that one M/N with K output counters reaches, V16 within 50 MHz * (1 +- w)."""
    lo, hi, best = V0 * (1 - w), V0 * (1 + w), (0, None)
    for r in sorted({F(m, n) for n in range(1, nmax + 1) for m in range(4, 321)}):
        vlo, vhi = float(r) * lo, float(r) * hi
        if vlo < VCO_LO or vhi > VCO_HI: continue
        cover = {}
        for i, (_, f) in enumerate(ADV):
            for c in range(max(1, -int(-vlo // f)), min(510, int(vhi // f)) + 1):
                cover.setdefault(c, set()).add(i)
        sets = {}
        for c, u in cover.items(): sets.setdefault(frozenset(u), c)
        keys = [k for k in sets if not any(k < j for j in sets)]
        for combo in combinations(keys, min(K, len(keys))):
            u = set().union(*combo)
            if len(u) > best[0]: best = (len(u), (r, sorted(sets[k] for k in combo), sorted(u)))
    return best

def nearest(f, nmax=4):
    """The counter set that needs the smallest V16 offset from 50 MHz for pixel clock f."""
    b = None
    for n in range(1, nmax + 1):
        for c in range(1, 511):
            if not VCO_LO <= f * c <= VCO_HI: continue
            x = f * n * c / V0
            for m in (int(x), int(x) + 1):
                if not 4 <= m <= 320: continue
                v = f * n * c / m
                if v / n < PFD_LO: continue
                if b is None or abs(ppm(v)) < abs(b[0]): b = (ppm(v), m, n, c, f * c, v / n)
    return b

print('1. A fixed pll_pix, K outputs, V16 inside 50 MHz +-w: rows reached, of %d (<= 165 MHz)' % len(ADV))
for w in (0.002, 0.01, 0.05):
    print('   w = +-%.1f %%: ' % (w * 100) + ', '.join('K=%d: %d' % (K, fixed(K, w)[0]) for K in (1, 2, 3, 4, 7)))
for K in (2, 3):
    n, (r, cs, u) = fixed(K, 0.002)
    print('   K=%d at +-0.2 %%, for example M/N = %s, C = %s: %s' % (K, r, cs, ', '.join(ADV[i][0] for i in u)))

print('2. 148.5 MHz with N <= 4 (phase detector >= 12.5 MHz) and V16 within 1200 ppm of 50 MHz')
rows = set()
for n in range(1, 5):
    for c in range(1, 511):
        if not VCO_LO <= 148.5 * c <= VCO_HI: continue
        for m in range(4, 321):
            v = 148.5 * n * c / m
            if abs(ppm(v)) <= 1200 and F(m, n).denominator == n:
                rows.add((round(abs(ppm(v)), 1), round(ppm(v), 1), m, n, c, 148.5 * c, round(v / n, 3), round(v, 6)))
for a, e, m, n, c, vco, pfd, v in sorted(rows):
    also = [name for name, f in ADV if f != 148.5 and abs(vco / f - round(vco / f)) < 1e-9]
    print('   %+7.1f ppm: M %3d N %d C %2d, VCO %.1f, PFD %.3f, V16 %.6f MHz; exact from the same VCO: %s' % (
        e, m, n, c, vco, pfd, v, ', '.join(also) or '-'))

print('3. Counters chosen per mode (option R, N <= 4), V16 trimmed for the rest')
worst = 0
for name, f in MODES:
    e, m, n, c, vco, pfd = nearest(f)
    if f <= 165: worst = max(worst, abs(e))
    print('   %-15s %9.4f MHz: V16 %+7.1f ppm, M %3d N %d C %3d, VCO %.1f, PFD %.2f' % (name, f, e, m, n, c, vco, pfd))
print('   worst of the rows <= 165 MHz: %.0f ppm' % worst)
N = 20000
for lo, hi in ((25.0, 165.0), (10.0, 25.0)):
    es = sorted(abs(nearest(lo + (hi - lo) * (k + 0.5) / N)[0]) for k in range(N))
    print('   any pixel clock %g-%g MHz (%d samples): mean %.0f ppm, 99 %% within %.0f ppm, worst %.0f ppm' % (
        lo, hi, N, sum(es) / N, es[int(N * 0.99)], es[-1]))
