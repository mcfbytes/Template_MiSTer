# The DE25-Nano pin scan: where do OUT0B and OUT3B go?

The Si5332 runs OUT0 and OUT3 in dual-CMOS mode, so OUT0B (50 MHz, V16's twin) and OUT3B (125 MHz) toggle, and the
board manual draws no net on either (`docs/DE25-CLOCKS-INVENTORY.md` §1, `docs/DE25-SI5332.md` §13.2-13.3). This
probe core sets 98 FPGA pins as plain inputs, counts the edges on each over a gate timed by BF23 (`CLOCK2_50`), and
lets Linux read the counts. A pin that counts 50.000 or 125.000 MHz is where an undrawn output lands.

Branch `de25-pin-scan` is the Template core with `MISTER_DE25_PIN_SCAN=98` in `Template_DE25.qsf`, and the I2C probe
macros commented out. Without the macro the RTL is the framework's. The board steps are in the staged RUN.md.

## Which pins

### The strict list is empty

The first brief excluded every pin in Terasic's pin list (`Demonstration/SoC_FPGA/GHRD/golden_top.qsf`, rev B
resource package v1.0.0), every framework pin, the LPDDR4 IO96B banks (2A and 3A) and the HPS, SDM, configuration
and JTAG pins. `candidates.py` applies those rules to a Quartus pin report of the package: Terasic's own
`FPGA/HDMI_TX/output_files/golden_top.pin` (Quartus 25.1) by default. Our v2 build's `Template_DE25.pin` (26.3) gives
the same table. Both list 795 pins (A5EB013BB23B):

| class | pins |
|---|---|
| power, ground, NC, DNU and other bankless pins | 339 |
| bank supply pins (`VCCIO_*`) | 24 |
| in golden_top's list, HVIO banks 6A-6H and bank 2A (149 of them the framework uses too) | 295 |
| HPS-dedicated I/O (bank HPS; 41 of them in golden_top) | 48 |
| SDM, configuration and JTAG (bank SDM) | 33 |
| bank 3A (LPDDR4A, the HPS EMIF), not in golden_top: 26 in 3A_T, 13 in 3A_B | 39 |
| bank 2A (LPDDR4B), not in golden_top: 4 in 2A_T, 13 in 2A_B | 17 |
| **candidates** | **0** |

Every HVIO pin is in golden_top's list: 6A 20/20, 6B 20/20, 6C 20/20, 6D 19/19, 6E 20/20, 6F 20/20, 6G 20/20,
6H 20/20 (golden_top pins over user pins).

### The scan list (relaxed by the owner, 2026-12-09)

The golden_top rule was meant to keep out pins in use, not every documented pin. The scan list
(`candidates.py --scan`, written to `pinscan_pins.tcl` and `pinscan_names.txt`) is 98 pins, in this channel order:

| channels | class | pins | bank, VCCIO, standard |
|---|---|---|---|
| 0-1 | `control` | `BF23` (`CLOCK2_50`, OUT1) and `DJ35` (`CLOCK0_50`, OUT1B): known 50 MHz; BF23 also times the gate | 6E 3.3 V LVCMOS; 2A_T `1.1-V` |
| 2-17 | `spare-2A` | bank 2A's pins that Terasic does not name: 2A_B `DD39 DF42 DF59 DN41 DN43 DN50 DN53 DN63 DP43 DP45 DP50 DP55`, 2A_T `DD32 DF12 DN28 DP13` | 1.1 V, `1.1-V` |
| 18-25 | `named-unused` | `FAN_ALERT_n` (DK32), `CAM_GPIO` (BR8), `FPGA_UART_RX` (BR19), `FPGA_UART_TX` (CJ1), `ADC_CS_n` (CE19), `ADC_SCK` (CH6), `ADC_SDI` (CR8), `ADC_SDO` (CH19) | FAN_ALERT_n 2A_T `1.1-V`; the rest 3.3 V LVCMOS |
| 26-61 | `gpio-header` | `GPIO0_D[0..35]` | 6C/6D, 3.3 V LVCMOS |
| 62-97 | `gpio-header` | `GPIO1_D[0..35]` | 6A/6B, 3.3 V LVCMOS |
| 98 | internal | V16 itself (`clk_lw`), counted per gate: V16 against BF23 | |

Each pin's standard is Terasic's for that pin, or for the other pins of its bank (the spare 2A pins). The script
asserts that the standard matches the bank's VCCIO in the pin report.

**Left out:**

- `DJ39`: `LPDDR4B_REFCLK_n`, driven by OUT7B.
- The MIPI D-PHY pins `CAM_CLK_p/n` (DP33, DN30) and `CAM_D_p/n[0..1]` (DP36, DN33, DP38, DN38): D-PHY receiver pins,
  and outside the owner's list. `CAM_RZQ1` (DD35): the D-PHY calibration resistor, not a signal.
- Every pin the framework assigns (`de25/de25_pins.tcl`, including `CAM_I2C_SCL/SDA` and the HDMI, SDRAM, key, switch
  and LED pins), the LPDDR4A/B pins, bank 3A, and the HPS and SDM pins.

