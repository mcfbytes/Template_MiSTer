# DE25-Nano clocks: every source, every path, every option

An inventory of every clock on the DE25-Nano rev B that matters to MiSTer, every connection that carries or controls
one, and every way to meet MiSTer's clock needs, ranked. It is the companion of [DE25-SI5332.md](DE25-SI5332.md),
which decodes the clock chip; that document's sections are cited as "SI §n". Nothing here was written to the chip.

Claims are tagged as in SI:

- **BOARD**: seen on the owner's DE25-Nano rev B (the date named), or on another project's board where marked
  "theirs".
- **COMPILE**: a Quartus Prime Pro compile reported it (the build named).
- **COMPUTED**: arithmetic from the numbers cited.
- **INFERRED**: follows from the sources; nobody has checked it here.
- **UNMEASURED**: open.

Sources, cited by these short names:

| name | what |
|---|---|
| SI | [DE25-SI5332.md](DE25-SI5332.md) on this branch: the Si5332's part, registers, the 2026-12-08 dump (SI §13) |
| PLL | [DE25_PLL.md](DE25_PLL.md): the framework's IOPLLs, sites, cascade, SDRAM phase |
| PIX | [DE25-PIXEL-CLOCK.md](DE25-PIXEL-CLOCK.md): pixel clock, `vsync_adjust`, VRR, the integer search |
| PROBES | `docs/DE25-PLL-PROBES.md` on branch `de25-pll-probes` (`1d1677a`): arrangements B and C, the site census |
| CLKPROBE | the route-A pin-swap compile of section 2.3 (`probe/clk/`, revision `Probe_CLK_A_DE25`) |
| UM | Terasic *DE25-Nano User Manual* rev B, 2025-11-03 (printed page; the PDF page is one more) |
| GHRD | Terasic's `Demonstration/SoC_FPGA/GHRD/golden_top.{qsf,v}` and `hps_subsys/ip/hps_subsys/agilex_hps.ip`, rev B resource package v1.0.0 |
| DEMO | Terasic's `Demonstration/FPGA/<name>/golden_top.v`, same package; `HDMI_TX/output_files/golden_top.fit.rpt` (Quartus Pro 25.1, Terasic's own compile) |
| DS, RM | Skyworks *Si5332 Data Sheet* 206453A and *Reference Manual* rev 0.6, as in SI |
| AX | ahmadexp/MiSTer-DE25-Nano `mister-de25/SI5332B.md` (theirs) |

## Contents

