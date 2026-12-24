<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# The ADC input (cassette audio) on the DE25-Nano

Twenty cores read a cassette or another audio source through the DE10-Nano's ADC, an LTC2308. The DE25-Nano has an
ADC too, a TI TLA2518, with another protocol and another range. `sys/ltc2308.sv` has a second body for it under
`MISTER_DE25`: the same modules (`ltc2308`, `ltc2308_tape`), the same ports and the same millivolts.

Status: written from the datasheet. It passes its bench (`tb/de25/adc.sh`, against models of both chips). Nothing has been
built with Quartus, and nothing has run on a board.

## What to connect

The inputs are on **J5**, the 2x5 box header (user manual 3.7.6, figure 3-22; demonstration manual figure 2-15):

| pin | signal | | pin | signal |
|---|---|---|---|---|
| 1 | **VCC5: 5 V. Do not connect it** | | 2 | ADC_IN0: **the tape signal** |
| 3 | ADC_IN1 | | 4 | ADC_IN2 |
| 5 | ADC_IN3 | | 6 | ADC_IN4 |
| 7 | ADC_IN5 | | 8 | ADC_IN6 |
| 9 | ADC_IN7 | | 10 | **GND** |

- Player's tip (left channel) to pin 2, through a resistor of about 1 kOhm. Player's sleeve (ground) to pin 10.
- Every core here reads channel 0 only, so pins 3 to 9 stay open.
- The input is direct, with no offset: the chip sees the positive half of the audio and reads 0 for the negative half.
  The DE10 works in the same way, and a tape needs no more.
- Level: a peak of about 0.3 to 3 V. The comparator switches at 64 mV and 16 mV (the mean of four samples).
- **Never above 3.4 V.** The DE10's ADC reads up to 4.095 V; this one stops at its supply, and its limits are 0.3 V
  above that and 0.3 V below ground, with 10 mA through a pin (datasheet 6.1). A headphone output goes below ground on
  every cycle; the resistor keeps that current small.
- MiSTer's ADC-in board v1.1 has no parts but the jack: it joins pins 2 and 3 to the two channels and pin 10 to
  ground, with pin 1 removed. J5 has the same signals on those pins, so it is electrically right. It has no resistor.
  Whether it fits beside the DE25-Nano's other parts is not known.

## The chip, and what the RTL relies on

TLA2518 datasheet, TI SBAS980B (June 2020), in the board's resource package. Page numbers are the datasheet's.

| fact | value | where | in the RTL |
|---|---|---|---|
| full scale | 0 to AVDD, straight binary, LSB = AVDD/4096 | p. 4, 13, 14 | `MV` = 3400 |
| AVDD on this board | 3.4 V (the manual says 5.1 V is possible: not supported here) | user manual 3.7.6 | |
| conversion time | 600 ns at most, from CS_n's rise | p. 6 | CS_n high 670 ns or more |
| acquisition | 400 ns at least | p. 6 | the 24-clock frame is longer |
| SCLK | 60 MHz at most | p. 6 | `clk`/2 up to 50 MHz, `clk`/4 to 100 MHz: 25 MHz at most |
| SDO after SCLK's falling edge | 16 ns at most | p. 6 | taken a whole SCLK later, 40 ns or more |
| SPI mode after power-up | 0: data taken on the rising edge | p. 17 | |
| register write | 24 clocks: `08`, address, data; obeyed at CS_n's rise | p. 18 | |
| manual mode | the power-up mode. A channel written in frame N is read in frame N+2 | p. 19, 20 | `sel` runs two ahead of `pin`; the first frame that fills the pipeline sets both |
| reset (GENERAL_CFG bit 0) | 5 ms at most | p. 6, 23 | 6.25 ms |
| offset calibration (bit 1) | must be asked for; no time is given | p. 14, 23 | 6.25 ms, see below |

- **Every frame** is one 24-bit write of CHANNEL_SEL, and its first 12 clocks bring the last sample. CS_n rises on the
  sampling tick, so the sample's moment, the channel order and the delay to `dout` are the DE10's.
- **Start-up** takes 12.5 ms, once and after each reset of the module: chip reset, calibration, two frames to fill the
  pipeline. `dout` is 0 and `dout_sync` does not move until then. The DE10 starts at once.
- The calibration matters to a tape: the lower threshold is 16 mV, about 19 codes, and the datasheet promises an offset
  only after it. TI answered 32 us at most for the ADS7066, a relative; for the TLA2518 the question stands open.
- **Scale.** `dout` = code x 3400 / 4096, in mV, as the LTC2308's 4.096 V range gives it. So the thresholds in the
  cores stay right. The largest value is 3399, not 4095.
- **Rate.** 500,000 conversions a second at 50 MHz and at 75 to 80 MHz. Between, SCLK is slower: about 375,000 just above
  50 MHz. A tick that comes too soon waits, and no frame is cut. No core asks for more than 120,000.
- The board's four pins are in banks 6A and 6B, 3.3 V (`de25/de25_pins.tcl`). `ADC_BUS` is {SCK, SDO, SDI, CS_n}; bit 0
  is CONVST on the DE10.

