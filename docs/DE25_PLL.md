# PLLs on the DE25-Nano: what differs from the DE10-Nano, and what it changes

For a core porter, and for anyone asking why a DE25 core's clock, picture or sound is not quite the DE10's. It
covers the hardware difference, what the framework offers in place of the DE10's PLL features, the caveats, and the
effect on cores, HDMI, audio and the SDRAM clock. The HDMI pixel clock has its own document,
[DE25-VIDEO-INTERFACE.md](DE25-VIDEO-INTERFACE.md), which is authoritative for the clocks, their references and
sites; this one states its consequences and does not repeat it. [DE25-PIXEL-CLOCK.md](DE25-PIXEL-CLOCK.md) is the
design history behind it, kept as written. The clocks and resets themselves are in
[de25/README.md](../de25/README.md), section 7, and [de25/CLAUDE.md](../de25/CLAUDE.md).

**Where things stand** (2026-12-08; the Si5332 notes 2026-12-09). Three cores have been built and run on one
DE25-Nano with what is described here: NES, PSX and MemTest. Claims are marked as in de25/README.md:

- **COMPUTED**: arithmetic from the counters. `de25/tools/pll-search.py` reproduces the counter sets and their ppm.
- **COMPILE**: a Quartus Prime Pro 26.3 compile reported it. The core and the date are named.
- **BOARD**: seen on a DE25-Nano on the bench. One board, room temperature, the date named.
- **UNMEASURED**: nobody has checked it here.

A fact read in the code names its file. Nothing marked COMPUTED or COMPILE has been tested unless it also says BOARD.

## In short

- The DE10's Cyclone V PLLs take a fractional multiplier and can be rewritten while they run. MiSTer uses both: Main
  retunes the HDMI PLL for every video mode and for `vsync_adjust`, and cores retune their own PLLs through
  `sys/pll_cfg` (PSX for PAL and fast-forward, NES for PAL, MemTest for its frequency steps).
- The DE25's Agilex 5 IOPLLs are Integer-N, and this framework generates every one but `pll_pix` without a
  reconfiguration port. An output is 50 MHz × M ÷ (N × C), whole numbers, fixed at compile time. `pll_pix` alone is
  rewritten while it runs, by the shell, per video mode (DE25-VIDEO-INTERFACE.md).
- The framework offers four things in their place: a core PLL from the board clock (`de25/core_mhz`), a second PLL
  (`de25/vid_mhz`), a second fixed rate behind a glitch-free selector (`de25/vid_alt_mhz`), and a core PLL cascaded
  from a second PLL on BF23 for a closer frequency (`de25/core_up`; before route A it came from `pll_pix`, as
  `de25/core_casc`). For a video clock there are two more (section 2.5): a cascade from the core's own PLL
  (`de25/vid_casc`) and a third rate (`de25/vid_alt2_mhz`, with a four-input selector). The cascade ships in N64
  (NTSC +3.18 ppm, BOARD 2026-12-19); the third rate has been compiled but not yet fitted (section 2.5).
- What that gave: NES's clock exact; the PSX core's 432 ppm slow from one PLL and +0.05 ppm with its current
  `de25/core_up` line (11.2 ppm slow with the first cascade line); its NTSC video clock +0.13 ppm, its PAL video
  clock +32 ppm; audio +11 ppm (COMPUTED). All three cores run (BOARD).
- What is lost: every run-time retune of a core's PLL. PSX fast-forward, NES's PAL clock and MemTest's frequency
  steps are not built. The HDMI pixel clock is the exception: on route A the shell reconfigures `pll_pix` per video
  mode, and `vsync_adjust=2` trims V16 through the Si5332 (section 5.2).
- The SDRAM clock's phase is a PLL output in picoseconds, chosen per core by a board sweep, one build per phase.
- **The board's clock chip can move V16** (2026-12-09). The Si5332 that makes V16 answers on the FPGA's `CAM_I2C`
  pins, and a probe core trimmed V16 live by up to ±1000 ppm with every PLL on it still locked (BOARD). Route A uses
  it: with `MISTER_DE25_SI5332` the shell trims V16 inside its guard window (+2035.4 / −2027.1 ppm) for
  `vsync_adjust=2`, and V16 feeds `pll_pix` alone, so no core clock follows a trim (section 1, "The Si5332 route";
  DE25-VIDEO-INTERFACE.md section 6).

## 1. The hardware difference

| | DE10-Nano (Cyclone V) | DE25-Nano (Agilex 5), this framework |
|---|---|---|
| PLL | `altera_pll`; fractional when generated so: M + K, K up to 32 bits | IOPLL, Integer-N only: no K |
| reachable frequencies | any, to under 0.01 ppm (COMPUTED: one step of a 24-bit K is 3 Hz of a 400 MHz VCO) | only 50 MHz × M ÷ (N × C) |
| change while running | `sys/pll_cfg` rewrites M, C and K; a small K step keeps lock | none for a core's PLL: every IOPLL but `pll_pix` is generated with `gui_en_reconf=false` (`de25/ip/make-ip.sh`); `pll_pix` has the HVIO reconfiguration port |
| who retunes | Main (`pll_hdmi`), `pll_hdmi_adj` (every 4th frame), cores | the shell, `pll_pix` alone: `de25_pclk` per `0x20` frame, and `de25_vadj` through the Si5332's trim of V16 |
| reference | a 50 MHz pin, running from power-on | BF23 through a clock gate (`CLK_50M` has no edge until the release); V16, ungated, for `pll_pix` alone |
| placement | the fitter's | 11 IOPLLs of two kinds; each of ours has a location assignment in the qsf |
| SDRAM clock | the controller's clock inverted in a DDR output cell (`altddio_out`): 180 degrees by construction | one more PLL output, its phase given in ps |

The chip can reconfigure an IOPLL, but not as the DE10 does: new counters take effect only after a PLL reset and a
recalibration, so the clock stops, and there is still no K (DE25-PIXEL-CLOCK.md 3.1, 3.2). Route A does it for
`pll_pix` alone (DE25-VIDEO-INTERFACE.md, sections 3 and 4).

