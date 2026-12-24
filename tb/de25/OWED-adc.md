<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: the ADC (audit C22, P3; plan B9)

What it is and why: [docs/DE25-ADC.md](../../docs/DE25-ADC.md). This branch has the module, its bench and the wiring
(`ADC_BUS` through `sys_top_de25` and `de25_top`, the two false paths in `de25/de25_lw.sdc`, `adc.sh` in `all.sh`).
Every bench of the ADC has run and passes. What is left needs Quartus, a board, or other branches.

## 1. For the merge

- `ADC_BUS[2]` is a pin now (audit P3). If plan item A9 has added `assign adc_bus[2] = 1'b0;`, drop that line.
- `de25/de25.qip` does not list `sys/ltc2308.sv`: a core lists the optional files it uses (`docs/DE25.md`). MSX and VIC20
  already do. A second listing in `de25.qip` would give them the file twice.
- `ADC_BUS` goes through as one `inout` vector, as `SDRAM_DQ` does. A core that does not use it releases it, so its four
  pins float, as they do in today's builds.

## 2. If a bench turns red later

- The arms of `adc.sh` that end in 10 run the DE10's body on an LTC2308 model under the same checks. If one of them
  fails, suspect the bench or the model first.
- What each fault of `adc_faults.txt` must break: `sclk_too_fast` SDO taken before it is valid;
  `conv_too_short` CS_n low in a conversion;
  `no_reset_of_the_chip` another image's registers stay; `no_calibration` (values) and `no_calibration_tape` (the
  output never goes low) the offset; `wait_too_short` a frame in the chip's reset; `full_scale_4095` the scale;
  `channel_one_late` and `pipeline_kept` a result under the wrong channel; `order_set_at_power_up` and `_8` the same, but
  only after the resets that leave part of the start-up count; `reset_cuts_the_frame` a frame that is not
  24 clocks; `reset_restarts_start_up` a frame in the chip's reset; `one_bit_early` the value;
  `tape_channel_scale` silence above the upper threshold.

## 3. First build

- First the merge step of section 5.
- One core with a tape input and the template's `assign ADC_BUS = 'Z;` (ZX81 or AcornAtom), synthesis only: no error
  on two drivers of `ADC_BUS`, no 16788 on it, no `ltc2308` name in `<rev>.fwdref.txt`. If the two drivers are refused,
  the cores marked (a) need the line under `` `ifndef MISTER_DE25 `` (note (a) in the document).
- A core with no tape input (the Template): the four pins fit as released, with no new error.
- The HPS IO hash must stay the known value: these are four new pins in banks 6A and 6B.
- `ltc2308`'s size: 100 to 150 ALMs is an ESTIMATE.

## 4. Board

1. Nothing on J5, C64 with a `.tap` file mounted, 10 minutes: the file loads, and `tape_adc_act` never rises. Use a test
   build with a latch of `tape_adc_act` on an LED: one event lasts one to two seconds and can fall between two tape
   blocks, so a file that loads proves nothing. Touch the open pin at the end: the LED must light.
   This decides whether C64, C128, C16, VIC20 and ZXNext can ship with the ADC on.
2. A known voltage on J5 pin 2 (1.0 V and 3.0 V through 1 kOhm): `dout` reads 1000 and 3000, +-2 %. This checks the
   3.4 V supply. Pin 2 at ground: below 16, or the comparator cannot go low.
3. A tape, or a phone playing a tape's audio: ZX81 or C64 loads a program. Then MSX (120,000 a second) and CoCo2 or
   TI-99_4A (their own comparators).
4. Load a second ADC core over the first without a power cycle, ten times: each one reads.

## 5. Requests to others

**Merge step, for every core.** The ports were being edited while this was written, so search, do not trust the table:

    grep -nE '_ADC=1|MACRO.*ADC' */*_DE25.qsf
    grep -nE 'ifn?def .*_ADC|tape_adc(_act)?\}? *= *|no ADC' --include=*.sv --include=*.v -r */
    grep -L '^set_global_assignment.*ltc2308.sv' $(grep -lE '^ *ltc2308' */*.sv | sed 's@/.*@/de25/files_de25.qip@')

| port | switch | list `sys/ltc2308.sv` in `files_de25.qip` |
|---|---|---|
| Amstrad | set `AMSTRAD_ADC` | add |
| Apple-II | set `A2_DE25_ADC` | add |
| MSX | set `MSX_DE25_ADC` | there already |
| C64 | set `C64_DE25_ADC` | add |
| CreatiVision | set `CV_TAPE_ADC` | there, commented out: uncomment |
| Atari7800 | no macro: remove the `MISTER_DE25` branch that ties `tape_adc` and `tape_adc_act` to 0 | add |
| VIC20 | none | there already |
| the other cores of the document's table | none; keep the tape input when the port is written | add |

- Each of these ports also takes the text that says the board has no ADC out of its `.qsf` and notes.
- The shared group, `de25/de25.qip`'s header: it names `ltc2308` among the files that are not for this board. Proposed:
  "no sysmem.sv, hps_lw_bridge.sv, pll_*, vga_out or yc_out. A core lists the optional ones it uses itself (ltc2308,
  sd_card, arcade_video, video_mixer and so on)."
- The base image's documents need nothing.

No entry for `tb/de25/de10_same.allow` is proposed: the DE10's text does not change.
