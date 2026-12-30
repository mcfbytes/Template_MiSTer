# DE25-Nano video clock interface (route A)

This document is for developers of the host Main and for core porters. It describes how the DE25 framework sets the
HDMI pixel clock per video mode, how `vsync_adjust=2` works on this board, and what the host can read back.

**This document is authoritative** for the DE25's clocks, their references and sites, and the pixel-clock path. Where
de25/README.md, de25/CLAUDE.md, docs/DE25.md or docs/DE25_PLL.md say otherwise about these, this document holds.
[DE25-PIXEL-CLOCK.md](DE25-PIXEL-CLOCK.md) is the design history behind it (what a pixel clock is, why the DE25
differs from the DE10, the measurements behind the plan). It was written before route A was built and is kept as
written; read it as history, not as the current design.

Sources: `sys/de25/de25_pclk.sv` (the block and its register page), `sys/de25/de25_pll_seq.sv` (the reconfiguration
sequencer), `sys/de25/de25_vadj.sv` (the `vsync_adjust=2` loop), `sys/de25/de25_i2c_host.sv` (the Si5332's I2C
master, `HOST = 0`), `sys/de25/de25_si5332.vh` (the trim window's constants), `sys/de25/de25_fcount.sv` (the pixel
clock's counter), `sys/de25/sys_top_de25.sv` (the `0x20` decode), `de25/ip/make-ip.sh` (`de25_pll_pix`), `de25/de25.sdc`.
Benches: `tb/de25/pclk.sh`, `tb/de25/si5332.sh`.

A build with `MISTER_DE25_GENLOCK` (a trial, off by default) has a second way to do `vsync_adjust=2`, which leaves the
pixel clock alone. It uses bits and words that this document lists as 0 or unlisted:
[DE25-GENLOCK.md](DE25-GENLOCK.md) has them.

## Contents

1. [The clocks on route A](#1-the-clocks-on-route-a)
2. [What the host sends: the `0x20` frame](#2-what-the-host-sends-the-0x20-frame)
3. [The range check and what a refusal does](#3-the-range-check-and-what-a-refusal-does)
4. [HDMI_TX_CLK's phase in every mode](#4-hdmi_tx_clks-phase-in-every-mode)
5. [vsync_adjust=2](#5-vsync_adjust2)
6. [The Si5332](#6-the-si5332)
7. [The register page `0x1_3000`](#7-the-register-page-0x1_3000)
8. [Live changes and what the host sees](#8-live-changes-and-what-the-host-sees)
9. [Rules for core ports](#9-rules-for-core-ports)
10. [Timing across the mode range](#10-timing-across-the-mode-range)

## 1. The clocks on route A

The DE25-Nano has two 50 MHz fabric clock pins, both fed by the board's Si5332 clock generator (manual table 3-6):

| pin | port | Si5332 output | used for |
|---|---|---|---|
| BF23 | `CLOCK2_50` | HSDIV1, never trimmed | the shell (`clk_br`), the LW window (`clk_lw`), the core's `CLK_50M` (`clk50`, the reference of the core's `pll`, `pll_audio` and `pll_up`), emu's `PLL_REFCLK` (`clk_br`, for a core PLL at an HVIO site), `pll_ddr` (`clk_br`) |
| V16 | `CLOCK1_50` | ID1 (an integer divider with a fractional part), trimmed by the framework | `pll_pix` alone |

`pll_pix` sits at V16's own HVIO IOPLL site, `IOPLL_X106_Y53_N346`, and takes V16 straight from the pad, with no
clock gate: an HVIO IOPLL needs a reference that runs from user mode (de25/CLAUDE.md). Its reset is held until
the fabric release: `rst_pllpix` is the stage-2 gate's enable through a `de25_rst_sync` on V16 itself
(`clk_pixref`), released on V16's third edge, as every IOPLL's reset is synchronised on its own reference
(`pll_ddr`: `rst_pllddr` on `clk_br`; `pll_audio` and `pll_up`: `rst_pllref` on `clk50`; `pll_audio` with the
fabric-side LPDDR4: `rst_pllaud` on `clk_br`). The other sites (`Template_DE25.qsf`): `pll_ddr` at
`IOPLL_X121_Y31_N846` (an HVIO site, on `clk_br`, which runs from user mode), `pll_audio` at `IOPLL_X63_Y0_N0`
(IO96B, on `clk50`), the core's `pll` at `IOPLL_X63_Y0_N91` (IO96B, on `clk50`: emu's `CLK_50M`, as
`Template.sv` wires it).

The constraints (`de25/de25.sdc`): `clk_bf23` on `CLOCK2_50` at 20 ns, 50 MHz, the only generation `make-ip.sh`
accepts. There is no other reference frequency and no fallback: `de25.sdc` reads `de25/ip/refclk_mhz` only as a
check (missing is a critical warning; any value but 50 is an error naming `make-ip.sh`'s refusal). `clk_v16` on
`CLOCK1_50` is 19.959375 ns = 20 × 6387/6400, the fast edge of the Si5332 guard's window (+2035.4 ppm, section 5),
whatever `refclk_mhz` says, so `pll_pix`'s clocks are timed at their fastest: `clk_hdmi` at 148.802 MHz for 148.5
(COMPUTED). `clk_v16` belongs to `pll_pix`'s clock group (`de25/de25_lw.sdc`). A `pll_pix` with no `outclk1` in the
timing netlist is a critical warning there, and with `MISTER_DE25_VIDEO` `lint-a5.sh` makes it an error after a fit.
`de25_lw.sdc` lists, in one critical warning, every clock with a target that is in no asynchronous group. These SDC
rules are written and read by hand, not yet compiled.

The host's TICKS measurement before the release now measures BF23. Both pins are 50 MHz, so `refclk_hz` is unchanged.

### Core-facing clocks against the DE10 and against ce4e2f5

The Si5332 makes both pins from one VCO. V16 is that VCO through ID1 at D = 50 (nominal), and BF23 is the VCO
through HSDIV1 and R5 (docs/DE25-SI5332.md on the i2c-probe branch). Both are 50 MHz with the same error, so moving
a clock from V16 to BF23 does not change its frequency. What changes is that a trim of V16 no longer reaches it.

| clock | DE10 rate | before (ce4e2f5: from V16) | after (route A: from BF23) |
|---|---|---|---|
| `CLK_50M`, `clk_lw` | 50 MHz | 50 MHz, 0 ppm (V16 nominal; nothing trimmed V16 at ce4e2f5) | 50 MHz, 0 ppm, and immune to any V16 trim |
| core `pll` reference (`CLK_50M`) | 50 MHz | 50 MHz, 0 ppm | the same, 0 ppm, immune |
| core `pll` outputs (Template: 20 MHz, M 64 N 1, VCO 3200) | 20 MHz | 0 ppm | 0 ppm (the same IP, same site `X63_Y0_N91`) |
| `pll_ddr` (DDRAM, `clk_100`) | 100 MHz | 0 ppm | 0 ppm (the same IP, new site `X121_Y31_N846`) |
| `pll_audio` | 24.576 MHz | +11 ppm (24.5763 MHz, Integer-N from 50 MHz) | +11 ppm (unchanged: the same IP, same site `X63_Y0_N0`) |
| SDRAM clocks | a core's | from the core's `pll` | unchanged |

The figures in ppm are against the nominal rate, from the generated IP. The board's crystal error adds to all of
them equally, on both boards.

## 2. What the host sends: the `0x20` frame

The frame is the DE10's `UIO_SET_VIDEO`, unchanged in shape: 8 timing words, then 6 triples (an address word with
bit 14 set, the value's low 16 bits, its high 16 bits). Word 8, the first address word, carries bit 15 =
`vsync_adjust == 2 && !menu`, as on the DE10 (`video.cpp`, the `spi_w(... 0x8000 ... 0x4000)` line).

| address | DE10 meaning | DE25 meaning |
|---|---|---|
| 4 | M | **M**: `pll_pix`'s feedback counter |
| 3 | N | **N**: its reference divider |
| 5 | C (counter 0) | **C**: its output counter, for `outclk0` and `outclk1` alike |
| 9 | charge pump | ignored (the sequencer takes it from M, UG 813671's table) |
| 8 | bandwidth | ignored |
| 7 | K (fraction) | ignored: the IOPLL is Integer-N |

Each counter value is in the DE10's Cyclone V format, as `getPLLdiv()` makes it:
bits 15:8 the high count, 7:0 the low count, bit 16 bypass (the total is then 1), bit 17 odd. The total is
high + low. The DE25 uses only the totals, and rejects a non-bypassed counter whose high or low count is 0.

So the host needs a different solver on this board (DE25-PIXEL-CLOCK.md 5.5): integer M, N, C with
`f = 50 MHz × M / (N × C)`. A DE10-style word set (N bypassed, VCO 400-1500 MHz with a K) is usually refused by the
VCO limit. The picture then stays at the clock it had.

**When it takes effect.** The frame's words are collected on `clk_sys`. At the frame's end (`io_uio` falling) M, N,
C and the bit-15 flag cross to `clk_lw` together, through one `lw_xfer` cell. A frame without PLL words (only the 8 timing
words) changes nothing here.

## 3. The range check and what a refusal does

Before it writes anything, `de25_pll_seq` checks the request, in whole numbers, with REF = 50 000 kHz (V16
nominal) and FMAX = 148 500 kHz:

| bit (SEQ_STAT 21:12) | refused when |
|---|---|
| 12 (M) | total M < 4 or > 320 |
| 13 (N) | total N = 0, or REF / N < 10 MHz (so N 1-5; N 5 is accepted) |
| 14 (C) | total C = 0 or > 510 |
| 15 (VCO low) | REF × M / N < 600 MHz |
| 16 (VCO high) | REF × M / N > 3200 MHz |
| 17 (FMAX) | REF × M / (N × C) > 148.5 MHz, the frequency the build is timed at (section 10) |
| 18, 19, 20 | M, N or C: a non-bypassed counter with a 0 high or low count (M: also bypass) |
| 21 (phase) | `outclk1`'s preset would pass its counter (section 4); cannot happen inside the other limits |

A refused request writes nothing. The PLL keeps its setting and its lock, and the picture continues. STATUS bit 2
and RESULT (STATUS 18:16) = 2 report the refusal; SEQ_STAT 21:12 hold the reasons and SEQ_CNT counts it. A request that
repeats the setting already written and locked writes nothing either (RESULT 3), so toggling `vsync_adjust` or
resending a mode does not blank the screen.

An accepted request runs UG 813671 §6.2.2's sequence: M/N, the charge pump, C0, then C1 with its own phase, the reset
pulse, calibration, and a wait for `locked`. The registers are then read back. A mismatch reruns the whole sequence,
up to 8 times; then RESULT is 5 and SEQ_STAT bit 5 is set. No lock within 100 ms gives RESULT 4 and SEQ_STAT bit 4.
After a write that locked, the ADV7513's table is walked again (the shell's `hdmi_rewalk`), and the HDMI side's reset
holds while `pll_pix` is unlocked (`rst_hdmi`, as before). A request that arrives while one runs is kept, and the last
one wins.

The sequencer reads its shadow copy of the PLL's registers 1 ms after the first lock. Until then BUSY (STATUS 1) is
set, and a request waits.

## 4. HDMI_TX_CLK's phase in every mode

The shell launches the pixel bus on `outclk0`'s rising edge and forwards `outclk1` as `HDMI_TX_CLK`. The ADV7513
samples on `HDMI_TX_CLK`'s rising edge. Setup at its pins depends only on how long after the launch the edge comes,
a time. Hold depends on how long before the next launch it comes, which is the pixel period minus that time. So the
framework keeps the delay **constant in time** in every mode, `PIX_TX_PS` = 5555 ps (`de25/ip/make-ip.sh`, the
same figure as `DE25_PIX_TX_PS` in `de25_map.vh`):

- setup is then the same in every mode as in the compiled one;
- hold slack grows by (T − 6734 ps) as the pixel period T grows. The edge is rounded up to the next VCO/8 step, at most
  1/(8 × VCO) later (208 ps at VCO 600 MHz), which uses up some hold. At 148.5 MHz there is no room for that, so
  FMAX is the compiled frequency.

The host sends nothing for this. The sequencer derives the phase from M and N:

```
steps   = ceil(PIX_TX_PS × 8 × REF × M / (N × 10^6))      (REF in MHz; eighths of a VCO period)
C1 phase = C0's compiled {preset × 8 + mux} + steps
```

It writes C1 (register `0x60`) with C0's high/low/bypass/odd and that phase: bits 18:11 preset (whole VCO
periods), 21:19 phase-mux (eighths). At the compiled setting (M 297, N 5, VCO 2970 MHz) this gives exactly the
compiled register `0x0520880A`: preset 17, mux 4, 132 steps after C0's preset 1, 5555.6 ps. The board read back the
same value (probe/clk board run, 2026-12-09). SEQ_PHASE shows the steps and the phase written.

Examples (bench `pll_seq`, model of the port):

| M | N | C | f (MHz) | VCO | HDMI_TX_CLK after clk_hdmi |
|---|---|---|---|---|---|
| 297 | 5 | 20 | 148.5 | 2970 | 5555.6 ps |
| 297 | 5 | 40 | 74.25 | 2970 | 5555.6 ps |
| 216 | 4 | 100 | 27 | 2700 | 5555.6 ps |
| 208 | 4 | 40 | 65 | 2600 | 5576.9 ps |
| 192 | 4 | 32 | 75 | 2400 | 5572.9 ps |
| 12 | 1 | 24 | 25 | 600 | 5625.0 ps |
| 64 | 1 | 32 | 100 | 3200 | 5585.9 ps |

Lint rule T (`de25/tools/lint-a5.sh`), restated for route A: `PIX_TX_PS` is in 5400..6000 ps. That window is the
fitted site's: setup needs about 5260 ps (fit 10), and hold at 148.5 MHz needs at most about 6138 ps. `PIX_TX_PS`
equals `DE25_PIX_TX_PS`, `de25_pll_pix` is made as `mkpll_adv 50 297 5 "20 20@${PIX_TX_PS}ps"` with the HVIO
reconfiguration port, and after a fit its second output is 148.5 MHz within half a step of `PIX_TX_PS`. Rule P
requires `pll_pix` at `IOPLL_X106_Y53_N346`. It still refuses `pll_audio` at an HVIO site on `clk50`.

## 5. vsync_adjust=2

On the DE10, `pll_hdmi_adj` nudges `pll_hdmi`'s fractional M so that the output frame period follows the core's,
and then its phase. The DE25's IOPLL has no fractional M. `de25_vadj` is the same loop (its measurement, its
frequency/phase search, its update every fourth input frame, its lock rule), cycle for cycle on `clk_lw`. Instead of
M it moves V16 itself, through the Si5332's ID1 divider X = INTG × 32767 + RES (V16 = VCO / X). So its "up" is a
smaller X. `de25_i2c_host` carries X out inside the guard of section 6.

Both frame periods are measured on `clk_lw`, which is BF23 and is never trimmed: the loop's ruler does not move with
what it adjusts.

Differences from the DE10, all deliberate:

- **Restore on stop.** When the loop stops (the flag goes away, a new frame, the chip unusable), X returns to
  nominal (6400/0) at once and the search state is cleared. The DE10 restores at its next frame pulse.
- **Window.** X is clamped to the guard's window, X = 6387 × 32767 (209,282,829) to 6412 × 32767 + 32766
  (210,134,770): INTG 6387 to INTG 6412 with RES up to 32766, +2035.4 / −2027.1 ppm (the constants are
  `sys/de25/de25_si5332.vh`'s, shared by `de25_vadj`, `de25_i2c_tguard` and `de25_i2c_host`). The slow edge is
  6400 / (6412 + 32766/32767) − 1 = −2027.1 ppm, not INTG 6412 with RES 0 (−1871.5 ppm): the guard admits any RES
  below DEN at INTG 6412. A core further off than that stays out of lock, and VADJ_STAT bit 28 (saturated) says so;
  at the slow edge the trim holds at 6412/32766. (Before the shared header, X's top was 210,136,568, which encodes
  as 6413/1797; the guard refused it, so the trim stopped short of the edge instead of holding there.)
- **Rate.** The trim moves at most one INTG count (about 156 ppm) per bank flip, about 12 I2C transactions and 11 ms
  at 50 kHz. A large first correction therefore takes several flips. The loop's own update period is 4 frames
  (67 ms at 60 Hz), so it normally runs well behind it.
- **Low lag.** `lowlat` (ascal's mode bit and the core's `FB_LL`) is 1 only while vsync_adjust=2 was asked AND the
  chip is usable. Otherwise the scaler keeps three buffers, as for vsync_adjust=1.
- **LED.** `led_locked` is the loop's lock while it runs, else `pll_pix`'s.

The loop runs only while the last frame asked for it, the Si5332 is usable, `pll_pix` is idle and locked, and no
new frame is in progress.

**Lock and tracking.** VADJ_STAT bit 30 is the DE10's lock rule unchanged: both the rate search and the phase search
at 1/2^18 of two output frames or better (about 6 clocks of `clk_lw` at 60 Hz). The rate is held well before that:
VADJ_STAT bits 13:8 (the phase search's exponent) rising past 10 with X steady means the loop is tracking. The
simulation (`tb/de25/pclk.sh vadj`) runs the loop at the DE10's frame scale with V16 following X at once; the
system benches (`pclk_A`, `pclk_TOGGLE`) run it through the I2C host and the chip model at frames 5 times shorter,
where the 1-clock measurement is 5 times coarser and the lock bit is out of reach, so they check tracking (rate within
15 ppm of the core's, phase within 1/1024 of two frames). In `vadj`, a core 300 ppm fast first locks after 291
frames (4.9 s at 60 Hz). The bit then comes and goes for a while: the rate search's last steps are 2^-22 of X (0.24 ppm
every 8 frames) while the phase rule wants 6 clocks, and the DE10's loop has the same steps, the same rule and the same
50 MHz counter. How long the lock takes on the board, with the I2C transactions' latency inside the phase steps, is a
board measurement (test plan item 5).

**New bench cases, written, not yet run** (UNMEASURED, never BENCH, until the owner's end-of-fixes run): `vadj_tb`
checks, in every scenario, that the goal stays in the window (`goal_i` in 6387..6412 and `goal_r` below 32767);
`pclk.sh vadj_SLOW` runs a core frame 5000 ppm long, where X must clamp at 210,134,770 with the saturated bit set
and the goal held at 6412/32766 for 8 pulses. `pclk.sh` and `si5332.sh` pass `-I sys/de25` for the header, and
`pclk.sh`'s default list now includes `vadj_SLOW` and `pclk_HOLD` (section 7).

## 6. The Si5332

Built with the macro `MISTER_DE25_SI5332` (on in `Template_DE25.qsf`). SHELL_CAPS bit 8 says it is built. Without
the macro the pins are released and the loop is not built, but the page and the sequencer remain.

What the RTL does with the chip, and nothing more:

1. **Identity latch** 10 ms after reset: registers `0E 0F 10 11 12 21 07` at address 0x6A must read
   `21 01 38 66 01 6A 02`.
2. **Plan latch**: 38 registers of the board's plan must read as the board's dump (route A's crosspoint among them).
3. **Restore at load**: the live ID1 bank is walked back to 6400/0 in steps of at most one INTG count (the registers
   survive a core reload).
4. **Trims**, only toward the goal (de25_vadj's X, else nominal): ID1's inactive bank is written (DEN, RES, INTG,
   one byte per write), read back, then `0x35` flips banks. Flips are at least 1 ms apart, steps at most one INTG
   count, the target inside INTG 6387..6412. Each data byte passes `de25_i2c_tguard`, the probe's v3 guard,
   unchanged. **No other register is ever written**, and the host can start no transaction (`HOST = 0`: its CMD,
   GO and GO_TRIM words are ignored).

A guard refusal, a bus error or a read-back mismatch latches a fault (TSTAT bit 10, or the violation bit). Trims then
stop until the next load, `usable` drops, and vsync_adjust=2 falls back.

**Present** (STATUS bit 6) = the identity latch and the plan latch both passed, and OFF is not set. **Usable**
(STATUS bit 7) = present, the restore at load completed and ended at nominal, no fault, no violation.

**Absent chip** (a board without the Si5332 on CAM_I2C, or a different plan): the identity reads NACK or differ,
present stays 0, and after the identity reads the bus stays idle. A frame asking vsync_adjust=2 gets the
vsync_adjust=1 behaviour (three buffers, `pll_pix` at the frame's M/N/C, no loop). STATUS bit 5 (FALLBACK) reports
it for as long as the request stands.

**OFF** (`SI_CTL` bit 0, write 1; sticky until the next load): present and usable go to 0 and the goal becomes
nominal. If V16 is trimmed and no fault is latched, the master walks it back to 6400/0, then starts no more
transactions. After a latched fault (a guard refusal, a bus error or a read-back mismatch) nothing walks it back:
V16 stays where the last trim left it, inside the window, until the next load's restore. Use OFF to test the
absent-chip path on a board that has the chip.

## 7. The register page `0x1_3000`

LW address `0x1_3000` (`DE25_PCLK_PAGE`), 4 KiB, on `clk_lw`, with the video macro. SHELL_CAPS (shell page
`0x1_0008`) bit 7 = this page exists, bit 8 = the Si5332 support is built. Offsets in bytes. Unlisted words read 0.

| offset | name | contents |
|---|---|---|
| `0x000` | MAGIC | `0x50434C4B` ("PCLK") |
| `0x004` | INFO | 31:24 version (1), 16 Si5332 support built, 15:0 `PIX_TX_PS` in ps |
| `0x008` | FMAX | 148500 (kHz): the fastest setting accepted |
| `0x00C` | REF | 50000 (kHz): the V16 frequency the limits assume |
| `0x010` | **STATUS** | 0 PIX_LOCKED, 1 BUSY, 2 REFUSED (last request), 3 LOWLAT (vsync_adjust=2 in effect), 4 ADJ_REQ (the last frame asked for it), 5 FALLBACK (asked, chip not usable), 6 **SI_PRESENT**, 7 SI_USABLE, 8 LOOP_LOCKED, 9 SI_AT_GOAL (trim idle at its goal), 10 SI_OFF; 18:16 RESULT of the last request (0 none yet, 1 written and locked, 2 refused, 3 same setting, nothing written, 4 lock timeout, 5 read-back failed); 31:24 frames with PLL words received (mod 256) |
| `0x020` | SEQ_STAT | 31:29 RESULT, 27:24 sequencer state, 21:12 refusal reasons (section 3), 5 read-back failed, 4 lock timeout, 3 applied setting valid, 2 locked, 1 shadow copy read, 0 busy |
| `0x024` | SEQ_CNT | 7:0 requests, 15:8 written, 23:16 refused, 31:24 read-back retries |
| `0x028` | SEQ_REQ | the last request taken: 8:0 M, 17:9 C, 26:18 N (totals) |
| `0x02C` | SEQ_APP | the setting in the PLL: 8:0 M, 17:9 C, 26:18 N, 31 valid |
| `0x030` | SEQ_PHASE | 10:0 C1's phase written (preset × 8 + mux), 27:16 steps after C0 |
| `0x034`-`0x040` | R40, R44, R5C, R60 | the sequencer's shadow of the PLL's registers `0x40` (M/N), `0x44` (charge pump), `0x5C` (C0), `0x60` (C1) |
| `0x050` | VADJ_STAT | 31 running, 30 locked, 29 phase mode, 28 saturated (X at the window's edge), 27 last direction, 25:24 frame phase (cpt), 23:20 col, 19:14 tune_freq, 13:8 tune_phase, 7:0 updates |
| `0x054` | OSIZE | the output frame period, `clk_lw` cycles |
| `0x058` | UDIFF | output − input frame period, cycles, signed |
| `0x05C` | OFFSET | the phase measurement, cycles |
| `0x060` | X | the loop's goal, INTG × 32767 + RES (209708800 nominal) |
| `0x100`-`0x1FC` | Si5332 | `de25_i2c_host`'s words 0-63 at `0x100 + 4 × word` (below) |

The Si5332 words (read-only except `SI_CTL`):

| offset | word | contents |
|---|---|---|
| `0x100` | 0 MAGIC | `0x49324348` ("I2CH") |
| `0x104` | 1 INFO | 31:24 version 4 (the framework's master) |
| `0x12C` | 11 IDENT | 31 identity done, 30 identity OK |
| `0x168` | 26 TSTAT | 0 busy, 1 done, 2 ok, 3 init done, 4 restore done, 5 restore ok, 8 live bank, 9 live bank valid, 10 fault latched, 11-14 refused (key, window, step, state), 16-21 stop causes, 31:24 steps of the last run |
| `0x16C` | 27 PLAN | 31 done, 30 OK, 21:16 registers that differed |
| `0x170` | 28 LIVE | 30:16 INTG, 15 DEN is 1, 14:0 RES of the live bank |
| `0x178` | 30 FLIPS | 15:0 bank flips, 31:16 trims completed, since the load |
| `0x180` | 32 MCTL (rw) | 4:0 the counter's gate, log2, 10-28 |
| `0x184` | 33 MSTAT | 15:0 gates, 20:16 lg, 21 alive, 22 valid (below) |
| `0x188` | 34 MCOUNT | BF23 cycles in 2^lg `clk_hdmi` cycles: f_pix = 50 MHz × 2^lg / MCOUNT |
| `0x198` | 38 LOCK | 2:0 locked now (pix, audio, ddr), 6:4 lost since the load, 10:8 seen locked |
| `0x19C` | 39 GOAL | 30:16 INTG, 15 goal from the loop, 14:0 RES |
| `0x1A0` | 40 SI_CTL | write bit 0 = 1: OFF. Reads 0 OFF, 2 present, 3 usable, 4 goal in the window, 5 at the goal |

**MSTAT's VALID** (bit 22) is never set for a gate that spans a `pll_pix` reconfiguration or an unlock. `de25_pclk`
drives `de25_fcount`'s `hold` (`de25_i2c_host`'s `ref_hold`) with the sequencer's busy level or `pll_pix` unlocked,
and VALID reads 0 for as long as it lasts. After a hold, as after an MCTL `lg` change, the gate across it and the
first clean gate are dropped, and the second clean gate is the first valid one: wait for VALID and a new gate count
before trusting MCOUNT after a mode change. Bench cases, written, not yet run: `pclk_tb`'s always-on `de25_fcount`
monitor (VALID exactly when this gate and the previous one are clear of a hold and an `lg` change), and
`pclk.sh pclk_HOLD` (MLG 10; VALID 0 through a mode change and a 30 us `pix_locked` drop, then valid again with
MCOUNT 10240 ±2 after the gate across the hold and two clean gates).

## 8. Live changes and what the host sees

- **A new mode** (a frame with new M/N/C): the loop stops, the goal returns to nominal, `pll_pix` is rewritten
  (BUSY, then RESULT 1), the ADV7513 is walked again, and the loop starts afresh if the frame asked for it.
- **The same mode again** (for example only the vsync_adjust flag changed): RESULT 3, no blanking. The loop still restarts
  from nominal, as the DE10's restarts from the frame's M.
- **vsync_adjust 2 → 0/1** (a frame with bit 15 clear): LOWLAT drops in that cycle, the goal is nominal at once,
  and the Si5332 walks V16 back in ≤156 ppm steps. SI_AT_GOAL is 1 again when it is back. After a latched fault
  (section 6) no walk runs, and SI_AT_GOAL stays 0 until the next load.
- **vsync_adjust 0/1 → 2**: LOWLAT rises if SI_USABLE, else FALLBACK. The loop starts once `pll_pix` is idle and locked.
- **The Menu**: the host clears bit 15 in the Menu (as on the DE10), so the Menu runs at nominal.
- **A refused frame with vsync_adjust=2**: `pll_pix` keeps its setting and the loop restarts on it.
- **A core reload**: the Si5332 keeps its registers; the next load's restore walks it back to nominal before
  anything else.

Polling: STATUS once per frame is enough. A host that wants to wait for a mode change polls until BUSY is 0, then
reads RESULT.

## 9. Rules for core ports

**No core clock may come from, share, or be derived from `pll_pix`, V16, or anything a Si5332 trim or a mode
change moves.** That is the framework's accuracy rule: a core on the DE25 must be no less accurate than on the DE10.
Concretely:

- the core's `pll` takes `PLL_REFCLK` (`clk_br`, BF23) or `CLK_50M` (`clk50`, BF23) only;
- `de25/core_casc` (a core `pll` cascaded from a third output of `pll_pix`) is **refused**: `make-ip.sh` exits with an
  error, and `MISTER_DE25_CASC` stops elaboration (`$error` in `sys_top_de25.sv`);
- a core may not use `clk_hdmi`, `HDMI_TX_CLK` or `CLOCK1_50` as a clock.

A core that needs a frequency one Integer-N PLL cannot reach from 50 MHz (the PSX core's 33.8688 MHz, −432 ppm from
50 MHz) used `core_casc` before. On route A it writes **`de25/core_up`**: the framework builds a second IOPLL,
`pll_up`, on `clk50` (BF23) at an IO96B site, and the core's `pll` is cascaded from it through emu's `PLL_UPCLK` and
`PLL_UPLOCKED` (macro `MISTER_DE25_UP`). The PSX core's line, `249 4 110 79 1 66 33 22 22@4921ps`, puts its
clocks 0.05 ppm above the DE10's (its `pll_pix` cascade gave −11.2 ppm), and nothing of it follows `pll_pix` or V16. The file's
form, the sites and the closer counter sets are in [DE25_PLL.md](DE25_PLL.md) section 2.4.

## 10. Timing across the mode range

The timing analyser checks the compiled setting only (148.5 MHz at M 297 N 5 C 20, `clk_v16` at +2035.4 ppm). A
setting written at run time is not analysed, so the framework constrains run time to what the compiled analysis
covers:

- **clk_hdmi's own paths** (ascal's output side, the OSD, the pixel bus registers): every accepted setting is at
  most 148.5 MHz (FMAX), so every path has at least the compiled slack.
- **The pixel bus at the pins against HDMI_TX_CLK**: setup slack is the compiled one in every mode (the delay is
  the same time). Hold slack is at least the compiled slack + (T − 6734 ps) − (one VCO/8 step at most), so it gets
  no worse than the compiled slack minus the step (208 ps at most, only near 148.5 MHz at a low VCO; there is no
  setting at or below 148.5 MHz whose step outweighs its own T − 6734 ps by more than that).
- **Crossings** into and out of `clk_hdmi` are asynchronous clock groups and `lw_cdc` cells: frequency-independent.

Two extra fits compiled `pll_pix` at other settings, with C1 at the phase the sequencer derives for them, and confirm
the rule (worst slack, ns, all corners):

| compiled pll_pix | VCO | C1 | hdmi_tx_clk setup | hdmi_tx_clk hold | pll_pix setup |
|---|---|---|---|---|---|
| 297/5/20, 148.5 MHz (the image) | 2970 | 5556 ps | 0.415 | 0.490 | 1.317 |
| 64/1/32, 100 MHz | 3200 | 5586 ps | 0.445 | 3.720 | 4.206 |
| 12/1/24, 25 MHz | 600 | 5625 ps | 0.424 | 33.561 | 33.959 |

Setup at the pins stays within 30 ps whatever the mode; hold grows with the period.