**The Si5332 route** (added 2026-12-09; built as route A). The board offers more than the IOPLLs: its clock chip's
fractional divider MultiSynth ID1 drives only OUT0, which is V16, and a bank switch moves it live in 0.0048 ppm steps
(COMPUTED). BOARD (2026-12-09, probe v3, branch `de25-i2c-probe`): V16 trimmed to ±10, ±100 and ±1000 ppm and back to
exactly 0, counted against BF23 (`CLOCK2_50`) to 0.06 ppm, with `pll_pix`, `pll_audio` and `pll_ddr` locked
throughout. BF23 and DJ35 (`CLOCK0_50`) come from an integer divider and cannot be trimmed live. Route A gives V16 to
`pll_pix` alone, ungated at `IOPLL_X106_Y53_N346`, and moves the shell, the core PLL, `pll_ddr` and `pll_audio` to
BF23 (DE25-VIDEO-INTERFACE.md). COMPILE (2026-12-10): the Template, PSX with LPDDR4B (9 of 11 PLLs) and MemTest (7 of
11) fit and meet timing. BOARD (2026-12-10, the Template's image, unattended): `pll_pix` locks from boot, five video
modes are each within 0.05 ppm, four out-of-range settings are refused with the clock kept, and the fallback with the
I2C master off works. As of that run, `vsync_adjust=2` was not yet shown, and no core had run on route A. Detail:
[DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) and
[DE25-CLOCKS-INVENTORY.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-CLOCKS-INVENTORY.md)
on that branch; for the pixel clock, DE25-PIXEL-CLOCK.md 5.12.

In the probe the whole framework still ran from V16, so its PLLs followed the trim out of spec: `pll_ddr`'s VCO
(3200 MHz at M 64, as is the Template core `pll`'s) reached 3203.2 MHz at +1000 ppm, and `pll_pix`'s phase detector
(10 MHz at N 5) 9.990 MHz at −1000 ppm. Both held lock: margin seen once, on one board, not a rule to rely on.
A PLL whose VCO sits at 3200 MHz, or whose divided reference sits at 10 MHz, leaves no room in that direction for
any trim of its reference.

**The limits** (DE25-PIXEL-CLOCK.md 6.1): M 4 to 320; N 1 to 110 with the divided reference at 10 MHz or more, so 1
to 5 from 50 MHz; C 1 to 510; VCO 600 to 3200 MHz. A phase moves in steps of one eighth of a VCO period. All outputs
of one PLL divide one VCO, so two unrelated frequencies need two PLLs.

**Four outputs reach the fabric from the core's site.** A seven-output core PLL at `IOPLL_X63_Y0_N91` failed the fit
on outputs 4 to 6 (Error 175006; COMPILE, branch `de25-probes`, 2026-12-03). This branch's `make-ip.sh` does not
check the count. The PSX core uses all four (1x, 2x, 3x, SDRAM), so its video clock is a second PLL whatever its
frequency.

### 1.1 The sites

The device has 11 IOPLLs (COMPILE: "Total PLLs 8 / 11", the PSX core). The site decides the kind, and the kind
decides what the PLL can do. From the fit reports of the Template-layout NES build and the PSX build:

| site | kind, bank | Template layout, before route A | with the fabric-side LPDDR4 (PSX), before route A | route A, PSX with `de25/core_up` |
|---|---|---|---|---|
| `IOPLL_X106_Y53_N346` | HVIO fabric-feeding, 6D | `pll_ddr` | `pll_ddr` | `pll_pix`, on V16's pad |
| `IOPLL_X63_Y0_N84` | IO96B I/O bank, 2A | `pll_pix` | the memory's controller (it fits nowhere else) | the memory's controller |
| `IOPLL_X63_Y0_N0` | IO96B fabric-feeding, 2A | `pll_audio` | `pll_pix` | `pll_up`, the cascade's upstream |
| `IOPLL_X63_Y0_N91` | IO96B I/O bank, 2A | the core's `pll` | the core's `pll` | the core's `pll` |
| `IOPLL_X121_Y6_N846` | HVIO fabric-feeding, 6F | free | `pll_audio` | `pll_audio` |
| `IOPLL_X106_Y2_N346` | HVIO fabric-feeding, 6F | a core's second PLL (MemTest's) | PSX `pll_vid` | PSX `pll_vid` |
| `IOPLL_X121_Y31_N846` | HVIO fabric-feeding, 6H | free | PSX `pll_vid_alt` | PSX `pll_vid_alt` |
| `IOPLL_X1_Y3_N346` | HVIO fabric-feeding | free | free; a PSX trial fit passed there | `pll_ddr` (its start: 2.6) |
| `IOPLL_X63_Y53_N84` | IO96B I/O bank, 3A | the HPS memory's controller | the same | the same |
| `IOPLL_X63_Y53_N0` | IO96B fabric-feeding, 3A | never ours | never ours | never ours |

The last column is route A (DE25-VIDEO-INTERFACE.md): every PLL but `pll_pix` is on BF23. It uses nine of the eleven,
every bank-2A IO96B site and every HVIO site. The Template's own route-A layout (`Template_DE25.qsf`, and that
document, section 1): `pll_ddr` at `IOPLL_X121_Y31_N846`, `pll_pix` at `IOPLL_X106_Y53_N346`, `pll_audio` at
`IOPLL_X63_Y0_N0`, the core's `pll` at `IOPLL_X63_Y0_N91`.

The eleventh has not appeared in a fit here.

- **Bank 3A is the HPS's.** A PLL of ours there changes the HPS IO hash, and the image no longer pairs with the
  boot image. COMPILE (PSX, 2026-12-06): the PAL PLL, left unassigned, was placed at `IOPLL_X63_Y53_N0`; the hash
  came out `BDC9C0E4…` in place of `DF9589F2…` and `lint-a5.sh` failed the build.
- **IO96B sites can cascade; HVIO sites cannot** (section 2.4).
- **An HVIO IOPLL locks only on a reference that runs from user mode** (section 2.2).
- **Clock gates are a resource too.** The IOPLLs at `IOPLL_X121_Y6_N846` and `IOPLL_X106_Y2_N346` reach one clock
  gate between them: with a gate after `pll_audio` there, the PSX core's video-clock gate had no site (Error
  175001; COMPILE). So the shell's `pll_audio` has no gate in that layout (de25/CLAUDE.md).

## 2. What the framework offers

`de25/ip/make-ip.sh` writes every IOPLL from a few files in the core's `de25/` directory. The core wraps each in a
module of its own with the DE10 module's name (`pll`, `pll2`), so `emu` builds unchanged.

| the core writes | `make-ip.sh` generates | use |
|---|---|---|
| `de25/core_mhz`: `F0 F1 ...` in MHz, `F@Pps` for a phase | `de25_pll_core` on `CLK_50M`; the IP picks the counters | the core's `pll`: up to four outputs of one VCO |
| `de25/vid_mhz`: the same form | `de25_pll_vid` | a second PLL: another VCO, or a fifth clock |
| `de25/vid_alt_mhz`: the same form | `de25_pll_vid_alt` and `de25_clkmux` | a second fixed rate for that clock |
| `de25/core_up`: `UM UN UC M N C0 C1 ...`, `C@Pps` for a phase, in place of `core_mhz` | `de25_pll_up` on BF23, `de25_pll_core` with those counters and a `permit_cal` input | a core clock closer than 50 MHz allows |
| `de25/vid_casc`: `S M N C0 ...`, in place of `vid_mhz` | `de25_pll_core` as an upstream, `de25_pll_vid` on its output S with those counters and a `permit_cal` input | a video clock closer than 50 MHz allows (section 2.5) |
| `de25/vid_alt2_mhz`: the same form as `vid_mhz` | `de25_pll_vid_alt2` and `de25_clkmux4` in place of `de25_clkmux` | a third fixed rate for the video clock (section 2.5) |

`emu` has four ports for them under `MISTER_DE25` (`sys/emu_ports.vh`): `PLL_REFCLK` and `PLL_REFRST`, and under
`MISTER_DE25_UP` `PLL_UPCLK` and `PLL_UPLOCKED`.

### 2.1 The core's PLL from the board clock: `de25/core_mhz`