### What a hit would mean

| hit on | what it implies |
|---|---|
| `spare-2A`, 50.000 MHz tracking V16 | OUT0B is wired to an FPGA pin Terasic never documented; route A's trim then moves a second fabric clock. It needs a location assignment before any core may use that pin as an output (it would fight the Si5332) |
| `spare-2A`, 125.000 MHz | OUT3B reaches the fabric: a second fixed clock (HSDIV1, the same VCO), at 1.1 V |
| `named-unused` | a Terasic net carries a clock the manual does not say. The pin list is wrong for that net, or the net is shared (a resistor option). Any core driving that pin as an output would contend with the Si5332 |
| `gpio-header`, 50 or 125 MHz | a Si5332 output reaches a header pin. That is a board hazard: anything plugged into that header pin sees the clock, and a core that drives the pin fights it |
| `control` | expected: BF23 counts exactly 2^20 per gate by construction; DJ35 must read 50.000000 MHz, 0 ppm against BF23 (same driver) |
| V16 (channel 98) | expected 50.000 MHz, its ppm against BF23 is the route-A trim (0 when untrimmed) |
| nothing but the controls | OUT0B and OUT3B do not reach any of the 98 pins: they go to a test point, an HPS or D-PHY pin, or nowhere |
| a pin at another frequency | some other clock source on the board reaches that pin; reported as `clock` with its MHz |
| `UNSTABLE` | the counts of three gates differ by more than 2: a floating pin chattering, or a slow signal; not a Si5332 output |

To tell OUT0B from a plain 50 MHz: OUT0B moves with V16's trim; BF23, DJ35 and anything on HSDIV1 do not. See the
staged RUN.md section 5 (`pinscan.sh watch` after a v3 trim).

## The electrical rule

