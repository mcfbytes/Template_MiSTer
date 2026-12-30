# The HDMI pixel clock on the DE25-Nano

> **Historical.** This is the design history of the DE25's pixel clock, written before route A was built, and kept
> as written. It is not the current design: route A is built, `pll_pix` is reconfigured per video mode, V16 feeds
> `pll_pix` alone, and `vsync_adjust=2` trims V16 through the Si5332. The current, authoritative description is
> [DE25-VIDEO-INTERFACE.md](DE25-VIDEO-INTERFACE.md). Where this document gives a figure that has since changed (the
> `PIX_TX_PS` phase, the `pll_pix` site, the shell's clock pin, the guard window), that document holds.

This document explains how the clock that drives the HDMI picture is made on the DE10-Nano and on the DE25-Nano, why
the two boards cannot do it the same way, and how the DE25 framework plans to change that clock while a core runs.
The first three sections assume no knowledge of FPGAs. Later sections go deeper; readers who know the fabric can
skip to [section 5](#5-the-plan-for-the-de25) or [section 6](#6-for-experts).

**Where things stand** (updated 2026-12-09). Nothing in the plan of section 5 has run on a DE25-Nano board. One
thing has: the board's clock chip, the Si5332, turned out to be reachable from the FPGA, and one of its 50 MHz
outputs was trimmed live on the owner's board (3.4, 5.12). Each claim is marked as one of:

- **MEASURED**: a tool or a board gave this result. Here that means a Quartus compile, a Quartus IP-generator run,
  a measurement someone else made on their own board (the source is named), or, where it says **on one board**, a
  run on the owner's DE25-Nano rev B at room temperature (the date is named).
- **COMPUTED**: arithmetic, mostly from the scripts named in [Sources](#sources). Anyone can re-run them.
- **PLANNED**: designed but not yet built or tested.
- **VERIFIED in source**: read in the code at the cited file:line (this repository's `sys/`, or Main). It says what
  the code does, not that anyone has watched it happen on a screen. A `file:line` citation without another mark
  means this.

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
- How the output keeps in step with the core, in one line each
  ([1.4](#14-how-the-output-keeps-in-step-with-the-core-vsync_adjust)): `vsync_adjust=0` runs the screen at its own
  rate and repeats or drops a frame now and then; `vsync_adjust=1` retunes the pixel clock once so frames are repeated
  only rarely, with one to two frames of lag; `vsync_adjust=2` also keeps the screen a few lines behind the core, for
  well under a frame of lag, by trimming the clock all the time.
- **VRR** (variable refresh rate, [1.5](#15-what-vrr-is) and [1.6](#16-vrr-in-mister)) makes the screen wait for each
  of the core's frames by stretching the blank lines at the bottom of the frame, so the pixel clock does not have to
  move. In MiSTer it removes repeated frames and gives a steady lag of about one frame. It is **not** the low lag of
  `vsync_adjust=2`: the scaler still shows only complete frames.
- The DE10's way of doing `vsync_adjust=2`, nudging the FPGA's own PLL, cannot be copied inside the DE25's FPGA.
  **It has a route outside it** (updated 2026-12-09, [5.12](#512-route-a-trim-the-boards-clock-chip)): the board's
  clock chip, the Si5332, answers on FPGA pins, and the 50 MHz input on pin V16 was trimmed by up to ±1000 ppm while
  the board ran (MEASURED on one board). With only the pixel PLL on V16, a loop like the DE10's could trim the pixel
  clock every frame. That arrangement compiles (MEASURED, compile only); the loop is not built, and nothing of it has
  run with a picture. Until it exists, VRR replaces `vsync_adjust=2`'s smoothness on screens that support VRR, and
  its very low lag has no replacement ([5.8](#58-what-vsync_adjust2-and-vrr-become-on-the-de25)).
- The DE25 cannot yet tell a screen to switch VRR on (no VRR packet is sent). Once it can, VRR with
  `vsync_adjust=0` is the DE25's best setting on a VRR screen; on other screens, `vsync_adjust=1` with the planned
  reconfigurable PLL, or with the Si5332 trim once it is built.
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
| **vertical sync, VFP** | The vertical sync pulse tells the screen "new frame". The vertical front porch (VFP) is the run of blank lines between the last visible line and that pulse; VRR varies its length. |
| **line time** | How long one line lasts: Htotal ÷ Fpix. At 1080p, 2200 ÷ 148.5 MHz = 14.81 µs. |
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
| **triple buffering** | Three frame buffers: the core writes one, the output reads another, the third holds the newest complete frame. The output never shows a half-written frame. |
| **single buffer** | The core writes and the output reads the same frame buffer. Safe only while the read stays just behind the write. MiSTer's "low latency mode". |
| **phase** | Where one frame sequence is in its frame when the other starts one. Two streams can have the same rate and any phase. |
| **latency, lag** | Here: the time from the core producing a line to that line leaving the HDMI port. One frame at 60 Hz is 16.7 ms. |
| **tearing** | The screen shows the top of one frame above the bottom of another, split at a line: the read overtook the write, or the reverse. |
| **judder** | Uneven motion. Here mostly from slips: one frame stays up twice as long as its neighbours. |
| **slip** | A frame shown twice, or skipped, because the output ran faster or slower than the input. |
| **`video_mode`** | The `MiSTer.ini` setting for the HDMI resolution and timing, including fully custom timings. |
| **`vsync_adjust`** | The `MiSTer.ini` setting: 0 = fixed output rate, 1 = match the core's refresh, 2 = match it with the lowest lag. See [1.4](#14-how-the-output-keeps-in-step-with-the-core-vsync_adjust). |
| **direct video** | `direct_video=1`: send the core's own picture and timing to HDMI unscaled, for HDMI-to-VGA adapters. |
| **VRR** | Variable refresh rate: the screen starts each refresh when the source's frame comes, so the source sets the rate. See [1.5](#15-what-vrr-is). |
| **VRR range** | The slowest and fastest refresh a VRR screen accepts, e.g. 48–60 Hz. The screen states it in its EDID. |
| **`vrr_mode`** | The `MiSTer.ini` setting: 0 = off, 1 = detect from the EDID, 2 = FreeSync, 3 = HDMI Forum VRR (the ini says "VESA"), 4 = "MiSTer VRR", no packet. See [1.6](#16-vrr-in-mister). |
| **EDID** | A block of data the screen sends the source over the HDMI cable, listing the modes and features it accepts, including VRR and its range. |
| **InfoFrame, packet** | Small blocks of data the source sends in the blanking, beside the picture. The VRR switch-on messages are packets. |
| **SPD InfoFrame** | "Source product description", a standard packet; AMD's FreeSync over HDMI puts its VRR fields in it. |
| **VTEM** | The HDMI Forum's VRR packet (an "extended metadata packet", type 0x7F): VRR on, the base front porch and the base refresh rate. |
| **LFC** | Low framerate compensation: below the VRR range's floor, the source sends each frame two or more times so the screen stays in range. MiSTer does not do it. |
| **lltune** | The scaler's raw frame-timing signals (`o_lltune`) that the DE10's low-lag loop measures. See [2](#2-how-the-de10-nano-does-it). |
| **STA** | Static timing analysis: the compiler's check that every signal arrives in time for the clock tick that reads it. |
| **slack** | STA's margin. Positive: in time, with this much to spare. Negative: late by this much. |
| **sdc** | The constraint files that tell STA what the clocks are and what the outside chips need. |
| **Si5332** | The programmable clock chip on the DE25-Nano board (U24) that makes the FPGA's 50 MHz reference clocks, and every other clock on the board. The FPGA reaches it over I2C; one output, V16, can be trimmed live (3.4, 5.12). |
| **V16, BF23, DJ35** | The FPGA pins of the board's three 50 MHz inputs (`CLOCK1_50`, `CLOCK2_50`, `CLOCK0_50`). The shell runs from V16 today. V16 is the one the Si5332 can trim live; BF23 and DJ35 are two pins of one fixed output. |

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
scrolling games it is visible as a stutter (judder). Main offers these settings in `MiSTer.ini` (comments in
[Main's `MiSTer.ini`](#sources), lines 89–138):

- **`video_mode`** picks the HDMI resolution and timing: one of the listed modes, or fully custom numbers, including
  the pixel clock in kHz (`video_mode=1280,110,40,220,720,5,5,20,74250`). Every mode has its own pixel clock, so
  every mode change can mean a new pixel clock.
- **`vsync_adjust`** (0, 1 or 2) decides how the output keeps in step with the core:
  [1.4](#14-how-the-output-keeps-in-step-with-the-core-vsync_adjust). Settings 1 and 2 change the pixel clock while a
  core runs.
- **`vrr_mode`** (0 to 4) switches on variable refresh rate, which keeps the output in step without moving the
  pixel clock: [1.5](#15-what-vrr-is) and [1.6](#16-vrr-in-mister).
- **`direct_video=1`**: the scaler is bypassed and the core's own pixels and clock go to the HDMI chip unchanged, for
  HDMI-to-VGA adapters that feed CRTs. Here the "pixel clock" is the core's clock, not a PLL's. Main switches
  `vsync_adjust` off with it (`video.cpp:2614-2618`) and does not set up VRR (`video.cpp:2206-2221`).

### 1.4 How the output keeps in step with the core: `vsync_adjust`

**The frame buffer.** The core never drives the HDMI output directly. The scaler (ascal) writes each of the core's
frames, line by line as the core produces it, into a frame buffer in the DDR memory. A separate part of the scaler
reads frames back out of that memory, resizes them, and sends them to the HDMI chip at the output's own pixel clock.
Writing and reading run on different clocks and at different speeds; the buffer is what lets them. The scaler has
two buffer modes, chosen by one bit that follows `vsync_adjust` (`sys/ascal.vhd:89-91`; the shell sets it to "not
low latency", `sys/sys_top.v:1256`, from the flag Main sends only for `vsync_adjust=2`, `video.cpp:2285`):

- **Three buffers** (triple buffering) for `vsync_adjust` 0 and 1. The core writes into one buffer, the output reads
  another, and the third holds the newest complete frame. When the core finishes a frame, the core moves on to a free
  buffer. When the output finishes its vertical sync, it switches to the newest complete frame if there is one it has
  not shown yet (`sys/ascal.vhd:1915-1977`). So the output never shows a half-written frame. If no new frame has
  finished, it shows the same one again; if two have finished, the older one is never shown.
- **One buffer** for `vsync_adjust=2`. Core and output use the same memory (`sys/ascal.vhd:1979-1985`). The output
  shows whatever is there when it gets to it, so this works only while the read stays just behind the write.

**Latency with three buffers.** Follow one line. It waits for the core to finish the rest of its frame, then for the
output to start its next frame (anywhere from no time to one whole output frame), then for the output to reach that
line. The first and the last wait add up to about one frame, so the total is **between one and two frames**: 17 to
33 ms at 60 Hz. Where it falls depends on the phase, that is, on where the output is in its frame when the core
finishes one.

**`vsync_adjust=0`: the screen's own rate, three buffers.** The output runs at the video mode's refresh, 60.000 Hz for
1080p60. Take a core at 59.82 Hz. Its frames last 16.717 ms and the output's 16.667 ms, so the output gains 0.18
frames every second and catches up a whole frame every 1 ÷ 0.18 = **5.6 s** (about 333 frames). At that moment it has
no new frame and shows the last one twice. Between repeats the phase slides steadily, so the lag slides from about
two frames down to about one, then jumps back (COMPUTED). A core faster than the output, an NES at 60.0988 Hz, has a
frame skipped instead, every 1 ÷ 0.0988 = 10 s.

```
vsync_adjust=0   59.82 Hz core, 60.00 Hz output, buffers A B C   (drawn compressed: ~333 frames between repeats)

core writes   | frame 1 → A  | frame 2 → B  | frame 3 → C  | frame 4 → A  |
HDMI shows         | A: 1       | B: 2       | C: 3       | C: 3       | A: 4       |
                                                           ^ repeat: the output has caught up a whole frame
```

**`vsync_adjust=1`: retune the clock once, three buffers.** Main reads the core's frame time from a counter of
100 MHz ticks in the FPGA (`video.cpp:2844`) and works out the pixel clock that makes one output frame last exactly
as long: Fpix = Htotal × Vtotal ÷ frame time (`video.cpp:3404-3405`). For the 59.82 Hz core at 1080p that is
2200 × 1125 × 59.82 = 148.0545 MHz instead of 148.5 (COMPUTED). Main does this when the core's video changes, not
continuously (`video.cpp:3389-3426`). The rates now match, so slips become rare: only the leftover error remains,
which on the DE10 is the 0.6 ppm resolution of the frame-time count (4.4), and on the DE25 plan about 2 ppm, one
slip every 2.3 hours at worst (4.4). The phase, however, is whatever it happened to be when the clock changed, and
nothing pulls it anywhere: the lag is fixed but lands **anywhere between one and two frames**, differently each time
the core's video changes.

```
vsync_adjust=1   output retuned to 59.82 Hz, buffers A B C

core writes   | frame 1 → A  | frame 2 → B  | frame 3 → C  | frame 4 → A  |
HDMI shows            | A: 1         | B: 2         | C: 3         |
              |<----->| phase: set by chance when the clock changed, then stays put
```

**`vsync_adjust=2`: match the rate and hold the phase, one buffer.** As 1, but the scaler uses one buffer, and a loop
in the fabric keeps the output's picture a few lines behind the core's write, frame after frame. On the DE10 the loop
starts the output's picture 4 of the core's lines after the core's picture starts (section 2). The lag is then a
fraction of a frame: for a 15.7 kHz core shown at 1080p, the top line leaves 4 × 63.6 µs = 0.25 ms after the core
wrote it, and the bottom line about 2 ms after, because the output spends 16.0 ms on its 1080 lines and the core
14.3 ms on its 224 (COMPUTED).

Matching the rate once is not enough for this. Any leftover error moves the phase steadily, and here there is no
whole frame to absorb it, only those 4 lines. At 0.6 ppm a 1080p output drifts by 0.6 × 10⁻⁶ × 60 × 1125 = 0.04 lines
a second, so the 4-line margin is gone in about 100 s (COMPUTED). Then the read overtakes the write, or the write the
read, and the picture tears. So the rate **and** the phase must be held for as long as the core runs. The DE10 does
it by nudging its fractional PLL every fourth frame, using timing signals the scaler exports (`o_lltune`); section 2
has the detail.

```
vsync_adjust=2   output locked to the core in rate and phase, one buffer

core writes   | frame 1 → buf | frame 2 → buf | frame 3 → buf |
HDMI shows      | buf: 1        | buf: 2        | buf: 3        |
              |>| 4 core lines, held there by the PLL loop
```

### 1.5 What VRR is

A normal screen refreshes on a fixed beat, for example every 16.67 ms. A source whose new picture is ready at other
times has two bad choices: wait for the next beat, so some pictures stay up for one beat and some for two (judder), or
switch pictures in the middle of a refresh (tearing). PC and console games, whose frame rate changes from moment to
moment, hit this all the time. **Variable refresh rate (VRR)** lets the source set the beat: the screen starts a
refresh when a new frame arrives.

The pixel clock and the line length stay fixed. What changes is the number of blank lines at the bottom of each
frame, the vertical front porch: the source keeps sending blank lines until its next picture is ready, then sends the
vertical sync. Each frame therefore lasts as long as the source needs, to the nearest line.

```
fixed refresh:  | visible lines | porch |sync| visible lines | porch |sync| ...     every frame the same length
VRR:            | visible lines | porch ....... |sync| visible lines | porch |sync| ...
                                  ^ extra blank lines until the next picture is ready
```

**What the screen does differently.** A fixed-rate screen locks onto the line and frame timing it is sent. If the
frame length changes, it takes that as a new video mode: it blanks and re-syncs, or rejects the signal. In VRR mode
the screen expects the front porch to vary, waits in it, and starts drawing the panel when the vertical sync comes.

**The range.** A VRR screen has a fastest rate (its panel cannot refresh faster) and a slowest (an LCD cannot hold its
picture for ever, so it must refresh again even if nothing new came). Typical ranges are 48–60 Hz, or a floor of
40–48 Hz with a ceiling of 120 Hz or more. Below the floor, PC graphics drivers use **LFC** (low framerate
compensation): they send each frame two or more times, so 25 frames a second reach the screen as 50 Hz. That needs a
ceiling of at least about twice the floor.

**Why the screen must be told, and how.** Because a changing front porch looks like a broken signal to a screen that
is not expecting it, VRR is negotiated. The screen lists VRR and its range in its EDID; the source switches VRR on
for its stream by sending a small packet in the blanking. Two variants exist over HDMI, and Main supports both
(`video.cpp:1757-1785` read the EDID, `2152-2186` build the packets):

- **FreeSync over HDMI** (AMD). The screen's EDID carries an AMD block (vendor ID 00-00-1A) with the range. The
  source sends a vendor-specific SPD InfoFrame that carries AMD's ID, a "supported, enabled, active" flag byte and
  the range it will use.
- **HDMI Forum VRR** (HDMI 2.1). The EDID's HDMI Forum block (vendor ID C4-5D-D8) carries the range. The source sends
  a VTEM packet (packet type 0x7F) with VRR on, the base front porch and the base refresh rate. Main and its
  `MiSTer.ini` call this "VESA VRR"; VESA's own Adaptive-Sync is a DisplayPort standard. (The VTEM field names come
  from the HDMI 2.1 specification, not quoted here; the bytes are Main's.)

### 1.6 VRR in MiSTer

For MiSTer the core's rate is steady but rarely a standard one: 59.82, 50.007 or 59.19 Hz. VRR lets the screen run at
exactly that rate with no change to the pixel clock.

**The settings** (`MiSTer.ini:124-138`; `video.cpp:2096-2140`, `3430-3437`):

| `vrr_mode` | what Main sends the screen | range used |
|---|---|---|
| 0 | nothing; VRR off | – |
| 1 | detect: the first variant the EDID offers, FreeSync before HDMI Forum; needs a readable EDID | the EDID's |
| 2 | FreeSync SPD, without checking the EDID | `refresh_min`/`refresh_max` if set, else the EDID's, else 47–62 Hz |
| 3 | HDMI Forum VTEM, without checking the EDID | as 2 |
| 4 | "MiSTer VRR": **no packet** | narrow, around the core: 59.82 Hz gives 58–61 Hz |

Main caps any range's top at 62 Hz (`video.cpp:1762, 1776`), and switches VRR off in the menu core
(`video.cpp:2065-2075`). `vrr_mode=4` tells the screen nothing; it simply sends a signal whose frame length follows the
core. Whether a given screen follows that untold is up to the screen (not tested here).

**What Main does when VRR is on** (`video.cpp:2224-2263`, at every video mode set):

1. It sets the pixel clock so that the mode's normal frame lasts as long as one frame at the range's top:
   Fpix = Htotal × Vtotal × max. 1080p with a 60 Hz top: 148.5 MHz.
2. It lengthens the front porch so that the longest frame lasts as long as one at the range's bottom: extra lines =
   Fpix ÷ (min × Htotal) − Vtotal + 1. 1080p, 48 Hz floor: 148.5 MHz ÷ (48 × 2200) = 1406.25, so 282 extra lines,
   1407 in all, 47.97 Hz (COMPUTED).
3. It sets the VRR bit in the video command (bit 14 of the first word, `video.cpp:2270`).

**What the scaler does with the VRR bit** (`sys/ascal.vhd:2788-2795, 2827-2843`). It counts output lines from the
moment the core last finished a frame. While the output is in its front porch, as soon as the core finishes a new
frame, the scaler cuts the porch short and starts the vertical sync: a new output frame begins. If the core has not
finished, the porch runs on to its full, stretched length and the output starts a frame anyway, showing the last
frame again (the floor). If the core's frames come faster than the shortest output frame, the porch ends at its first
line every time and the output runs at its fastest, skipping frames (the ceiling). The shortest output frame is the
visible lines, one porch line, the sync and the back porch (`vrrmax`, `sys/sys_top.v:1253`): 1080 + 1 + 5 + 36 = 1122
lines at 1080p.

So each output frame lasts as long as one core frame, to the nearest output line (14.81 µs at 1080p): the output's
frames alternate between two lengths whose average is exactly the core's. Inside the range there are no slips at
all, and no PLL has to move.

**Does VRR read the frame being written?** No. VRR in MiSTer is **frame-buffered**, with three buffers:

- Main drops the scaler's VRR bit whenever `vsync_adjust` is not 0 (`video.cpp:2194`), so the scaler's VRR runs only
  with `vsync_adjust=0`, where the low-latency flag is clear and the scaler uses three buffers (1.4).
- The output frame starts when the core **finishes** a frame, and at the end of its sync the output switches to the
  buffer the core has just completed (`sys/ascal.vhd:1915-1951`). It never reads a buffer the core is writing.

The lag is therefore about **one frame, and the same every frame**: the output starts drawing a frame 5 + 36 = 41
lines (0.6 ms) after the core finishes it (COMPUTED, 1080p). That is the best case of `vsync_adjust=1`, held
permanently, but not the few lines of `vsync_adjust=2`.

```
VRR (vsync_adjust=0)   output frame starts when the core finishes one, buffers A B C

core writes   | frame 1 → A        | frame 2 → B        | frame 3 → C        |
HDMI shows                         |sb| A: 1      |porch |sb| B: 2      |porch |sb| C: 3 ...
                                    ^ sync + back porch, 0.6 ms     ^ front porch, stretched until the core is done
```

**How `vrr_mode` and `vsync_adjust` combine** (`video.cpp:2194, 2285`):

| `vsync_adjust` | `vrr_mode` | packet to the screen | buffers | output frame timing | lag |
|---|---|---|---|---|---|
| 0 | 0 | none | 3 | free-running at the mode's rate | 1–2 frames, sliding; slips |
| 0 | 1–4 | FreeSync, VTEM or none (mode 4) | 3 | each frame ends when the core's does | ~1 frame, steady |
| 1 | any | as `vrr_mode` says, still sent | 3 | free-running at the retuned rate | 1–2 frames, fixed by chance |
| 2 | any | as `vrr_mode` says, still sent | 1 | rate and phase locked by the PLL loop | a few lines to ~2 ms |

With `vsync_adjust` 1 or 2, Main still sends the VRR packet (the packet is written before line 2194 clears the flag)
but does not set the scaler's VRR bit or stretch the porch: the screen is told to expect VRR and receives a steady
rate, which a VRR screen accepts as long as the rate is inside its range.

### 1.7 The choices side by side, and what VRR does not cover

For a 59.82 Hz core on a 1080p60 mode (COMPUTED from 1.4–1.6):

| setting | rate matched by | buffers | lag | slips |
|---|---|---|---|---|
| `vsync_adjust=0` | nothing | 3 | 17–33 ms, sliding | a repeated frame every 5.6 s |
| `vsync_adjust=1` | pixel clock, retuned once | 3 | 17–33 ms, fixed by chance | rare: hours apart (4.4) |
| `vsync_adjust=2` | pixel clock, trimmed every 4th frame | 1 | 0.25–2 ms | none while locked |
| VRR, `vsync_adjust=0` | front porch, every frame | 3 | ~17 ms, steady | none inside the range |

VRR does not help:

- **for cores faster than the ceiling.** Main's ceiling is the range's top, capped at 62 Hz; on the DE25 with a fixed
  148.5 MHz clock it is 60.16 Hz (5.8). Above it the scaler skips frames.
- **on screens and capture devices without VRR.** A fixed-rate screen sees a front porch that keeps changing and may
  blank or reject the signal; capture cards and video converters usually expect a fixed rate. These need
  `vsync_adjust=1`.
- **on screens whose floor is above the core's rate.** A screen with a 56–60 Hz range cannot follow a 50 Hz core.
  MiSTer has no LFC: below the floor the output runs at its slowest and shows a frame twice now and then, like
  `vsync_adjust=0`.
- **with direct video**, and in the menu core, where Main does not use it (1.3, 1.6).

## 2. How the DE10-Nano does it

The DE10-Nano's FPGA is an Intel Cyclone V. Its HDMI PLL (`pll_hdmi`, `sys/sys_top.v:1507-1515`) is a **fractional**
PLL with a 32-bit K (`sys/pll_hdmi/pll_hdmi_0002.v:24-26`: `fractional_vco_multiplier "true"`,
`pll_fractional_cout 32`). The whole path looks like this:

```mermaid
flowchart LR
  ini[MiSTer.ini<br/>video_mode, vsync_adjust] --> main[Main on the HPS<br/>findPLLpar: M, K, C]
  main -- "command 0x20:<br/>8 timing words +<br/>6 PLL register writes" --> top[sys_top.v<br/>decodes the frame]
  top --> adj[pll_hdmi_adj<br/>passes writes through;<br/>trims K every 4th frame<br/>when vsync_adjust=2]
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

**`vsync_adjust=2` trims K every fourth frame.** Main's low-latency flag (`video.cpp:2285`) does two things in the
shell: it switches the scaler to one buffer (`mode` bit 3, `sys/sys_top.v:1256`) and enables `pll_hdmi_adj`
(`llena`, `sys/sys_top.v:1469`). The loop works like this:

- **What the scaler exports.** `o_lltune` is not an error value; it is eight raw timing signals
  (`sys/ascal.vhd:3038-3047`): bit 0 "the input is on its picture's rows", 1 the input's data enable, 2 interlaced,
  3 field, 4 "the output is on its picture's rows", 5 the input pixel enable, 6 and 7 the input and output clocks;
  bits 8–15 are 0. (The header comment of `pll_hdmi_adj.vhd:6-14` swaps bits 0 and 1; the code, `:86-87`, agrees
  with ascal.)
- **What `pll_hdmi_adj` measures.** It measures the input's line length from the data enable and delays the input's
  "picture rows" signal by 4 input lines (`pll_hdmi_adj.vhd:91-118`). Then, in 50 MHz ticks, it measures the input
  and output frame periods and the offset between the two pictures (`:145-195`). When the output's picture takes
  longer than the input's (an upscale, the usual case) it lines up the picture **starts**, so the output begins
  4 input lines after the input and, reading more slowly, never catches up. When it takes less, it lines up the
  **ends** instead (`:181-195`).
- **How it steers.** Once per input frame it turns the rate error and the phase error, each as a fraction of the frame
  period, into a power of two, 2^-n (`:199-229`). On every fourth frame it applies one step: the 41-bit multiplier M.K
  moves by itself divided by about 2^n (`:304-372`). It corrects the rate for at least ten steps, until the rate step
  is 2^-16 or finer, then corrects the phase for ten steps, and repeats. Rate steps move the reference value; phase
  steps are temporary detours around it (`:369-372`), so that the output speeds up or slows down only until the phase
  is right. When both step sizes reach 2^-18 the loop reports itself locked (`:296-300`, the `locked` LED).
- **How it writes.** It sends the new M (if changed), K and the start register (addresses 4, 7 and 2,
  `:374-428`). Because the change is tiny, the PLL follows it without losing lock, and the HDMI signal never stops.
  That is the whole trick: a fractional PLL that can be steered by a hair, continuously. When the flag is cleared it
  restores the M.K that Main last wrote (`:304-313`).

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
fine enough step existed, each step would blank the screen. Moving the PLL's *reference* instead needs no new
counters and no reset: the PLL follows. That is what the Si5332 trim does (5.12).

### 3.3 What the DE25 framework does today

**Superseded by route A** ([DE25-VIDEO-INTERFACE.md](DE25-VIDEO-INTERFACE.md)): `pll_pix` now sits alone on V16,
is reconfigured from the `0x20` frame's M/N/C with `HDMI_TX_CLK`'s phase derived from them, and `vsync_adjust=2`
trims V16 through the Si5332. The paragraph below describes the framework before it (ce4e2f5).

`pll_pix`, the DE25 shell's pixel PLL, makes a fixed 148.5 MHz from 50 MHz (M 297, N 5, C 20, VCO 2970 MHz) and a
second, delayed copy of it that is sent out as `HDMI_TX_CLK` (`de25/ip/make-ip.sh`, header comment;
`sys/de25/sys_top_de25.sv:1954-1963`). It has no reconfiguration port. The PLL words of command `0x20` are accepted
and ignored (`sys/de25/sys_top_de25.sv:884-898`), the low-latency flag is tied to 0 (`:677`), so the scaler always
uses three buffers (`:2260`), and there is no direct video (`:667`). So only the 1080p60 timing family is right
([DE25.md](DE25.md), "Video and audio in this version").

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
  Agilex 5 chip, not of the board. Other methods exist (5.8), and the Si5332 trim below is the closest to the DE10's
  (5.12).
- **"The board's programmable clock chip cannot be controlled."** *Not true* (corrected 2026-12-09; this document
  said "true" until then). The Si5332B (U24) makes the three 50 MHz reference clocks and every other clock on the
  board, and it is the only fractional clock source on it. The manual draws its I2C bus going only to three test
  pads beside the chip, and one project has built a small bridge board that wires those pads to a GPIO header
  (DE25-Nano User Manual rev B, fig. 3-13 and table 3-7; ahmadexp `mister-de25/SI5332B.md`, lines 20-30). But the
  chip also answers on the FPGA's own `CAM_I2C` pins (SCL `BP2`, SDA `BP1`), at address `0x6A`, on a stock board
  with no camera fitted (MEASURED on one board, 2026-12-08). The earlier belief came from scanning only the HPS's
  I2C bus. Its fractional divider MultiSynth ID1 drives one output only, OUT0, which is `CLOCK1_50` on **V16**, the
  pin the shell runs from. A probe core trimmed V16 live through ID1's spare register bank by ±10, ±100 and
  ±1000 ppm and back to exactly 0, and counted it against `CLOCK2_50` (BF23) to within 0.06 ppm of the value the
  registers predict, with every PLL watched still locked (MEASURED on one board, 2026-12-09). `CLOCK2_50` and
  `CLOCK0_50` are *not* trimmable live: they come from an integer divider. Detail:
  [DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) on branch
  `de25-i2c-probe`, and section 5.12 here.

Put simply: the chip's PLLs are integer-only and need a reset to retune (a chip property). The board's own clock
chip is fractional and *can* be reached and trimmed from the FPGA (a board property, found 2026-12-08). Neither stops
a custom `video_mode` or `vsync_adjust=1`. What does not carry over is the DE10's particular way of doing
`vsync_adjust=2` inside the FPGA; the Si5332 trim does the same job from outside it, once the framework is
rearranged and the loop is built (5.12).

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
`sys/de25/sys_top_de25.sv:320-324`). One 60 Hz frame is about 1,666,667 ticks, so one tick is 0.6 ppm (COMPUTED).
Beyond that the PLL's precision does not help, on either board.

### 4.5 The shared-oscillator caveat

The arithmetic above treats the core's frame rate, the pixel clock and the 100 MHz counter as if they had no error of
their own. That is fair only if all three come from the **same** oscillator. A crystal may be off by tens of ppm,
but if every clock is derived from it, they are all off by the same fraction and the match is unaffected.

On the DE25 the shell takes `pll_pix`'s reference, the core PLL's reference and the counter's PLL reference all from
pin V16 (`sys/de25/sys_top_de25.sv:1954-1963`; `de25/de25_top.sv:178`), and the board manual draws all three 50 MHz
inputs from one clock chip (DE25-Nano User Manual rev B, fig. 3-12). So they should track each other.

**Answered (2026-12-09): they share one oscillator.** The Si5332's register plan, read and decoded from the board,
derives every output from one 25 MHz crystal through one 2500 MHz VCO: all three 50 MHz pins, the HPS reference and
the LPDDR4 references (MEASURED on one board, 2026-12-08). V16 counted against BF23 gave exactly 16,777,216 cycles
to 16,777,216 at nominal, three times (MEASURED on one board, 2026-12-09). So a core on `CLOCK0_50` or `CLOCK2_50`
tracks V16 too. Their common error is the crystal's, still unmeasured, and it does not affect the match. Under route A
(5.12) this changes on purpose: the pixel clock moves against BF23 by exactly the trim, which is the point.
Sources: [DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md)
§13.3 and §9.2.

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

- At the IO96B sites of the time (`IOPLL_X63_Y0_N84`, and `N0` in a project with `DDRAM2`), `PIX_TX_PS` was 5008 ps
  (route A: 5555 ps at `IOPLL_X106_Y53_N346`, DE25-VIDEO-INTERFACE.md section 4): half
  a period (3367 ps) + 1641 ps, 119 steps, 267.75° (`de25/ip/make-ip.sh`, header comment). The plain inverted clock
  (180°) was 0.53 ns short on setup in the worst corner of an earlier compile, and 4840 ps, the figure until
  2026-12-06, missed setup by 0.018 ns at `N0` (same comment).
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

### 5.8 What `vsync_adjust=2` and VRR become on the DE25

The DE10 method (continuous K trim) has no equivalent inside the FPGA (3.1, 3.2), and the shell ties the low-latency
flag to 0, so on the DE25 the scaler always uses three buffers (3.3). Outside the FPGA, the Si5332 trim is its
counterpart (route 2 below, 5.12): shown on the chip, not built into the framework. Below: what VRR gives on this
board, the other routes to the low-lag goal, and a proposal for what Main should do with each setting.

**VRR on the DE25 today.** The fabric side is present: the shell decodes the VRR bit of command `0x20`
(`sys/de25/sys_top_de25.sv:888`), passes it and the same `vrrmax` to the scaler (`:2256-2257`), and replies to Main
that VRR is supported (`:855-862`). With the pixel clock fixed at 148.5 MHz, one 1080p line lasts 2200 ÷ 148.5 MHz =
14.81 µs, and (COMPUTED):

| core | frame | output lines per frame | front porch beyond the standard 4 lines |
|---|---|---|---|
| 60 Hz | 16.667 ms | 1125 (the standard frame) | 0 |
| NES, 60.0988 Hz | 16.639 ms | 1123.1 | −1.9: inside, since the scaler can cut the porch to 1 line |
| 59.82 Hz | 16.717 ms | 1128.4: frames of 1128 and 1129 | +3.4 |
| PAL, 50 Hz | 20.000 ms | 1350 | +225 |

The ceiling is the shortest frame the scaler makes, 1122 lines (1.6): 148.5 MHz ÷ (2200 × 1122) = **60.16 Hz**. There
is no pixel clock to raise, so cores above that are not covered. The floor is the screen's.

What VRR buys here is the smoothness of `vsync_adjust=1` (no slips, inside the range) without a reconfigurable PLL,
with a steady lag of about one frame (1.6). It does **not** buy the few-line lag of `vsync_adjust=2`: the scaler's
VRR shows complete frames.

What is missing:

- **No VRR packet.** The shell's ADV7513 table writes only the main register map and sets register 0x40 (packet
  enables) to 0 on every walk (`sys/de25/de25_hdmi_out.sv:127-140, 195`), and the DE25 has no I2C path from Main to
  the ADV7513, so Main cannot write the packet itself. `vrr_mode` 2 and 3 therefore tell the screen nothing yet. Plan
  (PLANNED, from the VRR scope note kept with the study notes): a small window through which Main hands the packet
  bytes to the fabric, which writes them to the ADV7513's packet memory and writes them again after every table walk.
- **No EDID.** For the same reason Main cannot read the screen's EDID, so `vrr_mode=1` (detect) cannot work; 2, 3
  and 4 do not need it.
- **`vrr_mode=4` needs no packet**, so the fabric side of it works today, if the screen follows an untold changing
  front porch. Not tested on any screen.
- **Main's arithmetic assumes its PLL request takes effect.** With VRR on, it asks for Fpix = Htotal × Vtotal × top of
  range (1.6) and computes the porch stretch from that clock. The DE25 ignores the request, so the ceiling stays
  60.16 Hz and the floor lands lower than Main meant. For a 48–62 Hz range Main computes for 153.45 MHz, adds 329
  lines, and the longest frame (1454 lines at 148.5 MHz) is 46.4 Hz, not 48 Hz (COMPUTED, if Main's VRR code runs
  unchanged). Main on the DE25 should compute the stretch from 148.5 MHz.

**A low-lag VRR (an idea, PLANNED).** Because the scaler can already start an output frame when the core asks, it
could instead start it a few lines after the core *starts* a frame and read from one buffer, as `vsync_adjust=2`
does, with VRR holding the phase instead of a PLL. When the output's picture takes longer than the core's (240p shown
at 1080p: 16.0 ms against 14.3 ms) a read that starts behind the write stays behind. This is not in ascal today
(1.6) and needs a scaler change and Main's consent to combine VRR with `vsync_adjust=2`.

**Other routes, without VRR:**

1. **A frame-length servo.** Keep the rate matched as `vsync_adjust=1` does (the reconfigurable PLL with the
   Htotal/Vtotal trim of 4.3), use one buffer, and hold the phase by lengthening or shortening one frame now and then,
   steered by the same input/output timing (`lltune`) that `pll_hdmi_adj` uses on the DE10. In effect it is VRR in
   small steps, without telling the screen. One line is 14.81 µs, 1/1125 of a frame (889 ppm); one pixel is 6.7 ns,
   0.4 ppm. The rate error left after 4.3 is at most about 2 ppm, which moves the phase by 2 × 10⁻⁶ × 60 × 1125 =
   0.135 lines a second, so one line of correction every 7.4 s, or a pixel or two per frame, keeps the read a few
   lines behind (COMPUTED). Steps of whole lines are simpler (the porch is already variable in the scaler); steps of
   pixels need a per-frame Htotal but are 2200 times smaller. Which screens and capture devices accept either is not
   known; strict ones may lose sync for a moment. **Status: PLANNED, an idea only; no screen tested.** (2026-12-29:
   a trial of the pixel form is built, off by default, after Ruben Aparicio's Genlock in BigMig-DE25Nano, which
   changes the vertical-blank lines only: [DE25-GENLOCK.md](DE25-GENLOCK.md).)
2. **Steer the board's clock chip** (updated 2026-12-09). No board modification is needed: the FPGA reaches the
   Si5332 on `CAM_I2C` (3.4). Its MultiSynth bank switch, which the manual calls glitchless, trimmed V16 live in
   0.0048 ppm steps (COMPUTED) to ±1000 ppm, and the PLLs on V16 followed steps of up to 150 ppm without losing lock
   (MEASURED on one board, 2026-12-09; no scope has looked at the switch). With `pll_pix` alone on V16 (route A,
   5.12), a loop like `pll_hdmi_adj` writes a trim each frame instead of K, and the scaler can use one buffer as on
   the DE10. One trim takes about 11 ms on a 50 kHz bus. **Status: feasible in principle; the loop, the shell's
   one-buffer mode and Main's part are not built.**

**Proposal: what Main on the DE25 does with each setting (PLANNED).** The DE10 column is VERIFIED against
`video.cpp:2194, 2224-2285`. The rows describe the ini settings; a "VRR on" row means `vrr_mode` 1–4.

| settings | DE10 (today) | DE25 (proposed) |
|---|---|---|
| VRR on, `vsync_adjust=0` | Fixed-rate clock (Fpix for the range's top), porch stretched, packet sent; the scaler starts each output frame when the core finishes one; three buffers, ~1 frame of lag | The same at 148.5 MHz, once the packet window exists; Main computes the stretch from 148.5 MHz. **The best DE25 setup today**: no slips, ~1 frame of lag, no PLL change |
| VRR on, `vsync_adjust=2` | **Not VRR in the scaler.** Main sends the packet but drops the scaler's VRR bit (`:2194`): it is plain `vsync_adjust=2` (PLL loop, one buffer) to a screen told to expect VRR | Treat as VRR on with `vsync_adjust=0` until the low-lag VRR idea above exists; then this pairing would select it |
| VRR off, `vsync_adjust=1` | Retuned fractional PLL; three buffers; 1–2 frames of lag, fixed by chance | The same through the reconfigurable integer PLL and the Htotal/Vtotal trim, ≤ about 2 ppm (one slip in 2.3 h at worst) |
| VRR off, `vsync_adjust=2` | Retuned PLL plus the continuous K trim; one buffer; a few lines to ~2 ms of lag | Cannot be done the DE10 way inside the FPGA. (1) Behave as `vsync_adjust=1` (1–2 frames of lag) and **say so** (in the OSD's video info, for example) rather than degrade silently. (2) The frame-length servo above. (3) With route A (5.12), the DE10's loop with a Si5332 trim in place of K: the DE10's behaviour, once built |

**Recommendation:** ship (1) first; offer the servo as an experiment under its own value (for example
`vsync_adjust=3`), so no screen breaks by default. Once route A has run on a board with a picture, (3) is the
candidate to replace (1). On a VRR screen, VRR with `vsync_adjust=0` is the setting to recommend.

### 5.9 Direct video

Direct video needs no PLL retune: the HDMI clock pin must carry the core's own video clock `clk_vid`, and the
ADV7513 needs a different table (the core's timing, pixel repetition). The DE10's clock-select atom
(`cyclonev_clkselect`) and DDR output cell are Cyclone V primitives the DE25 build refuses (lint rule 2), so this needs
an Agilex 5 clock selector feeding DJ24 and its own timing work. It is a separate item from the PLL work.
**Status: not started.** Retro25 lists it as open too (`README.md:55`).

### 5.10 Only one reconfigurable PLL

The UG allows only one HVIO IOPLL to be reprogrammed at a time (§6.2.1), and Retro25 measured what happens otherwise:
with two HVIO PLLs reprogrammed together, writes were lost and the HDMI picture stayed black (Retro25
`sys/de25/README.md:116-120`). So one PLL is rewritten at a time: `pll_pix`, or a
core's spare PLL ([DE25-RATES.md](DE25-RATES.md)), which takes turns with it.

COMPILE (2026-12-08): a reconfigurable `pll_pix` at `IOPLL_X1_Y3_N346` fits beside PSX's cascaded core clock if the
cascade takes its own fixed upstream at `IOPLL_X63_Y0_N0` (arrangement B; `HDMI_TX_CLK` at 5261 ps, +0.130 ns
setup), or if the fixed `pll_pix` stays as upstream and a second HVIO PLL drives HDMI (C). Census, matrix and costs:
branch `de25-pll-probes`, docs/DE25-PLL-PROBES.md. Separately, the board's Si5332B clock generator answers on
`CAM_I2C` and trims V16 live (MEASURED on one board, 2026-12-08 and 12-09; 3.4). Route A (5.12) builds on that and
places `pll_pix` ungated at V16's own HVIO site `IOPLL_X106_Y53_N346` instead of `IOPLL_X1_Y3_N346`; it also fits
beside PSX and LPDDR4B, at 9 of the 11 PLLs (MEASURED, compile only). How many PLLs it still has to reconfigure
depends on the owner's choice of mode plan (5.12).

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

**Shown for route A (5.12), added 2026-12-09:**

- MEASURED on one board: the Si5332 reached on `CAM_I2C`, its register plan decoded, and V16 trimmed live to
  ±1000 ppm and back, counted against BF23 to 0.06 ppm.
- MEASURED, compile only: the pin swap, with `pll_pix` alone on ungated V16 and everything else on BF23, fits and
  meets timing; with PSX and LPDDR4B it fits at 9 of 11 PLLs.

**Still to build:** the sequencer (5.3), the `0x20` re-decode and reset handling (5.4), Main's integer solver (5.5),
the per-frequency phase rule (5.7), the STA and lint changes (5.6, 6.3), a fixed location for the PLL, and the VRR
packet window (5.8). For route A: the pin swap in the framework itself, the chosen `pll_pix` counters, the trim loop,
and the host Main's restore of V16 (5.12).

**Still to test on a board, in this order:**

1. The fixed 148.5 MHz from the new HVIO site: picture unchanged.
2. A retune to 74.25 and 25.175 MHz: the ADV7513 status read back (`HDMI_ST`) and the screen locks.
3. A sweep of `video_mode` values.
4. `vsync_adjust=1`: count slips against the core's own vertical sync over a long run.
5. A core with its own HVIO PLL running while `pll_pix` retunes.
6. The clock phase at the HDMI chip across frequencies (5.7). (The shared-oscillator assumption of 4.5 is answered:
   one crystal, one VCO.)
7. VRR, possible before any PLL work: `vrr_mode=4` (no packet) with a 50 Hz and a 59.82 Hz core on a VRR screen that
   shows its live refresh; then `vrr_mode` 2 and 3 once the packet window exists (5.8).
8. Route A (5.12): `pll_pix` locking from the ungated V16 pad, a picture, then the trims with only `pll_pix`
   following.

### 5.12 Route A: trim the board's clock chip

Added 2026-12-09. The detail lives on branch `de25-i2c-probe` and is not repeated here:
[DE25-SI5332-OVERVIEW.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332-OVERVIEW.md)
(plain words),
[DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) (the chip,
the trim, the write guard, the results) and
[DE25-CLOCKS-INVENTORY.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-CLOCKS-INVENTORY.md)
(every clock, the compiled pin swap, the options, the risks). This section says what it changes for the plan above.

**What the board showed** (MEASURED on one board, the owner's DE25-Nano rev B):

- The Si5332B answers at I2C `0x6A` on the FPGA's `CAM_I2C` pins (SCL `BP2`, SDA `BP1`), 2026-12-08.
- Its fractional divider MultiSynth ID1 drives only OUT0, which is `CLOCK1_50` on V16. Writing ID1's inactive
  register bank and flipping one bank-select bit moves V16 in steps of 0.0048 ppm (COMPUTED).
- Probe v3, 2026-12-09: V16 trimmed to +10, +100, +1000, −10, −100 and −1000 ppm and back to exactly 0, in 31 bank
  switches of at most 150 ppm each. Counted against BF23, every result was within 0.06 ppm (one count) of what the
  registers predict. `pll_pix`, `pll_audio` and `pll_ddr` held lock throughout, and the shell and the LW bridge,
  both on V16, never faltered.
- Not trimmable live: BF23 (`CLOCK2_50`) and DJ35 (`CLOCK0_50`), which come from the integer divider HSDIV1, and
  with them the HPS, Ethernet and 125 MHz references. The trim moves V16 alone.
- Not shown: the switch on a scope (glitch-freedom is the manual's word, and the board gave no reason to doubt it),
  the HDMI picture during the run, steps over 150 ppm, trims beyond ±1000 ppm, other boards, and that a power cycle
  clears a trim (the data sheet says so).

**Out of spec during v3, shown only as margin on one board.** In the probe the whole framework still ran from V16, so
every PLL followed the trim. At +1000 ppm `pll_ddr`'s VCO (exactly 3200 MHz at M 64) went to 3203.2 MHz, over its
3200 MHz limit; at −1000 ppm `pll_pix`'s phase detector (exactly 10 MHz at N 5) went to 9.990 MHz, under its 10 MHz
minimum (6.1). Both kept lock. That is not a recommendation: route A takes `pll_ddr` off V16, and new `pll_pix`
counters (below) take its phase detector off the floor.

**The plan** (MEASURED, compile only, 2026-12-09):

- `pll_pix` alone on V16, ungated, at V16's own HVIO IOPLL **`IOPLL_X106_Y53_N346`**. The shell, the core PLL,
  `pll_ddr` and `pll_audio` move to BF23. Then the core's frame time and the 100 MHz frame counter are fixed, and
  the pixel clock moves against them by exactly the trim.
- It fits and meets timing (`HDMI_TX_CLK` setup +0.115 ns with A1's counters below). With PSX's clock set and
  LPDDR4B it fits too, at 9 of the 11 IOPLLs, every clock but `HDMI_TX_CLK` met. That fit used the other site's
  `HDMI_TX_CLK` phase; the site's own (5513 ps) closed it in the smaller fit, and is expected to here (not yet
  compiled). A gated V16 does not fit beside PSX: its gate is the one
  PSX's clock selector needs.
- This replaces 5.2's `IOPLL_X106_Y2_N346` as the candidate site when route A is used. 5.2-5.5 stay the fallback
  that needs no chip writes, and they combine with the trim (below).

**The pixel clock per video mode: two plans, the owner has not chosen.**

- **A1**: `pll_pix` fixed at M 60, N 1, C 20, with V16 resting at 49.5 MHz; the counters compile. The video mode is
  then chosen by moving V16 itself by tens of percent (12.6 to 52.3 MHz). Unproven: the board has shown ±0.1 %, the
  write guard holds V16 inside +2035.4 / −2027.1 ppm, and a core loaded after an un-restored move would run up to 75 %
  off.
- **Per-mode `pll_pix` counters plus small trims**: `pll_pix` reconfigured at each mode change as in 5.2-5.5, the
  trim doing the rest. V16 stays within 637 ppm of 50 MHz for every standard mode up to 165 MHz (COMPUTED). Counter
  sets with N ≤ 4 keep the phase detector off its floor near 50 MHz (for example M 98, N 3, C 11 at +102 ppm;
  COMPUTED, not compiled).

The inventory's §4.4 compares them, with a third (a fixed two-output `pll_pix`, 1080p and 720p only).

**What it gives `vsync_adjust`** (COMPUTED unless marked):

- `=1`: the rate matched to the 0.6 ppm frame-counter floor (4.4) with standard timings, no odd Htotal/Vtotal.
- `=2`: a continuous phase hold by trim, as the DE10 does with K: feasible in principle, not implemented.
- A mode change still resets `pll_pix`; the trim does not remove that.

**Still owed:** the owner's choice of plan and counters, and a compile of them; the pin swap in this framework; on a
board, `pll_pix` locking from the ungated pad, a picture, and the trims with only `pll_pix` following; the trim loop;
the host Main restoring V16 to 50.000 MHz before every core load and at shutdown, since a trim stays in the chip
until power-off and the host's `TICKS` check cannot see ppm; a power-cycle check; more boards. Every chip write goes
through a guard in the FPGA that allows only ID1's spare bank, the bank-select bit and four scratch registers
([DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) §7).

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
  the fabric with only 4 of 7 outputs, [DE25_PLL.md](DE25_PLL.md), section 1, "Four outputs reach the fabric from
  the core's site").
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

### 6.5 The scaler's buffers and VRR pacing, signal by signal

All in `sys/ascal.vhd`, unchanged between the two shells; the shells differ only in the inputs (3.3).

- **Buffer indices.** `o_ibuf0/1` (written) and `o_obuf0/1` (read) are 0–2, one pair per field for interlaced input;
  progressive input copies 0 to 1 (`:1974-1977`). `buf_next(a, b)` returns the index that is neither (`:429-436`).
  The input moves on at the rising edge of `i_endframe0/1`, the core's vertical sync (`:1256-1258, 1924-1937`), and
  sets `o_bufup`. The output takes the newest buffer at the falling edge of its own vertical sync (`o_vsv(1)='1' AND
  o_vsv(0)='0'`) when `o_bufup` is set (`:1939-1951`); a simultaneous input edge hands the just-finished buffer
  straight over (`:1961-1971`). `mode(3)='0'` forces all four indices to 0 (`:1979-1985`): the single buffer.
  `freeze` stops the input from moving on (`:431`).
- **VRR pacing.** `o_isync` pulses at each input end of frame (`:1929, 1936`). `o_vcpt_sync` counts output lines and
  is cleared by it (`:2784-2787, 2833-2834`); at the clear, `o_vrr_min` (the input frame lasted fewer than `vtotal`
  output lines) sets `o_sync`, and `o_vrr_max` (fewer than `vrrmax` lines) is latched into `o_sync_max`
  (`:2827-2839`). `o_vrr_sync` is true when VRR is on, `o_sync OR o_sync_max`, and the line counter is in the front
  porch (`vdisp <= o_vcpt2 < vsstart`, `:2842`). Then the counter jumps to `vsstart` and `o_sync` clears
  (`:2790-2792`): sync starts. `o_sync_max` is not cleared by the jump, so while the input is faster than the ceiling
  every porch is cut at its first line. Without `o_sync` the counter wraps at `vtotal` on its own: the floor.
- **`vrrmax`** is `HEIGHT + VBP + VS + 1` in both shells (`sys/sys_top.v:1253`, `sys/de25/sys_top_de25.sv:2257`),
  the frame length when the porch is cut at its first line.

### 6.6 Open questions

1. Does a write of only C1's preset fields shift the phase without a PLL reset? (UG says dynamic phase shift exists
   only through reconfiguration; unverified.)
2. ~~Do the pixel clock, the core clock and the frame counter really share one oscillator on the board (4.5)?~~
   Answered 2026-12-09: yes, one crystal and one VCO in the Si5332 (4.5).
3. Is there a level shifter on `HDMI_TX_CLK`, and what is its delay?
4. ~~Can the Si5332 change an output frequency without a glitch?~~ Answered 2026-12-09 for V16: yes by its manual,
   through the MultiSynth bank switch, and consistent with the board (trims to ±1000 ppm, every PLL locked); no
   scope has looked at the switch (5.12).
5. Which screens accept a frame-length servo (5.8), or an untold changing front porch (`vrr_mode=4`), and which accept
   VRR packets from the ADV7513 on this board?
6. Should the generated (timed) frequency be 148.5 or 165 MHz?

## Sources

**In this repository**

- `sys/sys_top.v` (DE10 shell): `pll_hdmi` 1507-1515, `pll_cfg_hdmi` and its start logic 1538-1590, `pll_hdmi_adj`
  1463-1479, command `0x20` decode 634-664, HDMI clock select and DDR output 1733-1762.
- `sys/pll_hdmi_adj.vhd` (the low-lag loop), `sys/pll_hdmi/pll_hdmi_0002.v`.
- `sys/ascal.vhd` (the scaler): buffer mode bit 89-91, `buf_next` 429-436, input end of frame 1256-1258, buffer
  switching 1915-1985, VRR pacing 2784-2795 and 2827-2843, `o_lltune` 3038-3047. `sys/sys_top.v`: scaler `vrr`,
  `vrrmax` and `mode` 1252-1256, `pll_hdmi_adj` enable 1469-1470.
- `sys/de25/sys_top_de25.sv` (DE25 shell): `pll_pix` 1954-1963, `0x20` decode 884-898, fixed flags 664-677, `0x20`
  reply (VRR supported) 855-862, VRR and `vrrmax` to the scaler 2256-2257, buffer mode 2260, frame counter clock
  320-324. The E1 stub is on the experiment branch (below).
- `sys/de25/de25_hdmi_out.sv` (ADV7513 table 127-140, its one device address 195, and re-walk),
  `de25/de25_lw.sdc:94-105` (HDMI output constraints).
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
`findPLLpar` 224-260, `setPLL` 262-315, EDID VRR blocks 1757-1785, `set_vrr_mode` 2059-2195, VRR timing and the
`0x20` frame 2224-2291, direct video 2614-2618, frame-time read 2844, `vsync_adjust` 3091-3426, `vrr_mode=4` range
3430-3437), `MiSTer.ini` (`video_mode`, `vsync_adjust`, `vrr_mode`, `refresh_min`/`refresh_max` comments, lines
89-138).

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

**The Si5332 work** (this fork, branch `de25-i2c-probe`; probe cores, raw board output and the compiled pin swap):
[DE25-SI5332-OVERVIEW.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332-OVERVIEW.md),
[DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) (status
table, §9.2 the v3 run, §10 what it gives, §13 the decoded register plan),
[DE25-CLOCKS-INVENTORY.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-CLOCKS-INVENTORY.md)
(§2.3 the pin-swap fits, §4.4 the mode plans, §5 the recommendation matrix, §6 the risks). Skyworks *Si5332
Reference Manual* rev 0.6 §7.5 (the bank switch) and *Si5332 Data Sheet* 206453A §3.10 (NVM at power-up).
- spersvold/de25_nano, Apache-2.0, [github.com/spersvold/de25_nano](https://github.com/spersvold/de25_nano): runtime
  HVIO IOPLL reconfiguration outside MiSTer (surveyed, not read in detail).
- ai.dionysus `de25-fpga-framework` (no licence; cited only): a DE25 framework with a fixed 148.5 MHz pixel clock.
- RetroRGB news post of 2026-08-24, "DE25 Nano PSA":
  [retrorgb.com](https://retrorgb.com/mister-fpga-news-sfii-third-strike-dragons-lair-killer-instinct-more.html).