The usual case. The IP is asked for each frequency and finds counters; if no counter set makes one exactly, it
builds another and says so ("Actual outclk frequency N differs from requested setting"; for `pll_audio`'s 24.576
it built the nearest). So write frequencies the search says exist, to six decimals, and the log reads "Able to
implement PLL with user settings".

The reference is `CLK_50M`, which starts at the release. The core's wrapper holds the IOPLL in reset until 15
reference cycles later with a counter of its own, `por` (`de25/rtl/pll.sv`). BOARD: the core PLLs of NES, PSX and
MemTest at `IOPLL_X63_Y0_N91` lock this way (but see caveat 7).

### 2.2 A second PLL: `de25/vid_mhz`, on `PLL_REFCLK`

For a clock the core PLL's VCO cannot make, or a fifth clock. The free sites for it are HVIO sites, and there the
rule changes:

- **On `CLK_50M` it never locked.** BOARD (PSX, 2026-12-05): the video PLL at `IOPLL_X106_Y2_N346` ran free near
  20 MHz in place of 53.7 MHz, moving 0.16% between 100 ms windows, on every load, with two different counter
  sets, while the three PLLs at IO96B sites locked. The core ran at 37% speed. MemTest's 27 MHz video PLL at the
  same site failed the same way.
- **On `PLL_REFCLK` and `PLL_REFRST` it locks.** These are the pair `pll_ddr` runs on: `clk_br`, the board clock
  through the gate that opens at user mode (BF23 on route A; V16 when this was measured), and its reset. BOARD
  (2026-12-05): locked on every load, and again after a reset pulse.
- Altera's rule is that an IOPLL's reference is stable and free-running when configuration starts, because the PLL
  is calibrated then. `PLL_REFCLK` starts at user mode, which the board shows is soon enough.
- Such a PLL runs before the release. The core must gate its outputs until `CLK_50M` runs, so stage 2 still has no
  edge before the release: a `de25_clkgate` whose enable is a register on `CLK_50M` (the PSX core's
  `de25/rtl/pll2.sv`).
- `lint-a5.sh` (P) prints the rule beside every PLL of ours it finds at an HVIO site, and fails a fit with
  `pll_pix`, or `pll_audio` without the fabric memory, at one.

### 2.3 A second rate: `de25/vid_alt_mhz` and `de25_clkmux`

For a core that switches a clock between two rates. Each rate is a PLL of its own, both running all the time, and
`de25_clkmux` selects one: Altera's clock-control block with two inputs and glitch-free switchover. The select may
come from any clock domain; the output stops low between the two rates, so no runt pulse reaches the core. The
selector takes the place of that clock's gate (its `ena` is the gate's).

- BOARD (PSX, 2026-12-06): a PAL disc moved the video clock to 53.205 MHz while the core ran, and an NTSC disc
  moved it back to 53.693 MHz; 49.9 and 59.6 fields a second; no loss of lock counted on any PLL.
- The second PLL needs a site in the qsf (section 1.1). `IOPLL_X121_Y31_N846` and `IOPLL_X1_Y3_N346` both fit with
  the hash unchanged (COMPILE); the first is the one run on the board.
- Both clocks pass through a few logic cells ahead of the clock network. COMPILE (PSX `r4`): timing met; the
  NTSC clock's worst setup slack is +8.36 ns.
- Two rates here; a third is `de25/vid_alt2_mhz` (section 2.5).

### 2.4 A closer core clock: `de25/core_up`

One Integer-N IOPLL from 50 MHz cannot reach every frequency. With a second stage it gets much closer. The
framework builds a small IOPLL of its own, `pll_up`, on BF23 (`clk50`), and the core's `pll` takes `pll_up`'s one
output as its reference (Quartus's "core clock network cascading"). This is the way a core gets an exact clock on
this board. Nothing in the chain comes from `pll_pix` or V16, so no video mode change and no Si5332 trim moves a
core clock (DE25-VIDEO-INTERFACE.md section 9).

The file is one line, `UM UN UC M N C0 C1 ...`: 50 MHz × `UM` ÷ `UN` is `pll_up`'s VCO, ÷ `UC` is the reference of
the core's IOPLL, × `M` ÷ `N` is that IOPLL's VCO, and each output is that ÷ `C` (`C@Pps` for a phase). The project
sets the macro `MISTER_DE25_UP` (it needs `MISTER_DE25_VIDEO`), lists `de25/ip/de25_pll_up.ip`, and gives both PLLs
an IO96B site in the qsf. The core's `pll` takes `PLL_UPCLK` as its reference and gives `PLL_UPLOCKED` (`pll_up`'s
`locked`) to its IOPLL's `permit_cal`. `make-ip.sh` checks the counters against the limits of section 1;
`lint-a5.sh` (U) checks that the file, the macro and the IP line go together and, after a fit, that `pll_up` sits at
an IO96B site.

The PSX core's first line, `297 5 57 39 1 60 30 20 20@4921ps` (COMPUTED): 50 × 297 ÷ 5 = 2970 MHz; ÷ 57 = 52.105263
MHz; × 39 = 2032.105 MHz; ÷ 60, 30 and 20 = 33.868421, 67.736842 and 101.605263 MHz. The 1:2:3 ratios are exact and
the clocks are 11.2 ppm below the DE10's. These are the counters of the `de25-psx-20261206` release, which took the
same 52.105263 MHz from a third output of `pll_pix` (`de25/core_casc`, refused since route A): the core's IOPLL is
generated with the same parameters, at the same site, behind an upstream at the same site.

With `pll_up`'s VCO free, closer sets exist, and `pll-search.py --up` lists them (COMPUTED). The PSX core takes the
third (BOARD, 2026-12-15, one board: `clk_1x` counted against BF23 in two runs of 512 windows reads 33.868802 MHz,
within 0.01 ppm of the counters, and neither PLL lost lock). The second and fourth have not run on a board:

| `de25/core_up` | `pll_up` | core IOPLL | PSX `clk_1x` |
|---|---|---|---|
| `297 5 57 39 1 60 30 20 20@4921ps` | phase detector 10 MHz, VCO 2970, 52.105263 MHz out | VCO 2032.105 MHz | −11.189 ppm |
| `55 1 83 92 1 90 45 30 30@4921ps` | 50 MHz, VCO 2750, 33.132530 MHz | VCO 3048.193 MHz | +0.253 ppm |
| `249 4 110 79 1 66 33 22 22@4921ps` | 12.5 MHz, VCO 3112.5, 28.295455 MHz | VCO 2235.341 MHz | +0.049 ppm |
| `281 5 241 122 1 42 21 14 14@4921ps` | 10 MHz, VCO 2810, 11.659751 MHz | VCO 1422.490 MHz | +0.019 ppm |

**Start-up.** The release opens `clk50`. `pll_up`'s reset, `rst_pllref`, is the stage-2 gate's enable through a
`de25_rst_sync` on `clk50`, its own reference: it leaves reset on that clock's third edge and locks. The core's
wrapper holds its IOPLL in reset for 15 cycles of `CLK_50M` (`por`), and the IOPLL calibrates once `permit_cal` is
high. Neither PLL resets on a warm reboot. This is the order the `pll_pix` cascade had (`pll_pix`'s own reset is now
`rst_pllpix`, synchronised on V16).

What the tool requires, each found by a failed compile (PSX, 2026-12-06):