Each pin is input-only: no output enable exists in the RTL (the port is `input`), and `pinscan_pins.tcl` sets
`INPUT_TERMINATION OFF`, `WEAK_PULL_UP_RESISTOR OFF`, `ENABLE_BUS_HOLD_CIRCUITRY OFF` and `GLOBAL_SIGNAL OFF` on
each. A framework fit leaves every one of these pins as `RESERVED_INPUT_WITHOUT_WEAK_PULLUP` (the v2 tree's last fit:
97 of the 98; BF23 there is the v3 probe's input). So the core changes only what the fabric does with them, not
their electrical state. The fit report's I/O table confirms the
settings (section "The build").

## The method

`sys/de25/de25_pin_scan.sv`, on `clk_lw` (V16):

1. **A prescaler per pin.** Each pin clocks its own 4-bit counter (`de25_pin_scan_div`) on local routing. Its MSB is
   pin/16, so a 125 MHz pin gives 7.8 MHz and the synchroniser can follow up to 400 MHz in principle.
2. **Synchronised.** Each MSB passes three flops in `clk_lw`, then a rising-edge detect.
3. **The gate.** It ends on the 2^20th rising edge of BF23's MSB, so it is 2^24 BF23 cycles (0.3355 s at 50 MHz). It
   is derived from BF23 without making BF23 a global clock. The ±1 `clk_lw` cycle of synchroniser jitter is 0.06 ppm
   of the gate. If BF23 does not toggle, a gate ends after 2^26 V16 cycles and STATUS flags it.
4. **The counts.** At each gate's end, every channel's count moves into a three-gate history, newest first. Channel 98
   counts `clk_lw` cycles, so V16 against BF23 comes out at 0.06 ppm resolution.
5. **The frequency.** f = count × 16 × 50 MHz / 2^24 for a pin, count × 50 MHz / 2^24 for V16. That is the pin
   against BF23, and BF23 is taken as 50 MHz. The one-count quantisation is ±10^6/count ppm: ±0.95 ppm at 50 MHz,
   ±0.38 ppm at 125 MHz. All the board's clocks share one crystal, so the ratios are exact and only the absolute scale
   carries the crystal's error.

**Timing.** `probe/pinscan/pinscan.sdc` creates a 200 MHz clock on each pin (the prescaler is timed at that rate)
and false-paths every path from and to those clocks. The only crossing is the MSB into the synchroniser.

### The LW words

64 words at LW `0x1_2100` (CPU `0x2001_2100`), where the I2C probe's were, in the scan-out page. The framework's
scan-out registers (`0x1_2000`-`0x1_203F`) are unchanged. Every word is on `clk_lw`.

| word (byte) | name | contents |
|---|---|---|
| 0 (`0x00`) | MAGIC | `0x5053434E` ("PSCN") |
| 1 (`0x04`) | INFO | 31:24 version (1), 23:16 channels (99, V16 the last), 15:8 the gate's channel (0), 7:0 the gate as log2 of BF23 cycles (24) |
| 2 (`0x08`) | SEQ | gates completed since the release |
| 3 (`0x0C`) | STATUS | bit 0 the last gate ended on the timeout (BF23 silent), bit 1 a gate has |
| 4 (`0x10`) | SEL (rw) | the channel the next three words show (6:0; out of range reads channel 0) |
| 5, 6, 7 (`0x14`-`0x1C`) | COUNT0-2 | SEL's count in the newest gate, the one before, the one before that |
| 8 (`0x20`) | SEQ | again: read 2, then 4-7, then 8; if the two differ, a gate ended in between, so read again |
| 9 (`0x24`) | TMO | the timeout, as log2 of V16 cycles (26) |

By hand: `devmem 0x20012110 32 5` (channel 5), then `devmem 0x20012114`.

## The host tool

`pinscan.sh` (busybox sh, devmem, awk; root on the board) checks fpga0 `operating`, `SHELL_MAGIC`, the release bit
and MAGIC `PSCN` version 1. It waits for SEQ 4, so the three gates read are full ones. It reads each channel with
the SEQ check. `pinscan_names.txt` beside it names the channels. Outputs go to `/media/fat/i2cprobe/` (`/root` is
read-only).

- `status`: the gate, SEQ and the timeout bits.
- `scan [file]`: one table with channel, pin, bank, class, signal, the three counts, MHz, ±ppm and a verdict.
  Verdicts: `quiet` (no edges), `UNSTABLE (spread n)` (three gates differ by more than 2), `clock`, `HIT ~50.000` or
  `HIT ~125.000` (stable and within 1000 ppm, `PS_TOL_PPM`), each with its ppm from nominal. The default file is
  `pinscan-<date>.txt`.
- `watch [n] [seconds] [file]`: repeats the scan n times (default 20, 5 s apart). It prints one line per round:
  V16's and every clocked pin's MHz and ppm. A pin whose ppm follows V16's across a trim is OUT0B.
- `raw`: the counts only.

## The bench

`tb/pinscan/run.sh` (Icarus 12, in `de25-tb-iv:local` when the host has none) runs `pin_scan_tb.sv`: seven pins and
V16 at 100 MHz, a gate of 2^14 REF cycles. The pins carry REF 50 MHz, 125 MHz, 50 MHz 100 ppm slow, 33.333 MHz, a
static level, random chatter and 200 MHz. 40 checks, PASS:

- every count within one of theory, for three gates;
- REF exactly 2^10;
- V16 2^15;
- MAGIC and INFO;
- SEL and the out-of-range fallback;
- the history shifting by one gate;
- with REF stopped, gates ending on the timeout with V16 counting 2^17, and the flags;
- after REF returns, the last-gate flag clearing (the sticky one stays) and REF exact again.

## The build

`de25/tools/build.sh Template_DE25` with run-queue.sh's environment: Quartus Pro 26.3.0 Build 114, refclk 50 MHz,
under the slot lock, 2026-12-09. One build holds all 98 pins; no split was needed.

- **The first fit** passed timing but failed the post-fit lint. Without the I2C macro, `de25_pins.tcl` still placed
  `CAM_I2C_SCL/SDA` on ports that did not exist. The pin scan now keeps both ports, released (`1'bz`, never driven;
  the .pin lists them as bidir with no output enable). Its SDC also false-pathed the prescalers' own paths, so they
  went untimed.
- **The second build** exits 0 (`DONE (check..manifest)`), with no 332148:
  - **Setup:** worst +0.328 ns (`hdmi_tx_clk`, as in v2). Every one of the 98 pin clocks meets 200 MHz, the worst
    +3.971 ns (`PSCAN[26]`). Minimum pulse width on the pin clocks: worst +0.473 ns.
  - **Hold:** worst +0.001 ns (`clk_v16`, `pll_ddr`, as v2).
  - **Lint and stage 1:** the post-fit lint passes (10 listed, the framework's usual). Stage 1 passes at 10 ns
    (worst 8.592 ns).
  - **The HPS IO hash** is `DF9589F2…4B1F` at `0x6A374`, from asm, pfg and info: the same as v1 and v2 (generation 1).
  - **The only critical warning** is the framework's combinational loop (332081), which v2's build has too.
- **The fit:** 16,259 ALMs (35 %), 28,010 registers. All 98 pins read in the fit report's input table as
  global no, bus hold no, weak pull-up off, termination off: 1.1-V on the 18 bank-2A pins, 3.3-V LVCMOS on the other
  80. The image is 2,117,632 bytes, sha256 `6ab68691…4a4f87`.

## Files

- `candidates.py`: both lists. `python3 -I probe/pinscan/candidates.py [PIN_REPORT ...]` gives the strict list;
  `--scan [PIN_REPORT]` writes `pinscan_pins.tcl` and `pinscan_names.txt`. Run from the tree's root; the default
  reads the resource package from `~/de25-resource-packages/`.
- `pinscan_pins.tcl`, `pinscan_names.txt`: generated, the 98 pins and the channel names.
- `pinscan.sdc`: the pin clocks and their false paths.
- `pinscan.sh`: the host tool.
- `sys/de25/de25_pin_scan.sv`; `de25/de25_top.sv`, `sys/de25/sys_top_de25.sv`, `de25/de25.qip`,
  `Template_DE25.qsf`: the core, its ports and the LW decode, under `MISTER_DE25_PIN_SCAN`.
- `tb/pinscan/`: the bench.