- [In short](#in-short)
- [1. The Si5332's outputs, one table](#1-the-si5332s-outputs-one-table)
- [2. Every clock input to the FPGA and the HPS](#2-every-clock-input-to-the-fpga-and-the-hps)
- [3. Every I2C bus and device](#3-every-i2c-bus-and-device)
- [4. Every option for each clock need](#4-every-option-for-each-clock-need)
- [5. Recommendation matrix](#5-recommendation-matrix)
- [6. Risk register](#6-risk-register)
- [7. Open items](#7-open-items)

## In short

- **One crystal clocks everything.** Every FPGA clock input (V16, BF23, DJ35, both LPDDR4 references), the HPS
  reference and `OSC_CLK_1` come from one 25 MHz crystal through one 2500 MHz VCO (BOARD, SI §13.3). Their ratios
  are exact; their common error is the crystal's. That answers PIX 4.5 and PIX 6.6 question 2 ("do the pixel clock,
  the core clock and the frame counter share one oscillator?"): yes, whichever of the three 50 MHz pins each uses.
- **Two undocumented outputs toggle.** OUT0 and OUT3 run in dual-CMOS mode (BOARD, SI §13.2), so **OUT0B (50 MHz,
  V16's twin) and OUT3B (125 MHz)** drive their pins, and UM fig. 3-12 draws no net on either. A route-A trim moves
  OUT0B with V16. Nothing on the board is known to need a 50 MHz or 125 MHz clock that the figure leaves out
  (INFERRED); the load, if any, is UNMEASURED.
- **Route A's pin swap fits and meets timing, and so does A1** (CLKPROBE, seven fits, section 2.3). The shell,
  `pll_ddr`, `pll_audio` and the core PLL run on BF23; `pll_pix` runs alone on V16. Two arrangements close timing.
  In the first, V16 goes through a gate to `pll_pix` at `IOPLL_X1_Y3_N346` (fit 4). In the second, V16 feeds
  `pll_pix` at its own HVIO IOPLL `IOPLL_X106_Y53_N346` with no gate, and `pll_ddr` moves (fit 7). With PSX's clocks
  and LPDDR4B, only the ungated one fits (fits 5 and 6): V16's gate takes `CLKGATE_X0_Y51_N104`, which PSX's
  `de25_clkmux` needs. **Use the ungated form.** The one limit is clock gates a pad can reach, not PLL sites.
- **Route A's nominal clashes with `pll_pix`'s counters.** 148.5 MHz from 50 MHz exists only as M 297 / N 5, which
  puts the phase detector at exactly its 10 MHz floor (COMPUTED, 4.1): any downward trim of V16 takes it out of
  spec. The fix costs nothing: a `pll_pix` with N = 1 (M 60, N 1, C 20 from V16 = 49.5 MHz, which ID1 makes
  exactly as D = 5000/99). Then V16 may move far further than ±2000 ppm. Quartus accepts those counters at both
  sites (49.5 MHz reference, VCO 2970 MHz, phase detector 49.5 MHz; COMPILE, fits 4 and 7).
- **With N = 1, route A alone covers every pixel clock from 30 to 160 MHz** with one fixed `pll_pix` (×3 of V16;
  V16 10-53.3 MHz, the IOPLL's VCO limits), and 10-160 MHz with a second output at ×1 (4.2's mode table), in
  0.005 ppm steps, glitch-free at the chip (COMPUTED, 4.1). Mode
  changes, `vsync_adjust=1` and `vsync_adjust=2` then need no IOPLL reconfiguration at all; and the one HVIO
  IOPLL that may be reconfigured at a time (PIX 5.10) is freed for a core (NES PAL, MemTest steps).
- **The DE25 board does not lack a fine clock; it lacks a second free one.** ID1 is the only MultiSynth that can be
  trimmed live (SI §13.4); ID0 serves USB and JTAG. A build uses it for the pixel clock **or** for one exact core
  reference, not both.
- **DJ35 already feeds a bank-2A IO96B PLL in Terasic's own HDMI demo** (DEMO `HDMI_TX`: `IOPLL_X63_Y0_N0`,
  148.5 MHz from `CLOCK0_50`, COMPILE theirs). DJ35 is also the D-PHY reference in Terasic's MIPI demos.
- **Ranked for the pixel clock:** route A with an N = 1 `pll_pix` first; arrangement B's reconfigurable HVIO
  `pll_pix` with the porch search as the fallback that needs no chip writes; route B last (section 5).
- **Biggest risks** (section 6): a global write to the chip (guarded in RTL), a trimmed V16 surviving into a core
  that expects 50 MHz (the host Main's `TICKS` check is built to tell 50 MHz from 100 MHz, not ppm), and the
  unknown OUT0B load.

## 1. The Si5332's outputs, one table

Register values BOARD (SI §13.2); destinations from UM fig. 3-12 p.18 (rendered and read for this document) and
table 3-6 p.18; groups from RM Table 7.2 p.26. "Live" says whether the frequency can change while the board runs,
and how. All 16 output pins of the 40-pin part are listed (DS Table 6.2 pp.44-46: OUTx and OUTxb for x = 0..7).

| pin | net (UM fig. 3-12) | to | standard at the chip (`OUTx_MODE`) and at the receiver | f | source | group | live change |
|---|---|---|---|---|---|---|---|
| OUT0 | `CLOCK1_50` | FPGA V16, `PLLREFCLK2`, bank 6C | dual CMOS (3); receiver 3.3-V LVCMOS (UM table 3-6) | 50 MHz | ID1 ÷50, R 1 | G0 alone | **yes, glitch-free**: ID1 bank switch, any value, 0.0048 ppm steps (SI §13.5 route A) |
| **OUT0B** | **none drawn** | **unknown** | dual CMOS, in phase (`OUT0_CMOS_INV` 0) | 50 MHz | ID1 | G0 | moves with OUT0, always (one driver, SI §3.2) |
| OUT1 | `CLOCK2_50` | FPGA BF23, `PLLREFCLK1`, bank 6E | dual CMOS (3); 3.3-V LVCMOS | 50 MHz | HSDIV1 ÷10, R 5 | G1 | **no**: HSDIV1 also feeds G2 (the HPS); only by route B's two glitching crosspoint writes, then downwards only (SI §13.5) |
| OUT1B | `CLOCK0_50` | FPGA DJ35, `CLK_T_2A_1P`, bank 2A_T | dual CMOS, in phase; receiver 1.1 V (UM table 3-6; GHRD qsf: `1.1-V`) | 50 MHz | HSDIV1 | G1 | as OUT1, always together |
| OUT2 | `HPS CLK 25` | HPS `HPS_IOB_4` = AN67 (HPS IO 27, `HCLK:HPS_OSC_CLK`, GHRD pin mux), 1.8 V | dual CMOS | 25 MHz | HSDIV1 ÷10, R 10 | G2 | **never**: the HPS clock |
| OUT2B | `ENET_CLK 25` | KSZ9031RNX Gigabit PHY | dual CMOS | 25 MHz | HSDIV1 | G2 | never |
| OUT3 | `OSC CLK 1` | FPGA `OSC_CLK_1` = DB72 (SDM bank, 1.8-V; COMPILE: Fitter "Pin ~ALTERA_OSC_CLK_1~ is reserved at location DB72") | dual CMOS | 125 MHz | HSDIV1 ÷10, R 2 | G2 | never: configuration clock (`DEVICE_INITIALIZATION_CLOCK OSC_CLK_1_125MHZ`, GHRD qsf; our fit: "Configuration clock source OSC_CLK_1_125MHZ") and transceiver calibration (UM p.18) |
| **OUT3B** | **none drawn** | **unknown** | dual CMOS | 125 MHz | HSDIV1 | G2 | never (G2) |
| OUT4 | `FTDI CLK 12` | USB-Blaster III circuit | dual CMOS | 12 MHz | ID0 ÷104⅙, R 2 | G3 | never: the JTAG cable |
| OUT4B | `CEC CLK 12` | ADV7513 `CEC_CLK` (pin 32: "CEC Clock (Oscillator from 3 MHz to 100 MHz)", ADV7513 datasheet) | dual CMOS | 12 MHz | ID0 | G3 | never |
| OUT5 | `USBPHY_CLK 24` | USB3320 OTG PHY | dual CMOS | 24 MHz | ID0, R 1 | G3 | never |
| OUT5B | `USBHUB CLK_24` | USB hub | dual CMOS | 24 MHz | ID0 | G3 | never |
| OUT6/6B | `LPDDR4A REFCLK_p/n` | FPGA B55 (`CLK_B_3A_0P/N`), bank 3A_B: HPS EMIF | 1.8 V LVDS fast (7); receiver 1.1-V True Differential Signaling | 166.667 MHz (500/3) | HSDIV0 ÷15, R 1 | G4 alone | never: HPS memory |
| OUT7/7B | `LPDDR4B_REFCLK_p/n` | FPGA DK39/DJ39 (`CLK_B_2A_0P/N`), bank 2A_B: fabric LPDDR4B EMIF | LVDS (7); 1.1-V TDS | 166.667 MHz | HSDIV0, R 1 | G5 alone | never while LPDDR4B runs; HSDIV0 is shared with G4 anyway |

The chip's other connections (DS Table 6.2 pp.44-46; values BOARD):

| pin(s) | function | state on this board |
|---|---|---|
| XA, XB | crystal | 25 MHz (INFERRED, tightly bound, SI §13.1); `IMUX_SEL` = 1 |
| CLKIN_2/2b, CLKIN_3/3b | external clock inputs | both buffers off (`0x73`, `0x74` = 0); whether the pins go anywhere is UNMEASURED |
| INPUT1, INPUT2, INPUT3 | universal hardware inputs (OE, FS, SSEN, input select, address) | assignment in the factory NVM, UNMEASURED (SI §2.2, §13.7 item 1) |
| SCLK, SDA | I2C | `CAM_I2C` (FPGA BP2, BP1) and the three test pads beside U24 (section 3) |
| VDDO0..VDDO5 | output supplies | all six above 1.2 V (`VDDO_OK` = `0x3F`, BOARD); the voltages are UNMEASURED |

Remarks:

- **OUT1B into a 1.1 V pin.** OUT1 drives BF23 at 3.3 V LVCMOS, and OUT1B, the same driver's other pin, reaches DJ35,
  a 1.1 V input (UM table 3-6). The board must attenuate it (UNMEASURED: no schematic; SI §12 question 8). It
  works in practice: Terasic's demos clock logic and PLLs from DJ35 (DEMO `HDMI_TX`, `SDRAM_Test_RTL`, `ADC_NiosV`,
  `HDMI_ASx4`, `Board_Info_NiosV`), and AX counted 50,000 kHz on it (BOARD theirs).
- **OUT0B and OUT3B.** The figure omits them; so do table 3-6, GHRD's qsf and every demo's pin list (none names a
  clock net beyond those in the table above). DS p.45: "Unused outputs should be left unconnected"; Terasic may have
  left them so, or routed them to a test point. CMOS mode 3 drives both pins whatever the board does (RM Table 7.8
  p.32).
- **Every 50 MHz pin is a different divider.** V16 = VCO/50 (ID1); BF23 and DJ35 = VCO/10/5 (HSDIV1, R 5). They
  are frequency-locked (exact ratio 1) but not phase-aligned. A trim of ID1 changes the V16:BF23 ratio by exactly
  the trim.

## 2. Every clock input to the FPGA and the HPS

### 2.1 The pins

Bank, standard and coordinates: COMPILE (our fit reports, `Template_DE25` on this branch and `Probe_PLL_B_DE25`;
DEMO `HDMI_TX`'s fit report for the X/Y of the three 50 MHz pins); names from UM table 3-6 and fig. 3-12.

| signal | pin | bank | standard | X, Y (DEMO fit) | f | from | dedicated function (UM fig. 3-12) |
|---|---|---|---|---|---|---|---|
| `CLOCK0_50` | DJ35 | 2A_T | 1.1-V | 62, 0 | 50 MHz | OUT1B | `CLK_T_2A_1P` |
| `CLOCK1_50` | V16 | 6C | 3.3-V LVCMOS | 108, 53 | 50 MHz | OUT0 | `PLLREFCLK2` |
| `CLOCK2_50` | BF23 | 6E | 3.3-V LVCMOS | 121, 8 | 50 MHz | OUT1 | `PLLREFCLK1` |
| `LPDDR4A_REFCLK_p/n` | B55 | 3A_B | 1.1-V TDS | | 500/3 MHz | OUT6 | `CLK_B_3A_0P/N`: the HPS EMIF's, from Altera's baseline |
| `LPDDR4B_REFCLK_p/n` | DK39, DJ39 | 2A_B | 1.1-V TDS | 61, 0 (ours) | 500/3 MHz | OUT7 | `CLK_B_2A_0P/N`: the fabric EMIF's |
| `HPS_CLK_25` | AN67 | HPS | 1.8-V | | 25 MHz | OUT2 | `HPS_IOB_4` (`hps_osc_clk`) |
| `OSC_CLK_1` | DB72 | SDM | 1.8-V | | 125 MHz | OUT3 | the SDM's configuration clock |

Other clocks at the FPGA's pins, none of them from the Si5332 (UM tables 3-13, 3-16, 3-18, 3-20, 3-24):

| signal | pin | bank | direction | what |
|---|---|---|---|---|
| `HDMI_TX_CLK` | DJ24 | 2A_T, 1.1-V | out | the pixel clock to the ADV7513, from `pll_pix` outclk1 (PIX 5.7) |
| `HDMI_MCLK`, `HDMI_SCLK`, `HDMI_LRCLK` | CF1, BW1, BR6 | 6F, 3.3 V | out | I2S audio clocks from `pll_audio` |
| `SDRAM_CLK` (`DRAM_CLK`) | R11 | 6G, 1.8 V | out | the SDRAM clock, a PLL output with a phase (PLL 5.4) |
| `CAM_CLK_P/N` | DP33, DN30 | D-PHY | in | a MIPI camera's clock lane; nothing without a module |
| `HPS_USB_CLK` | BC64 | HPS, 1.8 V | in | 60 MHz ULPI clock from the USB3320 (itself on OUT5's 24 MHz) |
| `HPS_ENET_RX_CLK` / `TX_CLK` | BL75 / BP75 | HPS, 1.8 V | in / out | RGMII clocks of the KSZ9031 (itself on OUT2B's 25 MHz) |
| `ADC_SCK` | CH6 | 3.3 V | out | the ADC's serial clock |

There is no clock from the ADV7513 to the FPGA (no input clock pin in UM table 3-13), and no oscillator on the board
besides the Si5332's crystal that the manual names. The SDM's own internal oscillator (`INIT_INTOSC`, the default
the qsf overrides) is the only other clock source in the system.

### 2.2 Which IOPLL sites each pin reaches

The device has 11 IOPLLs (PROBES §3). A reference reaches an IOPLL either on a **dedicated path** from a clock pin
in its own I/O block, or through the **clock network** from any pin promoted to a global. The framework uses only
the second: every reference goes through a clock gate (`de25_clkgate`) first, so the gate's output, not the pin,
feeds the PLL (`sys/de25/sys_top_de25.sv`, the comment above `pll_ddr`; our fits ignore the IP's `NOT_BALANCED`
reference type for every PLL, "Ignored Assignments" in `Probe_PLL_B_DE25.fit.rpt`). So for the framework the
question is "does the gated global reach the site", and a pin's bank matters little.

| pin | dedicated neighbour (INFERRED from coordinates and the shell's comment) | reaches through the clock network | evidence |
|---|---|---|---|
| V16 | `IOPLL_X106_Y53_N346` (HVIO, 6D): "V16's own IOPLL" (`sys_top_de25.sv`, above `pll_ddr`); ungated, it feeds it (CLKPROBE fits 6, 7) | all 9 sites the framework has ever used: `X106_Y53_N346`, `X63_Y0_N0/N84/N91`, `X106_Y2_N346`, `X121_Y6_N846`, `X121_Y31_N846`, `X1_Y3_N346` | BOARD (PLL 1.1: NES, PSX, MemTest; every site but `X1_Y3`), COMPILE (`X1_Y3`: PROBES B and C, PLL 1.1 "a PSX trial fit passed there") |
| BF23 | `IOPLL_X121_Y6_N846` (HVIO, 6F) | gated: `X106_Y53_N346`, `X121_Y31_N846`, `X1_Y3_N346`, `X121_Y6_N846`, `X106_Y2_N346`, `X63_Y0_N0` (cascade upstream), `X63_Y0_N91` (CLKPROBE fits 3-7, timing met) | Terasic GHRD clocks its system PLL from `CLOCK2_50` (`golden_top.v:194-205`; no fit report shipped); DEMO `MIPI_RTL` an IOPLL from it (`golden_top.v:277-283`); CLKPROBE (2.3) |
| DJ35 | the bank-2A IO96B sites `IOPLL_X63_Y0_*` | ungated: IO96B sites only (CLKPROBE run 1, Error 175005); `IOPLL_X63_Y0_N0` (IO96B fabric-feeding), 148.5 MHz; gated: the HVIO `X106_Y2_N346` (CLKPROBE run 2, periphery placement) | COMPILE theirs: DEMO `HDMI_TX` fit report, "IOPLL Location IOPLL_X63_Y0_N0", "IOPLL Type IO96B Fabric-Feeding", reference 50.0 MHz from `CLOCK0_50`, VCO 2970 MHz, M 297 N 5, C 20 and 242; also the D-PHY reference in DEMO `MIPI_RTL:479` and `VVP_MIPI_CSI2_IMX519`; CLKPROBE (2.3) |
| DK39 | the bank-2A IO96B sites; the LPDDR4B EMIF's own reference | not tried as a fabric PLL reference | COMPILE: the EMIF at `X63_Y0_N84` takes it (PROBES §1). Free only in a build without LPDDR4B (INFERRED) |
| B55 | the bank-3A sites | HPS EMIF only | never ours: any PLL of ours in bank 3A changes the HPS IO hash (PLL 1.1) |
| AN67, DB72 | HPS, SDM | none | not fabric clocks |

**`CAN_CASCADE`** is exactly the six IO96B sites (PROBES §3); a reference pin has no bearing on it. An HVIO IOPLL locks
only on a reference that runs from user mode (PLL 2.2, BOARD): V16, BF23 and DJ35 all run from power-up, so any of
them, gated open at user mode, qualifies (INFERRED for BF23 and DJ35; BOARD for V16).

### 2.3 The route-A pin swap, compiled

Route A (SI §13.5) trims V16, so V16 must feed the pixel PLL and nothing that sets the core's timebase. CLKPROBE
compiles exactly that, as a Template revision on this branch (macro `PROBE_CLK_SWAP`; `probe/clk/mkrev.sh` writes the
revision from `Template_DE25.qsf`):

- `CLOCK1_50` (the shell's port: `clk_br`, `clk_lw`, `clk50`) moves to **BF23**. So `pll_ddr` (`IOPLL_X106_Y53_N346`),
  `pll_audio` (moved to the HVIO site `IOPLL_X121_Y6_N846`), the core `pll` (`IOPLL_X63_Y0_N91`), the frame
  counter, the LW bridge and the I2C master all run from BF23.
- A new port `CLOCK_PIX` on **V16**, through its own gate (`gate_pix`, open from user mode like `gate_br`), feeds
  `pll_pix` alone, placed at **`IOPLL_X1_Y3_N346`**, arrangement B's HVIO site. Constrained at 19.960 ns, the top of
  a ±2000 ppm window (SI §5.4).
- **DJ35**, ungated, feeds a spare PLL (a second `de25_pll_ddr`, 100 MHz) at the HVIO site `IOPLL_X106_Y2_N346`;
  its divided output toggles `LED[7]` so it is kept.

The first two fits were run (Quartus Prime Pro 26.3.0 build 114, 2026-12-09, `de25/tools/build.sh --to compile`,
the build slot lock held; logs and the second fit report kept with the bench notes, `clk-probe/`). **Neither
completed; both stopped at periphery placement, and both failures are informative** (COMPILE):

| run | change | result |
|---|---|---|
| 1 | as above, DJ35 **ungated** into the spare PLL at `IOPLL_X106_Y2_N346` | Error 175019 "Illegal constraint of IOPLL … to the location IOPLL_X106_Y2_N346", Error 175005 "Could not find a location with: **IO96B_IOPLL**". A PLL whose reference comes straight from the DJ35 pad must sit at an IO96B site: the pad's dedicated path (bank 2A) is the only one taken without a gate. The fitter stopped there, so nothing else was evaluated |
| 2 | DJ35 through its own gate (`gate_dj`, open from user mode) | Error 175001: **`gate_pix` (V16's gate) cannot be placed.** Four gate locations were considered. `CLKGATE_X121_Y51_N151`: the route from V16 is "used by: Source CLOCK0_50~input … to destination gate_dj" (Error 24404). `CLKGATE_X121_Y4_N104`, `CLKGATE_X0_Y4_N104`, `CLKGATE_X60_Y4_N151`: "Could not find usable path between source pin … CLOCK_PIX … placed in location V16" (Error 23276). Error 14986 lists `gate_pix` as the only component left after "placing as many components as possible" |

What that shows:

- **The PLL sites accept the swap.** In run 2 every other periphery component was placed (Error 14986 names only
  `gate_pix`): `pll_ddr` at `X106_Y53_N346`, `pll_audio` at the HVIO `X121_Y6_N846` and the core `pll` at the IO96B
  `X63_Y0_N91`, all on gated BF23, and the spare PLL at the HVIO `X106_Y2_N346` on gated DJ35 (COMPILE, periphery
  placement only: routing and timing were not reached).
- **The scarce resource is clock gates a pad can reach, not PLL sites.** V16 reaches the gates at the right edge
  only: `CLKGATE_X121_Y51_N104` and `CLKGATE_X121_Y4_N151` (where today's builds put `gate_br` and `gate_fab`:
  `Template_DE25.fit.rpt` and `Probe_PLL_B_DE25.fit.rpt`, "Global & Other Fast Signals"), and `CLKGATE_X121_Y51_N151`
  (run 2); not `X121_Y4_N104`, `X0_Y4_N104` or `X60_Y4_N151` (run 2). Other gates seen in fits: `X60_Y51_N151`
  (`gate_ddr`), `X0_Y51_N104` (PSX's `de25_clkmux` in probe B).
- **So route A must budget the right-edge gates.** BF23 needs two (`gate_br`, `gate_fab`), V16 one (`gate_pix`); in
  run 2 the spare DJ35 gate took the third V16-reachable one. Without that test gate the three should fit
  (INFERRED: BF23 then has `X121_Y4_N104` or another free gate; not compiled). The way to avoid the question
  (INFERRED, a one-fit check): give `pll_pix` **V16's own HVIO IOPLL**, `IOPLL_X106_Y53_N346`, fed from the pad
  with no gate, and move `pll_ddr` to another HVIO site on gated BF23. Run 1 shows an ungated pad takes its
  dedicated site; an HVIO PLL wants a reference that runs from user mode, which an ungated pad does from power-up;
  and `pll_pix`'s reset, held until the release as `rst_pllref` does today, keeps its output quiet before then. No
  V16 gate at all.
- **DJ35 into an HVIO PLL costs a gate.** Ungated it can only feed bank 2A's IO96B sites (run 1); gated it reaches
  HVIO (run 2's placement) but takes a gate that V16 or BF23 may need.
- **Hence fits 3-7, below.**

Fits 3-7 (the same Quartus, 2026-12-09, `--to compile`, the slot lock held; logs, fit reports and timing summaries in
`clk-probe/` with the bench notes). Fits 3, 4 and 7 are Template revisions written by `probe/clk/mkrev.sh` (variants
A3, A1, A1U). Fits 5 and 6 are arrangement B of PROBES with PSX's full clock set, LPDDR4B and the reconfigurable HDMI
PLL, with the swap added (`probe/clk/mkrev_psx.sh` on branch `de25-pll-probes`). "Setup" and "hold" are the worst
slack of any clock, all corners (COMPILE):

| fit | revision | `pll_pix` reference and site | result | worst setup / hold (ns) |
|---|---|---|---|---|
| 3 | `Probe_CLK_A3_DE25`: no DJ35 spare | gated V16, `X1_Y3_N346`; 297/5/20, TX 5008 ps; V16 at 50.1 MHz | fits; `gate_pix` at `CLKGATE_X0_Y51_N104` | **−0.044** (`hdmi_tx_clk`, the phase only) / 0.000 |
| 4 | `Probe_CLK_A1_DE25` | gated V16, `X1_Y3_N346`; **A1: 49.5 MHz, M 60, N 1, C 20**, TX 5261 ps | fits | **+0.218** (`hdmi_tx_clk`) / +0.001: **met** |
| 5 | `Probe_PLL_BA_DE25`: PSX + LPDDR4B | gated V16, `X1_Y3_N346` | **no fit**: Error 175001, PSX's `de25_clkmux` has no gate site (below) | – |
| 6 | `Probe_PLL_BAU_DE25`: PSX + LPDDR4B | **ungated** V16, `X106_Y53_N346`; `pll_ddr` at `X1_Y3_N346`; TX 5260 ps | fits, all nine sites, four gates | −0.119 (`hdmi_tx_clk`, the phase only) / 0.000 |
| 7 | `Probe_CLK_A1U_DE25` | **ungated** V16, `X106_Y53_N346`; `pll_ddr` at `X121_Y31_N846`; A1 counters, TX 5500 ps (5513 built) | fits, three gates | **+0.115** (`hdmi_tx_clk`) / 0.000: **met** |

Every other clock met timing in fits 3, 4, 6 and 7. The two failures were HDMI_TX_CLK's output phase, a site
constant: fit 4 closes at 5261 ps at `X1_Y3_N346` (PROBES' figure), fit 7 at 5513 ps at `X106_Y53_N346`. Fit 6
used the first figure at the second site. A hold slack of 0.000 on `clk_v16` and `pll_ddr` is the shell's as
today's Template builds it (met).

Where everything was placed (fit reports' "PLL Usage Summary" and "Global & Other Fast Signals"):

| what | reference | fit 4 (A1, gated) | fit 7 (A1, ungated) | fit 6 (PSX + LPDDR4B, ungated) |
|---|---|---|---|---|
| `pll_pix` (HDMI) | V16 | `IOPLL_X1_Y3_N346` (HVIO) | `IOPLL_X106_Y53_N346` (HVIO) | `IOPLL_X106_Y53_N346` (HVIO, reconfigurable) |
| `pll_ddr` | BF23 (`gate_br`) | `IOPLL_X106_Y53_N346` | `IOPLL_X121_Y31_N846` | `IOPLL_X1_Y3_N346` |
| `pll_audio` | BF23 (`gate_fab`) | `IOPLL_X121_Y6_N846` | `IOPLL_X121_Y6_N846` | `IOPLL_X121_Y6_N846` |
| core `pll` | BF23 (`gate_fab`) or the cascade | `IOPLL_X63_Y0_N91` | `IOPLL_X63_Y0_N91` | `IOPLL_X63_Y0_N91`, cascaded from `pll_up` |
| `pll_up` (cascade upstream) | BF23 (`gate_fab`) | – | – | `IOPLL_X63_Y0_N0` (IO96B, VCO 2962.5 MHz) |
| PSX `pll_vid`, `pll_vid_alt` | BF23 (`gate_fab`) | – | – | `IOPLL_X106_Y2_N346`, `IOPLL_X121_Y31_N846` |
| LPDDR4B EMIF | DK39 | – | – | `IOPLL_X63_Y0_N84` |
| HPS EMIF | B55 | `IOPLL_X63_Y53_N84` | `IOPLL_X63_Y53_N84` | `IOPLL_X63_Y53_N84` |
| `gate_br`, `gate_fab` | BF23 | `CLKGATE_X121_Y51_N104`, `X121_Y4_N151` | `X121_Y51_N104`, `X121_Y51_N151` | `X121_Y51_N104`, `X121_Y4_N151` |
| `gate_pix` | V16 | `CLKGATE_X0_Y51_N104` | none | none |
| `gate_ddr`, PSX `de25_clkmux` | PLL outputs | `X60_Y51_N151`, – | `X60_Y51_N151`, – | `X60_Y51_N151`, `X0_Y51_N104` |

What fits 3-7 show (COMPILE):

- **The swap fits without the DJ35 spare**, and V16's gate goes to the left edge, `CLKGATE_X0_Y51_N104`, a site
  run 2 never offered it (fit 3). So "V16 reaches only right-edge gates" (run 2) was wrong. It reaches that one
  too, once the right edge is taken by BF23's two gates.
- **A1's counters are accepted.** The IP reports "Able to implement PLL with user settings", and the fitter places
  it with a 49.5 MHz reference, VCO 2970 MHz, M 60, N 1, 148.5 MHz at 0 and 5261/5513 ps. The SDC constrains V16
  at 20.202 ns (49.5 MHz); every `pll_pix` clock derives from it. Neither site reports a PLL error (fits 4, 7).
- **An ungated V16 feeds its own HVIO IOPLL** (fits 6, 7): no Error 175005, unlike DJ35 into an HVIO site (run 1).
  So route A needs no V16 gate at all, and `pll_pix`'s reset (`rst_pllref` or `rst_pllpix`, released at the
  release) is what keeps its output quiet before user mode.
- **PSX + LPDDR4B fit only ungated.** In fit 5 `gate_pix` took `CLKGATE_X0_Y51_N104`. PSX's `de25_clkmux` needs that
  gate (PROBES B placed it there). Of the four locations left, `X121_Y51_N151` lost its enable route to
  `gate_br`/`gate_pix`, and `X121_Y4_N104`, `X0_Y4_N104` and `X60_Y4_N151` had no path from core logic to the
  enable (Errors 24403/24404, 23276). Fit 6, ungated, places everything, at nine of the 11 IOPLLs as PROBES B does.
  The two left are the bank-3A sites, which change the HPS hash.
- **So the PSX + LPDDR4B budget holds under route A.** The cascade upstream is `pll_up` on BF23 (option K), not
  `pll_pix`. The core clock no longer follows V16's trim (PLL caveat 2). The HDMI PLL stays the one reconfigurable
  HVIO PLL (A1 + R). A1's counters in that arrangement are INFERRED from fit 7 (same site, same counters); fit 6
  used 297/5.
- **The site census does not change:** route A uses no more PLLs than today. It moves `pll_pix` off IO96B, which
  PROBES B did already, and costs no gate if V16 goes ungated.

To rebuild fits 3, 4 and 7: apply `probe/clk/probe_clk.patch` to this branch at `fa4c0df` (or `a950e3b`); it adds the
`PROBE_CLK_*` hooks to `de25/de25_top.sv` and `sys/de25/sys_top_de25.sv`, `probe/clk/pix_counters` to make-ip.sh,
and that file's phase to build.sh's stale-IP check. Then run `probe/clk/mkrev.sh A3|A1|A1U` (A for run 2) and
`de25/tools/build.sh --to compile Probe_CLK_<V>_DE25`, one at a time per worktree. For fits 5 and 6: branch
`de25-pll-probes` at `1d1677a`, `probe/clk/probe_clk_psx.patch`, `probe/clk/probe_clk.sdc`, then
`probe/clk/mkrev_psx.sh [U]` and `build.sh --to compile Probe_PLL_BA[U]_DE25`.

## 3. Every I2C bus and device

### 3.1 The buses

| bus | pins | bank, level | master | devices (7-bit address) | evidence |
|---|---|---|---|---|---|
| HPS `i2c1` | SCL N72, SDA L75 (HPS IO 37 and 36: `I2C1:SCL`, `I2C1:SDA` in GHRD's pin-mux string) | HPS, 1.8 V | Linux `i2c-designware` (`&i2c1`, the only HPS I2C enabled in our DTS) | LIS2DW12 accelerometer `0x19` (UM: "0x32H/0x33H", 8-bit); "I2C Slave (1.8V) In 1x4 header, ADDR=?" (UM fig. 3-13) | BOARD 2026-12-08: only `0x19` answers (SI §1) |
| `HDMI_I2C` | SCL BT1, SDA BW2 | 6F, 3.3-V LVCMOS | the shell's ADV7513 table walker (`sys/de25/de25_hdmi_out.sv`), lent to the probe master | ADV7513 main `0x39` (UM fig. 3-13: "0x72/0x73"), packet `0x38`, CEC `0x3C`, EDID `0x3F`, fixed map `0x3E`; AMC6821 fan controller `0x2E` (UM: "FAN_I2C", "0x5CH/0x5DH") | BOARD 2026-12-08 (SI §1, §11) |
| `CAM_I2C` | SCL BP2, SDA BP1 | 6F, 3.3-V LVCMOS | the probe's guarded master (probe v2) | **Si5332B `0x6A`**; whatever a MIPI module adds | BOARD 2026-12-08 (SI §1, §13) |
| U24's test pads `GND`, `SDA`, `SCL` | pads beside U24 | 3.3 V (INFERRED: the bus's pull-ups) | none on a stock board | the Si5332 | the same bus as `CAM_I2C` (INFERRED: one device, the expected address and identity; SI §1) |

UM fig. 3-13 (p.19, rendered) draws one "FPGA I2C Master (3.3V)" fanning out to `CAM_I2C` (MIPI module) and
`HDMI_I2C` (the HDMI chip, "ADV7531" in the figure, and the fan chip on a `FAN_I2C` branch), and the HPS master to
the accelerometer and the 1x4 header. **It does not draw the Si5332 at all**: that is why the chip was thought
unreachable (PIX 3.4, before SI). The two FPGA buses are on separate pins (UM table 3-7).

### 3.2 The control lines around them

| line | pin | what | evidence |
|---|---|---|---|
| `HPS_GSENSOR_I2C_EN` | P75: HPS IO 34, `GPIO1:IO10` in GHRD's pin-mux string (GHRD `golden_top.v:269`, `.hps_io_gpio34`); Altera's baseline names the same port `hps_gpio1_io5` | most likely the LIS2DW12's `CS` pin: "I²C/SPI mode selection", I2C enabled when high, internally pulled up (LIS2DW12 datasheet, Table 1 and note 1) | INFERRED: the manual leaves it out (UM table 3-25 lists only `INT`); the pull-up explains why `0x19` answers with the line untouched (BOARD). Our DTS does not describe it (Buildroot_MiSTer `docs/de25-dts-rationale.md`) |
| `HPS_GSENSOR_INT` | Y75: HPS IO 28, `GPIO1:IO4` | LIS2DW12 `INT1` | UM table 3-25, GHRD |
| `CAM_GPIO` | BR8, 6F, 3.3 V | the MIPI connector's GPIO (Terasic's demos drive it 1: camera enable) | UM table 3-18; DEMO `HDMI_TX:217`, `MIPI_RTL` |
| `FAN_ALERT_n` | DK32, 2A_T, 1.1 V | AMC6821 alert | GHRD qsf |

### 3.3 Unused controllers and the headers

- **HPS I2C controllers.** Agilex 5's HPS has five DesignWare I2C controllers, `i2c0`-`i2c4`, and two I3C,
  `i3c0`-`i3c1` (`socfpga_agilex5.dtsi`, U-Boot's upstream copy). GHRD's HPS IP sets `I2C1_PinMuxing` = `IO` and
  `I2C0`, `I2CEMAC0`-`I2CEMAC2`, `I3C0`, `I3C1` = `Unused`. No board pins carry them: the HPS IOs GHRD leaves `NONE`
  (32, 33, 35, 42-45) go nowhere the manual names (UNMEASURED: no schematic).
- **An HPS controller routed into the fabric** (the IP's `PinMuxing` choice other than `IO`) could reach `CAM_I2C`
  through FPGA pins and give Linux a native adapter for the Si5332 (INFERRED from the IP's parameters). It changes the
  HPS IO configuration, so the HPS IO hash, so the pairing with the boot image (PLL 1.1, 8), and it bypasses the RTL
  guard (SI §7). Rejected.
- **GPIO headers.** Neither 2x20 header has a dedicated I2C pair; every pin is a plain 3.3 V FPGA I/O (UM table
  3-12). AX's bridge wires the U24 pads to `GPIO_1[0]` (BV14, pin 1) and `GPIO_1[1]` (CG26, pin 2), both bank 6A,
  through 1 kΩ each. On a stock board the same chip is on `CAM_I2C` with no wire (SI §1).
- **The 1x4 header** on the HPS bus (UM fig. 3-13): 1.8 V, "ADDR=?". Its reference designator and pinout are not in
  the manual's text (UNMEASURED).
- **The 2x5 ADC header** carries eight FPGA GPIOs (UM §3.7.6); any two could be an I2C master's pins.

## 4. Every option for each clock need

### 4.1 The options

| id | option | what it is | shown |
|---|---|---|---|
| **I** | integer IOPLLs alone | 50 MHz × M ÷ (N × C), fixed per build (PLL 1, 2) | BOARD (NES, PSX, MemTest; 1080p60) |
| **P** | porch tricks | Htotal ±16 pixel times and Vtotal ±4 lines chosen jointly with the PLL (PIX 4.3) | COMPUTED (≤ 1.6 ppm for 13 rates; Retro25 "rest < 1 ppm", MEASURED theirs) |
| **R** | a reconfigurable HVIO `pll_pix` | `gui_en_hvio_reconf`, `core_avl_*` port, sequencer; arrangement B (`X1_Y3_N346`, a separate fixed upstream for the cascade) or C (a second PLL for HDMI) (PROBES) | COMPILE (E1; PROBES B, C); sequencer not built |
| **K** | cascade with a free upstream | arrangement B's `pll_up` at `IOPLL_X63_Y0_N0`, its own VCO (PROBES §4) | COMPILE (PSX clock set, +0.049 ppm) |
| **A** | Si5332 route A | trim V16 through ID1's inactive bank; `pll_pix` alone on V16, everything else on BF23 (SI §13.5) | chip side: the register plan BOARD, no trim yet; FPGA side: CLKPROBE (2.3) |
| **A1** | route A, N = 1 `pll_pix` | A with `pll_pix` counters that leave the phase detector off its floor, so V16 may move tens of percent (4.2) | COMPUTED |
| **B** | Si5332 route B | free ID1 (G0 to an unused HSDIV), move G1 to ID1, trim BF23/DJ35 downwards (SI §13.5) | INFERRED; two glitching writes |
| **H** | integer changes through HSDIV2-4 and `OMUX` | an unused HSDIV set while it drives nothing, then a crosspoint move: V16 to 2500/H MHz (H 8-255), once per power cycle; after that, HSDIV bank switches (glitch-free, RM Table 7.9 p.33) hop V16 among 2500/H values | INFERRED; glitches V16 once |
| **D** | DK39 as a second reference | 500/3 MHz from HSDIV0 into a bank-2A IO96B PLL, in a build without LPDDR4B | COMPUTED (below); reachability UNMEASURED |
| **V** | VRR in the fabric | the scaler ends each output frame when the core does (PIX 5.8) | fabric present; no packet; UNMEASURED on a screen |
| **S** | frame-length servo | `vsync_adjust=2` by stretching one frame now and then (PIX 5.8 route 1) | an idea |
| **X** | external hardware | AX's bridge (U24 pads to a header), a USB-I2C adapter, a future board revision | AX's bridge BOARD theirs (identity reads); no Rev C is published (PIX 3.4: Terasic's revision document lists only a memory-speed change A→B) |

### 4.2 Route A's counter catch, and A1 (COMPUTED; A1's counters COMPILE)

- **148.5 MHz from 50 MHz has one form.** VCO = 148.5 × C must be 600-3200 MHz, so C 5..21; 50 × M ÷ N = VCO needs
  M/N = 2.97 C. Only C = 20 gives a VCO (2970 MHz) with M ≤ 320 and N ≤ 5, as M 297, N 5 (297/5 is irreducible).
  That is `pll_pix` today (PLL 3).
- **N 5 puts the phase detector at 50 ÷ 5 = 10.000 MHz**, the floor (fINPFD ≥ 10 MHz, PIX 6.1). A route-A trim of
  −2000 ppm gives 9.98 MHz: out of spec. So with today's counters route A may trim upwards only, and SI §10.2's
  "−2900 ppm to a PlayStation" from a fixed 148.5 MHz `pll_pix` is out of spec as written.
- **A1, the fix.** Give `pll_pix` N = 1 and move V16's nominal instead: V16 = 49.5 MHz, M 60, N 1, C 20: VCO 2970,
  148.5 MHz, phase detector 49.5 MHz. ID1 makes 49.5 MHz exactly: D = 2500/49.5 = 5000/99 = 50 + 50/99, so `INTG`
  6464, `RES` 64, `DEN` 99 (SI §4.1's encoding; with SI §13.6's fixed `DEN` 32767, `RES` 21183 and an error of
  0.002 ppm).
- **A1's range.** With M 60, N 1, C 20 fixed: f_pix = 3 × V16. The VCO (60 × V16) must stay in 600-3200 MHz, so V16
  10.0-53.3 MHz and **f_pix 30-160 MHz**, continuous. The chip allows ID1 5-250 MHz and LVCMOS 5-170 MHz (DS p.1); the
  HVIO clock input ≤ 156.25 MHz (PIX 6.1). A second fixed output from the same VCO covers the rest (the table
  below); the two behind `de25_clkmux` (PLL 2.3) need no IOPLL reconfiguration, if the site gives four outputs to
  the fabric (two rates × data and `HDMI_TX_CLK`; UNMEASURED at `X106_Y53_N346` and `X1_Y3_N346`: PIX 6.1 lists 2
  outputs for HVIO fabric-feeding PLLs in banks 6E-6H). Quartus accepted M 60, N 1, C 20 from 49.5 MHz at both
  sites (fits 4 and 7, 2.3): phase detector 49.5 MHz, VCO 2970 MHz, both in range.
- **Every standard mode, one fixed `pll_pix`** (`probe/clk/a1_modes.py`; Main's `vmodes[]` and `tvmodes[]` in
  `video.cpp`, plus the ÷1.001 rates). One VCO, 60 × V16, with outputs ×3 (C 20, 30-160 MHz), ×1 (C 60, 10-53.3
  MHz) and, only for the two modes above 160 MHz, ×4 (C 15, 40-213 MHz). Each mode takes the output that puts V16
  highest (the highest phase-detector rate). "Trim room" is how far V16 may move from there, to 10 or 53.333 MHz:

| mode | f_pix MHz | output | V16 MHz | V16 vs 50 MHz | trim room to 10 / 53.333 MHz | ID1 D |
|---|---|---|---|---|---|---|
| 0 1280x720@60, 7 @50 | 74.2500 | x3 (C 20) | 24.750000 | -50.50 % | -59.6 / +115.5 % | 101.0101 |
| 0 1280x720@59.94 | 74.1758 | x3 (C 20) | 24.725275 | -50.55 % | -59.6 / +115.7 % | 101.1111 |
| 1 1024x768@60 | 65.0000 | x3 (C 20) | 21.666667 | -56.67 % | -53.8 / +146.2 % | 115.3846 |
| 2 720x480@60, 3 720x576@50 | 27.0000 | x1 (C 60) | 27.000000 | -46.00 % | -63.0 / +97.5 % | 92.5926 |
| 2 720x480@59.94 | 26.9730 | x1 (C 60) | 26.973027 | -46.05 % | -62.9 / +97.7 % | 92.6852 |
| 4 1280x1024@60 | 108.0000 | x3 (C 20) | 36.000000 | -28.00 % | -72.2 / +48.1 % | 69.4444 |
| 5 800x600@60 | 40.0000 | x1 (C 60) | 40.000000 | -20.00 % | -75.0 / +33.3 % | 62.5000 |
| 6 640x480@59.94, tv 31K | 25.1750 | x1 (C 60) | 25.175000 | -49.65 % | -60.3 / +111.9 % | 99.3049 |
| 640x480@60 | 25.2000 | x1 (C 60) | 25.200000 | -49.60 % | -60.3 / +111.6 % | 99.2063 |
| 8 1920x1080@60, 9 @50 | 148.5000 | x3 (C 20) | 49.500000 | -1.00 % | -79.8 / +7.7 % | 50.5051 |
| 8 1920x1080@59.94 | 148.3516 | x3 (C 20) | 49.450549 | -1.10 % | -79.8 / +7.9 % | 50.5556 |
| 10 1366x768@60 | 85.5000 | x3 (C 20) | 28.500000 | -43.00 % | -64.9 / +87.1 % | 87.7193 |
| 11 1024x600@60 | 48.9600 | x1 (C 60) | 48.960000 | -2.08 % | -79.6 / +8.9 % | 51.0621 |
| 12 1920x1440@60 | 185.2030 | x4 (C 15) | 46.300750 | -7.40 % | -78.4 / +15.2 % | 53.9948 |
| 13 2048x1536@60 | 209.3180 | x4 (C 15) | 52.329500 | +4.66 % | -80.9 / +1.9 % | 47.7742 |
| 14 2560x1440@60 (pr) | 120.7500 | x3 (C 20) | 40.250000 | -19.50 % | -75.2 / +32.5 % | 62.1118 |
| tv 15K NTSC/PAL | 12.5870 | x1 (C 60) | 12.587000 | -74.83 % | -20.6 / +323.7 % | 198.6176 |

- **×3 alone covers 10 of the 17 rows** (30-160 MHz; 40 and 48.96 MHz too, listed on ×1 for a higher V16).
  **×1 (C 60) is the second fixed setting**: 480p, 576p, 640×480 and the 15 kHz modes, and 10-53.3 MHz in general. ×3 and ×1 together cover 10-160 MHz with no gap,
  from one VCO, through `de25_clkmux`.
- **1920×1440 and 2048×1536 (185.2, 209.3 MHz) need ×4 (C 15)**, a third output. They are past the ADV7513's
  165 MHz (UM §3.7.3) anyway; 2048×1536 sits 1.9 % under the VCO ceiling.
- **V16 runs at 12.6-52.3 MHz across these modes, up to 75 % below 50 MHz.** R3 (a core expecting 50 MHz) and R4
  (OUT0B's unknown load) weigh far more than at ±2000 ppm. ID1's divider stays in range: D 47.8-198.6 (10-255).
- **What it reaches** at 1080p timing (f_pix = 148.5 × r ÷ 60, V16 = f_pix ÷ 3): 59.94 Hz −999 ppm; a PlayStation's
  59.826 Hz −2900 ppm; Neo Geo's 59.1856 Hz −13573 ppm (V16 48.83 MHz); an NES's 60.0988 Hz +1647 ppm. All inside
  A1's range with standard timings, no porch trick.
- **Its cost.** V16 rests at 49.5 MHz while a route-A core runs, so a core that expects 50 MHz must never run on it
  (section 6, R3). The guard's window (SI §13.6) becomes a frequency range, not ±2000 ppm; it stays harmless to the
  board, because in route A V16 feeds `pll_pix` and nothing else (COMPILE: CLKPROBE fits 4, 7). The fits
  constrain V16 at its 49.5 MHz nominal. A build that trims upwards must constrain it at the top of the range it
  uses (53.333 MHz is 160 MHz on the ×3 output), which no fit has timed yet. Large steps are taken with `pll_pix` in reset (a mode change blanks anyway);
  whether an IOPLL follows a large glitch-free step without losing lock is UNMEASURED (SI §5.4).

### 4.3 Per need

Each cell: what it gives, what it costs, and its tag. "–" means the option does not apply.

**HDMI pixel clock per video mode** (Main's `video_mode`, PIX 1.3):

| option | gives | costs | shown |
|---|---|---|---|
| I (today) | 148.5 MHz only: 1080p60 and 1080p50 right; other timings run at the wrong rate (720p60 timing gives 120 Hz) | nothing | BOARD (1080p60) |
| R | 52,240 reachable frequencies 10-220 MHz; standard modes exact except ÷1.001 rates (−126 ppm) (PIX 4.1) | sequencer, `0x20` re-decode, Main's integer solver, per-frequency TX phase (PIX 5.3-5.7); the one reconfigurable HVIO PLL | COMPILE |
| A1 | any pixel clock 30-160 MHz (10-160 with a ×1 second output, 4.2) to 0.005 ppm; ÷1.001 rates exact | the pin swap (2.3); the guard and host trim path; V16 off nominal while it runs | COMPUTED; counters and swap COMPILE (CLKPROBE fits 4, 7) |
| A (N 5) | 148.5 MHz up to +2000 ppm | pin swap | COMPUTED |
| A1 + R | both: R picks the range, A1 the fine value | both costs | COMPUTED |
| B, H | – (B trims down only, H is 2 % steps) | | |

**`vsync_adjust=1`** (rate match; PIX 1.4):

| option | gives | costs | shown |
|---|---|---|---|
| I + P | nothing: the fixed 148.5 MHz cannot move | | |
| R + P | ≤ 1.6 ppm (worst of 13 rates), typically 0.3 ppm: a slip every 2.3 h at worst (PIX 4.3-4.4) | odd Htotal/Vtotal some screens may refuse (PIX 6.4) | COMPUTED; Retro25 MEASURED theirs |
| A (N 5) + P | 1080p60 and 1080p50 families within +2000 ppm, plus ±16 px/±4 lines | upward only (4.2) | COMPUTED |
| A1 | 0.005 ppm with standard timings; the 0.6 ppm frame-counter floor dominates (PIX 4.4) | as A1 above | COMPUTED |
| V | no slips inside the screen's range, 1 frame of lag, up to 60.16 Hz at 148.5 MHz | VRR screen; the packet window (PLANNED) | fabric present; UNMEASURED |
| B | as A1 but downwards from 50 MHz only, 0.024 ppm steps | two glitching writes; a design centred below 50 MHz | INFERRED |

**`vsync_adjust=2`** (rate match plus continuous phase hold, one buffer; PIX 1.4, 5.8):

| option | gives | costs | shown |
|---|---|---|---|
| R | nothing beyond `=1`: every retune resets and recalibrates the IOPLL (PIX 3.2) | | |
| S (+ R + P) | phase held by ± a line now and then (one line = 889 ppm of a frame; every ~7.4 s at 2 ppm) | screens may lose sync on uneven frames (UNMEASURED); scaler work | an idea |
| A1 (or A) | **the DE10's method**: a loop like `pll_hdmi_adj` writing `TRIM`, 0.0048 ppm steps, one update per frame at ≥ 100 kHz I2C (SI §5.3) | the pin swap; the I2C trim path; IOPLL tracking of small steps (INFERRED safe, SI §5.4) | COMPUTED |
| A + fixed `pll_pix` + P for the range | `=2` within ±2000 ppm of 1080p60/50 with porches for the rest | upward only with N 5 (4.2); use A1 | COMPUTED |
| B | as A1, downwards only | as B | INFERRED |
| V | not `=2`: whole frames (PIX 5.8) | | |

**VRR** (PIX 1.5-1.6, 5.8):

| option | gives | costs | shown |
|---|---|---|---|
| V at 148.5 MHz | floor the screen's, ceiling 148.5 MHz ÷ (2200 × 1122) = 60.16 Hz | packet window to tell the screen (PLANNED); Main computes the stretch from 148.5 MHz | fabric present |
| V + A1 or R | ceiling raised with the pixel clock: 160 MHz ÷ (2200 × 1122) = 64.8 Hz (A1's VCO limit); 165 MHz (the ADV7513's limit, UM §3.7.3) 66.8 Hz | as A1 or R | COMPUTED |

**Core clocks** (PLL 2-3):

| option | gives | costs | shown |
|---|---|---|---|
| I (`core_mhz`) | exact where 50 × M ÷ (N C) exists (NES); PSX −432 ppm | nothing | BOARD |
| cascade from a fixed `pll_pix` (`core_casc`) | PSX −11.2 ppm | the one cascade; ties the core to `pll_pix` (PLL caveat 2) | BOARD (PSX, MemTest) |
| K (arrangement B) | PSX +0.049 ppm (+0.019 at a 10.1 MHz phase detector) | the upstream site `X63_Y0_N0`; PSX regenerates and re-checks its SDRAM phase (PROBES §5) | COMPILE |
| A' (route A's MultiSynth used for a core pin instead) | exact: the pin is set so that an integer PLL lands on the target (PSX: V16 +432 ppm with today's 195/4/72) | no pixel trim in that build; V16 off nominal (R3) | COMPUTED |
| D (DK39) | PSX +91 ppm from 500/3 MHz (`pll-search.py --ref 166.6666666667`), worse than K; useful only if a target happens to fit | no LPDDR4B; reachability UNMEASURED | COMPUTED |
| H | 2500/H MHz references: coarse, glitch once | | INFERRED |

**PAL/NTSC switching** (a core's second rate; PLL 2.3, 5.1):

| option | gives | costs | shown |
|---|---|---|---|
| `vid` + `vid_alt` + `de25_clkmux` | two fixed rates, glitch-free switch (PSX PAL +32 ppm) | two HVIO sites; a third rate impossible | BOARD (PSX) |
| R for a core PLL | any rate, by IOPLL reconfiguration | only one HVIO IOPLL reconfigurable at a time (UG 813671 §6.2.1; Retro25 lost writes with two, PIX 5.10): free only if `pll_pix` no longer needs it, which A1 gives | INFERRED |
| A' on a core pin | a glitch-free switch of the core's whole reference (NES 85.909 → 85.125 MHz is −0.92 %, inside ID1's range) | the one MultiSynth; no pixel trim | INFERRED |
| run PAL on the NTSC clock | 0.92 % fast NES PAL (PLL 5.1) | wrong speed | built, UNMEASURED |

**Audio 48 kHz** (PLL 5.3):

| option | gives | costs | shown |
|---|---|---|---|
| I (`pll_audio`, 58/1/118) | 24.576271 MHz, +11.0 ppm: 48,000.53 Hz | nothing | BOARD (sound) |
| D | 24.575978 MHz, −0.90 ppm (142/9/107 from 500/3 MHz) | no LPDDR4B; reachability UNMEASURED | COMPUTED |
| A or K | – (no reason to spend the trim or the cascade on 11 ppm) | | |

The ADV7513 derives its N/CTS against the pixel clock (its own concern); a +11 ppm I2S rate is far below any
audible or buffer effect (PLL 5.3). Keep I.

**SDRAM clock phase** (PLL 5.4):

| option | gives | costs | shown |
|---|---|---|---|
| a static `@Pps` per core, found by a board sweep | works: NES 208°, PSX and MemTest 180° | one build per phase | BOARD |
| R on an HVIO core PLL | a phase sweep at run time (C presets, PIX 6.2) | the one reconfigurable HVIO PLL (free with A1); the core PLL leaves `X63_Y0_N91`; an HVIO output to the SDRAM pins is UNMEASURED | INFERRED |
| IO96B reconfiguration through the EMIF calibration IP | as above at `N91` | the calibration IP (PIX 3.5) | INFERRED |
| the Si5332's `OUTx_SKEW` | – : READY-only (RM Table 13.1), and the SDRAM clock is a PLL output, not a chip output | | |

**Combinations worth naming:**

- **A + fixed `pll_pix` + P** (the request's example): with N 5 the trim is upward only, so P must cover the
  downward side: fine for 1080p60 cores slower than 60 Hz only through porches (≤ 4 lines = 0.36 %), and `=2`'s loop
  then runs inside +2000 ppm. With A1's N 1 the porches are not needed at all.
- **A1 + R**: R chooses a range class at a mode change (C), A1 trims inside it. Gives the DE10's full behaviour.
- **A1 + K**: the pixel clock on V16 and a free-VCO cascade on BF23: exact pixel and exact core at once, no conflict
  (the core no longer follows `pll_pix`; PLL caveat 2 gone). Sites as arrangement B.
- **I + V**: the best setup with no new hardware path today (PIX 5.8).

## 5. Recommendation matrix

| need | recommended | fallback | still to verify |
|---|---|---|---|
| pixel clock per mode | **A1**: V16 nominal 49.5 MHz, `pll_pix` M 60 N 1 C 20 on V16 alone, **ungated at `X106_Y53_N346`** (V16's own HVIO IOPLL; fits 6 and 7), TX phase 5513 ps there; a ×1 (C 60) second output for 10-30 MHz modes; trim per mode | R (arrangement B) with Main's integer solver | a fit at V16's range top (160 MHz); the first ID1 flip (SI §9 step 3-4); a V16-vs-BF23 counter; IOPLL lock across steps of 1, 100, 1000 ppm and a 10 % step with `pll_pix` in reset; HDMI_TX_CLK phase across 30-160 MHz (PIX 5.7) |
| `vsync_adjust=1` | **A1** | R + P | as above; slips counted over hours (PIX 5.11 item 4) |
| `vsync_adjust=2` | **A1** with a `pll_hdmi_adj`-style loop | S as an experiment value; else behave as `=1` and say so (PIX 5.8) | loop stability with I2C latency; frame-counter floor 0.6 ppm |
| VRR | **V** (fabric) with the packet window; A1 raises the ceiling | V at 148.5 MHz | `vrr_mode=4` on a screen; the packet window |
| core clocks | **I**; **K** where a core needs < 100 ppm (PSX) | `core_casc` from a fixed `pll_pix` (today, −11.2 ppm) | K on a board: cascade lock from a non-`pll_pix` upstream; PSX SDRAM at the new VCO (PROBES §6) |
| PAL/NTSC switching | **`vid` + `vid_alt` + clkmux** | R for a core PLL once A1 frees the reconfiguration | – (BOARD); for R: a core PLL retune while `pll_pix` runs |
| audio 48 kHz | **I** (+11 ppm) | D where LPDDR4B is absent | nothing |
| SDRAM phase | **static `@Pps` per core**, board sweep | R on an HVIO core PLL for a bench sweep | the window edges (PLL 7) |

Ranked overall, for the pixel-clock wave: **A1** (one MultiSynth, no IOPLL reconfiguration, the DE10's behaviour),
then **R** (no chip writes; arrangement B), then **A** with N 5 (upward only), then **B** (glitches, downward only),
then **H** (coarse, glitches). A1 and R are not exclusive; R is the safe path while the chip-write path is proven.

## 6. Risk register

| id | risk | impact | likelihood | mitigation |
|---|---|---|---|---|
| R1 | a write to `USYS_CTRL`, `UDRV_OE_ENA`, the PLL, input, crystal or an OE/mode/R register | every output stops or moves: HPS hang, LPDDR4 corruption, USB/Ethernet/JTAG loss | low with the guard | the RTL guard and whitelist (SI §7, §13.6): one data byte per write, identity and plan latches, refusal before START, sticky violation; host never gets raw I2C |
| R2 | an undocumented register (class N) holds NVM or test state | unknown, possibly persistent | low | class N blocked outright (SI §6); the RM documents no I2C NVM burn; NVM needs the CBPro field programmer (DS §3.10) |
| R3 | **a trimmed or off-nominal V16 outlives its core** (a crash, a warm reboot, a core load by a host that does not restore) | the next core, built for 50 MHz on V16 (every framework core today, Terasic's demos, other ports), runs off frequency: ±0.2 % for route A, −1 % for A1's 49.5 MHz | medium | registers are volatile only at power-down (DS §3.10), and the host Main's `TICKS` check exists to tell a 50 MHz image from a 100 MHz one (DE25.md, the release steps; de25/README.md §7), so neither catches it. The host Main restores ID1 to 50.000 MHz before every core load and at shutdown; a route-A core's guard writes its own nominal at reset; the host's `TICKS` check is tightened to ppm against the HPS clock (PLL 7) |
| R4 | **OUT0B drives an undocumented load** | that load moves with every V16 trim | low (no net drawn, no 50 MHz consumer missing from fig. 3-12) | keep trims inside ±2000 ppm until a look at the PCB (or a scope on any via near U24 pin 13) shows OUT0B unconnected; A1's 49.5 MHz rest waits for that |
| R5 | a MIPI camera module on `CAM_I2C` | a device at `0x6A` collides; a module's own pull-ups or a stuck SDA block the bus | low: common Raspberry Pi sensors sit at `0x10`, `0x1A`, `0x36`, with EEPROMs at `0x50` (INFERRED, not checked against a module) | the identity latch (seven registers, SI §7.1) refuses writes to anything else at `0x6A`; bus recovery and the clock-stretch timeout (probe README); a core that trims does not also drive a camera |
| R6 | AX's bridge (or a USB-I2C adapter) fitted on the same bus | two masters on one bus; writes the guard never sees | low on owners' boards; certain on AX's | detect a second master (arbitration loss, unexpected bus activity) and stop; document that a board with the bridge must not run a trimming core with the adapter active |
| R7 | an `OMUX` write (route B, H) glitches V16 or BF23 | the shell, the bridges and every PLL on that pin see a runt; possible bridge hang | certain if used | route B/H only with every consumer in reset and the I2C master on the other pin (SI §13.5); prefer A/A1, which never writes `OMUX` |
| R8 | the HVIO `pll_pix` loses lock on a step | picture drops | low for ppm steps (SI §5.4), unknown for % steps | per-flip step limit (SI §13.6); large steps with `pll_pix` in reset; read `locked` (PLL caveat 6) |
| R9 | a universal input pin owns ID1's frequency select (FS) | the bank flip is inert | unknown | SI §9 step 3: identical banks, then a flip, harmless either way (SI §13.7 item 1) |
| R10 | `pll_pix` at 297/5 below 50 MHz | phase detector below its 10 MHz floor: out of spec, maybe lock loss | certain with downward trims | A1's N = 1 counters (4.2) |
| R11 | the pin swap runs out of clock gates a pad can reach | no fit: shown with a test gate on DJ35 (run 2) and with a gated V16 beside PSX's `de25_clkmux` (fit 5) | settled (COMPILE) | feed `pll_pix` ungated at `IOPLL_X106_Y53_N346` (fits 6, 7: no V16 gate, PSX + LPDDR4B fit); never gate DJ35 in a route-A build; keep the swap behind a macro until a board run |
| R12 | a PLL of ours in bank 3A, or unassigned | HPS IO hash change: the image no longer pairs with the boot image | known | every PLL pinned (PLL 1.1, caveat 8); D (DK39) stays in bank 2A |
| R13 | DJ35 is a 3.3 V CMOS driver into a 1.1 V pin through an unknown network | DJ35's levels or the attenuator out of spec | low (Terasic's demos use it) | do not use DJ35 for anything that needs it beyond Terasic's use; keep BF23 as route A's shell pin |

## 7. Open items

1. U24's marking: OPN, GM2/GM3 (SI §12).
2. OUT0B and OUT3B: connected or not (R4).
3. CLKIN_2/3 and INPUT1-3: where they go, what the NVM assigns them.
4. The first ID1 flip and a V16-vs-BF23 counter (SI §9 steps 3-4); the probe core has no counter yet.
5. ~~The swap's third fit~~: done (2.3, fits 3-7). Route A fits and meets timing with `pll_pix` ungated at
   `X106_Y53_N346`, PSX + LPDDR4B included (TX phase aside in fit 6). Still open: a fit with V16 constrained at
   53.333 MHz (160 MHz pixel paths), A1's counters in the PSX arrangement (INFERRED from fit 7), then on the board:
   lock from an ungated pad, picture, the 49.5 MHz reference, and large steps.
6. Outputs to the fabric from `pll_pix`'s site (A1's two-rate variant: ×3 and ×1, each with an `HDMI_TX_CLK`, so
   four outputs; ×4 for the two modes past 165 MHz would be a fifth). One fit with those outputs settles it.
7. DK39 as a fabric PLL reference without LPDDR4B (option D).
8. The HPS 1x4 header's location and pinout; what `HPS_GSENSOR_I2C_EN` really drives.
9. The crystal's own ppm, common to every clock (PLL 7, SI §13.7 item 7).

## Sources

- This branch: SI, PLL, PIX (`docs/`); `de25/de25_pins.tcl`, `de25/de25_top.sv`, `sys/de25/sys_top_de25.sv`,
  `probe/i2c/README.md`; CLKPROBE: `probe/clk/` (`mkrev.sh`, which writes `Probe_CLK_<V>_DE25.qsf`,
  `probe_clk_pins.tcl` and `pix_counters`; `probe_clk.sdc`; `probe_clk.patch`, the `PROBE_CLK_*` hooks;
  `mkrev_psx.sh` and `probe_clk_psx.patch` for branch `de25-pll-probes`; `a1_modes.py`, 4.2's mode table).
- Fit reports: `output_files/Template_DE25.fit.rpt` (this branch, 2026-12-08); `Probe_PLL_B_DE25.fit.rpt` and the
  census log, kept with the bench notes (`pll-probe/`); the `Probe_CLK_*` and `Probe_PLL_BA*` build logs, fit
  reports and timing summaries of runs 1-7, kept with the bench notes (`clk-probe/`).
- Branch `de25-pll-probes`, `docs/DE25-PLL-PROBES.md` (PROBES).
- Terasic DE25-Nano rev B resource package v1.0.0: the user manual (figs. 3-12, 3-13, 3-30; tables 3-6, 3-7, 3-12,
  3-13, 3-18, 3-25), GHRD and the FPGA demonstrations, the data sheets of the LIS2DW12, AMC6821, ADV7513, USB3320,
  KSZ9031 and Si5332.
- Skyworks Si5332 data sheet and reference manual (as SI).
- U-Boot's upstream `socfpga_agilex5.dtsi`; Buildroot_MiSTer `board/mister/de25nano/socfpga_agilex5_de25nano.dts` and
  `docs/de25-dts-rationale.md`.
- AX: ahmadexp/MiSTer-DE25-Nano `mister-de25/SI5332B.md`.