| trial | stops at | the tool's rule |
|---|---|---|
| the core PLL's reference wired to another PLL's output | synthesis, Error 20181 | the downstream IOPLL needs `permit_cal`, tied to the upstream's `locked` |
| the same with `permit_cal` | Error 22851 | the upstream must be generated as an upstream (`gui_enable_upstream_out_clk`) |
| upstream at the HVIO site `IOPLL_X106_Y2_N346` | fitter, Error 175005 | that site has no `CAN_CASCADE` |
| the two PLLs' sites exchanged | fitter, Error 175005 | the same, for the downstream |

So both ends need an IO96B site, and bank 2A has three. With the fabric-side LPDDR4 the memory's controller holds
`IOPLL_X63_Y0_N84`, `pll_up` takes `IOPLL_X63_Y0_N0` and the core's `pll` `IOPLL_X63_Y0_N91`: **one cascade per
project**. `pll_audio` is then at an HVIO site on `clk_br`, where the memory's configuration already puts it. A
project without the memory keeps `pll_audio` at `IOPLL_X63_Y0_N0` and has `IOPLL_X63_Y0_N84` for `pll_up`
(MemTest).

COMPILE (PSX on route A with the fabric-side LPDDR4 and the Si5332 block, 2026-12-10): `pll_up` at
`IOPLL_X63_Y0_N0` gives 52,105,263 Hz, and the core's IOPLL at `IOPLL_X63_Y0_N91` gives 33,868,420, 67,736,841 and
101,605,262 Hz with the fourth output at 4921 ps. Those are the figures of the `de25-psx-20261206` release's fit
report. The fit uses 9 of 11 PLLs and meets timing. MemTest, without the memory (2026-12-10): `pll_up` at
`IOPLL_X63_Y0_N84` and 101,605,262 Hz at 0 and 4921 ps, its release's figures; 7 of 11 PLLs, timing met.
BOARD: the third line has run (2026-12-15, above); these compiles' first line has not. The `pll_pix` cascade it
replaces ran on the board (2026-12-06 and
12-07): MemTest on the cascaded 101.605 MHz clock without an error (2 minutes; 40 passes in 3 minutes the next day),
and the PSX core boots a game with picture and sound and takes a savestate.

### 2.5 A closer video clock, and a third rate: `de25/vid_casc`, `de25/vid_alt2_mhz`

Added 2026-12-18 for the N64 core. `de25/vid_casc` is now through ipgen, a fit and a board (N64 de25-n64-20261219,
23a8759, BOARD 2026-12-19); `de25/vid_alt2_mhz` has been through ipgen and synthesis only. What the N64 port showed:

| Step | Result |
|---|---|
| ipgen and the fitter, upstream `de25_pll_core` whose cascaded output also clocks logic, beside an output with a phase (`SDRAM_CLK` at 11500 ps) | accepted (fit 3 onward). Answers the "open" item below |
| Fit 3: `vid_casc` `1 229 7 63` (S = `clk_93`, 93.75 MHz) | fits, but setup on `clk_2x` fails by -0.626 ns on 8 paths. Every transfer with the cascade's upstream output carries 0.740 ns of clock uncertainty, against 0.060 ns for the other core-PLL pairs; no seed closes it (N64:de25/ROUTEA-NOTES.md, "Fit 3") |
| Fit 4: `vid_casc` `0 229 6 49` (S = `clk_1x`, 62.5 MHz), the same 48.681973 MHz, +3.18 ppm | timing met at every corner; shipped |
| Board: lock at core load, NTSC picture | locks on every load of the bring-up night; SM64 and MK64 run, and MK64 was played |
| `de25/vid_alt2_mhz` (MPAL), select `{0, status[79]}` | Error 19252: tying the selector's MPAL input low removes `pll_vid_alt2`'s only load, and Pro refuses an IOPLL with no outputs. Build the third PLL only with the select that uses it (N64 1c9d8da, `N64_DE25_MPAL`) |

- **Pick S by where its transfers go, not by the ratio.** The cascade reaches the same frequency from several core
  outputs; the one chosen should be a clock with few single-cycle crossings to other clocks, as the cascade's
  upstream output picks up clock uncertainty. `pll-search.py --ref <each core clock> <target>` lists them.
- Layout N64 ships: core `pll` at `IOPLL_X63_Y0_N91` (upstream), NTSC `de25_pll_vid` at `IOPLL_X63_Y0_N0`
  (downstream), PAL `de25_pll_vid_alt` at the HVIO `IOPLL_X121_Y31_N846` on `PLL_REFCLK`, MPAL reserved at
  `IOPLL_X106_Y2_N346`, the LPDDR4B's EMIF at `IOPLL_X63_Y0_N84`: 8 of 11 PLLs, 9 with MPAL.
- Not yet shown: jitter of the cascaded clock, its lock after a cold power-on over a long session, PAL and MPAL
  on the board.

The design notes as written before the first fit:

- **`de25/vid_casc`**, in place of `de25/vid_mhz`: one line `S M N C0 ...`. `de25_pll_vid` takes output S of the
  core's `pll` as its reference (S counts from 0 in `de25/core_mhz`; that output may carry no phase) and makes
  S's frequency × M ÷ (N × C). `de25_pll_core` is generated as the upstream (`gui_enable_upstream_out_clk`) and
  `de25_pll_vid` as the downstream (`gui_enable_permit_cal`): section 2.4's cascade with the core's PLL at the
  other end. The core wires the core `pll`'s `locked` to `permit_cal`, and resets `de25_pll_vid` with the core
  IOPLL's own reset (`por`), as PSX's downstream is reset.
- **Why.** A core whose own clocks are exact from 50 MHz and whose video clock is not spends its one cascade there
  without moving its core PLL: the core's `pll` keeps `IOPLL_X63_Y0_N91` and `de25_pll_vid` takes
  `IOPLL_X63_Y0_N0`, `pll_up`'s site. A `pll_up` cascade for the video clock needs both of those sites, so the
  four-output core PLL would go to an HVIO site with three gated clocks, where bank 6F reaches one gate (section
  1.1), and its SDRAM clock would leave the site its phase was measured at.
- **What it reaches.** The reference is a core clock, not 50 MHz: `pll-search.py --ref 93.75 48.6818182` finds
  48.681973 MHz (M 229, N 7, C 63; +3.18 ppm), where one PLL from 50 MHz gives +49.14 ppm.
- Not with `de25/core_up`: one cascade per project, and the IP refuses a PLL that is both ends. `make-ip.sh`
  checks the counters against section 1's limits; `lint-a5.sh` (U) checks the files and, after a fit, both sites.
- ~~**Open.** Whether ipgen and the fitter take an upstream whose cascaded output also clocks logic, beside an
  output with a phase~~: answered by N64's fits (above). Still open: the jitter on the board.
- **`de25/vid_alt2_mhz`**, with `de25/vid_alt_mhz`: a third fixed rate, `de25_pll_vid_alt2`, and `de25_clkmux4`
  in place of `de25_clkmux`: the same glitch-free clock-control IP with four inputs (`inclk0x` to `inclk3x`,
  `clkselect[1:0]`; the IP offers 1, 2 or 4). A core ties the fourth input low and never selects it. It needs
  one more site: with the fabric-side LPDDR4 and `de25/vid_casc` that is the HVIO site `de25_pll_vid` leaves.

