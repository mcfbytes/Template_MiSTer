# The DE25-Nano pin scan: where do OUT0B and OUT3B go?

The Si5332 runs OUT0 and OUT3 in dual-CMOS mode, so OUT0B (50 MHz, V16's twin) and OUT3B (125 MHz) toggle, and the
board manual draws no net on either (`docs/DE25-CLOCKS-INVENTORY.md` §1, `docs/DE25-SI5332.md` §13.2-13.3). The plan
was a probe core that sets every unused FPGA user pin as a plain input and counts the frequency on each.

**Result of step 1, the candidate list: under the agreed exclusions there is no candidate pin.** No probe core was
built. This README records the derivation, so the exclusions can be relaxed on purpose and the list rerun.

## The exclusions

A candidate is a user I/O of the package that is not:

1. in Terasic's pin list (`Demonstration/SoC_FPGA/GHRD/golden_top.qsf`, rev B resource package v1.0.0);
2. a pin the framework uses (`de25/de25_pins.tcl`, `de25/de25_lp4b_pins.tcl`; the HPS and EMIF pins come from
   Altera's baseline and sit in the banks of item 3 and 4);
3. in an IO96B bank whose LPDDR4 the framework instantiates or Terasic wires: bank 3A (LPDDR4A, the HPS EMIF, in
   every build) and bank 2A (LPDDR4B: Terasic puts 35 of its pins in 2A_B and 22 in 2A_T);
4. HPS-dedicated, SDM, configuration or JTAG.

## The count

`candidates.py` reads a Quartus pin report for the package (default: Terasic's own `FPGA/HDMI_TX/output_files/
golden_top.pin`, Quartus 25.1; our v2 build's `Template_DE25.pin`, Quartus 26.3, gives the same table). Both list
795 package pins (A5EB013BB23B):

| class | pins |
|---|---|
| power, ground, NC, DNU and other bankless pins | 339 |
| bank supply pins (`VCCIO_*`) | 24 |
| in golden_top's list, HVIO banks 6A-6H and bank 2A (149 of them the framework uses too) | 295 |
| HPS-dedicated I/O (bank HPS; 41 of them in golden_top) | 48 |
| SDM, configuration and JTAG (bank SDM) | 33 |
| bank 3A (LPDDR4A, the HPS EMIF), not named by golden_top: 26 in 3A_T, 13 in 3A_B | 39 |
| bank 2A (LPDDR4B), not named by golden_top: 4 in 2A_T, 13 in 2A_B | 17 |
| **candidates** | **0** |

**Every HVIO pin is in golden_top's list.** Per bank, golden_top pins over user pins: 6A 20/20, 6B 20/20, 6C 20/20,
6D 19/19, 6E 20/20, 6F 20/20, 6G 20/20, 6H 20/20. Terasic's HDMI_TX fit agrees (its I/O bank table: 6A-6E, 6G, 6H
full). All the 3.3 V and 1.8 V fabric pins are GPIO headers, the ADC, keys, clocks, HDMI, CAM, UART and SDRAM.

The only fabric pins Terasic does not name are in the two IO96B banks:

- **Bank 2A_T (1.1 V):** `DD32`, `DF12`, `DN28`, `DP13`.
- **Bank 2A_B (1.1 V):** `DD39`, `DF42`, `DF59`, `DN41`, `DN43`, `DN50`, `DN53`, `DN63`, `DP43`, `DP45`, `DP50`,
  `DP55`, and `DJ39`, which is `LPDDR4B_REFCLK_n` (golden_top names only the `_p` leg, `DK39`; OUT7B drives it).
- **Bank 3A (the HPS EMIF):** 39 pins, 14 of them the EMIF's own `g_UNUSED` pads in our fit, plus `A58`, the HPS
  EMIF reference's `_n` leg.

Terasic's HDMI_TX fit (no EMIF in it) leaves all of these at the fitter's default, `RESERVED_INPUT_WITH_WEAK_PULLUP`.

## If the exclusions are relaxed

These are options for the owner, not plans:

- **Bank 2A's 16 spare pins** (the 17 above less `DJ39`). The bank's VCCIO is 1.1 V (Terasic's `1.1-V` on
  `CLOCK0_50`, `SW`, `LED`, `FAN_ALERT_n` in 2A_T; both pin reports give 2A_B 1.1 V). The Template build does not
  instantiate the LPDDR4B EMIF (`DE25_LP4B_PINS` is off), so the bank holds only plain I/O. A Si5332 output already
  reaches this bank: OUT1B drives `DJ35` (`CLOCK0_50`, 2A_T). This is the only place an undrawn clock could land on
  a fabric pin without contradicting golden_top. Sixteen inputs fit one build.
- **Positive controls**, whatever the list: `BF23` (`CLOCK2_50`) and `DJ35` (`CLOCK0_50`) are golden_top pins with
  known 50 MHz clocks, and the framework leaves both unassigned. Reading them as inputs checks the counter on the
  board.
- **Golden_top pins the framework leaves unassigned** (the GPIO0/GPIO1 headers, the ADC, `FPGA_UART_*`, `CAM_GPIO`,
  `FAN_ALERT_n`), as inputs at Terasic's standard. A clock found there would contradict Terasic's pin list.
- **HPS pins** (7 HPS I/Os not in golden_top: `HPS_IOB_9`, `10`, `12`, `19`, `20`, `21`, `22`) can be seen only from
  the HPS's pin mux, and a GPIO read cannot count 125 MHz. Out of scope for a fabric probe.

## Files

- `candidates.py`: the derivation. `python3 -I probe/pinscan/candidates.py [PIN_REPORT ...]` from the tree's root
  (the default reads the resource package from `~/de25-resource-packages/`).
