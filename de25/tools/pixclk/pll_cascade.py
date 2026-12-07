# SPDX-License-Identifier: GPL-3.0-or-later
# DE25 pixel clock: integer-N IOPLL precision study (docs/DE25-PIXEL-CLOCK.md section 4). Run: python3 pll_cascade.py
import bisect
def freqs(ref, lo, hi, nmax=110):
    out=set()
    for N in range(1,nmax+1):
        pfd=ref/N
        if pfd<10.0-1e-9: break
        for M in range(4,321):
            vco=pfd*M
            if vco<600-1e-9 or vco>3200+1e-9: continue
            for C in range(1,511):
                f=vco/C
                if lo<=f<=hi: out.add(round(f*1e9))
    return sorted(out)
up=[k/1e9 for k in freqs(50.0,10,325)]
def near(x):
    i=bisect.bisect_left(up,x); c=[j for j in (i-1,i) if 0<=j<len(up)]
    return min((up[j] for j in c), key=lambda v:abs(v-x))
def casc(t):
    b=None
    for C2 in range(1,511):
        v=t*C2
        if v<600: continue
        if v>3200: break
        for M2 in range(4,321):
            f1=v/M2
            if f1<10 or f1>325: continue
            g=near(f1); f=g*M2/C2; e=(f-t)/t*1e6
            if b is None or abs(e)<abs(b[0]): b=(e,g,M2,C2)
    return b
for t in [25.175,74.176,148.352,148.74453,148.30893,123.76732,147.58276,147.82556]:
    print(t, "cascade best: %+.4f ppm via f1=%.6f MHz M2=%d C2=%d"%casc(t))
# 166.666 MHz ref single PLL
u2=[k/1e9 for k in freqs(500/3.0,10,220)]
both=sorted(set(u2)|set(k/1e9 for k in freqs(50.0,10,220)))
def n2(arr,x):
    i=bisect.bisect_left(arr,x); c=[j for j in (i-1,i) if 0<=j<len(arr)]
    return min((arr[j] for j in c), key=lambda v:abs(v-x))
for t in [25.175,74.176,148.352,148.74453,148.30893,123.76732,147.58276,147.82556]:
    a=n2(u2,t); print(t,"166.667 ref single: %+.1f ppm"%((a-t)/t*1e6))
print(len(u2))