### 2.6 `pll_ddr`'s start: `de25_pll_guard`

`pll_ddr` clocks the F2SDRAM port, the DDR master and, with `DDRAM2`, the fabric EMIF's AXI port. Without its lock all
of them stay in reset. BOARD (2026-12-24, one board): cores with `DDRAM2` (N64, PSX; `pll_ddr` at `IOPLL_X1_Y3_N346`)
failed 2 of about 100 loads with neither `CRAM_READY` nor `CRAM_FAIL` after 8 s and `ddr_idle` stuck at 0. Cores
without it (`pll_ddr` at a bank-6 site) did not fail in more than 300. **That `pll_ddr` had not locked is the
explanation that fits, not a measurement**: no lock bit was read in either failure. The case for it:

- One missing lock explains both symptoms. `rst_emif` holds `core_init_n`, so the port never opens and nothing fails
  until the timeout; `rst_ddr` holds `ddr_axi4`, whose `idle` is 0 in reset. An EMIF fault alone leaves `ddr_idle` working.
- Altera wants every IOPLL reference "stable and free running" at the start of configuration, when the power-up
  calibration runs (UG 813671, 2.2.13). `clk_br` passes a gate that opens at user mode, so every load breaks that
  rule by a little. Why it shows at this site or with this many PLLs is not known.
