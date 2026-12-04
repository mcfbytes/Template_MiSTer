# SPDX-License-Identifier: GPL-3.0-or-later
# DE25 pixel clock: integer-N IOPLL precision study (docs/DE25-PIXEL-CLOCK.md section 4). Run: python3 pll_precision.py
import bisect, math, random
REF=50.0
def freqs(ref=REF, vmax=3200.0, nmax=None):
    out={}
    for N in range(1,111):
        pfd=ref/N
        if pfd<10.0-1e-9: break
        for M in range(4,321):
            vco=pfd*M
            if vco<600-1e-9 or vco>vmax+1e-9: continue
            for C in range(1,511):
                f=vco/C
                if f<10 or f>220: continue
                k=round(f*1e9)
                if k not in out: out[k]=(M,N,C,vco)
    return out
S=freqs()
keys=sorted(S)
fl=[k/1e9 for k in keys]
print("distinct output freqs 10..220 MHz:",len(fl))
def best(t):
    i=bisect.bisect_left(fl,t)
    c=[j for j in (i-1,i) if 0<=j<len(fl)]
    j=min(c,key=lambda j:abs(fl[j]-t))
    return fl[j],S[keys[j]]
print("%-10s %-12s %-9s %s"%("target","actual","ppm","M N C vco"))
for t in [25.175,25.2,27.0,27.027,40.0,65.0,74.25,74.176,85.5,108.0,146.25,148.5,148.352,154.0,162.0]:
    f,p=best(t); print("%-10.4f %-12.6f %+9.1f %s"%(t,f,(f-t)/t*1e6,p))
# vsync_adjust style: 1080p 2200x1125 total, core refresh list
print("\nvsync_adjust=1 on 1920x1080 (2200x1125): PLL only")
cores={"NES/SNES NTSC 60.0988":60.0988,"Genesis NTSC 59.9228":59.9228,"PSX NTSC 59.826":59.826,"PAL 50.0070":50.0070,"SNES PAL 50.007":50.00698,"NeoGeo 59.1856":59.1856,"GBA 59.7275":59.7275,"Arcade CPS1 59.6294":59.6294,"R-Type 55.0177":55.0177,"MK 54.7068":54.7068,"TG16 59.8261":59.8261, "exact 60":60.0, "59.94":60/1.001}
for n,r in cores.items():
    t=2200*1125*r/1e6
    f,p=best(t); e=(f-t)/t*1e6
    print("%-24s Fpix %-10.5f got %-11.6f %+8.1f ppm  -> %.4f Hz, slip 1 frame / %.0f s  %s"%(n,t,f,e,f*1e6/2200/1125, (1/abs(e*1e-6)/r if e else float('inf')),p[:3]))
# statistics over random targets
random.seed(1)
def stats(lo,hi,n=20000):
    es=[]
    for _ in range(n):
        t=random.uniform(lo,hi); f,_p=best(t); es.append(abs(f-t)/t*1e6)
    es.sort(); return es[len(es)//2], es[int(len(es)*0.95)], es[-1]
for lo,hi in [(20,40),(40,80),(80,120),(120,165),(140,150)]:
    print("random targets %3d-%3d MHz: median %.1f ppm, p95 %.1f ppm, max %.1f ppm"%((lo,hi)+stats(lo,hi)))
# neighbours of 148.5: step size
i=bisect.bisect_left(fl,148.5)
print("\nneighbours of 148.5:",[ (round(fl[j],6), round((fl[j]-148.5)/148.5*1e6,1)) for j in range(i-4,i+5)])
i=bisect.bisect_left(fl,74.25)
print("neighbours of 74.25:",[ (round(fl[j],6), round((fl[j]-74.25)/74.25*1e6,1)) for j in range(i-4,i+5)])
# joint search PLL + Htotal/Vtotal tweak for vsync_adjust=1
print("\njoint search: PLL x (Htotal 2200 +-16, Vtotal 1125 +-4) for target refresh")
for n,r in cores.items():
    bestv=None
    for dh in range(-16,17):
        for dv in range(-4,5):
            ht=2200+dh; vt=1125+dv
            t=ht*vt*r/1e6
            if t>165: continue
            f,p=best(t); e=(f-t)/t*1e6
            if bestv is None or abs(e)<abs(bestv[0]): bestv=(e,ht,vt,f,p[:3])
    print("%-24s %+7.2f ppm  Htot %d Vtot %d Fpix %.6f %s"%((n,)+bestv))
