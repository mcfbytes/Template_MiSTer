<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Building a MiSTer core for the DE25-Nano

This directory holds everything that turns a MiSTer core into an image for the Terasic DE25-Nano, a board built
around an Altera Agilex 5 FPGA. It explains what is here, how a core gets a DE25 build, what each tool is for, the
rules a core author must follow, and how to build and check. The first sections assume very little knowledge of
FPGAs; later sections go deeper. The dense, exact reference (flag lists, invariants, file-by-file facts, lint rule
letters) is [CLAUDE.md](CLAUDE.md) in this directory.

**Where things stand.** The framework first ran on a DE25-Nano on 2026-12-04; most of this guide was written before
that, and its UNMEASURED marks have not all been revisited. Claims about behaviour are marked:

- **COMPILE**: a Quartus Prime Pro 26.3 compile of this framework reported it ("compile 3" names the third such
  compile whose reports are cited).
- **BENCH**: a simulation bench in `tb/de25/` shows it. Anyone can re-run it.
- **COMPUTED**: arithmetic from numbers in the scripts.
- **UNMEASURED**: a fact about the real board that nobody has checked here yet.
- **BOARD**: seen on a DE25-Nano on the bench.

## Contents

- [In short](#in-short)
- [Terms](#terms)
- [1. What this directory is](#1-what-this-directory-is)
- [2. How a core gets a DE25 build](#2-how-a-core-gets-a-de25-build)
- [3. The tools](#3-the-tools)
- [4. Porting a core](#4-porting-a-core)
- [5. Traps](#5-traps)
- [6. Building and checking](#6-building-and-checking)
- [7. Clocks and resets](#7-clocks-and-resets)
- [8. The video path](#8-the-video-path)
- [9. The ADV7513 words](#9-the-adv7513-words)
- [10. How this build differs from the DE10](#10-how-this-build-differs-from-the-de10)
- [11. What is not yet shown](#11-what-is-not-yet-shown)
- [Where to read next](#where-to-read-next)
- [Licence](#licence)

## In short

- A MiSTer core is the `emu` module plus the shared `sys/` files. On the DE10-Nano they are built with Quartus 17
  for a Cyclone V. Here **the same `emu`** is built with **Quartus Prime Pro 26.3** for the DE25-Nano's Agilex 5.
- The core talks to Main (the MiSTer firmware on the ARM processor) through the **LW bridge**: a pair of registers
  (GPO/GPI) and a window of addresses, behind a firewall that answers every access in a fixed time. On the DE10 the
  pair lived in the FPGA manager; the Agilex 5 has none, so here it is built in the fabric.
- A core gets a DE25 build by adding a second Quartus **revision** (`<core>_DE25.qpf`/`.qsf`), a file list
  (`de25/files_de25.qip`), and a replacement for its Cyclone V PLL. `de25/tools/build.sh` does the rest in a pinned
  Quartus container: it generates the clock IP, compiles, and writes the image Main loads, with a manifest.
- Altera's own HPS design (the "baseline") is fetched, never committed; the DE25 build reuses its HPS and memory
  settings byte for byte, so that every DE25 core keeps the same **HPS IO hash** as the board's boot image. The build
  measures the hash, prints it and compares it with generation 1's; `DE25_EXPECT_HPS_IO_HASH=any` turns the comparison off.
- With `MISTER_DE25_VIDEO` (the Template sets it) the core gets the DE10's HDMI picture through `ascal`, HDMI audio
  and its `DDRAM_*` memory; without it, no picture and no DDR. The board's own 128 MB SDRAM is the core's `SDRAM_*`.
- A core can also have the board's second LPDDR4 to itself, as a second DDR port (`DDRAM2_*`, off in the Template):
  [docs/DE25.md](../docs/DE25.md), "A second DDR port".
- The fabric starts in **two stages**: a small "shell" runs as soon as the FPGA is configured; the core and
  everything else get no clock until Main stores a "release" bit. A warm reboot of the ARM holds the core in reset.
- `de25/tools/lint-a5.sh` catches the Agilex 5 traps (initial values inside `always` blocks, Cyclone V primitives,
  wrong pin banks); `tb/de25/` holds the benches. A build takes about 10 minutes and 7 GB.

## Terms

Each term is also explained where it is first used.

| term | meaning |
|---|---|
| **FPGA** | A chip whose logic is set by a configuration file. A MiSTer **core** is such a configuration: it recreates a console or computer. |
| **fabric** | The FPGA's programmable logic, as opposed to the fixed blocks on the same chip (processor, memory controller, clock generators). |
| **HPS** | The "hard processor system": the ARM processor on the same chip. It runs Linux and Main. |
| **Main** | The MiSTer firmware on the HPS: menus, files, input; it loads cores and talks to them. |
| **`emu`** | The core's top module. The framework around it (`sys_top` on the DE10, `sys_top_de25` here) owns the board. |
| **`sys/`** | MiSTer's shared framework files (`hps_io`, the OSD, the scaler, audio). The DE25 build reads most of them unchanged. |
| **revision, qpf, qsf, qip** | Quartus's project (`.qpf`), its settings (`.qsf`, one per revision) and file lists (`.qip`). The DE25 build is a second revision beside the DE10's. |
| **macro** | A `VERILOG_MACRO` in the qsf, e.g. `MISTER_DE25`: it switches on the DE25 text in shared files. |
| **baseline** | Altera's Agilex 5 HPS reference design for this board. Its HPS, memory and pin settings are reused unchanged. |
| **HPS IO hash** | A 32-byte value inside every image, computed from the HPS pin and memory settings. An image whose hash differs from the boot image's may hang the next boot. |
| **image** | The file Main loads into the FPGA: `output_files/<rev>.core.rbf` here. |
| **manifest** | A JSON file beside the image recording its hash, the clock it was built for and the LW map. |
| **container** | A Docker image holding the pinned Quartus (`26.3.0.114`). Every Quartus step runs inside it. |
| **IP, ipgen** | Vendor-generated blocks (PLLs, a clock gate). `de25/ip/make-ip.sh` writes their settings; the `ipgen` build step generates them. |
| **clock** | A signal that ticks at a steady rate; every register changes on a tick. MHz = millions of ticks per second; ns = 10⁻⁹ s, ps = 10⁻¹² s. |
| **PLL, IOPLL** | A circuit that makes a new clock from a reference clock by multiplying and dividing. IOPLL is the Agilex 5's PLL. |
| **Integer-N** | A PLL whose multiplier is a whole number. The DE25's are Integer-N, so some frequencies are only approximate. docs/DE25_PLL.md explains. |
| **V16, `CLOCK1_50`** | Pin V16 and its signal name: on route A the pixel PLL's reference alone, trimmed through the Si5332 inside +2035.4 / −2027.1 ppm. The manual says 50 MHz (Altera's baseline names its pin `pll_refclk_100`); BOARD: 50 MHz to within 2 % (2026-12-04). |
| **BF23, `CLOCK2_50`** | Pin BF23: on route A the shell's clock, the core's `CLK_50M` and every other PLL's reference. 50 MHz (manual), never trimmed. |
| **clock gate** | A switch on a clock network: closed, the logic behind it sees no tick at all. |
| **user mode, `ninit_done`** | The FPGA is configured and running ("user mode") when `ninit_done` falls. |
| **LW bridge** | The HPS's lightweight bus into the fabric. Main reads and writes fabric registers through it. |
| **the pair (GPO/GPI)** | Two registers behind the LW bridge that carry Main's link to the core, as the FPGA manager's pair did on the DE10. |
| **firewall** | The fabric block that answers every LW address in a fixed number of cycles, so the HPS never hangs on an access. |
| **shell** | The small part of the fabric that runs from user mode: the firewall, the pair and a page of status registers. |
| **release, stage 1, stage 2** | Stage 1 is the shell. Stage 2 is everything else (the core included); it gets no clock until Main stores 1 to `FABRIC_CTRL.RELEASE`. |
| **`TICKS`** | A shell counter of bridge-clock (BF23) cycles. Main reads it twice to measure BF23's real frequency before it releases. |
| **warm reboot, `h2f_reset`** | A reboot of the HPS without reconfiguring the FPGA. The HPS signals it to the fabric with `h2f_reset`. |
| **F2SDRAM, `ddr_axi4`** | The port by which the fabric reads and writes the HPS's DDR memory, and the one fabric block (`ddr_axi4`) that drives it. |
| **`ascal`** | MiSTer's scaler: it resizes the core's picture for HDMI, using buffers in DDR. |
| **scan-out block** | A register block at LW `0x1_2000` through which Main shows a framebuffer from DDR on HDMI. |
| **ADV7513** | The HDMI transmitter chip on both boards. The fabric sets it up over I2C. |
| **M20K, M10K** | On-chip RAM blocks. The Cyclone V has M10K; the Agilex 5 only M20K. |
| **Warning 16754** | Quartus Prime Pro's warning for an initial value declared inside an `always` block. It means the value is applied on **every** clock, not once. |
| **SDC, STA** | The timing constraint files (`.sdc`) and the compiler's check against them (static timing analysis). |
| **bench** | A simulation of the RTL (Icarus Verilog, verilator, GHDL) that checks behaviour without hardware. |
| **BR** | Buildroot_MiSTer's DE25 base image: the Linux system on the board's SD card. |

## 1. What this directory is

The repository is MiSTer's Template core with the DE25 framework beside the DE10 files. The DE10 build is untouched:
every DE25 edit to a shared Verilog file is under `` `ifdef MISTER_DE25 ``. The one exception is `sys/ascal.vhd`
(VHDL, no macros): its output counters run to `OHRESC` (4096), which equals upstream's `OHRESH` at the DE10's `OHRES`
2304, and `tb/offstate.sh` arm S reads the file as upstream's with `OHRESC` read as `OHRESH` (docs/DE25.md, "Video and
audio in this version"); and its change from one line to the next is corrected, which arm S knows
(docs/ASCAL_LINE_CHANGE.md). Two rules keep the DE10 text: Rule A, the stock DE10 build (no `MISTER_LW*` or
`MISTER_OCRAM*`) is upstream's token stream (`tb/offstate.sh`); Rule B, the DE10 build with the LW/OCRAM macros
changes only by correctness fixes and guards listed in `tb/de25/de10_same.allow` (`tb/de25/de10_same.sh`; section
6.3). The DE25 parts live in three places:

- **`de25/`** (this directory): the board top (`de25_top.sv`), the pin list (`de25_pins.tcl`) and its bank record
  (`de25_banks.txt`), the timing constraints (`de25.sdc`, `de25_lw.sdc`), the framework's file list (`de25.qip`),
  the Template's file list (`files_de25.qip`), RAM and PLL replacements (`rtl/`), the IP recipe (`ip/make-ip.sh`)
  and the tools (`tools/`).
- **`sys/de25/`**: the DE25's own RTL: `sys_top_de25` (the DE25's `sys_top`), the LW firewall and register pair, the
  reset cell, the scan-out block, the HDMI output and the DDR master.
- **`tb/de25/`**: the benches.

In the repository root, `Template_DE25.qpf` and `Template_DE25.qsf` are the DE25 revision of the Template.

**Not in the repository:** `de25/baseline/` (Altera's baseline, cloned by `de25/tools/fetch-baseline.sh`),
`de25/baseline_hps.tcl` (written from it), `de25/ip/`'s generated files, and every build product. They are fetched
or generated.

## 2. How a core gets a DE25 build

A DE25 build is made of five pieces. Each is shown for the Template.

```
 Template_DE25.qsf ──┐    (the revision: device, pins, macros, PLL sites, file lists)
 de25/de25.qip ──────┤    (the framework's files: de25_top, sys/de25/*, the shared sys/ files)
 de25/files_de25.qip ┤    (the core's files, with de25/rtl/pll.sv for its PLL)
                     │
 de25/ip/make-ip.sh ─┴──► ipgen ──► compile ──► asm ──► pfg ──► <rev>.core.rbf  +  <rev>.core.json
   (the PLLs and the            (Quartus, in the pinned container)    (the image)      (the manifest)
    clock gate)
```

1. **The revision.** `Template_DE25.qsf` names the top (`de25_top`), pulls in the baseline's HPS and memory settings
   (`de25/baseline_hps.tcl`) and the fabric pins (`de25/de25_pins.tcl`), sets the macros (`MISTER_DE25`, `MISTER_LW`,
   `MISTER_LW_PAD`, `MISTER_LW_EVT`, `MISTER_DE25_VIDEO`, `MISTER_DE25_SI5332`), lists `de25/de25.sdc` before the IP
   files, lists the IP files, places each PLL with a location assignment, and lists the two qip files.
2. **The file lists.** `de25/de25.qip` is the framework's: only files this build reads, because Quartus Prime Pro
   analyses every listed file whether it is used or not. `de25/files_de25.qip` is the core's: its `files.qip` with
   the Cyclone V PLL replaced.
3. **The IP.** `de25/ip/make-ip.sh` writes the settings of the shell's clock gate and its PLLs (`pll_ddr`,
   `pll_pix`, `pll_audio`, the core's `pll`, and `pll_up` for a core with `de25/core_up`) for a 50 MHz reference, the
   only one it accepts. It checks every input first, and stamps the generated IP with a hash of its inputs
   (`de25/ip/inputs.sha256`), which the compile step checks. The build's `ipgen` step runs it and then Quartus's IP
   generator.
4. **The build.** `de25/tools/build.sh` runs every step in order: `check` (the container is the pinned Quartus),
   `prep` (the baseline is the pinned one; `build_id.v`), `ipgen`, `compile`, `asm`, `pfg` (the image), `info`,
   `reports`, `hash` and `manifest`.
5. **The image and its manifest.** `output_files/<rev>.core.rbf` is what Main loads. Beside it,
   `<rev>.core.json` records the HPS IO hash, the BF23 frequency the image was built for (`refclk_hz`, 50 MHz) and
   the LW map, so Main can refuse an image that does not fit the board.

**Worked example: the Template, end to end.**

```sh
de25/tools/fetch-baseline.sh                      # once: Altera's baseline at the pinned commit
de25/tools/lint-a5.sh                             # the traps, before any compile (seconds)
export QUARTUS_LICENSE=/path/to/license.dat QUARTUS_MAC=<the licence's NIC ID>
de25/tools/build.sh                               # about 10 minutes, 7 GB
ls output_files/Template_DE25.core.rbf output_files/Template_DE25.core.json
```

The build prints the HPS IO hash it read from the image and where it found it. For the baseline it is `DF9589F2…`
at offset `0x6A374` (COMPILE: compile 3 and the baseline's own reports; `de25/manifest.example.json`).

## 3. The tools

| tool | what it is for |
|---|---|
| `de25/tools/fetch-baseline.sh` | Clones Altera's baseline at the pinned commit into `de25/baseline/` and writes `de25/baseline_hps.tcl`. Refuses any other commit or a modified clone; `--check` re-checks one in place. |
| `de25/tools/lint-a5.sh` | The Agilex 5 traps (section 5) and the pin banks, without Quartus (python3 only). After a compile it also reads the synthesis, fit and pin reports. |
| `de25/tools/build.sh` | The build, step by step (section 6.4). |
| `de25/tools/quartus-run.sh` | Runs one command inside the pinned Quartus container, with your licence. |
| `de25/tools/quartus-image.sh` | Builds that container from Altera's installers, checked against `quartus-26.3.0.114.sha1`. |
| `de25/tools/udev-stub.c` | A stub library the container needs: without it the licence manager aborts in Docker. |
| `de25/ip/make-ip.sh` | The settings of the shell's clock gate and PLLs; the one place clock frequencies and the HDMI clock phase are chosen. |
| `de25/tools/hps_io_hash.py` | Reads the HPS IO hash out of an image. Runs on its own on any saved image. |
| `de25/tools/manifest.py` | Writes the manifest; `--check` checks a manifest's schema. |
| `de25/tools/powerup.py` | Lists every register whose initial value Quartus ignored; stops the build if one that matters is listed. |
| `de25/tools/addrreg.py` | Lists the core's block RAMs whose read pointer Quartus moved into the RAM: its power-up value is then unknown. Only the ones marked HELD need a look (`de25/tools/addrreg20223.allow` for those looked at). |
| `de25/tools/clock-ip.py` | Lists the PLLs, clock IP and placed clock gates the design adds (each could change the HPS IO hash). |
| `de25/tools/stage1.py` | Says whether the shell would still meet timing on a board whose BF23 ran at 100 MHz, so such a board can still measure and refuse the image (section 7). |
| `de25/tools/port-check.py` | Checks a core's port before and after the compile: no DE10 SDC silently left out (`de25/sdc_disposition`), emu's ports included not copied, every PLL location assignment naming a real instance; the DE10 project's macros (`de25/macro_disposition`), the PLL frequencies made (`de25/pll_accept`), the SDRAM pins' I/O registers (`de25/sdram_io.allow`), the DDR ports' clocks, and `SDRAM2_EN` in a dual-SDRAM core. Needs `de25/de10_revision`. |
| `de25/tools/sta-verdict.sh` | The verdict on the timing report: met or not, clocks without a constraint, constraints that were not applied. |
| `de25/tools/qfiles.py` | The one reader of a project's file lists, for the other tools. |
| `de25/tools/stage1.tcl` | A second path listing for `stage1.py`, without stage 2's paths. The build runs it when a full device's stage-2 paths fill the timing report's ten. |
| `de25/tools/pixclk/` | The study scripts behind docs/DE25-PIXEL-CLOCK.md section 4. |
| `de25/tools/pll-search.py` | Finds the Integer-N counters nearest a core's clocks, with the error in ppm and the `core_mhz` or `core_up` line to write (docs/DE25_PLL.md, "For a porter"). python3 only. |
| `tb/de25/*.sh` | The benches (section 6.3). |

## 4. Porting a core

A core keeps its `emu`, its `hps_io` instance, its `CONF_STR`, and the OSD and scaler from the framework. What it
adds:

1. **Its revision.** Copy `Template_DE25.qpf` and `Template_DE25.qsf` as `<core>_DE25.qpf`/`.qsf` and set
   `PROJECT_REVISION` to match. The tools look for the one `*_DE25.qpf` in the root. Keep the
   `SOURCE_TCL_SCRIPT_FILE`, `SDC_FILE`, `IP_FILE`, `set_location_assignment`, `VERILOG_INPUT_VERSION` and
   `QIP_FILE` lines. `SDC_FILE de25/de25.sdc` stays ahead of every `IP_FILE` line, the core's own PLL's included.
   Add the core's own macros (the LW tiers it uses) beside the Template's six.
2. **Its file list.** Write `de25/files_de25.qip` from the core's `files.qip`, minus anything Cyclone V only. The optional shared
   files stay in it as they are: `sys/ltc2308.sv`, `sys/sd_card.sv`, `sys/arcade_video.v`, `sys/video_cleaner.sv`. Write the
   DE10 project's name in `de25/de10_revision`.
3. **Its PLL.** The DE10's `pll` is a Cyclone V `altera_pll`, which does not exist on the Agilex 5. Replace it with a
   module of the same name and ports around `de25_pll_core`, the IOPLL `make-ip.sh` generates; `de25/rtl/pll.sv` is
   the Template's (one 20 MHz output). Put the core's frequencies in a file `de25/core_mhz`, one per output; an output
   that needs a phase is written `F@Pps`. Its reference is `CLK_50M` (BF23), which has no tick until the release.
   Change the qsf's location assignment for the core `pll` to the core's instance path; every further PLL of the core
   needs an assignment too, outside bank 3A. Choosing the frequencies, and what to do with a PLL the DE10 core retunes
   while it runs: [docs/DE25_PLL.md](../docs/DE25_PLL.md), "For a porter".
4. **Its RAM.** Agilex 5 has no M10K, and Quartus Prime Pro **rejects** `(* ramstyle = "M10K" *)` (error 272006).
   Use `"M20K"` under `` `ifdef MISTER_DE25 ``. For MiSTer's `rtl/dpram.vhd` wrappers (`spram`, `spram_sz`, `dpram`,
   `dpram_dif`, `dpram_difclk`) list `de25/rtl/ram_a5.vhd` and `ram_a5.sv` instead: same names and ports, M20K.
5. **Its initial values.** Move every register declared with an initial value *inside* an `always` block to module
   scope, under `` `ifdef MISTER_DE25 ``, and keep the original under `` `ifndef MISTER_DE25 `` so the DE10 build reads
   the same text. `Template.sv` does this for `old_rd` and `old_btn`.
6. **Its nets.** Declare every net before its first use, above all inside `generate` blocks.
7. **Its `CONF_STR`.** A core that uses an LW tier puts `` `SYS_LW_CAPS `` in field 1, as on the DE10 with the LW
   bridge; it expands to `AXI:40000:80000:LW,`.
8. **Its DE10 SDC files.** Each `SDC_FILE` of the DE10 build that the DE25 build does not list gets one line in
   `de25/sdc_disposition`: `<path>|dropped|<reason>` or `<path>|ported as <de25 path>`. `port-check.py` fails a
   build that leaves one out.
9. **Run `de25/tools/lint-a5.sh`**, then the build.

**Worked example: a core with an SDRAM controller.** Say the core runs its logic at 85.909091 MHz and needs the SDRAM
clock 6747 ps later (208 degrees, NES's setting). Its `de25/core_mhz` reads `85.909091 85.909091@6747ps`: `make-ip.sh`
makes two outputs, the second shifted by the nearest step its PLL can make to 6747 ps. The core drives the SDRAM clock
pin through `sys/de25/de25_sdram_clk.sv` instead of `altddio_out`. On this board's 1.8 V SDRAM, check the controller's
ACTIVE-to-READ gap first, then sweep the phase (docs/DE25.md, the SDRAM paragraph: NES needed 2 clocks, at 208
degrees).

docs/DE25.md, "What a core must do", is the full porting guide; section 5 below explains why each rule exists.

## 5. Traps

These are the Agilex 5 and Quartus Prime Pro behaviours that break a core that builds fine on the DE10.
`de25/tools/lint-a5.sh` finds each one (its rule letter in brackets; [CLAUDE.md](CLAUDE.md) lists them all).

- **An initial value inside an `always` block is applied on every clock** [(1)]. On the DE10 `reg x = 0;` inside a
  block sets `x` once, at configuration. Quartus Prime Pro warns 16754 and re-applies the value on every clock edge,
  so the register is stuck. COMPILE: compile 3, built with `sys/audio_out.sv`'s and `sys/osd.v`'s seven such
  declarations still inside their blocks, reported `audio_out|a_en1` "stuck at 0" with 2535 nodes swept (HDMI audio's
  filter chain gone) and the OSD's pixel sizing removed. Lint fails on one in the framework's or the shared files, and
  lists them in a core's own files (`--strict` fails on those too).
- **Cyclone V primitives do not exist** [(2)]: `altsyncram`, `altddio_*`, `cyclonev_*`, `altpll`, `altera_pll`.
- **No true dual-port RAM on two clocks** [(3)]: the family has none.
- **A net used before it is declared** becomes a 1-bit or undriven net (Warnings 16746, 16788), above all in
  `generate` blocks. The build lists them in `<rev>.fwdref.txt`; the top bench fails on any implicit net.
- **Verilog the DE10's Quartus builds is refused** [(E)], one or two sites a run. A variable assigned with both `=` and
  `<=` in one `always` block is accepted until it is read after both, or assigned with `=` after a `<=` (Error 13361):
  `p[0] = d; p[1] <= p[0]; p[2] <= p[1];`. Do not only change the `=`: stage 1 would then take `d` a clock later. Give
  the new value a variable of its own. The others: an assignment above an asynchronous reset's test (13224), and a net
  named `NULL` (25542). Measured with 187 small modules (`tb/de25/tools/elab.txt`).
- **Pins in the wrong bank** [(B), (D)]: a pin we add must not sit in an HPS or memory bank, and the baseline's HPS
  and memory pins must stay exactly as Altera made them, or the HPS IO hash changes.
- **The SDC order** [(S)]: `de25/de25.sdc` must be read before any PLL's own SDC, or the PLL claims the clock pin
  first.
- **The HDMI clock's phase** [(T)]: it must stay inside its timing window (section 8).
- **A PLL without a site** [(P)]: after a fit, a PLL of ours without a location assignment fails, and so does
  `pll_pix` anywhere but V16's own site.
- **`pll_audio` at an HVIO site** [(P)] never locks unless the project builds the fabric memory (docs/DE25.md).

## 6. Building and checking

### 6.1 Fetch the baseline

```sh
de25/tools/fetch-baseline.sh           # github.com/altera-fpga/agilex5-ed-hps-baseline at QPDS26.3_REL_BASELINE_PR
de25/tools/fetch-baseline.sh --check   # re-check an existing clone, rewrite de25/baseline_hps.tcl
```

### 6.2 Lint

```sh
de25/tools/lint-a5.sh                  # before a compile: the traps and the pin banks (seconds)
de25/tools/lint-a5.sh --baseline-pin <baseline_a55.pin> --manual <manual.txt>   # pin banks proven, manual lines shown
```

Before a compile, the pin banks come from `de25/de25_banks.txt`, a transcription of the baseline's pin report; they are
proven only when lint reads a real `.pin` file (the baseline's, or ours after a compile). After a compile, the build
runs lint again over the reports and stops if it fails.

### 6.3 Benches

```sh
DE25_TB_IMAGE=<an image with Icarus >= 12 and verilator> tb/de25/all.sh        # every DE25 bench (quick; or full)
DE25_TB_IMAGE=<an image with Icarus >= 12 and verilator> tb/de25/top.sh        # de25_top + the Template, many arms
DE25_TB_IMAGE=<an image with Icarus >= 12> tb/de25/de10_same.sh                # Rule B: the DE10+LW text
```

`top.sh` runs the whole board top against a model of the HPS, in the order Main uses it: identify the shell, measure
`TICKS`, release, use the link, then a warm reboot and a second release. It runs the bridge clock at 50 and 100 MHz
(a bench rate; images are 50 MHz only), with the shell's registers starting unknown (X) and with their initial
values, with and without the video path and the OCRAM mailbox, lint-only arms for the macro sets no run builds, and
with fault injection (`tb/de25/top.sh F`, which judges a mutant only after its baseline run is green). The video
arms need GHDL 4 or later on the host. Smaller benches: `hdmi.sh` (the ADV7513 set-up), `same16754.sh` (`osd.v`,
`audio_out.sv` and `mt32pi.sv` behave the same with and without the DE25 edits), `run.sh` (the LW firewall), `run_ddr.sh`
(`ddr_axi4`), `ascal_ddr.sh` (the real `ascal` on `ddr_axi4`), `f2h_ocram.sh`, `lp4b.sh` (the fabric-side LPDDR4's
shell path and the `DDRAM`/`DDRAM2` splitter), `pll_guard.sh` and `top.sh S` (a load whose `pll_ddr` or fabric
EMIF does not start; the first alone, then seen by a host), `pclk.sh` and `si5332.sh` (route A's pixel clock and the Si5332),
`parity.sh` (the two tops' command decode against `parity.allow`), `static.sh` (pins, connections, mutants; no
simulator), `manifest.sh` and `powerup.sh`. `de10_same.sh` (Rule B) and `tb/offstate.sh` (Rule A) check the DE10
text. `shared.sh`, `sdstat.sh`, `adc.sh`, `uart.sh`, `disk.sh`, `rates.sh`, `stream.sh`, `save_dirty.sh`, `osd_status.sh`, `sdram2.sh` and `tools.sh` cover the
optional files, the lanes and the build's own checks. The benches need Icarus Verilog 12; a newer development build refuses
some of the text. `all.sh`, `tb/static.sh` and `de10_same.sh` need this repository's sources or history, and cannot pass in a
core's tree.

### 6.4 Build

One build at a time; it takes about 10 minutes and 7 GB.

```sh
export QUARTUS_LICENSE=<licence files, colon-separated> QUARTUS_MAC=<the licence's NIC ID>
de25/tools/build.sh                    # every step, check to manifest
de25/tools/build.sh --ipgen-only       # or --no-asm, --from STEP, --to STEP
de25/tools/build.sh --detached         # print a `docker run -d` form that outlives the shell
```

What lands in `output_files/`:

| file | what |
|---|---|
| `<rev>.core.rbf` | the image (if Quartus doubles the token, `<rev>.core.core.rbf`; `<rev>.rbf-name` says which) |
| `<rev>.core.json` | the manifest |
| `<rev>.core.rbf.info` | `quartus_pfg -i` on the image |
| `<rev>.powerup.txt` | every register whose initial value synthesis ignored |
| `<rev>.addrreg.txt` | block RAMs that took in their read pointer |
| `<rev>.clocks.txt` | the PLLs and clock IP the design adds |
| `<rev>.fwdref.txt` | nets used before their declaration |
| `<rev>.lint.txt` | lint-a5.sh after the fit |
| `<rev>.stage1.txt` | whether the shell would meet 100 MHz timing (PASS or NOT SHOWN), so a board with a 100 MHz BF23 can still refuse the image |

The build stops on a wrong Quartus version, a wrong baseline, a port-check or lint failure, IP whose input stamp
is missing or stale, a report that is not this compile's, or HPS IO hash sources that disagree. Timing that is not
met does not stop it: it finishes and exits 3, from every `--from` step. Problems in `<rev>.sta.rpt` (`sta-verdict.sh`), an
image that is not this sof's, and an SDC message that `de25/sdc_messages.allow` does not list stop the build. Each report's first line is the sha256 of the image it describes.

**The HPS IO hash is a measurement.** The build reads it from three Quartus reports and then parses it out of the
image itself (`de25/tools/hps_io_hash.py`); they must agree, and the value must appear exactly once in the image. It
is compared with generation 1's by default; `DE25_EXPECT_HPS_IO_HASH` names another value, and `any` turns it off.

### 6.5 Quartus container

Every Quartus step runs in a pinned container image (`de25/quartus-pro:26.3.0.114-agilex5`), through
`de25/tools/quartus-run.sh`, with the repository mounted at `/w` and your own user id. A compile needs your own
licence file(s) (`QUARTUS_LICENSE`, colon-separated) and the network-card ID they were issued for (`QUARTUS_MAC`):
the licences are node-locked, so none is kept or named in this tree. To build the image itself:

```sh
de25/tools/quartus-image.sh <directory with Altera's .run and .qdz installers>
```

It checks the installers against `de25/tools/quartus-26.3.0.114.sha1`. `quartus-run.sh` compiles `udev-stub.c` into
the gitignored `.quartus-run/` on first use; without that stub the licence manager aborts inside the container.

## 7. Clocks and resets

**Two clock pins (route A, [DE25-VIDEO-INTERFACE.md](../docs/DE25-VIDEO-INTERFACE.md), the authority for the
clocks).** `CLOCK2_50` on pin BF23 clocks the shell, the core's `CLK_50M` and every PLL but the pixel PLL;
`CLOCK1_50` on pin V16 is the pixel PLL's reference alone, so a Si5332 trim of V16 moves the pixel clock and nothing
a core uses. The board manual says 50 MHz for both (BOARD, 2026-12-04: V16 at 50 MHz to within 2 %, by U-Boot's
`TICKS` check). An image is built for 50 MHz only: every PLL is generated for it, the SDC constrains BF23 at 20 ns
and V16 at the top of the trim window, and the manifest records it. Before releasing the core, Main counts `TICKS`
(BF23) over a known time and refuses the image on a board where it is not 50 MHz.

**Two stages.** Think of the fabric as a small porch and a house behind a locked door:

```
 BF23 ─┬──► gate_br  (opens at user mode) ──► stage 1: the shell (firewall, pair, TICKS)  ──► pll_ddr ──► DDR port
       │
       └──► gate_fab (opens at RELEASE)   ──► stage 2: core, sys/ modules, video, audio, pll_audio, core pll

 V16 ─────► pll_pix (ungated, its own site) ──► the HDMI pixel clock (stage 2's video path)
```

- **Stage 1, the shell**, runs from the moment the FPGA is configured. It answers every LW address, so the HPS can
  never hang on an access. Before the release, every address outside the shell's page reads `0xDEADBEEF`.
- **Stage 2, everything else**, sees no clock tick until Main stores 1 to `FABRIC_CTRL.RELEASE`. So no register in
  the core, the shared `sys/` text or the video path changes before then, and none depends on its power-up state.
  `SHELL_STAT.released` rises once stage 2 is out of reset and the core's 40 ms start-up hold has ended.
- **The exception:** `pll_ddr` and the DDR port run from user mode, because the boot firmware's bridge handshake needs
  the port's clock (a reading of the boot firmware, UNMEASURED). The DDR master behind the port stays in reset until
  the release.
- **A warm reboot holds the core in reset.** When the HPS reboots without reconfiguring the FPGA, `h2f_reset` clears
  the release and resets the shell and all of stage 2, until Main releases again. On the DE10 the fabric never sees
  the HPS reset and the core runs on.
- **No reset relies on a power-up value.** Every reset goes through one cell, `sys/de25/de25_rst_sync.sv`, that
  asserts immediately and releases on the third clock edge. BENCH: `top.sh` starts the cells unknown and at 0.

**The PLLs.** Each is Integer-N: output = 50 MHz × M ÷ (N × C), with whole numbers. COMPUTED, at 50 MHz (VCO ÷ C):

| PLL | output | VCO ÷ C | feeds |
|---|---|---|---|
| PLL | output | VCO ÷ C | reference, site | feeds |
|---|---|---|---|---|
| `pll_ddr` | 100 MHz | 3200 ÷ 32 | `clk_br` (BF23), `IOPLL_X121_Y31_N846` | the DDR port, `ddr_axi4`, `ascal`'s memory side |
| `pll_pix` | 148.5 MHz, twice, as compiled | 2970 ÷ 20 | V16's pad, `IOPLL_X106_Y53_N346` | the HDMI pixel clock, and `HDMI_TX_CLK` 5681 ps later; reconfigured per video mode |
| `pll_audio` | 24.5763 MHz | 2900 ÷ 118 | `clk50` (BF23), `IOPLL_X63_Y0_N0` | audio, the ADV7513's audio clock and I2C (24.576 is wanted: +11 ppm) |
| core `pll` | 20 MHz (Template) | 3200 ÷ 160 | `CLK_50M` (BF23), `IOPLL_X63_Y0_N91` | the core |

The BF23 PLLs take a gated copy of BF23, never the pin: a clock pad can drive only two clock loads (COMPILE:
compile 3's first try failed, Error 24419, when V16 drove three). `pll_pix` takes V16's pad at V16's own site,
ungated. Each PLL has a fixed site in the qsf, and each PLL's reset is synchronised on its own reference.

**When one fixed PLL is not enough.** No IOPLL here is fractional, and no core PLL can be retuned (`pll_pix` alone is,
by the shell), so a core whose DE10 PLL relied on either gets one of three things, each a file in its `de25/`
directory.
[docs/DE25_PLL.md](../docs/DE25_PLL.md) has the rules, the caveats, what was measured and a how-to.

- **A core's extra PLL** (`de25/vid_mhz`): a second IOPLL for a clock the first cannot make. At an HVIO site it
  takes emu's `PLL_REFCLK` and `PLL_REFRST`, not `CLK_50M`, and gates its outputs. BOARD: on `CLK_50M` such a PLL
  never locked.
- **A second rate for that clock** (`de25/vid_alt_mhz`): a second fixed PLL and `de25_clkmux`, a glitch-free
  selector, as the PSX core's NTSC and PAL video clocks. The second PLL needs a site in the qsf.
- **A closer core clock** (`de25/core_up`, macro `MISTER_DE25_UP`): the core's `pll` cascaded from `pll_up`, a second
  IOPLL of the framework's on BF23, through emu's `PLL_UPCLK` and `PLL_UPLOCKED`; both PLLs at IO96B sites
  ([DE25_PLL.md](../docs/DE25_PLL.md) section 2.4). The older `de25/core_casc` (from `pll_pix`) is REFUSED on route
  A: the core clock would follow every mode change and Si5332 trim.

What still runs at BF23's own rate: the shell, the LW window, the core's `CLK_50M`, and the key debouncer.

## 8. The video path

With `MISTER_DE25_VIDEO`, the core's picture goes through `ascal` to the ADV7513. On route A the pixel clock follows
the video mode: the PLL words of the link's video command `0x20` give `pll_pix`'s M, N and C (Integer-N, up to
148.5 MHz), and the shell reconfigures it; with `MISTER_DE25_SI5332`, `vsync_adjust=2` trims V16 through the Si5332.
There is no direct video. [docs/DE25-VIDEO-INTERFACE.md](../docs/DE25-VIDEO-INTERFACE.md) is the authority: the
frame, the range check, the PCLK page at LW `0x1_3000`, the trim window and the test plan. Route A's framework path
has not yet run on a board (UNMEASURED). `ascal` keeps its buffers at CPU address
`0x9E00_0000`: three buffers of 8 MiB, up to `0x9F80_0000`.

**The scan-out block** (LW `0x1_2000`) lets Main show a framebuffer instead of the core's picture: set `BASE` (CPU
address), `WIDTH`, `HEIGHT`, `STRIDE` (bytes per line), then `CTRL` bit 0. The settings take effect at the next frame
boundary, so a frame is never torn. Format XRGB8888. An invalid setting shows black and is not accepted.

A setting is valid when WIDTH is 1 to 1920, HEIGHT 1 to 1080, STRIDE below 16384 and at least WIDTH × 4, and
everything `ascal` will read lies between the end of its buffers (`0x9F80_0000`) and `0xC000_0000`. `ascal` reads
up to two lines past the last visible one, in whole bursts of `N_BURST` bytes (256 for a normal core), so the top
limit is `BASE + (HEIGHT + 1) × STRIDE + ceil(WIDTH × 4 ÷ N_BURST) × N_BURST ≤ 0xC000_0000`.

**Worked example (COMPUTED).** 1920 × 1080 at STRIDE 7680: `(1080 + 1) × 7680 + ceil(7680 ÷ 256) × 256` =
8,302,080 + 7,680 = 8,309,760 bytes = `0x7E_CC00`. The highest accepted BASE is `0xC000_0000 − 0x7E_CC00` =
`0xBF81_3400`.

**The HDMI clock's phase.** The ADV7513 samples the pixel bus on `HDMI_TX_CLK`, a second output of `pll_pix`
5681 ps after the pixel clock, the same time in every mode (the shell derives the phase from each mode's M and N).
At route A's site, `IOPLL_X106_Y53_N346`, `lint-a5.sh` (T) keeps it in 5600 to 5760 ps. [DE25-VIDEO-INTERFACE.md](../docs/DE25-VIDEO-INTERFACE.md) section 4 has
the derivation and the history of the earlier figures.

[CLAUDE.md](CLAUDE.md), "The video path", holds the rest: `ddr_axi4`'s parameters and clock limits, `DDR_STAT`, the
STATUS bits, the bench arms and their limits.

## 9. The ADV7513 words

The fabric sets up the ADV7513 itself, from a fixed table of 54 registers (RGB 4:4:4, HDMI mode, I2S 16-bit 48 kHz).
The first walk after reset also starts the board's fan controller (an AMC6821 on the same I2C bus) in its own
temperature-driven mode, so the fan follows the FPGA's temperature instead of the chip's fixed power-on duty.
Main cannot write the chip; it gets two words of the scan-out page, present when `SHELL_CAPS` bit 4 is set. A host
that knows only BR's scan-out block (version 3) is unaffected: `VERSION` stays 3, and BR's block reads 0 there.

| LW offset | word | what |
|---|---|---|
| `0x1_2020` | `HDMI_CTL` (read/write, reset `0x0000_0060`) | bits 7:0 `BA`: the value written to the chip's register `0xBA` (input clock delay) at every later walk. Bit 16 `REWALK`: store 1 to request a walk (reads 0). Bit 17 `NO_INT`: re-plugs start no walk. Bit 18 `NO_POLL`: no periodic readback. |
| `0x1_2028` | `HDMI_ST` (read only) | bits 7:0 the chip's register `0x42`, 15:8 `0x3E`, 23:16 `0x9E`, from the last readback; 24 `VALID`, 25 `READ_NACK`, 26 `WALK_NACK`, 27 `BUSY`, 31:28 `WALKS` (walks completed, modulo 16) |

How it behaves:

- **A walk** writes the whole table over I2C at Standard-mode timing, about 99.1 kHz (about 17.4 ms for the 54
  entries; the first walk, with the fan entries, about 20.7 ms; COMPUTED). One runs 200 ms after the audio
  domain's reset; after that only when asked: a `REWALK`, or a re-plug (the chip's interrupt pin low for 10 ms, at
  most once a second, never with `NO_INT`). A walk is never interrupted; requests during a walk give exactly one more.
- **The readback** reads three status registers into `HDMI_ST` after every walk and about once a second (not with
  `NO_POLL`).
- **Nothing hangs.** The I2C engine waits on no pin: a walk ends in a fixed time whatever the chip does.

**Worked example: finding the clock delay** (the knob if the picture sparkles). For each `v` of `0x20`, `0x40`,
`0x60`, `0x80`, `0xA0` (bits 7:5 select the delay in 400 ps steps; `0x60` is none):

1. read `HDMI_ST` and note `WALKS`;
2. store `HDMI_CTL` = `0x0001_0000 | v` (`BA` and `REWALK` in one store; bits 17 and 18 are written too, so set them
   as wanted);
3. poll `HDMI_ST` until `WALKS` has moved and `BUSY` is 0 (about 17.4 ms);
4. with `VALID` 1, bit 20 says the chip's PLL is locked, bits 15:10 give the detected video mode (16 for 1080p60),
   bit 5 monitor sense. `WALK_NACK` or `READ_NACK` means no chip answered and nothing changed;
5. look at a fine test pattern and record whether it is clean.

Keep `0x60` unless it sits at an edge of the clean span. The bit meanings are the ADV7513 programming guide's.
BOARD (2026-12-04): monitor sense, mode 16 and PLL lock read as described, and lock and mode stayed clear while no
pixel clock ran; the clean span was not recorded. [CLAUDE.md](CLAUDE.md), "The ADV7513 words", has the exact rules
(merging requests, the switches, re-plug timing, the crossings).

## 10. How this build differs from the DE10

| what | here | why |
|---|---|---|
| `hdmi_audio_96k`, `dvi_mode`, `hdmi_limited` | not honoured: 48 kHz, HDMI mode, full range | the ADV7513 table is fixed in the fabric |
| video modes | any mode an Integer-N `pll_pix` setting reaches, up to 148.5 MHz (UNMEASURED on a board; the first board runs were 1080p60 only) | `pll_pix` has no fractional M (docs/DE25-VIDEO-INTERFACE.md) |
| `vsync_adjust=2` | a Si5332 trim of V16 inside +2035.4 / −2027.1 ppm, in place of a fractional M | the IOPLL is Integer-N |
| direct video, ALSA, analog video, S/PDIF | none | the HDMI picture is always the scaler's; the HPS SPI master ALSA needs is not exported; no such outputs |
| command `0x40` | word 2's top bit is `scan_en`, not `LFB_EN`; the other words as the DE10's | the scan-out block owns the framebuffer |
| warm reboot | the core is held in reset until the next release | `h2f_reset` reaches the fabric |
| scan-out `STRIDE`, `BASE`, top end | stricter than BR's block | `ascal`'s 14-bit stride, its buffers and its read-ahead ([CLAUDE.md](CLAUDE.md), "Divergences") |

## 11. What is not yet shown

BOARD (one board, 2026-12-04 to 2026-12-08): the HPS-first boot with the Menu core's picture from U-Boot, HDMI
1080p60 with sound, loads from Linux, the fan's auto mode, V16 at 50 MHz to within 2 %, the bridges and the DDR port
after a load, the ADV7513's answers, and the NES, PSX and MemTest ports with `de25/vid_mhz`, `de25/vid_alt_mhz`,
`de25/core_casc` and `DDRAM2`. docs/DE25.md, "Shown on one board", lists them with dates and the known faults of
those builds: PSX's "DDR3 Framebuffer" option garbled the picture, and only the 1080p60 family was right (the pixel
clock was then fixed; route A, which changes that, has not run on a board).

The main unknowns left: whether Agilex 5 honours non-zero initial values at all (the cores ran, but nothing singles
this out), the board clock in ppm, the HDMI clock phase's margins, PLL lock times after a cold power-on, and route
A's reconfiguration and trim on a board. docs/DE25.md, "Not
yet shown on a board", lists each one. Two items specific to this build:

- `ascal`'s writes stay inside its buffers by its own arithmetic (checked by the benches), not by a hardware fence;
  `ddr_axi4`'s window reaches only memory reserved from Linux.
- The PLL sites are device sites taken from the baseline and a public DE25 port; the fit places each at its
  assignment (COMPILE), and `lint-a5.sh` checks it after every fit.

## Where to read next

- [docs/DE25.md](../docs/DE25.md): porting a core in full, and writing HPS-side software (the shell page, the release
  sequence, DDR and the framebuffer, the guarded shared-file sites, what is unmeasured).
- [docs/DE25_PLL.md](../docs/DE25_PLL.md): the PLLs against the DE10's, what the framework offers in their place,
  the caveats, and the effect on cores, HDMI, audio and the SDRAM clock.
- [docs/DE25-VIDEO-INTERFACE.md](../docs/DE25-VIDEO-INTERFACE.md): the clocks on route A, the pixel clock per video
  mode, `vsync_adjust=2` and the Si5332; authoritative for the clocks.
- [docs/DE25-PIXEL-CLOCK.md](../docs/DE25-PIXEL-CLOCK.md): the design history of the HDMI pixel clock (historical).
- [docs/LW_BRIDGE.md](../docs/LW_BRIDGE.md): the LW bridge framework, its tiers and the PAD block.
- [docs/OCRAM_MAILBOX.md](../docs/OCRAM_MAILBOX.md): the proposed OCRAM mailbox (`MISTER_OCRAM`); on the DE25 it
  runs through `de25_f2h_ocram` (docs/DE25.md, "The OCRAM mailbox").
- [CLAUDE.md](CLAUDE.md): the dense reference for this directory.

## Licence

Every new DE25 file is GPL-3.0-or-later (its SPDX header says so); `COPYING.GPL3` at the root is the licence text.
The DE10 files keep their headers and licences unchanged. Altera's baseline is fetched, never committed.
