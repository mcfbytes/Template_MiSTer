<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: the ADC (audit C22, P3; plan B9)

What it is and why: [docs/DE25-ADC.md](../../docs/DE25-ADC.md). Nothing below has been run. The RTL and the bench were
read through by hand, and a clock-by-clock copy of both in Python (not kept) agreed with the bench's checks in arms A
to E and H, and turned red for `sclk_too_fast`, `conv_too_short` and `wait_too_short`. That tests the arithmetic, not
the Verilog. The channel order after a partly cleared start-up count was checked the same way, for every value a clear can
leave, with 1, 2 and 8 channels: the text before that fix is red with 2 and 8. Run on the host and passing, with the patch
below applied: `adc.sh pins`, `static.sh`, and `lint-a5.sh --allow-missing` with and without the file listed; also a
check that `sys/ltc2308.sv` without `MISTER_DE25` is the base's text line for line; a check that each fault changes the file.

## 1. The patch, to apply first

Until it is applied, `tb/de25/static.sh` fails on this branch (32 `ADC_BUS` lines, and nothing else), and so does
`adc.sh pins` (the two connections): `de25_pins.tcl`
names a port that `de25_top` does not have yet. It is kept apart because other branches edit these files.

    sed -n '/^```diff/,/^```/p' tb/de25/OWED-adc.md | sed '1d;$d' | git apply

- `git apply --check` passes on this branch and, on 2026-12-24, on de25-fix-shared, -tools, -ddr and -ocram and on the
  working trees of de25-ddr-start and de25-sys-dec. If a later merge refuses it, apply the hunks one file at a time.
- `de25/de25.qip` is not in it: the rule is the shared group's and `docs/DE25.md`'s, a core lists the optional files it
  uses. MSX and VIC20 already do. A second listing in `de25.qip` would give them the file twice.
- It also settles P3: `ADC_BUS[2]` becomes a pin. If plan item A9 has added `assign adc_bus[2] = 1'b0;`, drop that line.
- The header comment of `tb/de25/all.sh` lists its scripts: add `adc.sh` to "quick" and `adc.sh F` to "full".
- `ADC_BUS` goes through as one `inout` vector, as `SDRAM_DQ` does. A core that does not use it releases it, so its four
  pins float, as they do in today's builds.

```diff
diff --git a/de25/de25_lw.sdc b/de25/de25_lw.sdc
index f7a5851..4d0ddf5 100644
--- a/de25/de25_lw.sdc
+++ b/de25/de25_lw.sdc
@@ -189,6 +189,9 @@ if {[get_collection_size $de25_txclk] > 0 && [get_collection_size [get_ports -no
 }
 set_false_path -to   [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_MCLK HDMI_SCLK HDMI_LRCLK HDMI_I2S}]
 set_false_path -from [get_ports -nowarn {HDMI_I2C_SCL HDMI_I2C_SDA HDMI_TX_INT}]
+# the ADC (sys/ltc2308.sv): SDO is taken 40 ns or more after the SCK edge that sends it, and the chip needs 16
+set_false_path -to   [get_ports -nowarn {ADC_BUS[*]}]
+set_false_path -from [get_ports -nowarn {ADC_BUS[*]}]
 # the Si5332's I2C (de25_pclk): open-drain pulls and synchronised samples; the PLLs' locked levels into its lw_syncs
 set_false_path -to   [get_ports -nowarn {CAM_I2C_SCL CAM_I2C_SDA}]
 set_false_path -from [get_ports -nowarn {CAM_I2C_SCL CAM_I2C_SDA}]
diff --git a/de25/de25_top.sv b/de25/de25_top.sv
index e97154b..01ad8a4 100644
--- a/de25/de25_top.sv
+++ b/de25/de25_top.sv
@@ -135,6 +135,9 @@ module de25_top
 	inout  wire         CAM_I2C_SCL,
 	inout  wire         CAM_I2C_SDA,
 
+	// the TLA2518 ADC (manual table 3-17), 3.3 V: SCK, SDO, SDI, CS_n; released by a core that does not use it
+	inout  wire   [3:0] ADC_BUS,
+
 	// the HPS EMIF, under the baseline's names
 	input  wire         emif_hps_emif_ref_clk_0_clk,
 	output wire         emif_hps_emif_mem_0_mem_cs,
@@ -1017,7 +1020,8 @@ sys_top_de25 #(.INIT_HOLD(INIT_HOLD)) sys_top
 	.HDMI_LRCLK(HDMI_LRCLK),
 	.HDMI_I2S(HDMI_I2S),
 	.CAM_I2C_SCL(CAM_I2C_SCL),
-	.CAM_I2C_SDA(CAM_I2C_SDA)
+	.CAM_I2C_SDA(CAM_I2C_SDA),
+	.ADC_BUS(ADC_BUS)
 `ifdef MISTER_DE25_DDRAM2_CPU
 	,
 	.h2f_ram_nr_ev(h2f_ram_nr_ev)
