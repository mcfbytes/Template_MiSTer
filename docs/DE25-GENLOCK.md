# Genlock: `vsync_adjust=2` at a fixed pixel clock (a trial)

`vsync_adjust=2` gives the lowest lag: the HDMI output makes exactly one frame per core frame, so the scaler needs one
buffer and shows a line a few lines after the core drew it. The DE25 framework does this by trimming the board's
Si5332 clock chip ([DE25-VIDEO-INTERFACE.md](DE25-VIDEO-INTERFACE.md) section 5). Genlock is a second way that needs
no such chip. The pixel clock and the number of lines in a frame stay fixed, and only the length of lines nobody sees
changes.

It is built with the macro `MISTER_DE25_GENLOCK` (with `MISTER_DE25_VIDEO`; `Template_DE25.qsf` has the line,
commented out). Without the macro the framework's text is the same, token for token, as before (`tb/de25/genlock.sh
N`). **State: simulated, and locked once on one board (below); not tried with a game core.**

## Where it comes from

The method is Ruben Aparicio's (@raparici): the Genlock of
[BigMig-DE25Nano](https://github.com/raparici/BigMig-DE25Nano), commit e0aa069, GPL-3.0-or-later, `bm25_raster.v`,
"rule 9". Taken from there: one constant htotal, the nearest to the core's frame; the remainder spread as q pixels on
every blanking line and one more on the first s; ±1 pixel a blanking line to hold the phase; one buffer only while
locked; following ascal's sweep from its DE. `sys/de25/de25_genlock.sv` keeps the author's copyright line and licence.

Different here:

| | BigMig | here |
|---|---|---|
| modes | 1080p at 148.5 MHz | any mode; the blanking lines and the limits come from the mode |
| the phase wanted | its own rule and margins | the DE10's: `pll_hdmi_adj`'s, on ascal's `o_lltune`, as `de25_vadj` has it |
| finding the phase at first | a few frames with more lines, about 0.3 to 0.75 s | the line count never changes; a larger trim of the same lines, up to about 10 s at 1080p60 |

## How it works

`htotal` is the nearest whole number to (core's frame, in pixel clocks) ÷ (lines a frame). At most half a pixel a line
is left over. It goes into the front porch of the vertical-blank lines: 1080p60 has 45 of them, so at most 12.5 pixels
each. The visible lines all have the same length, and so do sync and back porch on every line.

Once per two core frames (a pair, so that both fields of an interlaced picture count) the block measures the period
and the phase. The phase is the DE10's: the core's picture, delayed by four of its lines, against the scaler's. The
starts are aligned if the output picture lasts longer, else the ends. A quarter of the error is corrected in each of
the next two frames, and at most ±1 pixel a blanking line while holding.

The states (GEN_STAT 31:29): 0 off, 1 measuring (four pairs with an equal period), 2 refused, 3 acquiring, 4 holding.
**Acquiring** uses the same lines with a trim of up to 44 pixels, or up to the front porch less 8 when lines get
shorter. If the porch has less than half the step to give, a late output is made later still, until it meets the next
core frame. **Holding** starts when the error is under half an output line. After three such pairs the scaler goes to
one buffer.

It goes back to three buffers when the error passes one output line, the period jumps by more than half a pixel a
line, another htotal is nearer (with a quarter's hysteresis), no core frame comes for 1⅛ times its period, the mode
changes, `pll_pix` is rewritten, or `vsync_adjust=2` ends. A new htotal is loaded only then, never with one buffer. A
small rate change (some tens of ppm) is followed without a break.

### Is it safe to change htotal per line in ascal?

Yes, if it is done early in a line, and `sys/ascal.vhd` is not edited. ascal copies `htotal`, `hsstart` and `hsend`
into registers on every pixel clock (`o_htotal<=htotal`), and its sweep only compares its pixel counter with them: the
line ends at `o_htotal`, sync lies between the other two. So a change matters only if the counter has already passed
one of the values. The block writes all three together about 45 pixels into a line, long before the visible part ends
(it refuses modes narrower than 256). The scaler starts its line reads at HS, which moves with the porch by a few
pixels only. `tb/de25/genlock.sh A` runs the block around the real scaler's netlist: no torn and no skipped frame.

## Which modes it refuses

A refused mode behaves as `vsync_adjust=2` without a usable clock chip did: three buffers, the mode's own lines,
FALLBACK set.

| GEN_WHY | reason |
|---|---|
| 1 | VRR is on (`vrr_mode`) |
| 2 | fewer than 8 blanking lines, narrower than 256, shorter than 64 lines, or a total over 4095 |
| 3 | the front porch would fall under 8 pixels: the mode's is too short, or the core is too fast for it |
| 4 | the core's frame needs an htotal over 1/4 above the mode's, or over 3840, or so far below (over 1/8) that the porch cannot give it |

At 1080p60 (148.5 MHz, front porch 88) this takes cores up to about 62 Hz and down to 48 Hz.

## Registers, for Main

All on the page `0x1_3000`. Bits not named here keep their meaning, and without the macro these read 0.

| offset | word | contents |
|---|---|---|
| `0x004` | INFO | **17**: Genlock is built |
| `0x010` | STATUS | **12:11 WAY** in use: 0 none, 1 the clock chip, 2 Genlock. **13 GEN_LOCKED**: Genlock is locked. **22:19 GEN_WHY**: why Genlock refused, 0 if it did not |
| `0x044` | **GEN_CTL** (rw) | **1:0** the way: 0 auto (reset value), 1 the clock chip only, 2 Genlock only, 3 as auto. **14:8** the acquisition's trim in pixels a line, 1-127; 0 is the default, 44 |
| `0x064` | GEN_STAT | 31:29 state, 28 locked, 27 the starts are aligned (else the ends), 25:16 q (signed), 11:0 s |
| `0x068` | GEN_RASTER | 27:16 blanking lines, 11:0 the visible lines' htotal |
| `0x06C` | GEN_PERIOD | 23:0 two core frames, in pixel clocks |
| `0x070` | GEN_PHASE | the last phase error, pixels, signed (positive: the output is early) |
| `0x074` | GEN_COUNT | 15:8 locks lost, 7:0 locks, since `pll_pix` was last written |

- **auto** uses the clock chip if it is usable (SI_USABLE), else Genlock.
- **LOWLAT** (3) still means that the scaler has one buffer. With Genlock it therefore rises only at the lock.
- **FALLBACK** (5) still means that `vsync_adjust=2` was asked and cannot be done. It is 0 while Genlock measures or
  acquires.
- **LOOP_LOCKED** (8) stays the clock chip's loop. GEN_LOCKED is Genlock's.
- `GEN_CTL` may be written at any time. A change of way drops to three buffers and starts afresh, and the clock chip
  walks back to nominal. It is reset by a core load.
- Main needs no change for a test: the `0x20` frame of `vsync_adjust=2` is the request, as today.

## Lock time and remaining error

COMPUTED: the time to lock is about (phase to cross) ÷ (trim × blanking lines) frames, plus 10 to 20 frames for the
rate. The phase to cross is random, at most half a frame (a whole one in the modes marked *, whose porch is short).

| mode | blanking lines | worst case at 44 pixels | at 127 pixels |
|---|---|---|---|
| 1080p60, 2200 × 1125 | 45 | 10.4 s | 5.7 s |
| 1080p50, 2640 × 1125 | 45 | 15 s | 5.2 s |
| 720p60, 1650 × 750 | 30 | 7.8 s | 3.4 s |
| 576p50, 864 × 625 * | 49 | 5.0 s | 1.7 s |
| 640 × 480, 800 × 525 * | 45 | 3.5 s | 1.2 s |

1080p60's average is about 5 s. At 127 the porch (88 − 8, 110 − 8) limits the shortening in the 60 Hz modes, which the
table allows for. The picture is normal during this time, with three buffers.

SIMULATED (`tb/de25/genlock.sh`, full-scale frames; the start phase differs from run to run, so the times are
examples):

| run | htotal, lines | lock | worst phase error once settled |
|---|---|---|---|
| 1080p60, NTSC-like cores at 59.9 to 61.4 Hz, progressive and interlaced | 2150 to 2204, 1125 | 0.4 to 2.5 s | 4 pixels, 27 ns |
| 1080p60, PAL core at 49.92 Hz | 2644, 1125 | 0.92 s | 5 pixels, 34 ns |
| 1080p50, PAL, progressive and interlaced | 2644 and 2640, 1125 | 0.90 and 1.36 s | 5 pixels, 34 ns |
| 1080p reduced blanking, 138.5 MHz | 2085, 1111 | 0.65 s | 4 pixels, 29 ns |
| 720p60 | 1647, 750 | 0.85 s | 5 pixels, 67 ns |
| 480p, interlaced core; 576p50 | 858, 525; 863, 625 | 3.9 s; 5.0 s | 4 pixels, 148 ns |
| 640 × 480, core within ±1000 ppm of the mode | 799 to 801, 525 | 1.9 to 2.3 s | 4 pixels, 160 ns |
| 800 × 600, 1024 × 768, 1280 × 1024 | as the core needs | 0.4 s, 11 s, 0.8 s | 4 pixels, 37 to 100 ns |

With the real scaler (640 × 480 from a 224-line core) a line is shown 5 to 21 core lines after it came in, 12.8 on
average, about 0.8 ms.

## On the board

BOARD, 2026-12-30, one DE25-Nano: the Template core (its own test picture, not a game), 1080p60, `vsync_adjust=2`, a
test build of Main v0.9.0 with the method set in `MiSTer.ini`, a fresh boot for each method. The state was read on
Main's page Status > Video output, in single pictures from an HDMI capture device.

| method | result |
|---|---|
| `genlock` | locked in the first picture, about 25 s after the core load (it may have locked sooner), and in every later one |
| `clock` | the clock chip: still locking at about 25 s, locked from about 35 s on |
| `auto` | took the clock chip, which this board has; not watched up to the lock |

The picture was there in every shot. Single pictures cannot rule out short dropouts.

## Known limits

- No standard covers lines of different length. A screen, a capture device or an HDMI switch may refuse the picture;
  44 pixels in the acquisition ask more of it than the few pixels of the hold. GEN_CTL 14:8 lowers that and slows the
  lock.
- 640 × 480 has a front porch of 16, so cores more than about 0.5 % faster than the mode are refused. Main's usual
  choice of a pixel clock near the core's rate avoids that. Taking the next lower htotal with a longer remainder would
  allow more.
- When Genlock stops, the lines return to the mode's own at the middle of the next picture. After a change of the
  timing words the new `htotal` is in force one or two lines after the other words.
- The ADV7513 and one capture device accepted it at 1080p60. Other screens, other modes, the lock on real cores and the
  time to lock on a board are UNMEASURED.
