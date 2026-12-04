# The HDMI pixel clock on the DE25-Nano

This document explains how the clock that drives the HDMI picture is made on the DE10-Nano and on the DE25-Nano, why
the two boards cannot do it the same way, and how the DE25 framework plans to change that clock while a core runs.
The first three sections assume no knowledge of FPGAs. Later sections go deeper; readers who know the fabric can
skip to [section 5](#5-the-plan-for-the-de25) or [section 6](#6-for-experts).

**Where things stand.** Nothing in this document has run on a DE25-Nano board. Each claim is marked as one of:

- **MEASURED**: a tool or a board gave this result. Here that means a Quartus compile, a Quartus IP-generator run,
  or a measurement someone else made on their own board (the source is named).
- **COMPUTED**: arithmetic, mostly from the scripts named in [Sources](#sources). Anyone can re-run them.
- **PLANNED**: designed but not yet built or tested.

## Contents

- [In short](#in-short)
- [Terms](#terms)
- [1. What a pixel clock is, and why MiSTer changes it](#1-what-a-pixel-clock-is-and-why-mister-changes-it)
- [2. How the DE10-Nano does it](#2-how-the-de10-nano-does-it)
- [3. How the DE25-Nano differs](#3-how-the-de25-nano-differs)
- [4. How close can an integer PLL get?](#4-how-close-can-an-integer-pll-get)
- [5. The plan for the DE25](#5-the-plan-for-the-de25)
- [6. For experts](#6-for-experts)
- [Sources](#sources)

## In short

- A screen draws its picture one dot (pixel) at a time, at the speed of a clock called the **pixel clock**. Change
  that clock and the screen's refresh rate changes with it.
- On the DE10-Nano, MiSTer changes the pixel clock whenever it needs to: for a custom screen mode, to match the
  screen's refresh to the game's (`vsync_adjust=1`), and to keep the two locked together frame by frame for the
  lowest lag (`vsync_adjust=2`). The DE10's clock chip can be set almost exactly to any frequency, and nudged
  smoothly while the picture runs.
- The DE25-Nano's FPGA (an Altera Agilex 5) has clock generators that can only make **whole-number ratios** of their
  50 MHz input, and each change briefly **stops the clock**. That is a property of the chip, not a wiring mistake on
  the board.
- The DE25 framework currently runs the HDMI output at one fixed clock, 148.5 MHz, so only 1080p at 60 Hz is right.
- The plan: use a clock generator on the chip that can be reprogrammed while the FPGA runs, add a small block that
  reprograms it, and teach Main (the MiSTer firmware on the ARM processor) to pick whole-number settings. With small
  changes to the length of each line and frame, the screen's refresh can be brought to within about 2 parts per
  million (ppm) of the game's. At 60 Hz that is one repeated or skipped frame about every 2.3 hours (COMPUTED).
- `vsync_adjust=2`'s smooth, continuous trim cannot be copied. Its job can be done another way: variable refresh rate
  (VRR) on screens that support it, or by adjusting the length of each frame by a pixel or two.
- A compile has shown that the reprogrammable clock generator fits, connects and meets timing (MEASURED, compile only).
  The reprogramming block, Main's part and every board test are still to do.

## Terms

Each term is also explained where it is first used.

| term | meaning |
|---|---|
| **FPGA** | A chip whose logic is set by a configuration file (a "core"). MiSTer cores recreate old consoles and computers in it. |
| **fabric** | The FPGA's programmable logic, as opposed to the fixed blocks (processor, memory controller, clock generators) on the same chip. |
| **HPS** | The ARM processor on the same chip as the FPGA. It runs Linux and Main. |
| **Main** | The MiSTer firmware program on the HPS: menus, files, input, and the video settings it sends to the FPGA. |
| **clock** | A signal that ticks at a steady rate. Every step of digital logic happens on a tick. |
| **MHz, ns, ps** | Megahertz (millions of ticks per second); nanosecond (10⁻⁹ s); picosecond (10⁻¹² s). |
| **pixel** | One dot of the picture. |
| **pixel clock** | The clock that sends pixels to the screen, one per tick. Written Fpix. |
| **Htotal, Vtotal** | The number of pixel times in one line, and of lines in one frame, *including* the invisible margins ("blanking"). 1080p: 2200 × 1125. |
| **front porch** | Part of the invisible margin before each sync pulse. Lengthening it by a pixel or line lengthens the line or frame without changing the visible picture. |
| **refresh rate** | Frames per second (Hz). Refresh = Fpix ÷ (Htotal × Vtotal). |
| **ppm** | Parts per million. 1 ppm of 60 Hz is 0.00006 Hz. Used to say how far a clock is from where it should be. |
| **PLL** | Phase-locked loop: a circuit that makes a new clock from a reference clock by multiplying and dividing its frequency. Explained in [1.2](#12-what-a-pll-is). |
| **VCO** | The PLL's internal oscillator, which runs fast; the output is the VCO divided down. |
| **M, N, C** | The PLL's whole-number multiplier (M) and dividers (N before the VCO, C after it): output = reference × M ÷ (N × C). |
| **K** | The fractional part of the multiplier, on PLLs that have one (the DE10's). It makes M "8.91" possible instead of 8 or 9. |
| **integer-N PLL** | A PLL with whole-number M only: no K. The DE25's are integer-N. |
| **fractional PLL** | A PLL with a K. The DE10's HDMI PLL is one. |
| **lock, relock** | A PLL is "locked" when its output is steady at the set frequency. After a change it must lock again. |
| **reconfiguration** | Changing a PLL's M, N, C (and K) while the FPGA runs, without loading a new core. |
| **IOPLL** | The name of the PLLs on Agilex 5 chips. |
| **HSIO / IO96B** | The Agilex 5's high-speed, low-voltage I/O banks, built in blocks called IO96B. Memory interfaces live there. |
| **HVIO** | The Agilex 5's slower I/O banks for 1.8–3.3 V signals. |
| **fabric-feeding PLL** | An IOPLL whose outputs drive the fabric's clock network, as opposed to one that mainly serves its I/O bank. |
| **ADV7513** | The HDMI transmitter chip on both boards. The FPGA sends it pixels, syncs and the pixel clock; it makes the HDMI signal. |
| **scaler (ascal)** | The FPGA block that resizes the core's picture to the HDMI mode, using a frame buffer in memory. |
| **frame buffer** | Memory holding one or more whole pictures, so the input and the output can run at slightly different rates. |
| **slip** | A frame shown twice, or skipped, because the output ran faster or slower than the input. |
| **`video_mode`** | The `MiSTer.ini` setting for the HDMI resolution and timing, including fully custom timings. |
| **`vsync_adjust`** | The `MiSTer.ini` setting: 0 = fixed output rate, 1 = match the core's refresh, 2 = match it with the lowest lag. See [1.3](#13-why-mister-changes-the-pixel-clock-while-it-runs). |
| **direct video** | `direct_video=1`: send the core's own picture and timing to HDMI unscaled, for HDMI-to-VGA adapters. |
| **VRR** | Variable refresh rate: the screen accepts each frame when it comes, so the source sets the rate. |
| **STA** | Static timing analysis: the compiler's check that every signal arrives in time for the clock tick that reads it. |
| **slack** | STA's margin. Positive: in time, with this much to spare. Negative: late by this much. |
| **sdc** | The constraint files that tell STA what the clocks are and what the outside chips need. |
| **Si5332** | The programmable clock chip on the DE25-Nano board (U24) that makes the FPGA's 50 MHz reference clocks. |

## 1. What a pixel clock is, and why MiSTer changes it

### 1.1 A picture is timed by a clock

An HDMI picture is sent one pixel at a time, left to right and top to bottom. Each line has some invisible pixel
times after the visible ones (blanking, which includes the sync pulse that tells the screen "new line"), and each
frame has some invisible lines at the bottom. For 1920×1080 at 60 Hz the standard numbers are:

```
                 1920 visible            280 blanking
            |<------------------------->|<--------->|
       ---  +---------------------------+-----------+
        ^   |                           |           |
   1080 |   |      visible picture      |  (sync,   |
visible |   |                           |  porches) |
        v   |                           |           |
       ---  +---------------------------+-----------+
     45     |        blanking lines (sync, porches)  |
     lines  +----------------------------------------+
            Htotal = 2200 pixel times,  Vtotal = 1125 lines
```

One frame is 2200 × 1125 = 2,475,000 pixel times. At 60 frames per second that is 148,500,000 pixels per second, so
the **pixel clock** is 148.5 MHz. The relationship always holds:

    refresh rate = pixel clock ÷ (Htotal × Vtotal)

So there are two ways to change the refresh rate: change the pixel clock, or change Htotal or Vtotal. MiSTer mostly
does the first; the DE25 plan uses both.

### 1.2 What a PLL is

Each board has a steady reference clock: 50 MHz on both the DE10-Nano and the DE25-Nano (on the DE25 it comes from
a clock chip, the Si5332). Every other clock is made from it by a **PLL** (phase-locked loop). A PLL contains a fast oscillator (the **VCO**) and
keeps it locked to a multiple of the reference:

```
 50 MHz ──► ÷ N ──► compare ◄── ÷ M ◄──┐
                       │               │
                       ▼               │
                      VCO ─────────────┴──► ÷ C ──► output clock
                 (e.g. 2970 MHz)                    (e.g. 148.5 MHz)

  output = 50 MHz × M ÷ (N × C)          example: 50 × 297 ÷ (5 × 20) = 148.5 MHz
```

If M, N and C must be whole numbers, only certain output frequencies exist. Some PLLs also accept a fractional
multiplier, M + K, where K is a fraction; those can hit almost any frequency. Section 3 shows why this difference
matters.

Changing M, N or C while the FPGA runs is called **reconfiguration**. When the settings change, the VCO moves to its
new frequency and the PLL has to **lock** again before its output is steady.

### 1.3 Why MiSTer changes the pixel clock while it runs

A core recreates an old machine, and that machine had its own refresh rate: an NTSC NES draws 60.0988 frames per
second, a Mega Drive about 59.92, a PAL machine about 50. A modern screen runs at a standard rate, typically exactly
60 Hz. MiSTer's scaler sits between the two: it writes the core's frames into a frame buffer and reads them out at
the screen's rate.

If the two rates differ, the scaler must now and then show a frame twice or skip one. That is a **slip**, and on
scrolling games it is visible as a stutter. Main offers these settings in `MiSTer.ini` (comments in
[Main's `MiSTer.ini`](#sources), lines 89–122):

- **`video_mode`** picks the HDMI resolution and timing: one of the listed modes, or fully custom numbers, including
  the pixel clock in kHz (`video_mode=1280,110,40,220,720,5,5,20,74250`). Every mode has its own pixel clock, so
  every mode change can mean a new pixel clock.
- **`vsync_adjust=0`**: the output runs at the mode's own rate. Slips happen whenever the core's rate differs.
- **`vsync_adjust=1`**: Main measures the core's frame time and sets a new pixel clock so that the screen's refresh
  equals the core's. The scaler still buffers, so slips vanish but the buffering adds some delay. Main does this each
  time the core's video changes (`video.cpp:3389-3426`).
- **`vsync_adjust=2`**: as 1, and the FPGA keeps nudging the pixel clock every frame so the output frame stays lined
  up with the input frame. The scaler can then work from a single buffer: the `MiSTer.ini` comment calls it "low
  latency mode (single buffer)".
- **`direct_video=1`**: the scaler is bypassed and the core's own pixels and clock go to the HDMI chip unchanged, for
  HDMI-to-VGA adapters that feed CRTs. Here the "pixel clock" is the core's clock, not a PLL's.
- **`vrr_mode`** (variable refresh rate) is the other route to the same goal: the screen follows the source frame by
  frame, so no PLL change is needed. Main does not use VRR together with `vsync_adjust` (`video.cpp:2194`).

## 2. How the DE10-Nano does it

The DE10-Nano's FPGA is an Intel Cyclone V. Its HDMI PLL (`pll_hdmi`, `sys/sys_top.v:1507-1515`) is a **fractional**
PLL with a 32-bit K (`sys/pll_hdmi/pll_hdmi_0002.v:24-26`: `fractional_vco_multiplier "true"`,
`pll_fractional_cout 32`). The whole path looks like this:

```mermaid
flowchart LR
  ini[MiSTer.ini<br/>video_mode, vsync_adjust] --> main[Main on the HPS<br/>findPLLpar: M, K, C]
  main -- "command 0x20:<br/>8 timing words +<br/>6 PLL register writes" --> top[sys_top.v<br/>decodes the frame]
  top --> adj[pll_hdmi_adj<br/>passes writes through;<br/>trims K every frame<br/>when vsync_adjust=2]
  adj --> cfg[pll_cfg_hdmi<br/>Cyclone V PLL<br/>reconfiguration block]
  cfg --> pll[pll_hdmi<br/>fractional PLL<br/>50 MHz in]
  pll --> scaler[ascal output,<br/>OSD, HDMI pins]
  scaler -- "lltune: input and<br/>output frame timing" --> adj
```

**Main computes the settings** (`video.cpp:218-315`, `findPLLpar` and `setPLL`). It picks the smallest output divider
C that puts the VCO at 400 MHz or more, takes M as the whole part of VCO ÷ 50 MHz and K as the fraction, and keeps K
away from the very ends of its range (`video.cpp:224-260`); the VCO may go up to 1500 MHz. N is bypassed (N = 1). For
148.5 MHz it finds C = 3, VCO 445.5 MHz, M = 8, K ≈ 0.91.

**Main sends them in the video command.** Command `0x20` carries eight timing words (widths, porches, syncs) and then
six (register address, 32-bit value) pairs for the PLL's reconfiguration block (`video.cpp:2268-2291`;
`sys/sys_top.v:634-664`): address 4 = M, 3 = N (sent as "bypass"), 5 = C, 9 = charge pump, 8 = bandwidth, 7 = K. A
divider is packed as a high count, a low count, an odd bit and a bypass bit (`getPLLdiv`, `video.cpp:218-222`). Bit 15
of the first address word is the low-latency flag, set when `vsync_adjust=2` (`video.cpp:2285`,
`sys/sys_top.v:662`).

**The FPGA applies them.** `sys_top.v` passes each pair to `pll_hdmi_adj`, which passes it on to `pll_cfg_hdmi`,
Altera's Cyclone V PLL reconfiguration block, and the new settings are started in step with the HDMI vertical sync
(`sys/sys_top.v:1538-1590`).

**`vsync_adjust=2` trims K every frame.** `pll_hdmi_adj` (`sys/pll_hdmi_adj.vhd`) watches the scaler's timing
signals (`lltune`: the input's vertical sync, delayed four lines, and the output's frame start). It counts both frame
periods in 50 MHz ticks, works out how far the output's rate and phase are from the input's, and then nudges the
fractional multiplier (the 41-bit value M.K) by a power-of-two fraction of itself, alternating between correcting
the rate and correcting the phase (`pll_hdmi_adj.vhd:205-225, 257-428`). It writes the new M and K and the start
register (addresses 4, 7 and 2). Because the change is tiny, the PLL follows it without losing lock, and the HDMI
signal never stops. That is the whole trick: a fractional PLL that can be steered by a hair, continuously.

**Direct video** switches the HDMI clock pin from the PLL to the core's own video clock `clk_vid` through a
clock-select block (`sys/sys_top.v:1733-1762`, `cyclonev_clkselect hdmi_clk_sw`); the clock leaves the chip through
a DDR output cell, inverted.

**How fine is it?** K has 32 bits. One step of K moves the VCO by 50 MHz ÷ 2³² ≈ 0.012 Hz, about 0.00003 ppm of a
400 MHz VCO (COMPUTED). For practical purposes the DE10 can hit any frequency exactly.

## 3. How the DE25-Nano differs

### 3.1 The DE25's PLLs have no fractional part

The DE25-Nano's FPGA is an Altera Agilex 5 (part `A5EB013BB23BE4SCS`). Its PLLs, called IOPLLs, are **integer-N
only**: there is no K.

- Altera's *Clocking and PLL User Guide: Agilex 5* (UG 813671), "PLLs Overview": "The I/O PLLs can only function as
  integer PLLs."
- **MEASURED (experiment E2):** asking Altera's IP generator for a fractional IOPLL on this part is refused:
  `"PLL Mode" (gui_pll_mode) "Fractional-N PLL" is out of range: "Integer-N PLL"`, and "This Qsys IP only
  instantiates IOPLLs. Please instantiate a fractional PLL using the fractional PLL Qsys IP"
  (log `e2-ip.log`, Quartus Prime Pro 26.3.0 build 114). The user guide lists no fractional mode for this family.

So the output can only be 50 MHz × M ÷ (N × C) with whole numbers, and only the frequencies that formula reaches
exist (section 4 counts them).

### 3.2 Every change stops the clock for a moment

On the Agilex 5, a new M, N or C takes effect only after a **PLL reset and a recalibration** (UG 813671 §6.2.2: the
sequence includes a reset pulse of at least 10 ns and a calibration request; the data sheet gives a lock time of at
most 1 ms). While that happens the PLL's output is not usable, so the HDMI chip loses its clock and the screen has to
re-sync.

That is fine when the mode changes: the DE10 also disturbs the HDMI link then, and screens expect it. It rules out the
DE10's `vsync_adjust=2` method, which changes the PLL every frame and relies on the PLL *not* losing lock. Even if a
fine enough step existed, each step would blank the screen.

### 3.3 What the DE25 framework does today

`pll_pix`, the DE25 shell's pixel PLL, makes a fixed 148.5 MHz from 50 MHz (M 297, N 5, C 20, VCO 2970 MHz) and a
second, delayed copy of it that is sent out as `HDMI_TX_CLK` (`de25/ip/make-ip.sh`, header comment;
`sys/de25/sys_top_de25.sv:1976-1983`). It has no reconfiguration port. The PLL words of command `0x20` are accepted and
ignored (`sys/de25/sys_top_de25.sv:897-912`), the low-latency flag is tied to 0 (`:690`), and there is no direct video
(`:680`). So only the 1080p60 timing family is right ([DE25.md](DE25.md), "Video and audio in this version").

### 3.4 "The board is mis-wired": what is and is not true

Since August 2026 the community has repeated that the DE25-Nano cannot change its clocks at run time because its PLLs
"are not connected properly", and that buyers should wait for a board revision (for example a RetroRGB news post of
2026-08-24; forum threads on misterfpga.org say similar things, but that site refuses automated reading, so they are
not quoted here). No statement from Terasic has been found; its board revision document lists only a memory-speed
change between revisions A and B.

Lining the claim up against the sources:

- **"The HDMI clock pin is wired so that a changeable clock cannot reach it."** *Not true.* `HDMI_TX_CLK` is an
  ordinary FPGA output (pin DJ24, bank 2A_T). The shell drives it from the core clock network, so any PLL whose
  output reaches the fabric can drive it; the E1 compile drove it from a different PLL site (5.11).
  Evidence: `de25/de25_pins.tcl:60,98,110`; the E1 fit report.
- **"The PLLs' reference clocks are not connected properly."** *Not true.* Both HVIO reference pins carry 50 MHz, and
  the shell already feeds its PLLs from one of them (`CLOCK1_50`, pin V16). Another project counted all three 50 MHz
  inputs on a board (MEASURED, theirs). Evidence: `de25/de25_pins.tcl:12,28`; ahmadexp/MiSTer-DE25-Nano
  `mister-de25/SI5332B.md`.
- **"The pixel clock cannot be changed at run time."** *Not true for mode changes.* An HVIO IOPLL can be reprogrammed
  through a port in the fabric. Retro25, a separate DE25 port of MiSTer, does it on a stock board and reports
  `video_mode` changes and `vsync_adjust=1` working (MEASURED, theirs). Evidence: UG 813671 ch. 6; Retro25
  `README.md:54`, `docs/roadmap.md:169-173`.
- **"`vsync_adjust=2` is not possible."** *True of the DE10's method,* because of 3.1 and 3.2: a property of the
  Agilex 5 chip, not of the board. Other methods exist (5.8).
- **"The board's programmable clock chip cannot be controlled."** *True, and the one real wiring fact.* The Si5332B
  (U24) makes the three 50 MHz reference clocks. It is the only fractional clock source on the board, and its I2C
  control bus goes only to three test pads (`GND`, `SDA`, `SCL`) beside the chip, not to the FPGA or the HPS. One
  project has built a small bridge board that wires those pads to a GPIO header. Evidence: DE25-Nano User Manual
  rev B, fig. 3-13 and table 3-7; ahmadexp `mister-de25/SI5332B.md` (lines 20-30).

Put simply: the chip's PLLs are integer-only and need a reset to retune (a chip property), and the one clock source
that *could* be trimmed finely is not wired to anything that could program it (a board property). Neither stops a
custom `video_mode` or `vsync_adjust=1`. What does not carry over is the DE10's particular way of doing
`vsync_adjust=2`.

One wiring detail is still unknown: `HDMI_TX_CLK` leaves the FPGA from a 1.1 V bank while the pixel data leaves from
3.3 V banks (`de25/de25_pins.tcl:59-63`; the board manual's table says 3.3 V for the clock, the pin report and
Terasic's own project say 1.1 V). Terasic publishes no schematic, so whether a level shifter sits in the clock path is
not known. That affects the clock's **timing (phase)** at the HDMI chip (section 5.7), not whether its frequency can
change.

### 3.5 Two kinds of PLL site: IO96B and HVIO

The Agilex 5 has its PLLs in two kinds of I/O block, and the kind decides how a PLL can be reprogrammed (UG 813671,
"PLLs overview" and ch. 6):

| | IO96B (HSIO) PLL | HVIO fabric-feeding PLL |
|---|---|---|
| lives in | the high-speed, low-voltage banks, shared with memory interfaces | the 1.8–3.3 V banks |
| reprogrammed through | an AXI4-Lite port of the **EMIF Calibration IP** (the memory interface's calibration controller) | its own byte-wide port `core_avl_*`, driven directly from the fabric |
| other notes | can be chained ("cascaded") with another IO96B PLL | cannot cascade or switch references; only one may be reprogrammed at a time (UG 813671 §6.2.1) |

The DE25 shell's `pll_pix` sits today at `IOPLL_X63_Y0_N84` (`Template_DE25.qsf:59`), an IO96B I/O-bank site in bank
2A. Reprogramming it would mean bringing in the memory calibration IP. The simpler route is to move `pll_pix` to an
HVIO fabric-feeding site and use `core_avl_*`, which is what Retro25 does and what experiment E1 tested.

## 4. How close can an integer PLL get?

All figures in this section are **COMPUTED** by `de25/tools/pixclk/pll_precision.py`: every M (4–320), N (1–5, because the
divided reference must stay at or above 10 MHz) and C (1–510) with the VCO between 600 and 3200 MHz, from a 50 MHz
reference (limits from the Agilex 5 data sheet and UG 813671; see 6.1).

### 4.1 Standard modes are mostly exact

That search reaches 52,240 different frequencies between 10 and 220 MHz.

| wanted (MHz) | used by | nearest | error | M / N / C |
|---|---|---|---|---|
| 25.175 | 640×480 at 59.94 Hz | 25.175439 | +17.4 ppm | 287 / 5 / 114 |
| 27.000 | 720×480, 720×576 | exact | 0 | 27 / 1 / 50 |
| 40.000 | 800×600 at 60 Hz | exact | 0 | 12 / 1 / 15 |
| 65.000 | 1024×768 at 60 Hz | exact | 0 | 13 / 1 / 10 |
| 74.250 | 720p, 1080i | exact | 0 | 297 / 5 / 40 |
| 74.176 (74.25 ÷ 1.001) | 720p at 59.94 | 74.166667 | −125.8 ppm | 89 / 2 / 30 |
| 108.000 | 1280×1024 at 60 Hz | exact | 0 | 54 / 1 / 25 |
| 148.500 | 1080p at 60 or 50 Hz | exact | 0 | 297 / 5 / 20 |
| 148.352 (148.5 ÷ 1.001) | 1080p at 59.94 | 148.333333 | −125.8 ppm | 89 / 2 / 15 |

The 60 Hz and 50 Hz broadcast modes are exact. The "÷ 1.001" NTSC-style rates miss by 126 ppm; a screen accepts that
without trouble, because HDMI sinks tolerate far larger clock errors than this.

### 4.2 Matching a core's refresh with the PLL alone is not good enough

For `vsync_adjust=1`, Main wants a pixel clock that makes a 1080p frame (2200 × 1125) last exactly as long as the
core's frame. The nearest integer setting misses, and the miss turns into slips:

| core (refresh) | wanted Fpix (MHz) | nearest | error | one slip every |
|---|---|---|---|---|
| NES / SNES NTSC (60.0988 Hz) | 148.74453 | 148.750000 | +36.8 ppm | 7.5 min |
| PlayStation NTSC (59.826 Hz) | 148.06935 | 148.076923 | +51.1 ppm | 5.5 min |
| Neo Geo (59.1856 Hz) | 146.48436 | 146.491228 | +46.9 ppm | 6 min |
| Mega Drive NTSC (59.9228 Hz) | 148.30893 | 148.333333 | +164.5 ppm | 1.7 min |
| PAL (50.007 Hz) | 123.76732 | 123.750000 | −140.0 ppm | 2.4 min |
| Game Boy Advance (59.7275 Hz) | 147.82556 | 147.794118 | −212.7 ppm | 1.3 min |
| CPS1 arcade (59.6294 Hz) | 147.58276 | 147.619048 | +245.8 ppm | 68 s |

Over random targets between 120 and 165 MHz the typical miss is 69 ppm and one in twenty misses by 275 ppm or more;
the worst gap is about 1600 ppm. The nearest settings either side of 148.5 MHz are −102 and +198 ppm away, so even a
"0.1 % nudge" lands 100–250 ppm from where it aims.

### 4.3 Moving Htotal and Vtotal by a few closes the gap

The refresh rate depends on Fpix ÷ (Htotal × Vtotal) (section 1.1). If Main may also lengthen or shorten each line
by up to 16 pixel times and each frame by up to 4 lines (by changing the front porches, so the visible picture does
not move), it has hundreds of (Htotal, Vtotal) pairs to try, each with its own nearest PLL setting. The best
combination is far closer:

| core | error | Htotal × Vtotal | Fpix (MHz) | M / N / C |
|---|---|---|---|---|
| NES / SNES NTSC | +0.03 ppm | 2203 × 1125 | 148.947368 | 283 / 5 / 19 |
| Mega Drive NTSC | −0.16 ppm | 2198 × 1127 | 148.437500 | 95 / 2 / 16 |
| PlayStation NTSC | +0.09 ppm | 2203 × 1128 | 148.666667 | 223 / 5 / 15 |
| PAL 50.007 | −0.11 ppm | 2213 × 1122 | 124.166667 | 149 / 3 / 20 |
| Neo Geo | +0.10 ppm | 2200 × 1128 | 146.875000 | 47 / 1 / 16 |
| Game Boy Advance | +1.57 ppm | 2212 × 1124 | 148.500000 | 297 / 5 / 20 |
| CPS1 arcade | −1.02 ppm | 2185 × 1123 | 146.315789 | 278 / 5 / 19 |
| 59.94 Hz | 0.00 ppm | 2184 × 1125 | 147.272727 | 162 / 5 / 11 |

All 13 sample rates in the script land within 1.6 ppm, most within 0.3 ppm. Retro25 reports the same result on its
board: integer PLL alone 30–170 ppm off, "rest < 1 ppm" with small front-porch changes, measured for Mega Drive, NES
and C64 PAL (Retro25 `docs/roadmap.md:169-173`; MEASURED, theirs).

### 4.4 What ppm means on screen

At 60 Hz, an error of *e* ppm makes one slip every 1 ÷ (*e* × 10⁻⁶ × 60) seconds (COMPUTED):

| error | one slip every | slips per hour |
|---|---|---|
| 250 ppm (PLL alone, bad case) | 67 s | 54 |
| 100 ppm | 2.8 min | 22 |
| 37 ppm (PLL alone, NES) | 7.5 min | 8 |
| 10 ppm | 28 min | 2.2 |
| **2 ppm** (PLL + Htotal/Vtotal, worst case) | **2.3 h** | **0.43** |
| 1 ppm | 4.6 h | 0.22 |
| 0.3 ppm (typical) | 15 h | 0.06 |

So with the Htotal/Vtotal search, a slip becomes rare: a repeated or dropped frame every couple of
hours at worst, and most cores much less often.

There is a floor from the measurement itself. Main learns the core's frame time from a counter of 100 MHz ticks
(10 ns each) in the FPGA (`video.cpp:2844`; on the DE25 the counter's clock is `clk_ddr`,
`sys/de25/sys_top_de25.sv:324-327`). One 60 Hz frame is about 1,666,667 ticks, so one tick is 0.6 ppm (COMPUTED).
Beyond that the PLL's precision does not help, on either board.

### 4.5 The shared-oscillator caveat

The arithmetic above treats the core's frame rate, the pixel clock and the 100 MHz counter as if they had no error of
their own. That is fair only if all three come from the **same** oscillator. A crystal may be off by tens of ppm,
but if every clock is derived from it, they are all off by the same fraction and the match is unaffected.

On the DE25 the shell takes `pll_pix`'s reference, the core PLL's reference and the counter's PLL reference all from
pin V16 (`sys/de25/sys_top_de25.sv:1967-1983`; `de25/de25_top.sv:178`), and the board manual draws all three 50 MHz
inputs from one clock chip (DE25-Nano User Manual rev B, fig. 3-12). So they should track each other. **This is not
yet checked on a board.** A core that takes its clock from another pin (`CLOCK0_50` or `CLOCK2_50`) still shares the
Si5332 but not the same output; that too should be checked.

## 5. The plan for the DE25

### 5.1 Overview

```mermaid
flowchart LR
  ini[MiSTer.ini] --> main[Main<br/>integer solver<br/>per board]
  main -- "command 0x20, same frame:<br/>timing words +<br/>M, N, C (K ignored)" --> top[sys_top_de25<br/>decodes words 8+]
  top --> seq[pixel PLL sequencer<br/>range check,<br/>UG 813671 §6.2.2 steps]
  seq -- "core_avl_* byte port" --> pll[pll_pix<br/>HVIO fabric-feeding IOPLL<br/>reconfigurable]
  pll -- "outclk0" --> scaler[ascal, OSD,<br/>pixel bus]
  pll -- "outclk1, delayed" --> pin[HDMI_TX_CLK]
  seq -- "hold HDMI reset<br/>until locked; re-walk<br/>ADV7513 table" --> hdmi[de25_hdmi_out]
```

Each part is described below with its status.

### 5.2 A reconfigurable pixel PLL at an HVIO site

Generate `pll_pix` with the IP parameter `gui_en_hvio_reconf=true` (Integer-N, direct compensation, two outputs, 50 MHz
reference), and place it at an HVIO fabric-feeding site. Its reference stays the shell's gated V16 clock.

**Status: MEASURED in a compile (E1).** `de25/ip/make-ip.Template_DE25_E1.sh` generates it (log `e1-ip.log`: IP written,
with Quartus's warnings that the requested phase was rounded and that changing M or N "may cause unintended phase
shifts"). With no location given, the Fitter placed it at **`IOPLL_X106_Y2_N346`, type "HVIO Fabric-Feeding"**, VCO
2970 MHz, M 297, N 5, outputs 148.5 MHz at 0 ps and 148.5 MHz at 5261 ps
(`output_files/Template_DE25_E1.fit.rpt:2754-2774`; also `e1b-build.log`, lint section). The production change must
give it a fixed location: the shell's own lint refused the E1 build after the fit for exactly that reason (rule P,
`e1b-build.log`, last lines), which was expected, since leaving the site to the Fitter was the point of the test.

### 5.3 A reconfiguration sequencer

A new block on the 50 MHz clock that drives `core_avl_*` and performs Altera's sequence (UG 813671 §6.2.2; details in
6.2): enable the registers, clear the calibration status, write M/N and C0/C1, pulse the PLL reset, request
calibration, wait for `locked`. It must:

- **check the request first** (VCO 600–3200 MHz, N such that the divided reference is at least 10 MHz, counters in
  range) and refuse anything outside, leaving the PLL as it was; the UG warns that illegal values "cause reliability
  problems";
- **write from a shadow copy**: read the registers once after the first lock and write from that copy, because
  Retro25 found the port answers `0xFF` for a while after the FPGA is loaded (Retro25 `sys/de25/pll_cfg_de25.v:17-22`);
- **set the charge pump** from M, from the UG's table, held in the RTL (the DE10 value Main sends at address 9 is ignored);
- **hold the HDMI side in reset** from the request until `locked` returns, then re-walk the ADV7513 table (the shell
  already has a re-walk request, `hdmi_rewalk`, `sys/de25/sys_top_de25.sv:483`).

**Status: PLANNED.** E1 tied the port to an idle stub (`de25/rtl/de25_e1_avl_stub.sv`) that holds levels the HPS
shifts in through GPO bits; it performs no sequence.

### 5.4 Keep the `0x20` frame, re-decode its PLL words

Main already sends six (address, value) pairs after the eight timing words. Keep the frame unchanged and give the
pairs a meaning on this board: address 4 = M, 3 = N, 5 = C, in the same high/low/odd/bypass packing as the DE10
(`video.cpp:218-222`); 7 (K), 8 (bandwidth) and 9 (charge pump) are accepted and ignored. Retro25 decodes them the same
way (`sys/de25/pll_cfg_de25.v:4-10`). The low-latency flag stays ignored until a `vsync_adjust=2` mechanism exists.

A Main that does not know about the DE25 sends DE10-style words: N bypassed and a VCO of 400–1500 MHz, often below the
Agilex 5's 600 MHz minimum. The range check refuses those, and the picture stays at the clock it had. It never gets
an illegal setting.

**Status: PLANNED.** Today `sys/de25/sys_top_de25.sv:911` ignores words 8 and up.

### 5.5 An integer solver in Main, chosen per board

Main's `findPLLpar` cannot be reused on the DE25: it assumes a K, fixes N = 1 and caps the VCO at 1500 MHz
(`video.cpp:224-260`). Main needs a second solver used when it runs on a DE25:

- search M (4–320), N (1–5) and C (1–510) with the VCO in 600–3200 MHz, for the nearest frequency;
- for `vsync_adjust=1`, search jointly over the PLL setting and small changes to Htotal and Vtotal (front porches),
  as in section 4.3, and send the adjusted timing words with the PLL words;
- respect `refresh_min` and `refresh_max` and the mode's limits as today.

The search is small: `de25/tools/pixclk/pll_precision.py` runs its whole table, joint searches included, in about a tenth of a second
on a desktop processor (COMPUTED); Main would precompute or cache the frequency list.

**Status: PLANNED.** Retro25 carries such a solver as a patch to Main (`linux/main/de25/pll_fit.cpp`, per its
`docs/roadmap.md:169-173`; not read here).

### 5.6 Timing constraints and STA

The timing analyser checks only the PLL settings the compile was made with (UG 813671, "Guidelines: Timing
Closure"). A setting written at run time is never checked. So:

- generate `pll_pix` at the **highest** pixel clock to be supported (148.5 MHz, or 165 MHz if wanted), so the
  internal paths are timed at the worst case and every slower mode has more margin;
- time the HDMI output pins (the pixel bus against `HDMI_TX_CLK`) once per phase class with extra STA-only runs;
- widen the lint rules that today assume a fixed 148.5 MHz (rule T, section 6.3).

**Status: PLANNED.** E1 met timing at 148.5 MHz only (section 5.11).

### 5.7 The HDMI clock's phase, and why 5260 ps

The ADV7513 reads the pixel bus on the rising edge of `HDMI_TX_CLK`. The data must be steady for a while before that
edge (setup) and after it (hold). The shell's constraints use 1.8 ns setup and 1.3 ns hold
(`de25/de25_lw.sdc:94-105`; figures from another project's reading of the ADV7513 data sheet). The shell sends the
data from I/O-cell registers on `outclk0` and the clock from `outclk1`, the same frequency delayed by `PIX_TX_PS`, so
that the clock edge lands near the middle of the data's steady window at the pins:

```
 pixel period at 148.5 MHz = 6734 ps
 outclk0  _|‾‾‾‾‾‾‾‾‾|_________|‾‾‾‾‾‾‾‾‾|____     data changes just after each rising edge of outclk0
 data     =X=========== pixel n ==========X==
 outclk1  ________|‾‾‾‾‾‾‾‾‾|_________|‾‾‾‾‾‾     HDMI_TX_CLK: the same clock, PIX_TX_PS later;
                  ^                    ^          ADV7513 samples on this rising edge,
          <------ PIX_TX_PS ---------->           which should fall mid-pixel at the pins
```

The PLL makes the delay in steps of one eighth of a VCO period: 42.09 ps at 2970 MHz.

- At the current IO96B site, `PIX_TX_PS = 4840` ps: half a period (3367 ps) + 1473 ps, 258.75° (`de25/ip/make-ip.sh`,
  header comment). The plain inverted clock (180°) was 0.53 ns short on setup in the worst corner of an earlier
  compile (same comment).
- At the HVIO site, the first E1 compile **failed setup on `hdmi_tx_clk` by 0.200 ns** at 4840 ps, with 0.992 ns of
  hold slack (MEASURED: `de25-big-cores/compile/build-Template_DE25_E1.log:2162-2181`). From that site the data
  registers' clock arrives later relative to the forwarded clock, so the edge needed to move later.
- Moving it 10 steps (+420 ps) to **5260 ps** (5261 ps in the fit, 281°) shifts both margins by about that much. The
  second E1 compile **met timing: setup slack +0.220 ns, hold slack +0.572 ns** on `hdmi_tx_clk`, worst corners
  (MEASURED: `e1b-build.log:2170-2189`; commit 346acb7).

This phase is a *time* chosen for one frequency at one site. After a retune, the sequencer must also rewrite `outclk1`'s
phase setting (its counter preset and phase-mux fields, 6.2) so the edge stays at about half a period plus 1.9 ns.
At low pixel clocks the window is wide (25 MHz gives a 40 ns pixel) and the phase matters little; near 148.5 MHz it is
tight. Retro25 takes a different approach: it forwards the clock unshifted and launches the data on the falling edge
(Retro25 `sys/de25/sys_top_de25.v:1450-1470`), and reports 25–148.5 MHz working on its board.

**Board risk:** the clock's path delay on the board is unknown (no schematic; the 1.1 V clock bank, 3.4), so the
right phase per frequency range needs a board measurement. The ADV7513's own input-clock delay (register `0xBA`) can
already be set from the host as a trim (`docs/DE25.md`, "Video and audio in this version").

### 5.8 What `vsync_adjust=2` becomes

The DE10 method (continuous K trim) has no equivalent (3.1, 3.2). The goal, a screen locked to the core with almost
no buffering, can be reached in other ways:

1. **VRR, where the screen supports it.** With VRR the screen accepts each frame when it arrives, so the scaler can
   send each output frame when the input frame arrives, and no clock needs to move. The DE25 shell already decodes
   the VRR bit of command `0x20` and passes it to the scaler (`sys/de25/sys_top_de25.sv:901, 2276-2277`), and replies
   to Main that VRR is supported. What is missing is the HDMI "packet" that tells the screen to use VRR (the FreeSync
   or VESA/HDMI-Forum VRR packet): the shell's ADV7513 table writes no packets, and there is no host I2C on this board
   to send them. Plan: a small window through which Main hands the packet bytes to the fabric, which writes them to
   the ADV7513 and re-sends them after every re-initialisation. With the pixel clock fixed at 148.5 MHz, VRR covers
   cores at 60 Hz and below (down to the screen's minimum); with a reconfigurable PLL the maximum could follow the
   core too. **Status: PLANNED, not yet tested on a screen.**
2. **A frame-length servo.** Keep the pixel clock fixed after the mode change, and instead let the fabric add or
   remove a pixel or two on one blanking line per frame, steered by the same input/output timing (`lltune`) that
   `pll_hdmi_adj` uses on the DE10. One pixel time is 0.4 ppm of a 1080p frame, and after 4.3 the remaining error is
   under 2 ppm, so a few pixels per frame are enough. This needs the scaler to accept a per-frame Htotal, and a screen
   that tolerates one line of slightly different length. **Status: PLANNED, an idea only; no screen tested.**
3. **Steer the board's clock chip.** Wire the Si5332's `SDA`/`SCL` test pads to a GPIO pin (the bridge board of 3.4)
   and trim one of its outputs. That is a board modification, and whether the Si5332 can trim an output without a
   glitch has not been checked.

### 5.9 Direct video

Direct video needs no PLL retune: the HDMI clock pin must carry the core's own video clock `clk_vid`, and the
ADV7513 needs a different table (the core's timing, pixel repetition). The DE10's clock-select atom
(`cyclonev_clkselect`) and DDR output cell are Cyclone V primitives the DE25 build refuses (lint rule 2), so this needs
an Agilex 5 clock selector feeding DJ24 and its own timing work. It is a separate item from the PLL work.
**Status: not started.** Retro25 lists it as open too (`README.md:55`).

### 5.10 Only one reconfigurable PLL

The UG allows only one HVIO IOPLL to be reprogrammed at a time (§6.2.1), and Retro25 measured what happens otherwise:
with two HVIO PLLs reprogrammed together, writes were lost and the HDMI picture stayed black (Retro25
`sys/de25/README.md:116-120`). So the framework reserves run-time reconfiguration for `pll_pix`; cores keep fixed PLLs.

### 5.11 Status: what is shown and what is still to do

**Shown (MEASURED, compile only):**

- Agilex 5 IOPLLs are integer-only: the IP generator refuses a fractional request (E2; `e2-ip.log`).
- The IOPLL IP generates with the HVIO reconfiguration port (E1; `e1-ip.log`, IP `de25_pll_pix_e1`).
- It fits at an HVIO fabric-feeding site, `IOPLL_X106_Y2_N346`, from the shell's V16 reference (fit report
  `:2754-2774`; `e1b-build.log`, lint section).
- Its `core_avl_*` port is driven by fabric registers. A `get_fanins` query on the fitted netlist shows
  `core_avl_address[0]` driven by the stub's `avl_address[0]`, `core_avl_write` by `avl_write`,
  `core_avl_writedata[0..7]` by `avl_writedata[0..7]`, and `core_avl_clk` by `CLOCK1_50` (`e1b-fanin.log`). STA
  lists all 28 of the PLL's `core_avl` pins (`e1b-avl.log:202-231`). STA reports no timed paths into the port. That
  is expected, because the IOPLL's Avalon port has no timing arcs in STA (6.4).
- Its output drives `HDMI_TX_CLK` from that site. The first E1 build, at 4840 ps, missed setup by 0.200 ns
  (`build-Template_DE25_E1.log:2162-2181`). The second (commit 346acb7, TX phase 5260 ps) met timing on every clock:
  setup +0.220 ns and hold +0.572 ns on `hdmi_tx_clk` (`e1b-build.log:2170-2189`). Its lint failed only rule P
  (no location for `pll_pix`), as designed, since E1 left the site to the Fitter (5.2; `e1b-build.log`, last lines).
- Moving the PLL does not change the HPS I/O configuration: the HPS IO hash is `DF9589F2…4B1F`, the expected one
  (`e1b-build.log:2372,2401`; `e1b.sh`).

These results also settle a doubt: one other project reported that the fitter could not connect the HVIO
reconfiguration port on this package, and used the calibration IP instead (ahmadexp/MiSTer-DE25-Nano, second-hand:
from a survey of that repository, not re-checked here). With the reference taken from the fabric's clock network, as
this shell does, the port connects.

**Still to build:** the sequencer (5.3), the `0x20` re-decode and reset handling (5.4), Main's integer solver (5.5),
the per-frequency phase rule (5.7), the STA and lint changes (5.6, 6.3), a fixed location for the PLL, and the VRR
packet window (5.8).

**Still to test on a board, in this order:**

1. The fixed 148.5 MHz from the new HVIO site: picture unchanged.
2. A retune to 74.25 and 25.175 MHz: the ADV7513 status read back (`HDMI_ST`) and the screen locks.
3. A sweep of `video_mode` values.
4. `vsync_adjust=1`: count slips against the core's own vertical sync over a long run.
5. A core with its own HVIO PLL running while `pll_pix` retunes.
6. The shared-oscillator assumption (4.5) and the clock phase at the HDMI chip across frequencies (5.7).

## 6. For experts

### 6.1 Limits

From UG 813671 "PLL features" and the Agilex 5 data sheet (813918, E-series, speed grade 4S):

| quantity | range |
|---|---|
| M (feedback) | 4–320 |
| N (reference divider) | 1–110; with a 50 MHz reference, 1–5, since fINPFD must be ≥ 10 MHz |
| C (output counters) | 1–510 (high and low counts of up to 255 each, plus an odd bit) |
| fVCO | 600–3200 MHz |
| HVIO clock input | ≤ 156.25 MHz |
| outputs | I/O-bank PLL 4; fabric-feeding PLL 7, but 2 in HVIO banks 6E–6H |
| phase step | VCO period ÷ 8 (42.09 ps at 2970 MHz) |
| lock time (tLOCK, tDLOCK) | ≤ 1 ms |
| reconfiguration clock | ≤ 100 MHz |
| output jitter, regular I/O | ≤ 600 ps peak-to-peak |
| fractional mode | none (E2) |
| dynamic phase shift | only through reconfiguration (UG §2.2.12); the IP builds no DPS ports for Agilex 5 |
| cascading, reference switching | IO96B PLLs only; not HVIO fabric-feeding PLLs |

The DE10's `pll_hdmi`, for comparison: Cyclone V fractional PLL, VCO used 400–1500 MHz by Main, N = 1, 32-bit K.

### 6.2 The HVIO reconfiguration port and register map

Reference: UG 813671 chapter 6, "I/O PLL Reconfiguration", and §6.3, "Divide settings and the corresponding data bit
setting for reconfiguration". The port is `core_avl_clk`, `core_avl_address[8:0]`, `core_avl_read`,
`core_avl_write`, `core_avl_writedata[7:0]`, `core_avl_readdata[7:0]`.

- **Protocol.** Fixed-cycle byte transfers. A 32-bit register is four byte transfers, least significant byte first.
  A write is five cycles of `0x00`, then the payload, the last byte held one extra cycle; five idle cycles separate
  operations. Production devices take the word address (byte offset >> 2).
- **Sequence** (byte offsets; UG §6.2.2.2–6.2.2.6): `0x10[0]=1` (enable registers); `0x58[7]`, `0x58[21]=0` (clear
  calibration status); write the dividers; `0x80[2]` reset pulse ≥ 10 ns; `0x48[14]=1` (permit calibration);
  `0x88[11]=1` (request calibration); wait for `locked`; clear `0x48[14]`.
- **Registers:**

| offset | field |
|---|---|
| `0x40` | M total count `[28:20]`, M bypass `[31]`; N high `[7:0]`, bypass `[8]`, low `[16:9]`, odd `[17]` (N's address is inferred: the UG table gives none; Retro25 uses `0x40` for M and N) |
| `0x44` | charge pump `[15:1]`, from a UG table indexed by M (the UG section is marked preliminary) |
| `0x5C`..`0x74` | C0..C6: high `[7:0]`, bypass `[8]`, counter preset `[18:11]` (whole VCO periods), phase-mux preset `[21:19]` (1/8 VCO), low `[30:23]`, odd `[31]` |

`outclk1`'s phase (5.7) is set by C1's two preset fields: whole VCO periods plus eighths.

### 6.3 Lint rules involved

`de25/tools/lint-a5.sh` checks the DE25 build; three of its rules touch this work (rule list in its header, lines
30-60):

- **(T)** `HDMI_TX_CLK`'s phase: `PIX_TX_PS` must be whole ps within 180° + 0.8..1.5 ns of the 148.5 MHz period for the
  shipped IP, and the fitted output must be 148.5 MHz with that phase. For the E1 revision, commit 346acb7 added a
  separate window of 180° + 0.8..1.95 ns (4167..5317 ps), because of the later register clock at the HVIO site
  (`lint-a5.sh:566-578`). A reconfigurable `pll_pix` needs this rule restated per phase class rather than for one
  fixed frequency.
- **(P)** after the fit: every PLL of ours must have a location assignment outside the HPS I/O banks, and the HPS IO
  hash is the proof that the HPS banks are untouched. It failed the E1 build because the PLL was deliberately left
  unplaced (5.2).
- **(2)** no Cyclone V atoms (`altera_pll`, `cyclonev_*`, `altddio_*`): the DE10's `pll_hdmi`, `pll_cfg_hdmi`,
  clock-select and DDR clock output cannot be carried over (5.9).

### 6.4 Risks

- **Phase on the board.** The clock path's board delay is unknown, so the right phase per frequency needs measuring
  (5.7).
- **Other HVIO sites.** The free HVIO fabric-feeding sites are known only by inference (about five on the device);
  the E1 Fitter chose `IOPLL_X106_Y2_N346`, which at least one large core's own video PLL also uses. The final site
  must leave cores room, and each candidate's reach into the fabric must be checked (the core PLL's IO96B site reaches
  the fabric with only 4 of 7 outputs, [DE25.md](DE25.md), "At most four clocks").
- **Sinks and odd totals.** Some screens may refuse the slightly unusual Htotal/Vtotal that the joint search
  produces; Retro25 reports one monitor that would not accept a C64 PAL rate of 50.12 Hz (`README.md:499`).
- **Charge-pump table** transcribed from a preliminary UG section.
- **Retune versus warnings.** The IP generator warns that changing M or N at run time "may cause unintended phase
  shifts" (`e1-ip.log`), which the sequencer's rewrite of C1's presets must cover; untested.
- **The reconfiguration interface's timing is outside STA.** The port's connections are MEASURED (5.11). STA,
  though, carries no timing arcs into the IOPLL's Avalon port, so no compile reports its timing (`e1b-avl.log`
  lists the pins but prints no path). The sequencer's timing therefore has to be checked another way. Run
  `core_avl_clk` at 50 MHz, as Intel advises (the data sheet's limit is 100 MHz), and prove the byte protocol on a
  bench and then on the board (read back the written registers).

### 6.5 Open questions

1. Does a write of only C1's preset fields shift the phase without a PLL reset? (UG says dynamic phase shift exists
   only through reconfiguration; unverified.)
2. Do the pixel clock, the core clock and the frame counter really share one oscillator on the board (4.5)?
3. Is there a level shifter on `HDMI_TX_CLK`, and what is its delay?
4. Can the Si5332 change an output frequency without a glitch? (Its data sheet is in Terasic's resource package; not
   read for this document.)
5. Which screens accept a frame-length servo (5.8, option 2), and which accept VRR packets from the ADV7513 on this
   board?
6. Should the generated (timed) frequency be 148.5 or 165 MHz?

## Sources

**In this repository**

- `sys/sys_top.v` (DE10 shell): `pll_hdmi` 1507-1515, `pll_cfg_hdmi` and its start logic 1538-1590, `pll_hdmi_adj`
  1463-1479, command `0x20` decode 634-664, HDMI clock select and DDR output 1733-1762.
- `sys/pll_hdmi_adj.vhd`, `sys/pll_hdmi/pll_hdmi_0002.v`.
- `sys/de25/sys_top_de25.sv` (DE25 shell): `pll_pix` 1967-1983, `0x20` decode 897-912, fixed flags 676-690, VRR to
  the scaler 2276-2277, frame counter clock 324-327, E1 stub 646-656.
- `sys/de25/de25_hdmi_out.sv` (ADV7513 table and re-walk), `de25/de25_lw.sdc:94-105` (HDMI output constraints).
- `de25/ip/make-ip.sh` (shipped IP and `PIX_TX_PS`), `de25/ip/make-ip.Template_DE25_E1.sh` (E1 and E2),
  `de25/rtl/de25_e1_avl_stub.sv`, `de25/tools/lint-a5.sh`, `de25/de25_pins.tcl`, `Template_DE25.qsf`,
  `Template_DE25_E1.qsf`.
- Commits 0bf47f8 (experiment E1) and 346acb7 (phase 5260 ps, lint window). E1's files (`Template_DE25_E1.qsf`,
  `de25/ip/make-ip.Template_DE25_E1.sh`, `de25/rtl/de25_e1_avl_stub.sv`, `de25/tools/e1-avl.tcl`) live on the
  experiment branch `de25-e1-pllpix`, not on `de25-framework`.
- [DE25.md](DE25.md) and [de25/README.md](../de25/README.md).

**Experiment logs** (kept with the study notes, not in this repository): `e1-ip.log`, `e2-ip.log`, `e1b-build.log`,
`e1b-avl.log`, `e1b-fanin.log`, `e1b.sh`, and the first E1 compile's `build-Template_DE25_E1.log`. The scripts
`de25/tools/pixclk/pll_precision.py` (sections 4.1-4.4) and `de25/tools/pixclk/pll_cascade.py` (a cascaded-PLL and 166.67 MHz-reference comparison: both
finer, neither worth it against the Htotal/Vtotal method) are short and self-contained; their method is stated in 4.

**Main (the MiSTer firmware)**, MiSTer-devel Main_MiSTer at de592e31: `video.cpp` (`getPLLdiv` 218-222,
`findPLLpar` 224-260, `setPLL` 262-315, VRR and the `0x20` frame 2059-2291, direct video 2614-2618, `vsync_adjust`
3091-3426), `MiSTer.ini` (`video_mode`, `vsync_adjust`, `vrr_mode` comments, lines 89-138).

**Altera**

- *Clocking and PLL User Guide: Agilex 5 FPGAs and SoCs*, 813671 v25.1.1:
  [PLLs overview](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/plls-overview?contentId=tHpstxc_1c8TwJ1LGY4l~Q),
  [PLL features](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/pll-features?contentId=uO19FpMIQCqu9ED6feHWUA),
  [I/O PLL reconfiguration](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/i/o-pll-reconfiguration?contentId=9GoMGzojiR6nofxlazTQkA),
  [read and write operations](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/read-and-write-operations-via-avalon-memory-mapped-interface?contentId=bBC3RAX7u6kh5AtGuf4z~Q),
  [divide settings (§6.3)](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/divide-settings-and-the-corresponding-data-bit-setting-for-reconfiguration?contentId=f_pT~Li1O_J2wIRUAZBE2g),
  [PLL cascading](https://docs.altera.com/r/docs/813671/25.1.1/clocking-and-pll-user-guide-agilex-5-fpgas-and-socs/pll-cascading?contentId=bkLm2I5Q6TB4EWG678f9ow).
- *Agilex 5 FPGAs and SoCs Device Data Sheet*, 813918:
  [I/O PLL specifications](https://docs.altera.com/r/docs/813918/current/agilex-5-fpgas-and-socs-device-data-sheet/i/o-pll-specifications?contentId=QDqFrp9phPdPSBD3fc350g).

**Terasic**: DE25-Nano User Manual rev B (fig. 3-12 clock tree, fig. 3-13 and table 3-7 I2C, fig. 3-19 HDMI);
[DE25-Nano Board Revision Document](http://www.terasic.com.tw/wiki/DE25-Nano_Board_Revision_Document).

**Other projects** (cited only; no code copied):

- Retro25, GPL-3.0, [github.com/worstcasebc/Retro25](https://github.com/worstcasebc/Retro25) at 0d00108: a DE25 port
  of MiSTer with a reconfigurable HVIO pixel PLL (`sys/de25/pll_cfg_de25.v`, `sys/de25/sys_top_de25.v`,
  `sys/de25/README.md`, `README.md`, `docs/roadmap.md`).
- ahmadexp/MiSTer-DE25-Nano, GPL-3.0, [github.com/ahmadexp/MiSTer-DE25-Nano](https://github.com/ahmadexp/MiSTer-DE25-Nano):
  `mister-de25/SI5332B.md` (Si5332B outputs, the I2C test pads, the bridge board).
- spersvold/de25_nano, Apache-2.0, [github.com/spersvold/de25_nano](https://github.com/spersvold/de25_nano): runtime
  HVIO IOPLL reconfiguration outside MiSTer (surveyed, not read in detail).
- ai.dionysus `de25-fpga-framework` (no licence; cited only): a DE25 framework with a fixed 148.5 MHz pixel clock.
- RetroRGB news post of 2026-08-24, "DE25 Nano PSA":
  [retrorgb.com](https://retrorgb.com/mister-fpga-news-sfii-third-strike-dragons-lair-killer-instinct-more.html).