- An HVIO IOPLL that missed its calibration stays unlocked, though the guide says calibration is retried in user mode:
  PSX's video PLL never locked on a late reference, and a later reset pulse did not help (2026-12-05, one run).
  Another project on this board met the same with an HVIO IOPLL, and a full recalibration at start cured it
  ([fes-system/fes#520](https://github.com/fes-system/fes/pull/520), second-hand).
- An unlocked IOPLL still makes a clock (caveat 6), so the boot firmware's F2SDRAM handshake, which wants clock edges,
  need not time out. The failed PSX load took 2170 ms, an ordinary time.

What `sys/de25/de25_pll_guard.sv` does, on `clk_br` from user mode:

1. It waits 10.5 ms for the lock (the data sheet's limit is 1 ms). A PLL that locks is never touched.
2. Otherwise it recalibrates through the reconfiguration port in the order `de25_pll_seq` uses for `pll_pix`: status
   cleared, reset pulse, permit, request, then up to 84 ms for the lock. No counter is written. Three tries. If the port
   does not answer, the try is a pulse of the PLL's `rst`.
3. While it works, and for good once it gives up (0.6 s at most), the lock is masked, so nothing leaves reset.
4. It starts no recovery once the DDR master has been out of reset with RUN: a lock lost then is recorded and
   `DDRAM2` fails, because stopping the clock could cut a transaction the HPS still holds.

One HVIO IOPLL may be reconfigured at a time (UG 6.2.1), so the guard first gets `de25_pll_seq` to stand still (`hold`,
`own`). Only builds with the fabric memory recalibrate: `make-ip.sh` gives `de25_pll_ddr` the port
(`gui_en_hvio_reconf`) when the project lists `de25_emif_b`. Other builds only report. The results are in `DDR_STAT`
31:19 (DE25.md, "When a core does not start").

BOARD (2026-12-24, one board, an N64 test build): `pll_ddr` was held on its `rst` pin until 1, 2 or 3 recalibrations
had started. The core started in 4 of 4, 2 of 2 and 3 of 3 loads, with that number in `DDR_STAT[23:22]`; held for good
with the guard off, it did not start (`LOCKS` 0x303). The first version of the guard failed this test: the lock is not
there right after the request bits are cleared, so good recalibrations counted as failed. It now waits for `LOOK` cycles
of steady lock. The F2SDRAM port worked after every recalibration.

UNMEASURED: that the recalibration brings a `pll_ddr` that failed by itself; that the port of a never-calibrated IOPLL
answers. Also
open: `pll_audio` and a core's PLLs on `PLL_REFCLK` start on the same reference and have no such recovery. `DDR_STAT`
bit 25 shows `pll_audio`'s lock.

### 2.7 What is not offered

No fractional PLL, no dynamic phase shift, no second cascade. A core's running PLL is never retuned: a core with several
rates has a second one that is rewritten while nothing uses it ([DE25-RATES.md](DE25-RATES.md), not built or run yet).

## 3. How close the clocks get

Errors are against the DE10's nominal frequency, with the board clock (BF23, and V16 untrimmed) taken as exactly 50
MHz. All COMPUTED; the PSX, NES and MemTest fit reports give the same frequencies, cut to the hertz (COMPILE). The
counters shown are one set that makes the frequency; from `core_mhz` the IP may pick an equal one (the PAL PLL is
generated as 166 / 3 / 52).

| clock | wanted (MHz) | DE25 (MHz) | M / N / C, reference | error |
|---|---|---|---|---|
| `pll_ddr` | 100 | 100 | 64 / 1 / 32 | 0 |
| `pll_pix` | 148.5 | 148.5 | 297 / 5 / 20 | 0 |
| `pll_audio` | 24.576 | 24.576271 | 58 / 1 / 118 | +11.0 ppm; the next best is −62 ppm |
| Template core | 20 | 20 | 64 / 1 / 160 | 0 |
| NES `clk85` | 85.909088 (the DE10 IP's figure for 945 ÷ 11) | 85.909091 | 189 / 5 / 22 | 0 against 945 ÷ 11 |
| MemTest video | 27 | 27 | 297 / 5 / 110 | 0 |
| PSX `clk_1x`, one PLL | 33.8688 | 33.854167 | 195 / 4 / 72 | −432 ppm; the next best is +593 ppm |
| PSX `clk_1x`, cascaded | 33.8688 | 33.868802 | 79 / 1 / 66 on `pll_up`'s 3112.5 ÷ 110 | +0.05 ppm; the sets are in section 2.4 |
| PSX `clk_vid`, NTSC | 53.693175 | 53.693182 | 189 / 4 / 44 | +0.13 ppm |
| PSX `clk_vid`, PAL | 53.203425 | 53.205128 | 83 / 2 / 39 | +32.0 ppm; the next best is −64 ppm |
| PSX and MemTest SDRAM clock | 101.6064 | 101.606405 | the cascade's ÷ 22 | +0.05 ppm |

The PSX rows keep the 1:2:3 ratios exact, which the core needs: it passes signals between those clocks at their
coincident edges. One PLL making the PSX core's four clocks and its video clock together would be 1765 and 1498 ppm
off at best (COMPUTED); that and the four-output limit are why the video clock is a second PLL.

**In context.** These are errors on top of the board clock's own, which is common to every clock here and has not been
measured (UNMEASURED). V16, BF23, the other 50 MHz pin, the HPS reference and the LPDDR4 references all come from one
25 MHz crystal through the Si5332's one VCO (BOARD, 2026-12-08: the chip's registers read and decoded), so that error
is the crystal's. Crystals of this class, the DE10's oscillator included, are usually specified to tens of ppm
(neither board's part was looked up for this document). A real PlayStation's crystal is thought to differ by 50 to 100
ppm from unit to unit (an engineering estimate, not a measurement and not a datasheet figure). So −11 and +32 ppm are
inside what real hardware already spreads over; −432 ppm is outside it. In time: 432 ppm is 1.6 s an hour, 32 ppm 0.12
s, 11.2 ppm 0.04 s.

The clocks keep their own errors against each other. The PSX core's video clock comes from its own PLL and its core
clocks from the cascade, so the ratio `clk_vid` : `clk_1x` is 0.08 ppm above the DE10's with an NTSC disc and 32 ppm
above with a PAL one on the current `de25/core_up` line (+0.049 ppm); it was 11.3 and 43 ppm with the first line
(COMPUTED). The core's field rate follows `clk_vid` (`gpu_videoout_async.vhd` counts it); its CPU
and its 44.1 kHz sound follow `clk_1x` (44,099.5 Hz, COMPUTED).

## 4. Caveats

1. **One cascade per project** (section 2.4). A core with two clocks that both miss from 50 MHz gets one of them
   closer.
2. **A core clock cascaded from `pll_pix` followed the pixel clock** (`de25/core_casc`, refused since route A;
   `de25/core_up` replaces it and takes nothing from `pll_pix`). What follows is the history. It started when
   `pll_pix` had locked, and it was right only while `pll_pix` made 148.5 MHz. The plan for run-time pixel-clock changes moves `pll_pix` to an HVIO site and
   retunes it (DE25-PIXEL-CLOCK.md 5.2). An HVIO site cannot be an upstream, and a retuned upstream would move the
   core clock. One of the two has to change before both can exist. A trimmed V16 (section 1, "The Si5332 route")
   is one more reason: a core clock cascaded from `pll_pix` would follow every trim. Route A's PSX fit takes the
   cascade from a fixed upstream on BF23 instead (COMPILE, 2026-12-09).
   COMPILE (2026-12-08, branch `de25-pll-probes`, [DE25-PLL-PROBES.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-pll-probes/docs/DE25-PLL-PROBES.md)): both ways out fit with PSX's
   full clock set and the fabric LPDDR4, and meet timing. C keeps `pll_pix` fixed as the upstream and adds a
   reconfigurable HVIO PLL for HDMI; B (recommended) moves `pll_pix` to HVIO `IOPLL_X1_Y3_N346`, reconfigurable,
   and feeds the cascade from a separate fixed upstream at `IOPLL_X63_Y0_N0` with a free VCO: PSX's core clock then
   reaches +0.049 ppm (237 / 4, ÷ 110, × 83, ÷ 66 33 22). Either uses 9 of 11 PLLs: every bank-2A IO96B and every
   HVIO site, so no third HVIO PLL and no second cascade. Nothing of it has run on a board.
3. **One path of the cascade is cut from timing.** The upstream's `locked` to the core IOPLL's `permit_cal` is a level
   that orders two calibrations; the analyser would time it between two clocks 0.2 ns apart. `de25_lw.sdc` sets it
   false. That is a judgement; no vendor note was found.
4. **The cascade's lock history is unread.** The lock words were not read on the cascaded builds (the probe variant
   missed `HDMI_TX_CLK` setup by about 0.1 ns and did not run). UNMEASURED: lock after a cold power-on, and over a
   long session.
5. **A cascade passes the upstream's jitter on** to the core clocks and the SDRAM clock: expected of two PLLs in
   series, UNMEASURED here. COMPILE (PSX, one PLL against the cascade): the 3x clock's worst setup slack went from
   +2.843 to +2.767 ns, `SDRAM_CLK`'s delay from the PLL to the pin from 6.776 to 6.820 ns, `HDMI_TX_CLK` setup
   from +0.130 to +0.137 ns. The MemTest runs of section 2.4 are the evidence that the SDRAM margin survived.
6. **An unlocked IOPLL still makes a clock.** It runs free with its VCO near 1.1 GHz (BOARD, section 2.2), so the
   core runs, slowly. `DDR_STAT` 19, 24 and 25 show the locks of `pll_ddr`, `pll_pix` and `pll_audio`; nothing
   reports a core's own PLLs. Connect each `locked` to something a host or an LED can read, and measure a clock before believing a symptom.
7. **`CLK_50M` is outside Altera's reference rule too.** The IO96B PLLs lock on it, with one recorded exception:
   BOARD (2026-12-05, before route A, when `pll_pix` was on `CLK_50M` too) one load of a test build showed `pll_pix`,
   `pll_audio` and the core `pll` all unlocked with `pll_ddr` locked. Twelve loads after a power cycle were locked;
   it was not reproduced and is not explained. On route A `pll_pix` takes V16 ungated, running from user mode.
8. **An unassigned PLL can cost the pairing** (section 1.1). Give every PLL a site; read the hash after every fit.
   A site assignment can also outlive the layout it was chosen for: N64's RDRAM-on-port-A test build dropped the
   LPDDR4B but kept `pll_audio` at the HVIO `IOPLL_X121_Y6_N846` fed from `CLK_50M`, which does not lock there;
   `lint-a5.sh` (P) refused it. Move or drop site lines together with the IP that needed them.
9. **Only the compiled setting is timed**, and an image is built for 50 MHz only: `make-ip.sh` refuses any other
   reference (`pll_pix`'s counters are written for 50 MHz), and `de25.sdc` constrains BF23 at 20 ns with no
   fallback. The settings `pll_pix` takes at run time stay inside what the compiled analysis covers
   (DE25-VIDEO-INTERFACE.md section 10).
10. **A phase is a time.** `@Pps` does not follow the frequency. The PSX core's 180 degrees was 4923 ps at
    101.5625 MHz and is 4921 ps at 101.605263 MHz.
11. **The selector stops the clock** for a moment at a switch. A core must tolerate its second clock pausing, as
    it tolerated the DE10's PLL losing lock at a retune. UNMEASURED: a region change in the middle of a game (the
    board check changed discs).

## 5. The effect

### 5.1 Cores that retune their PLL

Each DE10 retune below is read from the core's `pll_cfg` writes: frequency = 50 MHz × (M + K ÷ 2^32) ÷ C
(COMPUTED).

| core | DE10 setting | DE10 clock | on the DE25 |
|---|---|---|---|
| PSX `clk_vid` | NTSC | 53.693175 MHz | `de25_pll_vid`, 53.693182 MHz |
| | PAL (`isPal`) | 53.203425 MHz | `de25_pll_vid_alt` through `de25_clkmux`, 53.205128 MHz |
| | fast-forward | 85.000000 MHz | not built: fast-forward does not speed the video clock |
| | `syncVideoClock` (debug) | 67.7376 MHz | not built; `PSX.sv` ties it to 0 on the DE10 as well |
| NES `clk85` | NTSC | 85.909088 MHz | 85.909091 MHz |
| | PAL | 85.125480 MHz | not built: PAL runs on the NTSC clock, 0.92% fast (UNMEASURED on a board) |
| MemTest `clk_ram` | a table of frequency steps, Up/Down and auto mode | many | one clock per build; Up/Down do nothing; the frequency shown is measured against `CLK_50M` |

BOARD: PSX NTSC and PAL (section 2.3); NES NTSC playable; MemTest at 85.909 and 101.6 MHz builds.

### 5.2 HDMI and the scaler

On route A the shell reconfigures `pll_pix` per video mode, and `vsync_adjust=2` trims V16 through the Si5332.
[DE25-VIDEO-INTERFACE.md](DE25-VIDEO-INTERFACE.md) is the authoritative description; in short (read in
`sys_top_de25.sv`, `de25_pclk.sv` and that document):

- Words 0 to 7 of `0x20`, the timing (widths, porches, syncs, the VRR bit), are taken as on the DE10.
- The PLL words give M, N and C (the DE10's Cyclone V counter format, totals only); `de25_pclk` range-checks them
  and rewrites `pll_pix`, then walks the ADV7513's table again. K, the charge pump and the bandwidth are ignored. A
  refused request keeps the picture at the clock it had. The host needs an Integer-N solver on this board
  (`f = 50 MHz × M / (N × C)`), up to 148.5 MHz, the frequency the build is timed at.
- `vsync_adjust=2` (word 8's bit 15) runs `de25_vadj`, the DE10's `pll_hdmi_adj` loop measured on BF23, which moves
  V16 inside the guard window (+2035.4 / −2027.1 ppm) in place of a fractional M. With `MISTER_DE25_SI5332`
  undefined, or the chip unusable, `lowlat` stays 0 and the scaler buffers whole frames.
- `direct_video` is 0: the DE25 has no direct video.

| setting | DE10 | DE25 on route A |
|---|---|---|
| `video_mode` | the mode's own pixel clock | the mode's own pixel clock, from an Integer-N solver's M, N, C |
| `vsync_adjust=0` | the mode's rate; a frame repeated or skipped now and then | the same |
| `vsync_adjust=1` | the pixel clock retuned to the core's frame time; slips hours apart | the same, to the nearest Integer-N setting the host's solver finds |
| `vsync_adjust=2` | 1, plus a continuous trim and one buffer: a few lines of lag | 1, plus the Si5332 trim of V16 and one buffer, inside the guard window |
| VRR bit | the scaler ends each frame when the core does | the same in the fabric; no VRR packet is sent to the screen (DE25-PIXEL-CLOCK.md 5.8) |
| direct video | the core's own clock and timing on HDMI | none |

- BOARD (2026-12-04, before route A): a 1080p60 picture at the then-fixed 148.5 MHz; the ADV7513 reported video
  mode 16 and PLL lock. BOARD (2026-12-09, probe cores): `pll_pix`'s compiled `HDMI_TX_CLK` phase register read
  back as computed, and V16 trimmed ±1000 ppm with every PLL on it locked. Route A's framework path itself (a
  host's `0x20` frames, a reconfiguration, the loop) is UNMEASURED on a board; DE25-VIDEO-INTERFACE.md has the
  test plan.
- The frame-time counts the host reads are in cycles of `pll_ddr`'s 100 MHz, from BF23, which no trim moves, so the
  host's arithmetic is the DE10's.
- A cascade (`de25/core_up`) takes nothing from `pll_pix`: it has its own upstream on BF23, so a mode change or a
  trim moves no core clock.

### 5.3 Audio

- `pll_audio` makes 24.576271 MHz for a wanted 24.576: +11.0 ppm. `sys/audio_out.sv` divides it as if it were
  24,576,000 Hz, so the HDMI sample rate is 48,000.53 Hz (COMPUTED). Small beside an oscillator's own tolerance.
- 48 kHz only: the ADV7513 table is fixed in the fabric (de25/README.md, section 10). That is not a PLL limit.
- With the fabric-side LPDDR4, `pll_audio` moves to an HVIO site and takes `pll_ddr`'s reference. BOARD
  (2026-12-06): on `CLK_50M` there, its domain never left reset: no ADV7513 set-up and no I2S, behind a picture
  that looked right (docs/DE25.md, "A second DDR port").
- A core's own sound follows the core's clock, not `pll_audio`: PSX 0.05 ppm high with its `de25/core_up` line,
  432 ppm low from one PLL (COMPUTED). Neither is audible as pitch.

### 5.4 The SDRAM clock's phase

- **The form.** The DE10's controllers invert their clock in an `altddio_out`. Here `SDRAM_CLK` is a PLL output
  (`sys/de25/de25_sdram_clk.sv` is a wire to the pin), and its phase is `F@Pps` in `core_mhz` or `C@Pps` in
  `core_up`. The IP takes the nearest eighth of a VCO period: NES asks 6747 ps and the fit reports 6746 ps (VCO
  1890 MHz, 66 ps steps; COMPILE).
- **The values.** NES 6747 ps, 208 degrees of 85.909 MHz. SNES 6747 ps, 208 degrees of 85.909 MHz (clean at 180, 208
  and 225 degrees with SNES's controller, BOARD 2026-12-18). PSX and MemTest 4921 ps, 180 degrees of 101.605 MHz.
  N64 11500 ps, 259 degrees of 62.5 MHz (clean from 9500 to 14500 ps, fails at 8000 ps; BOARD 2026-12-19).
- **It is a board measurement.** The SDRAM pins are I/O-cell registers with no constraint in the SDC, so no compile
  chooses the phase. There is no run-time phase shift either, so a sweep is one build per phase.
- **What the sweep showed.** BOARD (2026-12-07, MemTest's controller, CL2, 3 minutes each):

  | clock | 90° | 135° | 180° | 208° | 225° |
  |---|---|---|---|---|---|
  | 85.909 MHz | fails at once | clean | clean | clean | clean |
  | 101.605 MHz (cascaded) | | | clean | | |

  The edges beyond 135 and 225 degrees were not searched. 90 degrees, which another project reports working,
  failed here with both controllers tried.
- **Check the command timing before the phase.** With NES's own controller, READ one clock after ACTIVE corrupted
  memory at every phase from 90 to 225 degrees; with two clocks, 180 to 225 degrees were clean. No phase cures a
  short ACTIVE-to-READ gap. docs/DE25.md, the SDRAM paragraph, has the story and the checks.
- **Check the precharge rules too.** N64's controller (`rtl/sdram.sv`) wrote a 32-bit word as two beats with
  auto-precharge on the first, so the second landed in a precharging bank. The DE10's modules accept that; the
  DE25's on-board chip dropped the second beat, so every high half kept stale data and the core never booted. No
  phase cures it either. Fixed under `MISTER_DE25` in N64 23a8759 (BOARD 2026-12-19). With that controller, N64's
  phase sweep (T15) on the on-board chip is clean from 9500 to 14500 ps.
- **A phase does not carry over** from one core or controller to another, nor from the DE10. NES ended at 208
  degrees and PSX at 180; each was found on the board.
- **The frequency is not free either.** The PSX core's SDRAM clock is 3 × its core clock: 9.84 ns, shorter
  than the parts' 10 ns minimum cycle at CL2. BOARD: CL2 runs clean at that clock on this board, outside the
  datasheet.

## 6. For a porter

1. **List what the DE10 core asks of its PLLs.** The outputs and phases are in `rtl/pll/pll_0002.v`
   (`output_clock_frequencyN`, `phase_shiftN`). Then find every `pll_cfg` write in the core: address 4 is M, 5 is C,
   7 is K, and each distinct setting is a rate the core runs at (section 5.1's formula).
2. **Count clocks and VCOs.** Up to four outputs that divide one VCO are `de25/core_mhz`. A fifth output, or a
   frequency unrelated to the others, is `de25/vid_mhz`.
3. **Search the counters.** The script prints the nearest sets, each output's error and the line to write:

   ```sh
   python3 de25/tools/pll-search.py 33.8688 67.7376 101.6064 101.6064@4923ps   # one PLL from 50 MHz: -432 ppm
   python3 de25/tools/pll-search.py --up 33.8688 67.7376 101.6064 101.6064@4921ps     # cascaded: under 1 ppm
   python3 de25/tools/pll-search.py 53.203425                                 # one output: +32 ppm
   ```

   Outputs keep the targets' ratios exactly unless `--free` is given. Keep them exact when the core passes signals
   between the clocks without a synchroniser.
4. **Choose `core_mhz` or `core_up`.** Stay with `core_mhz` when the error is within tens of ppm, the class of
   the oscillator itself, or when nothing outside the core can tell (a clock that only paces logic). Take
   `core_up` when the error is hundreds of ppm on a clock that sets a frame rate, a sound pitch or a serial rate
   against the outside, and the core has no other use for the one cascade. Its costs are caveats 1 and 3 to 5.
   Generate a selector without `ENABLE`: selectors with one did not place in Minimig's trial fits (175001, 175006, 24403,
   23276); two and three without one fit. Four or more have not been fitted.
5. **Handle each run-time retune.** A second rate the machine needs to run correctly (PAL) is `de25/vid_alt_mhz`
   and `de25_clkmux`, with the DE10's select signal on `clkselect`. A rate that is a convenience (fast-forward, a
   frequency sweep) is dropped, and the core's notes say so. Keep the DE10's `pll_cfg` block under
   `` `ifndef MISTER_DE25 ``.
6. **Write the wrappers.** `pll` around `de25_pll_core` with the `por` counter (`de25/rtl/pll.sv`); for a cascade
   add `permit_cal` (`PLL_UPLOCKED`) and count `por` on `CLK_50M`; a second PLL on `PLL_REFCLK` and `PLL_REFRST` with its outputs
   gated (the PSX core's `de25/rtl/pll.sv` and `pll2.sv`). Bring every `locked` somewhere readable.
7. **Pin every site in the qsf** (section 1.1): the core `pll` at `IOPLL_X63_Y0_N91`; `pll_up` at
   `IOPLL_X63_Y0_N0` with the fabric memory, at `IOPLL_X63_Y0_N84` without it (`pll_audio` holds N0 there); a second PLL at `IOPLL_X106_Y2_N346`; its alternate at `IOPLL_X121_Y31_N846`, which the
   Template's route-A layout gives to `pll_ddr` (move `pll_ddr` to `IOPLL_X1_Y3_N346` as the PSX column of section
   1.1 does). Never bank 3A, never unassigned.
8. **Give the SDRAM clock a phase** as `@Pps`, after counting the controller's ACTIVE-to-READ clocks. Start near
   180 degrees and sweep on the board (section 5.4).
9. **Read what was built.** After `de25/tools/build.sh --ipgen-only`, each PLL's line should read "Able to
   implement PLL with user settings"; a phase warning is the eighth-of-VCO rounding. After the fit,
   `<rev>.lint.txt` (P) lists every PLL's site, kind, reference and outputs in hertz, and the build prints the HPS
   IO hash.
10. **Report the error.** State each clock as wanted, made and ppm in the commit or the core's notes, as section
    3's table does, and which DE10 rates are not built.
11. **On the board,** read `locked`, and count each clock against `CLK_50M` before trusting anything else.

## 7. Not yet measured

- **The board clock's real frequency in ppm** (BF23's, and V16's at nominal). Every clock here inherits it, and
  every frequency read on the bench so far is a count against a board clock itself, so none shows it. A way to
  measure it: the shell's `TICKS` counts `clk_br` (BF23) cycles; read it against the HPS's clock while that is
  disciplined by network time, over an hour or more. `TICKS` wraps every
  85.9 s at 50 MHz, so sample more often than that and count the wraps. A 1 ms error over an hour is 0.3 ppm.
  The HPS's own clock comes from the same crystal (section 3), so only network time shows the error.
- ~~That the pixel clock, the core clocks and the frame counter share one oscillator on the board~~: answered
  2026-12-09. They do: one crystal and one VCO in the Si5332, and V16 counted exactly equal to BF23 at nominal
  (BOARD; DE25-PIXEL-CLOCK.md 4.5).
- That a Si5332 trim of V16 is cleared by a power cycle (the data sheet says so) and does not outlive a core load
  when the next load's restore walks it back (DE25-VIDEO-INTERFACE.md section 8). On route A only `pll_pix` follows
  V16, so a trim left behind moves the next load's pixel clock, never a core clock. `TICKS` counts BF23, which no
  trim moves, so it does not show one.
- Jitter of any clock, the cascaded ones above all. (N64's `vid_casc` locks and runs NTSC on the board; its jitter
  is not measured.)
- Lock after a cold power-on, and the cascade's lock over a long session (caveats 4 and 7).
- The SDRAM phase window's edges, other boards, other temperatures.
- Route A's per-mode `pll_pix` reconfiguration and `vsync_adjust=2` (section 5.2; DE25-VIDEO-INTERFACE.md, test
  plan).
- NES PAL on the NTSC clock.

## Sources

- This repository: `de25/ip/make-ip.sh` (the IP parameters), `de25/rtl/pll.sv`, `sys/de25/sys_top_de25.sv` (the
  shell's PLLs, the `0x20` decode, `lowlat`, the scaler's `mode`), `sys/emu_ports.vh`, `de25/de25_lw.sdc` (the
  `permit_cal` cut), `sys/de25/de25_sdram_clk.sv`, `de25/tools/lint-a5.sh` (T), (P), `sys/pll_cfg`,
  `sys/pll_hdmi/pll_hdmi_0002.v`, `sys/audio_out.sv`.
- The cores, each on the framework of this branch: PSX_MiSTer `de25-psx-r4-casc` (`PSX.sv`, `de25/core_casc`,
  `de25/vid_mhz`, `de25/vid_alt_mhz`, `de25/rtl/pll.sv`, `pll2.sv`; the DE10's `rtl/pll`, `rtl/pll2` and
  `cfg_block`), NES_MiSTer `de25-nes-r20260823` (`NES.sv`, `de25/core_mhz`, `rtl/sdram.sv`), MemTest_MiSTer
  `de25-memtest` and `de25-memtest-r2-casc`.
- Bench notes and build logs of 2026-12-04 to 12-07, kept outside this repository; Buildroot_MiSTer's
  `docs/de25-core-clocks.md` and `docs/de25-memory-interfaces.md` are their written-up form.
- Main_MiSTer `video.cpp`, as cited line by line in DE25-PIXEL-CLOCK.md.
- The Si5332 work, branch `de25-i2c-probe` of this fork:
  [DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) (§9.2 the
  v3 trims, §13 the decoded register plan) and
  [DE25-CLOCKS-INVENTORY.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-CLOCKS-INVENTORY.md)
  (§2.3 the route-A fits, §6 the risks).