diff --git a/docs/DE25.md b/docs/DE25.md
index 66d7793..6c46b9c 100644
--- a/docs/DE25.md
+++ b/docs/DE25.md
@@ -73,7 +73,11 @@ The Menu core reports the size to the host without probing (`menu.sv`, under `MI
 are soldered, so the report is a fact of the board.
 
 What a core does not get on this board: analog video, S/PDIF,
-ALSA, a user port, an ADC, a second SD card or the HPS UART (those `emu` ports are tied to their idle values).
+ALSA, a user port, a second SD card or the HPS UART (those `emu` ports are tied to their idle values).
+
+The ADC input (cassette audio) works through `sys/ltc2308.sv` with the DE10's ports and the same millivolts, up to
+3.4 V. A core that uses it lists the file in its `files_de25.qip`. [DE25-ADC.md](DE25-ADC.md) has the header, the wiring
+and the cores that use it. It has not run on a board.
 
 ## What a core must do
 
diff --git a/sys/de25/sys_top_de25.sv b/sys/de25/sys_top_de25.sv
index 616d434..b3abbef 100644
--- a/sys/de25/sys_top_de25.sv
+++ b/sys/de25/sys_top_de25.sv
@@ -258,7 +258,8 @@ module sys_top_de25
 	output wire         HDMI_LRCLK,
 	output wire         HDMI_I2S,
 	inout  wire         CAM_I2C_SCL,  // the Si5332's I2C (MISTER_DE25_SI5332), open drain
-	inout  wire         CAM_I2C_SDA
+	inout  wire         CAM_I2C_SDA,
+	inout  wire   [3:0] ADC_BUS       // the core's ADC_BUS: sys/ltc2308.sv speaks to the board's TLA2518
 `ifdef DE25_LP4B_PINS
 	// the fabric-side LPDDR4 (bank B, I/O bank 2A): de25_lp4b's, or the bench's de25_lp4b_probe's
 	,
@@ -3294,7 +3295,6 @@ assign f2s_awregion = '0;
 ///////////////////  User module connection ////////////////////////////
 
 wire        VGA_DISABLE;
-wire  [3:0] adc_bus;             // no ADC on this board: the core's ADC_BUS reaches no pin
 wire        SD_CS, SD_CLK, SD_MOSI;
 wire        uart_rts, uart_txd, uart_dsr;
 wire  [6:0] user_out;
@@ -3393,7 +3393,7 @@ emu emu
 	.AUDIO_S(audio_s),
 	.AUDIO_MIX(audio_mix),
 
-	.ADC_BUS(adc_bus),
+	.ADC_BUS(ADC_BUS),
 
 	.DDRAM_CLK(ram_clk),
 	.DDRAM_ADDR(ram_address),
diff --git a/tb/de25/all.sh b/tb/de25/all.sh
index b9b2a1a..57ab56f 100755
--- a/tb/de25/all.sh
+++ b/tb/de25/all.sh
@@ -51,6 +51,7 @@ one si5332 tb/de25/si5332.sh
 one hdmi tb/de25/hdmi.sh
 one same16754 tb/de25/same16754.sh
 one f2h_ocram tb/de25/f2h_ocram.sh
+one adc tb/de25/adc.sh run
 one manifest tb/de25/manifest.sh
 one powerup tb/de25/powerup.sh
 one de10_same tb/de25/de10_same.sh
@@ -66,6 +67,7 @@ if [ "$MODE" = full ]; then
 	one lp4b_F tb/de25/lp4b.sh F
 	one ddr_ll_F tb/de25/ddr_ll.sh F
 	one f2h_ocram_F tb/de25/f2h_ocram.sh F
+	one adc_F tb/de25/adc.sh F
 fi
 
 echo "== tb/de25/all.sh $MODE"
```

## 2. Benches

`DE25_TB_IMAGE` names an image with Icarus Verilog 12 or later, when the host has none.
The simulations go through the shared slot script.

| command | expected |
|---|---|
| `tb/de25/adc.sh pins` | host only: `ok   adc pins: 4 pins, 2 connections, 4 faults red` (seen, with the patch) |
| `tb/de25/adc.sh` | that line, `ok` for A B C D E H N T A10 C10 D10 T10, then `PASS tb/de25/adc.sh`. About 100 ms of simulated time in the longest arms (A, A10, T) |
| `tb/de25/adc.sh F` | the pins line, then 15 mutants, `every one red` |
| `tb/de25/static.sh` | with the patch: `PASS`, 0 failures |
| `tb/de25/de10_same.sh` | PASS with no new entry: `sys/ltc2308.sv` without the macro is the base's stream |
| `tb/de25/all.sh quick` | as before, plus `adc` |
| `de25/tools/lint-a5.sh` | PASS; four `ADC_BUS` rows, banks 6A and 6B (seen, with `--allow-missing`) |

- The arms that end in 10 run the DE10's body on an LTC2308 model under the same checks. If one of them fails, suspect
  the bench or the model first. The DE10's body uses `convst`, `cfg` and `pin` above their declarations: if Icarus
  refuses that, move the declarations up in `adc.sh`'s scratch copy, not in `sys/`.
- What each fault must break: `sclk_too_fast` SDO taken before it is valid; `conv_too_short` CS_n low in a conversion;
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