LTC2308 (Linear 2308fc, for comparison): 4.096 V full scale, conversion 1.3 us typical and 1.6 us at most, SDO 12.5 ns.

## The cores

Read in the clones' `de25` branches on 2026-12-24, some of them still being edited. All of them use one channel. Nothing
here has run on a board.

**Every core lists `sys/ltc2308.sv` in its own `de25/files_de25.qip`**, as it does the other optional files of `sys/`.
`de25.qip` does not list it. The last column is what a core needs besides that line. Five ports hold the ADC behind a
macro of their own that is commented out in the `.qsf`: until it is set the tape input is silently off.

| core | instance | clock, rate | what it does with it | change needed |
|---|---|---|---|---|
| AcornAtom | `ltc2308_tape` | 50 MHz, 48 k | ADC when no tape file is loaded | none (a) |
| AcornElectron | `ltc2308` | 50 MHz, 48 k | own comparator, +-100 mV about the mean; OSD choice | none |
| Amstrad | `ltc2308_tape` | 50 MHz, 48 k | ADC when no tape file is loaded | **set `AMSTRAD_ADC`**; it also removes the `'Z` line |
| Apple-II | `ltc2308_tape` | 50 MHz, 48 k | ADC while active | **set `A2_DE25_ADC`**; it also removes the `'Z` line |
| Apple-IIgs | `ltc2308` | 28.6 MHz, 48 k | 8-bit sampler (register E2) | none, but (b) |
| Atari7800 | `ltc2308_tape` | 14.3 MHz, 48 k | tape from ADC, OSD choice | **remove the `MISTER_DE25` branch** that ties the input to 0 |
| C128 | `ltc2308_tape` | 32 MHz, 48 k | ADC while active, **in place of the tape file** | none, but (c) |
| C64 | `ltc2308_tape` | 32 MHz, 48 k | the same | **set `C64_DE25_ADC`**, and (c) |
| C16 | `ltc2308_tape` | 28.4 MHz, 48 k | the same | none, but (c) |
| VIC20 | `ltc2308_tape` | 35.5 MHz, 48 k | the same | none (it lists the file), but (c) |
| CoCo2 | `ltc2308` | 50 MHz, 48 k | own comparator, +-100 mV; OSD choice | none |
| CreatiVision | `ltc2308_tape` | 43.0 MHz, 48 k | tape input | **set `CV_TAPE_ADC`**; it also removes the `'Z` line |
| Enterprise | `ltc2308_tape` | 32 MHz, declared 50 | tape input; 30.7 k in fact, as on the DE10 | none (a) |
| MSX | `ltc2308_tape` | 21.5 MHz, 120 k | OSD choice, ADC while active | **set `MSX_DE25_ADC`** (it lists the file): without it the OSD option is hidden and a file is always the source |
| Oric | `ltc2308_tape` | 50 MHz, 48 k | OSD choice | none |
| PC88 | `ltc2308_tape` | 19.0 MHz, 48 k | FSK demodulator | none |
| SVI328 | `ltc2308_tape` | 43.0 MHz, 120 k | ADC while active | none |
| TI-99_4A | `ltc2308` | 50 MHz, 44.1 k | own comparator, 40 mV above the mean | none (a) |
| ZX81 | `ltc2308_tape` | 50 MHz, 48 k | ADC while active | none (a) |
| ZXNext | `ltc2308_tape` | 28 MHz, 48 k | ADC while active, else its own audio | none, but (c) |

- (a) The core also has the template's `assign ADC_BUS = 'Z;`. The DE10's Quartus accepts the second driver. If Quartus
  Prime Pro does not, put that line under `` `ifndef MISTER_DE25 ``.
- (b) It calls the ADC absent when it reads 0 or FFF. Here a full-scale input reads 3399, so a clipped input counts as
  present. Its sampler also ends at 3.4 V, so the top sixth of the DE10's range is not reachable.
- (c) One change of `dout` makes the tape input "active" for one to two seconds, and it then replaces the tape file. One
  pickup above 64 mV on an open input is enough to spoil a file that is loading. Nobody has seen what this board's open
  input reads: check that before these cores are released.

## Sources

- TLA2518 datasheet SBAS980B, DE25-Nano User Manual rev B, Demonstration Manual, `golden_top.qsf` and the `ADC_RTL`
  demo: Terasic's DE25-Nano revB resource package v1.0.0. The demo uses the same frames and the same delay of two.
- LTC2308 datasheet 2308fc: <https://people.ece.cornell.edu/land/courses/ece5760/DE1_SOC/2308fc.pdf>
- The ADC-in board: <https://github.com/MiSTer-devel/Hardware_MiSTer/blob/master/releases/ADCin_1.1.pdf> and
  <https://github.com/MiSTer-devel/Wiki_MiSTer/wiki/ADC-in-(Audio-Tape-input)>
- Calibration time of the ADS7066:
  <https://e2e.ti.com/support/data-converters-group/data-converters/f/data-converters-forum/1110281/ads7066-calibration-process>
