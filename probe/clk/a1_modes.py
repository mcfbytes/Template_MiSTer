#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Route A1's mode table (docs/DE25-CLOCKS-INVENTORY.md 4.2): V16 per pixel clock for fixed pll_pix ratios.
from fractions import Fraction as F

VCO_MIN, VCO_MAX, M = 600.0, 3200.0, 60       # IOPLL VCO (MHz); pll_pix M 60, N 1, so the PFD is V16
LO, HI = VCO_MIN / M, VCO_MAX / M              # V16 10.000-53.333 MHz
OUTS = [('x3 (C 20)', 20), ('x1 (C 60)', 60), ('x4 (C 15)', 15)]
MODES = [  # Main's vmodes[] and tvmodes[] (video.cpp), plus the /1.001 rates
    ('0 1280x720@60, 7 @50', 74.25), ('0 1280x720@59.94', 74.25 / 1.001), ('1 1024x768@60', 65.0),
    ('2 720x480@60, 3 720x576@50', 27.0), ('2 720x480@59.94', 27.0 / 1.001), ('4 1280x1024@60', 108.0),
    ('5 800x600@60', 40.0), ('6 640x480@59.94, tv 31K', 25.175), ('640x480@60', 25.2),
    ('8 1920x1080@60, 9 @50', 148.5), ('8 1920x1080@59.94', 148.5 / 1.001), ('10 1366x768@60', 85.5),
    ('11 1024x600@60', 48.96), ('12 1920x1440@60', 185.203), ('13 2048x1536@60', 209.318),
    ('14 2560x1440@60 (pr)', 120.75), ('tv 15K NTSC/PAL', 12.587)]

def ppm(a, b): return (a / b - 1) * 1e6

print('| mode | f_pix MHz | output | V16 MHz | V16 vs 50 MHz | trim room to 10 / 53.333 MHz | ID1 D |')
print('|---|---|---|---|---|---|---|')
for name, f in MODES:
    fits = [(o, c, f * c / M) for o, c in OUTS if LO <= f * c / M <= HI]
    if not fits:
        print('| %s | %.4f | none | | | | |' % (name, f)); continue
    o, c, v = max(fits, key=lambda t: t[2])    # the highest V16: the highest phase-detector rate
    print('| %s | %.4f | %s | %.6f | %+.2f %% | %+.1f / %+.1f %% | %.4f |' % (
        name, f, o, v, ppm(v, 50) / 1e4, ppm(LO, v) / 1e4, ppm(HI, v) / 1e4, 2500 / v))
for o, c in OUTS:
    print('%s: f_pix %.3f-%.3f MHz' % (o, LO * M / c, HI * M / c))
d = F(2500) / F(99, 2)                         # 49.5 MHz: D = 5000/99
print('49.5 MHz: D = %s = %d + %s; INTG %d, RES/DEN %s' % (d, int(d), d - int(d), int(d * 128), (d * 128) % 1))
