This is the dense companion to [README.md](README.md): the same subject as flag lists, exact invariants and traps.
<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# The DE25-Nano (Agilex 5) build: dense reference

Terse by design; the plain-language guide is [README.md](README.md). "Main" is the HPS firmware; "BR" is
Buildroot_MiSTer's DE25 base image (its `docs/de25-base-image.md`); "compile N" is the Nth Quartus compile of this
framework whose reports a statement cites. Board-level claims are unmeasured unless stated (docs/DE25.md, "Not yet
shown on a board").

## Scope

The same `emu` a DE10-Nano core has, built for the Terasic DE25-Nano with Quartus Prime Pro 26.3. The core's
link to the HPS is the LW bridge: a register pair (GPO/GPI) and the LW window, behind a firewall that answers
every access in fixed cycles. With `MISTER_DE25_VIDEO` (set in `Template_DE25.qsf`) it has the DE10's HDMI picture
(`ascal` on `ddr_axi4`, the osd, the shadow mask, `de25_hdmi_out`), I2S audio and the core's DDRAM; without it, the
compile-1 shape (no picture, no DDR master). The on-board SDRAM (128 MB) is the core's `SDRAM_*` ports, as MiSTer's
128 MB module (docs/DE25.md, the **SDRAM** paragraph under "What stays the same"). No ALSA, no analog or S/PDIF output.
Route A (docs/DE25-VIDEO-INTERFACE.md, authoritative for the clocks; docs/DE25-PIXEL-CLOCK.md is history): the shell
runs on BF23, `pll_pix` alone on V16, reconfigured per `0x20` frame, and with `MISTER_DE25_SI5332` `vsync_adjust=2`
trims V16 through the Si5332. Route A's framework path has not run on a board.
The pair's GPI runtime view (GPO bit 31 = 1) shows bits 25 (present) and 24 (write-idle) from configuration, not
from the release: they say the firewall is in the bitstream and answers every LW address, true before the release
too (the directory then reads `0xDEADBEEF` and a store is answered and dropped); the release is `SHELL_STAT.released`.

## Files

| file | what |
|---|---|
| `Template_DE25.qpf`, `Template_DE25.qsf` | the project; the device, HPS and EMIF come from Altera's baseline |
| `de25/de25.qip` | the framework: `de25_top.sv`, `sys/de25/*`, the shared `sys/` files this build reads, the SDCs |
| `de25/files_de25.qip` | the core's files (the Template's, with `de25/rtl/pll.sv` for its Cyclone V PLL) |
| `de25/de25_top.sv` | the board top: pins, Altera's `hps_subsys`, the clock gates and resets, `sys_top_de25` |
| `sys/de25/sys_top_de25.sv` | the DE25's `sys_top`: the link front, `hps_io`'s `HPS_BUS`, the video chain, `ddr_axi4`, the PLLs, the guards (`de25_needs_MISTER_LW`, `de25_OCRAM_needs_MISTER_DE25_VIDEO`, `de25_DUAL_SDRAM_needs_de25_sdram2_pins_tcl` and its reverse), `SDRAM2_EN` and the module's pins (`MISTER_DUAL_SDRAM`) |
| `sys/de25/hps_lw_bridge_a5.sv`, `sys/de25/axi4_answer_all.sv` | the LW firewall (fixed-cycle answer to every LW access) and the `hps2fpga` answer-all |
| `sys/de25/lw_gp.sv` | the register pair (GPO/GPI), the shell page, TICKS, the 16-deep GPO queue |
| `sys/de25/de25_save_dirty.sv` | SAVE_STAT (LW `0x1_0024`): `hps_io`'s `save_idle` on `HPS_BUS[383]` made a sticky CHANGED and a KNOWN on `clk_br`; `de25_save_wr` for a save memory on another clock (docs/DE25.md, "Telling the host that a save has changed") |
| `sys/de25/de25_osd_status.sv` | emu's `OSD_STATUS`: `sys/osd.v`'s bit on the analog osd's select, as on the DE10. The host's HD menu switches the HDMI osd off |
| `sys/de25/de25_map.vh` | the LW map: shell page `0x1_0000`, pair `0x1_0100`, window `0x4_0000` + `0x8_0000`, magic, caps bits, map generation 1, shell version 2 |
| `sys/de25/de25_si5332.vh` | the Si5332 trim window's constants (`DE25_SI_INOM` 6400, `_IMIN` 6387, `_IMAX` 6412, `_DEN` 32767: +2035.4 / −2027.1 ppm), shared by `de25_vadj`, `de25_i2c_tguard` and `de25_i2c_host` |
| `sys/de25/de25_pclk.sv`, `de25_pll_seq.sv`, `de25_vadj.sv`, `de25_i2c_host.sv`, `de25_fcount.sv` | route A's pixel clock: `pll_pix` per `0x20` frame, `vsync_adjust=2` through the Si5332, the PCLK page at `0x1_3000` (docs/DE25-VIDEO-INTERFACE.md) |
| `sys/de25/de25_rst_sync.sv` | the one reset cell (`de25rs_q`): asynchronous assert, release on the third clock edge |
| `sys/de25/de25_fb_regs.sv` | the scan-out block's register file (LW `0x1_2000`, 16 words, `HDMI_CTL`/`HDMI_ST`) |
| `sys/de25/de25_f2h_ocram.sv` | the OCRAM mailbox's AXI3 master onto the fpga2hps port (ACE5-Lite), `MISTER_OCRAM` only (docs/DE25.md) |
| `de25/de25_pins.tcl` | the fabric pins: BF23, V16, keys, switches, LEDs, the ADV7513's, `CAM_I2C` (each checked against the manual and a .pin) |
| `de25/de25_sdram2_pins.tcl`, `de25/de25_sdram2.sdc` | the second SDRAM bus: MiSTer's module on JP2, its pins and its timing; in a `MISTER_DUAL_SDRAM` qsf alone (docs/DE25.md) |
| `de25/de25_banks.txt` | each of those pins' bank and VCCIO and the baseline's signal there (the baseline's .pin; HDMI: ours) |
| `de25/de25.sdc`, `de25/de25_lw.sdc` | clocks and the shell's constraints; the crossings' bounds are `sys/lw_bridge.sdc`'s |
| `de25/ip/make-ip.sh`, `de25/ip/inputs-stamp.sh` | writes the shell's IP variants with `ip-deploy` (the clock gate, the IOPLLs); the script is their source. It validates every input first (REF_MHZ 50 only; each frequency token `^[0-9]+(\.[0-9]+)?$` with an optional `@<digits>ps`; `core_up` and `vid_casc` one line each, C 1..510, within an IOPLL's limits; `core_casc`, `core_mhz` with `core_up`, `vid_casc` with `core_up` or `vid_mhz`, `vid_alt_mhz` without `vid_mhz` or `vid_casc`, and `vid_alt2_mhz` without `vid_alt_mhz` refused), removes optional IP whose input is absent, and writes `de25/ip/inputs.sha256` last, as `.pending` until `quartus_ipgenerate` succeeds; build.sh's compile refuses a missing or different stamp |
| `sys/de25/de25_sdram_clk.sv` | the core's `SDRAM_CLK`: a PLL output (its phase from `de25/core_mhz`'s `F@Pps`) to the pin, in place of `altddio_out`; with `MISTER_DUAL_SDRAM` also `de25_sdram2_clk`, the module's clock from a DDR register in the pin |
| `de25/rtl/ram_a5.{vhd,sv}` | Agilex 5 drop-ins for MiSTer's `spram`, `spram_sz`, `dpram`, `dpram_dif`, `dpram_difclk` (M20K, same names and ports) |
| `de25/tools/{quartus-run.sh,udev-stub.c,quartus-image.sh,quartus-26.3.0.114.sha1}` | the pinned Quartus container's runner, its libudev stub, its image recipe and the installers' checksums |
| `sys/de25/de25_fb_scan.sv` | the scan-out block's words to `ascal`'s framebuffer nets at a frame boundary; STATUS's inputs |
| `sys/de25/de25_hdmi_out.sv` | the ADV7513: its init table over I2C (re-walks, the host's `0xBA`, the readback), the pixel bus registers, the forwarded clock |
| `sys/de25/ddr_axi4.sv` | the one fabric master into HPS DDR: ram1, ram2, vbuf onto F2SDRAM (FB's) |
| `sys/de25/de25_pll_guard.sv` | `pll_ddr`'s lock watched from user mode, and recalibrated when it does not come (fabric-memory builds; docs/DE25_PLL.md 2.6) |
| `sys/de25/de25_lp4b.sv` | the fabric-side LPDDR4 (`MISTER_DE25_DDRAM2*`): its EMIF (`de25_emif_b`) and a second `ddr_axi4` on it; ready, fail, the calibration time, the warm-reboot drain |
| `sys/de25/ddr_ll.sv`, `sys/de25/de25_axi_join.sv` | the low-latency core port and the join that puts it beside `ddr_axi4` (`MISTER_DE25_DDRAM2_LL`, `_DDRAM2_FAST`, `_DDRAM2_AP`, `_DDRAM_LL`; docs/DE25-DDR-LATENCY.md) |
| `sys/de25/de25_h2f_ram.sv` | the HPS-to-FPGA bridge window as that memory (`MISTER_DE25_DDRAM2_CPU`); answers by itself while the memory does not serve |
| `sys/de25/de25_vbuf_route.sv` | the scaler's reads of a core framebuffer go to the fabric memory (`MISTER_DE25_DDRAM2_FB`), the rest to the HPS's |
| `sys/de25/de25_ddram_split.sv` | for a core with one DDR master: word addresses in `[A_LO, A_HI)` to `DDRAM`, the rest to `DDRAM2` |
| `sys/de25/de25_lp4b_probe.sv` | bench (`MISTER_DE25_LP4B_PROBE`): pattern passes, rates and latencies of the fabric memory, at LW page `0x1_4000` |
| `de25/de25_lp4b_pins.tcl` | the fabric memory's pins (bank 2A), listed by a project that builds it |
| `tb/de25/ascal_ddr.sh` | the real `ascal` (GHDL's netlist) on `ddr_axi4`: throughput, latency, the picture against its truth |
| `tb/de25/ascal_mark.sh` | `ascal`'s change from one line to the next: the mark and the line buffer's select, checked at every pixel, with late reads; every other pixel as with upstream's text; planted faults |
| `tb/de25/ascal_eq.sh` | two versions of `sys/ascal.vhd` side by side, every pixel and sync clock compared: run it on each upstream change of the scaler (not in `all.sh`: it needs the old file) |
| `de25/tools/fetch-baseline.sh` | fetches Altera's baseline at the pinned commit, writes `de25/baseline_hps.tcl` |
| `de25/tools/lint-a5.sh` | the Agilex 5 traps over the build's file list, and the bank check of the pins |
| `de25/tools/build.sh` | the build: ipgen, compile, asm, pfg, the HPS IO hash and its offset, the manifest |
| `de25/tools/hps_io_hash.py` | the HPS IO hash parsed from the image's IO section, cross-checked by a search (build.sh's hash step) |
| `de25/tools/{powerup,clock-ip,manifest,stage1}.py` | build.sh's power-up report, clock-IP list (`clock-ip.py DST FIT_REPORT QSF`; it lists the placed clock gates), manifest (schema 1; it parses the hash from the image again) and stage-1-at-10-ns line |
| `de25/tools/elab_rules.py` | lint-a5.sh's rule (E): a small Verilog reader and what Quartus Prime Pro 26.3 refuses, held to `tb/de25/tools/elab.txt` (187 modules and what Quartus said of each) by `tb/de25/tools.sh A5` |
| `de25/tools/qfiles.py` | the one reader of a project's file list (`_FILE` and `VERILOG_MACRO` lines, `QIP_FILE` in place), for lint-a5.sh, clock-ip.py and port-check.py; a line it cannot read is an error |
| `de25/tools/sta-verdict.sh` | build.sh's verdict on the timing report: met or not (exit 3), clocks without a constraint, constraints not applied |
| `de25/tools/port-check.py` | a core's port against silent mistakes; (d) to (g) are below (Build): (a) a DE10 `SDC_FILE` or macro left out without a `de25/sdc_disposition` or `de25/macro_disposition` line (the DE10 project is `de25/de10_revision`'s), (b) an emu port list copied instead of included, (c) a PLL location assignment naming nothing, or a placed PLL without one; `--pre` before the compile, `--post` after it (also each core SDC's `get_clocks` patterns against the STA's clocks) |
| `de25/tools/fwdref16788.allow` | the Warnings 16788 a build may carry (`FILE SIGNAL`, two entries); the reports step fails on any other |
| `de25/tools/addrreg.py`, `de25/tools/addrreg20223.allow` | the core's block RAMs that took in their read pointer (Warning 20223), HELD or loaded every clock; a list, never a stop. The allow file has the ones looked at (`FILE RAM`) |
| `de25/manifest.example.json` | the manifest fixture: manifest.py's output on the baseline's own reports |
| `tb/de25/manifest.sh` | the fixture reproduced from the baseline's outputs, the schema check and its negatives |
| `tb/de25/powerup.sh` | `powerup.py`'s stop on `pll.sv`'s `por`: each form that names it, and the near misses; a missing report (a stop, no DST left) or none named |
| `tb/de25/top.sh` | the top-level bench: `de25_top` and the Template against a bench HPS. Runs (`DE25_TB_RUNS`, default `x50 x100 z50 i50 v50 v100 o50 o100`; it selects top_tb runs only): `x` registers and reset cells at X, `z50` reset cells at 0, `i50` declaration initial values, `v` the video path (below), `o` the OCRAM mailbox; plus arms `h`, `e` (below), `lint` (verilator `-Wall`, any `%Error` or implicit net fails; lint-only sets `ddram2`, `ddram2cpu`, `ddram2fb`, `lp4bprobe`, `fb`, `fullhres`: `MISTER_FB` and `MISTER_DE25_FULL_HRES` are lint-covered, not simulated) and `legacy` (compile only: `video_mixer` with GAMMA and HALF_DEPTH 0/1, `video_freak`, `video_freezer`). xcheck: a domain whose reset never ends fails unless it is `rst_ram` without `DE25_TB_RAMCLK`, and a run that checks no register (xn 0) fails. `top.sh F` runs `top_faults.txt`'s mutants (`DE25_TB_JOBS`, default 4, at most 8) only after each one's baseline run is green ("FAIL F: baseline <arm> not green; its mutants not judged"); a mutant is KILLED, COMPILE (fails the arm) or SURVIVED. `DE25_TB_OUT` may be relative or absolute; `DE25_TB_SEED` is the bench HPS's `+bfm_seed`. The video arms need GHDL >= 4 on the host (exit 2, DID NOT RUN, without it) |
| `tb/de25/hdmi.sh` | arm `h`: `de25_hdmi_out` with the scan-out register file and `tb/de25/adv7513_model.sv` (with a Standard-mode timing monitor; `tmon_off` turns it off); the first walk against `tb/de25/golden/` (the table, byte and edge; the edges file follows the Standard-mode I2C timing: two quarters a START, repeated START and STOP step), then the ADV7513 words. `--golden REV` captures into `$DE25_TB_OUT/hdmi-golden` (exit 2 when REV's source was not fetched); a REV whose module has the LW side is built with `HDMI_BASE_LW`, its writes must match the table, and only the edges file is replaced; exit 3 when the bench does not compile |
| `tb/de25/same16754.sh` | arm `e`: `sys/osd.v` and `sys/audio_out.sv` with and without `MISTER_DE25`, the same outputs on every clock (site K); Icarus's lifetime warning counts per file (`osd.v` 2, `audio_out.sv` 5); exit 3 when a build does not compile |
| `tb/de25/de10_same.sh`, `tb/de25/de10_same.allow` | Rule B: the DE10+LW/OCRAM stream of every shared file this branch edits is the base revision's (fcdd6ff) token stream under every macro set (none, each, all, all but each; less the `LW_` locals a file defines), except a delta an allowlist entry admits. Entry: `file\|macros\|id\|commit\|signoff\|reason`, each a correctness fix or a guard with a bench case, the normal path unchanged and an owner signoff; the no-macro set is never admitted, a stale entry fails, a commit of `-` is only noted. The control: a file's `MISTER_DE25` code (not its comments) must change its stream, and a preprocessor error fails. The summary line counts the allowlisted deltas. Rule A (stock DE10, no `MISTER_LW*`/`MISTER_OCRAM*`, is upstream d6324f2's stream) is `tb/offstate.sh`'s |
| `tb/de25/parity.sh`, `tb/de25/parity.allow` | the two tops' command decode side by side (`sys_top.v` and `sys_top_de25.sv`, per command byte), four pairs (DE10 stock, `MISTER_DISABLE_YC` and `MISTER_DISABLE_ALSA` against the DE25 with the video macro; `MISTER_DEBUG_NOHDMI` against the DE25 without it); a difference fails unless `parity.allow` (`cmd\|word\|kind\|reason`) lists it. Intended: no `0x41`, the `0x20` PLL words to `de25_pclk`, `0x2F` ignored, `0x40` word 2 `{scan_en, FB_EN, FB_FMT}` |
| `tb/de25/static.sh` | the DE25 top's static checks, no simulator: (1) pins against `de25_pins.tcl` (and the LP4B pins), (2) the `sys_top_de25` instance's connections by width, (3) every mutant line changes its file |
| `tb/de25/all.sh` | every DE25 bench in turn, one PASS/FAIL line each (`quick`, the default, with `lp4b.sh S D G` and `pclk_HOLD`, or `full`: `run_ddr.sh`, `pclk.sh vadj vadj_SLOW`, `ascal_ddr.sh`, the F arms) |
| `tb/de25/vidcalc.sh` | `hps_io`'s video measurements (0x23): read whole, and every word as with 32-bit counters; planted faults |
| `tb/de25/iir_tap.sh` | the audio filter's tap proved equal to the DE10's on every clock (yosys), and planted faults |
| `tb/de25/pclk_diag.sh` | `MISTER_DE25_PCLK_DIAG` proved to add only the raw words (yosys), and planted faults |
| `tb/de25/sdram2.sh` | the second SDRAM bus: `sys_top_de25` with an `emu` that always drives it, planted faults, lint (G) and port-check (g) |
| `tb/de25/pclk.sh`, `tb/de25/si5332.sh` | route A: `de25_pll_seq`, `de25_pclk`, `de25_vadj`, the Si5332 master and guard (docs/DE25-VIDEO-INTERFACE.md); both pass `-I sys/de25` |
| `tb/de25/save_dirty.sh` | SAVE_STAT with the real `hps_io` and `lw_gp`: arms P (a core that reports), U (one that does not), M (`de25_save_wr`), E (lint), F (planted faults) |
| `tb/de25/osd_status.sh` | `OSD_STATUS` against `sys/osd.v`'s own on every clock, the HD menu's case, the wiring in `sys_top_de25.sv`, planted faults |
| `tb/de25/uart.sh`, `disk.sh`, `rates.sh` | the serial port, the disk lane and the clock rates, each with `F` (faults); docs/DE25-UART.md, DE25-DISK.md, DE25-RATES.md. In the shell: `top.sh`'s runs `u50`, `d50`, `r50` |
| `tb/de25/stream.sh` | the audio ring in HPS DDR (`MISTER_DE25_STREAM`, docs/DE25-STREAM.md): arms T and F (faults). In the shell: `top.sh`'s run `s50` |
| `tb/de25/shared.sh` | `arcade_video`, `screen_rotate`, `video_cleaner`, `sd_card`: arms V, R, S, O, E (lint), F |
| `tb/de25/sdstat.sh` | `hps_io`'s mount command with 2 to 10 block slots, and its faults |
| `tb/de25/adc.sh` | `sys/ltc2308.sv` against a TLA2518 model |
| `tb/de25/tools.sh` | build.sh's and port-check.py's own rules on small made-up trees; `F` = faults |
| `tb/de25/ddr_faults.sh`, `ddr_hz.sh` | `ddr_axi4`'s faults (arms B and G of `run_ddr.sh` with them); its read hazard proved with yosys |
| `tb/de25/ocram_faults.sh` | the mailbox's fixes each taken out again, over `tb/run.sh`; `--list-only` checks that each still applies |
| `tb/de25/run.sh` | `hps_lw_bridge_a5` and the shell under random AXI4 traffic (`lw_a5_tb.sv`, `axi4_m.sv`) |
| `tb/de25/run_ddr.sh` | `ddr_axi4` alone (`ddr_axi4_tb.sv`), arms `A H1 H4 D1 ... T`, seeds `DDR_TB_SEEDS`; output in `tb/out/ddr_tb` |
| `tb/de25/f2h_ocram.sh` | `sys/ocram_axi.sv` through `de25_f2h_ocram` onto an ACE5-Lite OCRAM model; `F` = mutants |
| `tb/de25/pll_guard.sh`, `tb/de25/top.sh S` | `de25_pll_guard` on a PLL model that locks late, after n recalibrations or never; the same starts and the EMIF's faults through `de25_top`, as a host sees them (`start_tb.sv`) |
| `tb/de25/lp4b.sh` | arms S (`de25_lp4b` on a stand-in EMIF with `de25_h2f_ram` and `de25_vbuf_route`; variants 0-10: 4 the router alone, 5 a port dropped mid-burst, 6 PLL lock loss, 7 SLVERR and the poll timeout), D (`de25_ddram_split`), F (mutants), G (the parameter guards, compile only) |
| `tb/offstate.sh` | arm S of `tb/run.sh`: a build without `MISTER_LW` (and `MISTER_DE25`) reads upstream's text, sites J, K, L, N, O included |
| `de25/tools/pixclk/{pll_cascade,pll_precision}.py` | the integer-N IOPLL precision study behind docs/DE25-PIXEL-CLOCK.md section 4 |
| `de25/tools/pll-search.py` | the Integer-N counters nearest a core's clocks, their ppm, and the `core_mhz` or `core_up` line (`--up`); docs/DE25_PLL.md, "For a porter" |
| `de25/core_mhz` (a core's, optional) | the core's `pll` outputs as make-ip.sh's `CORE_MHZ` (`F` or `F@Pps` per outclk); build.sh passes it |
| `de25/core_up` (a core's, optional, in place of `core_mhz`) | `UM UN UC M N C0 C1 ...`: the core's `pll` cascaded from `pll_up` on BF23 (macro `MISTER_DE25_UP`, emu's `PLL_UPCLK` and `PLL_UPLOCKED`, `de25/ip/de25_pll_up.ip` and an IO96B site for each in the qsf; lint-a5.sh (U)); docs/DE25_PLL.md section 2.4 |
| `de25/rate_rows`, `de25/rtl/rates_table.vh` (a core's, optional) | the rates of a core with several clock sets, and the table `de25/tools/pll-rates.py` makes of them; `de25_pll_rate`, `de25_clksel`, `de25/de25_rates.qip`, and with more than one row `MISTER_DE25_RATES` (lint-a5.sh (U)); docs/DE25-RATES.md |
| `de25/core_casc` (a core's, optional, in place of `core_mhz`) | REFUSED on route A: make-ip.sh exits and `MISTER_DE25_CASC` stops elaboration (a core clock may not follow `pll_pix`; docs/DE25-VIDEO-INTERFACE.md section 9 lists the options) |

Nothing of Altera's is committed: `de25/baseline/` and `de25/baseline_hps.tcl` are fetched and generated.

## Fetch, lint, bench

Lint rule letters (`de25/tools/lint-a5.sh`'s header is the authority). Errors: (1) an initial value inside an `always`
or `initial` block or a non-automatic function or task, in ours (`de25/`, `sys/de25/`) and the shared `sys/` files,
and a Warning 16754 naming one in the synthesis report; (2) a Cyclone V or legacy atom (`altsyncram`, `altddio_*`,
`cyclonev_*`, `altpll`, `altera_pll` ...) in any file; (3) an array written under two clocks, in ours; (H) the
`HPS_INITIALIZATION "HPS FIRST"` line; (D) the HPS/EMIF pin delta against the baseline; (B) a pin we add in an HPS or
EMIF bank, of unknown bank, or taking another baseline signal; (W) `PROMOTE_WARNING_TO_ERROR 12677` missing, or a
`CLOCK_SPINE` line; (M) `de25/manifest.example.json` not schema 1; (S) `de25/de25.sdc` not once, ahead of the first
`IP_FILE`, in the qsf only; (T) `PIX_TX_PS`'s window and the fitted phase; (P) `pll_audio` placed at an HVIO site
without the fabric memory (from the qsf, before the build) and, after a fit, a PLL of ours with no location assignment
or fitted elsewhere; (E) in any file, Verilog Quartus Prime Pro refuses in elaboration, a site or two a run
(`de25/tools/elab_rules.py`: Errors 13361, 17833, 13224, 19544, 22618, 25542). Listed only: (E) under a parameter's `if`, (1) and (3) in core files (`--strict` makes them errors; (3) in
shared files likewise), Warning 16746 in the synthesis report, and (4) every non-zero declaration initial value in the
shared `sys/` files. `--allow-missing` lists an absent file or baseline instead of failing. The project is the one
`*_DE25.qpf` in the root (else `Template_DE25`), as in build.sh.

```sh
de25/tools/fetch-baseline.sh          # clones github.com/altera-fpga/agilex5-ed-hps-baseline at QPDS26.3_REL_BASELINE_PR
de25/tools/lint-a5.sh                 # --baseline-pin <baseline_a55.pin> proves the pin delta; --manual <manual.txt>
DE25_TB_IMAGE=<an image with Icarus >= 12 and verilator> tb/de25/all.sh quick   # or full; each bench also alone
DE25_TB_IMAGE=<an image with Icarus >= 12 and verilator> tb/de25/top.sh
DE25_TB_IMAGE=<an image with Icarus >= 12> tb/de25/de10_same.sh
```

`fetch-baseline.sh` refuses a clone that is not commit `8d88fc5aaa42…` or has local changes, and `--check` re-checks
one in place. `lint-a5.sh` reads each file as the DE25 build does (the qsf's macros), fails on a trap in the shell's
own files, on a project without the baseline's `HPS_INITIALIZATION "HPS FIRST"` or without `PROMOTE_WARNING_TO_ERROR
12677`, on a qsf that does not list `de25/de25.sdc` once ahead of its `IP_FILE` lines (or a qip that lists it too), on
an HPS or EMIF assignment that is not the baseline's, and on a pin we add that sits in an HPS or EMIF bank or that the
baseline uses for another signal. Rule (1) fails on a variable declared with an initial value inside an `always` block
(or a static function or task) in the shell's own files AND in the shared `sys/` files, as the build reads them (a
DE10 declaration under `` `ifndef MISTER_DE25 `` does not count): Quartus Prime Pro applies such a value on every
clock (Warning 16754). Compile 3's synthesis report shows it on our design: `sys_top|audio_out|a_en1` is "stuck at 0
due to stuck port d" with 2535 nodes swept, `audio_out` is left with 74 combinational ALUTs, and `hdmi_osd|pixsz[*]`
and `audio_out|cnt[*]` are removed (site K below). After a compile it fails on a Warning 16754 in `<rev>.syn.rpt`
(`--syn-report`, default beside `--fit-report`) that names one of those files, and on a synthesis report that is
missing, empty or not whole (it must carry `Synthesis report`, `; Synthesis Messages ;` and `Info: Quartus Prime
Synthesis was successful.`). Both are only listed for the core's own files; the summary line counts the core's. It
lists the rest of what it finds in the shared files. The evidence differs by mode. The HPS and EMIF lines are exact by
construction (extracted unchanged). Before a compile, the banks of our pins come from `de25/de25_banks.txt`, a
TRANSCRIPTION of the baseline's `.pin` (its SHA-256 is recorded there; the fetched tree has no `.pin`). It is a PROOF
only when lint reads a `.pin` itself: `--baseline-pin` (the baseline's, checked against that SHA-256) or
`--pin-report` / `output_files/<rev>.pin` (ours, after a compile: every HPS and EMIF row compared with the baseline's,
and every pin we add at its real bank). After a fit (`--fit-report`, default `output_files/<rev>.fit.rpt`) it prints
every PLL and clock-control cell with its site and bank (the nearest placed I/O pin's: a hint, not the proof, which is
the hash), and fails on a PLL that is not the HPS/EMIF IP's own and has no location assignment in the qsf; a design
with no PLL of ours passes. The qsf carries no `CLOCK_SPINE` line (lint fails on one), and 12677 must be an error.
Lint errors added since: the clock-gate count after a fit (three in the Template), the fit anchors, the PLL count,
exactly one `pll_pix` with an `outclk1`, the pin bank floor, and the baseline's ports against `de25_top`'s declared
ports. The bench runs the bridge clock at 50 and 100 MHz (a bench rate only: images are 50 MHz) with the shell's
registers starting at X, and once with their initial values, in the host's order: probe, measure TICKS, release, the
link; then a warm reboot and a second release.

## Build (one at a time, and only when approved)

```sh
export QUARTUS_LICENSE=<licence files, colon-separated> QUARTUS_MAC=<the licence's NIC ID>
de25/tools/build.sh                   # Template_DE25: check prep ipgen compile asm pfg info reports hash manifest
de25/tools/build.sh --ipgen-only      # or --no-asm, --from STEP, --to STEP
de25/tools/build.sh --detached        # prints the `docker run -d` form (check..info); then --from reports on the host
```

`DE25_REFCLK_MHZ` names BF23's frequency, and 50 is the only value: make-ip.sh refuses another, and there is no
100 MHz image. The detached form passes it into the container only when the caller set it; the compile step refuses
one that differs from `de25/ip/refclk_mhz`. `--detached` checks the baseline on the host (`fetch-baseline.sh
--check`) and that the libudev stub is built, and refuses `--to`, `--ipgen-only`, `--no-asm` and a `--from` past
`info`. Before the container steps `port-check.py --pre` runs on the host, and a finding, or a host without
python3, stops the build. The compile step refuses IP whose input stamp (`de25/ip/inputs.sha256`,
`inputs-stamp.sh`) is missing or not the
inputs' as they are now: run from `ipgen`. The project is the one `*_DE25.qpf` in the root; the revision argument
defaults to it. Steps `reports`, `hash` and `manifest` are Python on the host (the image may have no python3).
`port-check.py` also has (d) the PLL frequencies made against those asked for (`de25/pll_accept`), (e) the SDRAM pins' I/O
registers (`de25/sdram_io.allow`), (f) the DDR ports' clocks and (g) `SDRAM2_EN` read by a dual-SDRAM core. A Warning 16754
in the core's files needs a line in `de25/init16754.allow`, an SDC message one in `de25/sdc_messages.allow`; an SDC file not
read to its end, a problem in `<rev>.sta.rpt` (`sta-verdict.sh`) and an image that is not this sof's stop the build.
Timing not met: the build carries on and exits 3 at the end, from every `--from` step. One build at a time: about 10 minutes and 7 GB. The
reports step runs only for this compile's image (the sof no older than the fit report, the fit report no older than
the synthesis report; `stage1.txt` is removed at the compile's start), and each report's first line is its sof's
sha256. It writes `<rev>.fwdref.txt` (Warnings 16746, 16749, 16788: use before declaration; a 16788 not in
`de25/tools/fwdref16788.allow` fails), `<rev>.addrreg.txt` (Warning 20223, a list),
`<rev>.powerup.txt` (no synthesis or flow report is a failure),
`<rev>.clocks.txt` (placed clock gates not the sources' count is a failure), `<rev>.lint.txt` (lint-a5.sh post-fit;
a failure stops the build), `port-check.py --post` (likewise), and `<rev>.stage1.txt` (`de25/tools/stage1.py`):
whether stage 1 (`clk_br`) meets 10 ns whatever the board's BF23 (its clock is the Clocks table's base clock on
`CLOCK2_50`, named in the line if it is not `clk_bf23`), PASS or NOT SHOWN, repeated in the build's summary and
never a stop (no line at all is one); an image built for 50 MHz must still answer TICKS on a board whose BF23 runs
at 100 MHz, so the host can refuse it. In a full device (PSX with the Si5332 block) the report's ten paths per panel
are all stage 2's (`pclk`), and the line reads NOT SHOWN, "not separable": build.sh then runs `de25/tools/stage1.tcl`
(`quartus_sta`, about a minute), which lists the ten again without the registers `gate_fab` and `gate_ddr` clock
(`get_fanouts -stop_at_clocks` of the gates' outputs), and the line says so. PASS covers `clk_br` only: on such a
board the port's free domain also runs before the host refuses the image, with `pll_ddr` at twice its frequency
(its reference is `clk_br`), and nothing times that. These build-step changes are checked by `sh -n` and
`py_compile` only; no compile has run them yet.

It runs through `de25/tools/quartus-run.sh` (`QUARTUS_RUN`, this tree's own) with the pinned image (`QUARTUS_IMAGE`,
default `de25/quartus-pro:26.3.0.114-agilex5`; the `check` step refuses another Quartus build). Products in
`output_files/`: the HPS-first core image (`<rev>.core.rbf`, or `<rev>.core.core.rbf` if 26.3 doubles the token: the
`pfg` step records which in `<rev>.rbf-name`, and that file is the one the loader is given), its `.info`, its manifest
(the image's name less `.rbf`, plus `.json`), `<rev>.powerup.txt` (every register whose initial or power-up value
synthesis reports ignored, don't-care or not implemented) and `<rev>.clocks.txt` (the PLLs and clock IP the design adds:
hash-risk items). The HPS IO hash is a measurement: it is read from the assembler report, the pfg log and `quartus_pfg
-i`, the build fails if they disagree or none prints one, and it is compared with generation 1's; `DE25_EXPECT_HPS_IO_HASH=any` turns that off.
`de25/tools/hps_io_hash.py` then parses the hash out of the image: the little-endian u32 at `0x408` (the first section's
size) is where the IO section starts, its magic `0x97566593` and type `"IO"` are checked, and the hash is the 32 bytes
at +`0x374` (the layout as de25-nano-debian, MIT, describes it in `packages/fpga-tools/de25-fpga:173-179`; compile 3's
images have `[0x408]` = `0x6A000`). A search of the image for the reported value is the cross-check: the build fails
unless the parsed value is the reported one and the search finds it exactly once, at the parsed offset. The build prints
the offset and whether it is generation 1's `0x6A374`; the manifest takes the parsed value and offset. The tool runs on
its own on any saved image (`python3 -I de25/tools/hps_io_hash.py IMAGE HASH`). The manifest is schema 1, exactly:
`manifest` (1), `core`, `rbf`, `rbf_sha256`, `base_generation` (`quartus_build`, `baseline_commit`, `hps_io_hash`,
`hps_io_hash_offset`, `hps_io_hash_count`, `hps_io_hash_source`, each source one of `asm`, `pfg`, `info`), `refclk_hz`
(50,000,000: make-ip.sh's one parameter, BF23's frequency, the only one it accepts),
`lw_map_generation`, `shell_version` and `lw_map` (`shell`, `pair`, `window` {`base`, `size`}). Its fixture,
`de25/manifest.example.json`, is manifest.py's output on the baseline's own reports; `tb/de25/manifest.sh` reproduces it
and checks the schema, and lint checks it. After the fit, the `reports` step runs lint-a5.sh's post-fit mode
(`<rev>.lint.txt`). `build_id.v` is written by the `prep` step (the DE10's `sys/build_id.tcl` is not run).


### Quartus container

`de25/tools/quartus-run.sh COMMAND...` runs a command in the pinned image with the current directory at `/w`, under
your uid, and a stub libudev (`udev-stub.c`, built into the gitignored `.quartus-run/`; without it FlexLM aborts in
the container). A compile needs your own licence file(s) (`QUARTUS_LICENSE`, colon-separated) and the NIC ID they
were issued for (`QUARTUS_MAC`); the licences are node-locked, so none is kept or named in this tree.
`de25/tools/quartus-image.sh DIR` builds the image from Altera's installers, checked against
`quartus-26.3.0.114.sha1`.

## Clocks and resets

Route A (docs/DE25-VIDEO-INTERFACE.md, the authority for the clocks, their references and sites): the shell's clock
pin is CLOCK2_50 (BF23); CLOCK1_50 (V16), which the Si5332 trims, is pll_pix's reference alone, ungated, at V16's own
HVIO site. No core clock may come from pll_pix, V16 or anything a trim or a mode change moves: `de25/core_casc` and
`MISTER_DE25_CASC` are refused, and a core that needs a cascade takes it from `pll_up` on BF23 (`de25/core_up`). The
manual says 50 MHz for both pins, and an image is built for 50 MHz only: make-ip.sh refuses any other `REF_MHZ` and
writes 50 to `de25/ip/refclk_mhz`; `de25.sdc` constrains `clk_bf23` at 20 ns with no fallback (a missing
`refclk_mhz` is a critical warning, any value but 50 an error), and `clk_v16` at 19.959375 ns, the top of the Si5332
guard's window (+2035.4 ppm), so `pll_pix` is timed at its fastest (148.802 MHz for 148.5). Every IOPLL output clock
is derived from its reference's constraint by the PLL's own ratios. The manifest records 50 MHz as `refclk_hz`, and
the host measures BF23 (the shell's TICKS) before it releases the fabric and refuses a mismatch. `de25.sdc` is read
before the IP's SDC files (the qsf lists it ahead of its `IP_FILE` lines; lint-a5's (S) checks it): an IOPLL's own SDC
traces its reference through the gate to the pad and derives its clocks from the clock it finds there, creating one of
its own (`<instance>|de25_pll_<name>_refclk`) only if there is none. Read after them, `de25.sdc`'s `create_clock` is
refused (332049) and the pad's clock is an IOPLL's; `de25.sdc` then adopts it with a critical warning and checks its
period, and `de25_lw.sdc` and `stage1.py` find the pad's clock by its target, never its name, and keep it out of every
PLL's clock group (else stage 1 would be timed against that PLL's outputs as one clock). `de25_lw.sdc` lists every
clock with a target that is in no asynchronous group (one critical warning), and a `pll_pix` without `outclk1` (a
critical warning; `lint-a5.sh` makes it an error after a fit with the video macro). These SDC rules are COMPILE-
unverified. What runs at BF23's own rate: the shell, the window and the core's `CLK_50M` (the Template uses it only as
its PLL's reference), and the key debouncer (a sample every 100,002 cycles, `btn_div` 0..100001: 8 samples, 16 ms at
50 MHz, behind the board's own debounce). The fabric starts in two stages:

- Stage 1, the shell (the firewall, the hps2fpga answer-all, `lw_gp`'s bridge side) and `pll_ddr`'s reference: `clk_br`,
  BF23 through a clock gate whose enable is `~ninit_done` itself; reset `rst_shell` from `ninit_done | h2f_reset`. The
  four bridge resets of `hps_subsys` take this synchronised reset, as Altera's baseline feeds them one, never the raw
  level.
- Stage 2, everything else (the LW window, the scan-out block, `sys_top_de25`'s logic, the shared sys/ modules, the
  core, every PLL but `pll_ddr` and `pll_pix`): BF23 through a second gate, as `clk_lw` (the window's bridge side) and
  `clk50` (the core's `CLK_50M`, and the reference of `pll_audio`, `pll_up` and the core's `pll`). Its enable,
  `fab_clk_en & ~ninit_done`, is set by the HPS's first store to `FABRIC_CTRL.RELEASE` and cleared only by
  `ninit_done`, asynchronously. Its resets, one per domain, come from `ninit_done | h2f_reset | ~RELEASE`.
  `SHELL_STAT.released` rises only once the window's domain is out of reset and the core's start-up hold has ended
  (40 ms), so an access that follows it is served and a mount does not fall into `RESET`.
  While not released, every LW address outside the shell page reads `0xDEADBEEF`.
- **A warm reboot HOLDS the core in reset.** `h2f_reset` clears RELEASE and resets the shell and ALL of stage 2 with
  stage 2's clocks still running (they open once): the core, the shared text and the scan-out block sit in reset,
  clocked and dark, until a host releases the fabric again. This is not the DE10's behaviour, where the fabric
  never sees the HPS reset.
- **No reset rests on a power-up value.** Every reset is one cell, `sys/de25/de25_rst_sync.sv`: asserted
  asynchronously by its sources (so while its clock is stopped, whatever its flops woke as) and released on the
  third edge of its clock. `tb/de25/top.sh` starts the cells at X (x50) and at 0 (z50) and checks that stage 2 has
  no clock edge before RELEASE and that the shell stays in reset until `ninit_done` falls. In the SDC the
  asynchronous sources' paths into the cells' presets (and `fab_clk_en`'s clear) are cut, as the baseline cuts its
  own reset synchronisers' sources; the cut names the cells' `de25rs_q` flops, and a pattern that matches nothing
  is reported.
- **The one exception: `pll_ddr` and the F2SDRAM port run from user mode.** After every load the boot firmware (TF-A's
  reset manager) enables the bridges with a handshake: `fpgahsreq` until `fpgahsack`, the F2SDRAM port's flush request
  and acknowledge, then `fpgahsreq` low until `fpgahsack` falls, each step polled for 300 ms. The first and last are
  `hps_subsys`'s one handshake conduit, `h2f_warm_reset_handshake`, whose `reset_req` de25_top loops to `reset_ack`
  combinationally, as Altera's baseline does. The flush is internal to the HPS; that it needs only the port's clock is
  our reading of TF-A, an assumption until a board shows it (the bench models it as port-clock edges only, not the
  port's reset level or RREADY). So `pll_ddr` runs from user mode (its reference and reset below), and its output
  `clk_ddr_f` is the port's clock, never gated. The port's reset is its own cell on that clock from `ninit_done |
  h2f_reset | ~locked`, without RELEASE: the port leaves reset at user mode. `ddr_axi4` and our blocks beside it
  (DDR_STAT's crossings, the client reset request's synchroniser, the scan-out block's `clk_ddr` side) run on
  `clk_ddr_f` too, held in reset by `rst_ddr` (stage 2's sources plus `~locked`) until the release, with RUN 0 behind
  it: before the release the port is out of reset with every master VALID low. Their registers rest on that reset, never
  on an initial value. The `v50`/`v100` arms start them at X and read: xcheck over the scan-out block's `clk_ddr` side,
  `dstat_lwx` and `f2s_keep` once their reset ends; all of `ddr_axi4`'s X flag (`tb_x`, every port) at every port-clock
  edge once all of its resets have ended, which only `v100` reaches (in `v50` DDRAM_CLK never runs, so ram1's side stays
  in reset). `ddr_axi4` rests on no client side's power-up value: each side's handshake code takes its reset
  asynchronously, so a side whose clock has not run reads as reset to the other. The shared text keeps its basis:
  `ascal`'s Avalon side and hps_io's `clk_100` slot take `clk_ddr`, `clk_ddr_f` through a third clock gate (`gate_ddr`,
  the shell's `de25_clkgate`) enabled with stage 2's, so they see no edge before the release. The free-to-gated boundary
  is `ddr_axi4`'s vbuf port: one clock on two networks, its paths timed as same-clock paths. Stated limits:
  - `ascal`'s Avalon reset is `~reset_req`, which rests on `reset_req`'s power-up value (1) for up to one `clk_lw`
    period after the release, until `rst_lw` loads it; harmless, since `ddr_axi4` holds vbuf waiting until
    `rst_ddr`, which waits for `rst_lw`, ends.
  - `gate_ddr`'s enable (the stage-2 gate's) is asynchronous to `clk_ddr_f`: at the first release its negative
    latch may resolve late once; any runt lands on logic still held in reset (`ascal` by `reset_req`, `ddr_axi4`
    by `rst_ddr`) or on hps_io's video-timing counts, which the host reads only later.
  - The bench's IOPLL model shows ordering only (reset against reference edges, lock against the domain resets):
    it starts at its nominal frequency whatever its reference, and shows no lock time, no jitter and no stopped
    reference.
- hps_io's `clk_100` slot (`HPS_BUS[43]`) is `clk_ddr` (pll_ddr's 100 MHz, gated). Without the video macro there is no
  `pll_ddr` and the slot is tied to 0, never a board clock: the counts the host reads stay 0 ("no video").
- The PLLs (`de25/ip/make-ip.sh`, all Integer-N from a 50 MHz reference; sites in `Template_DE25.qsf`, which
  docs/DE25-VIDEO-INTERFACE.md section 1 restates): `pll_ddr` 100 MHz at `IOPLL_X121_Y31_N846` (HVIO) on `clk_br`
  (`clk_ddr_f`: the F2SDRAM port, `ddr_axi4`; `clk_ddr`, its gated copy: `ascal`'s Avalon side); `pll_pix` at
  `IOPLL_X106_Y53_N346` (V16's own HVIO site) on `clk_pixref`, V16's pad ungated, compiled at 148.5 MHz and 148.5 at
  `PIX_TX_PS` (`clk_hdmi`, and `HDMI_TX_CLK` forwarded from the PLL, below), generated with the HVIO reconfiguration
  port and rewritten per `0x20` frame by `de25_pclk`; `pll_audio` 24.576 MHz at `IOPLL_X63_Y0_N0` (IO96B) on `clk50`
  (`clk_audio`: `audio_out`, `ddr_svc`, the ADV7513's MCLK and its I2C walk); the core's `pll` at `IOPLL_X63_Y0_N91`
  (IO96B) on `CLK_50M` (`de25/rtl/pll.sv` around `de25_pll_core`, the core's frequencies, 20 MHz for the Template);
  with `de25/core_up`, `pll_up` on `clk50` at an IO96B site. BF23 reaches `pll_ddr`, `pll_audio`, `pll_up` and the
  core's `pll` only through `gate_br` or `gate_fab`, never from the pin (a pad routes to two clock loads, not three:
  Error 24419 in compile 3, when V16 fed `pll_ddr` and both gates). `pll_ddr` must run from user mode, before stage 2's
  gate opens; its reset, `rst_pllddr`, is `ninit_done` through a `de25_rst_sync` on `clk_br`, released on the
  reference's third edge; never `h2f_reset`, so a warm reboot neither resets it nor stops its reference. The fitter
  accepts that global-network reference at the HVIO IOPLL (IOPLL type "HVIO Fabric-Feeding"). `pll_pix` takes V16's
  pad at V16's own site, ungated: an HVIO IOPLL locks only on a reference that runs from user mode. `pll_audio`,
  `pll_up` and the core's `pll` take `clk50`, gated, so they see no reference edge before the release. **Every IOPLL's
  reset is synchronised on its own reference**: `rst_pllref`, the stage-2 gate's own enable (`~fab_clk_en |
  ninit_done`) through a `de25_rst_sync` on `clk50`, for `pll_audio` and `pll_up`; `rst_pllpix`, the same enable
  through a `de25_rst_sync` on `clk_pixref`, for `pll_pix`; `rst_pllaud` on `clk_br` for `pll_audio` under
  `DE25_LP4B_PINS` (below). Each falls on its reference's third edge, so each PLL leaves reset with its reference
  running (the bench checks at least two edges while held), the core `pll`'s `por` rule without a power-up counter.
  None is reset by a warm reboot: stage 2's resets (`rst_ddr`, `rst_hdmi`, `rst_aud`, and the port's, each also held
  until its PLL locks) take effect with the clocks running, so the DDR master and the F2SDRAM port are reset with
  edges. The core's `pll` is held in reset from configuration until 15 reference cycles after the release by its own
  counter `por`, and keeps running through a warm reboot (emu has no stage-2 reset port; the Template ties its `rst` to
  0). `por` is the one reset in our files that rests on a power-up value (`4'hF`): its clock has no edge before the
  release, the shared text's own basis; the compile's `powerup.txt` must not list it (`powerup.py` stops the build if it
  does). Each has a location assignment in the qsf outside bank 3A; the qsf has no `CLOCK_SPINE` line. Integer-N cannot
  make 24.576 MHz exactly from 50. ipgen's counters (VCO / C): `pll_ddr` 3200/32 = 100 MHz, `pll_pix` 2970/20 = 148.5
  MHz on both outputs (M 297, N 5), `pll_audio` 2900/118 = 24.5763 MHz (+11 ppm), the core's `pll` 3200/160 = 20 MHz.
  Each IOPLL cell is `<instance>|de25_pll_<name>| tennm_ph2_iopll`, the names the qsf's location assignments use.
- **A core's PLL at an HVIO site takes `PLL_REFCLK`, not `CLK_50M`.** emu has two DE25 ports for it: `PLL_REFCLK`
  (`clk_br`: BF23 from user mode and through every warm reboot) and `PLL_REFRST` (`rst_pllddr`), the pair `pll_ddr`
  runs on. The PSX core's second PLL (its `de25/rtl/pll2.sv` around `de25_pll_vid`, `de25/vid_mhz`) sits at
  `IOPLL_X106_Y2_N346`, an HVIO fabric-feeding IOPLL in bank 6F, the type of `pll_ddr`'s site. On `CLK_50M` with the
  core `pll`'s `por` rule that IOPLL never locked on the board: its output ran free near 20 MHz and moved 0.16%
  between 100 ms windows, while `pll_pix`, `pll_audio` and the core's `pll` locked. On `PLL_REFCLK` and `PLL_REFRST`
  it locked on every load on the bench (2026-12-05), and again after a reset pulse. Altera's rule is that every IOPLL
  reference is stable and free-running when configuration starts, because the I/O manager calibrates the PLL then
  (Agilex 5 Clocking and PLL User Guide, PLL calibration). `clk_br` starts at user mode, which the board shows is
  soon enough; `CLK_50M` starts at the release, seconds later. Stage 2 must still have no edge before the release:
  the core passes such a PLL's outputs through a `de25_clkgate` whose enable is a register on `CLK_50M`, set on its
  second edge (the gate's negative latch takes the asynchronous enable, as `gate_ddr`'s does). A core PLL at one of
  the bottom-edge IO96B sites keeps the `CLK_50M` rule above.
- **With the fabric-side LPDDR4 built, `pll_audio` is such a PLL.** The memory's controller takes `IOPLL_X63_Y0_N84`
  (it fits nowhere else), and the project's qsf has `pll_audio` at an HVIO site (the PSX route-A fit:
  `IOPLL_X121_Y6_N846`, bank 6F; `pll_up` then holds `IOPLL_X63_Y0_N0`, and `pll_ddr` `IOPLL_X1_Y3_N346`).
  Under `DE25_LP4B_PINS` `sys_top_de25` gives it `clk_br`, and a reset of its own, `rst_pllaud`: `pll_rst` through a
  `de25_rst_sync` on `clk_br`, so the PLL is held until the release and `clk_audio` starts with the rest of stage 2
  (an IOPLL in reset is taken to drive no clock, as the rule for the PLLs on `CLK_50M` already assumes; not measured).
  It has no clock gate: with a `gate_aud` after it, the fit of the PSX core found no site for that core's `gate_vid`
  (175001; the IOPLLs at `IOPLL_X121_Y6_N846` and `IOPLL_X106_Y2_N346` reach one clock gate between them,
  `CLKGATE_X121_Y51`). So two gated PLL outputs in bank 6F do not fit. The first builds with the memory left it on
  `clk50`, and on the bench `rst_aud` never released (2026-12-06, every load): the scan-out block's STATUS bit 7 (the
  ADV7513's set-up done) stayed 0 and `ddr_svc`'s port never opened, so no I2S either; lock itself is not reported.
  The picture hid it: the frame count ran, and the transmitter keeps the set-up of the core loaded before.
  `lint-a5.sh` (P) fails a fit with `pll_pix` anywhere but `IOPLL_X106_Y53_N346`, or `pll_audio` at an HVIO IOPLL
  on `clk50`.
- `HDMI_TX_CLK` is `pll_pix` outclk1, `make-ip.sh`'s `PIX_TX_PS` = 5681 ps after `clk_hdmi` (a time, kept in every
  mode by `de25_pll_seq`; 135 eighths of a VCO period at 2970 MHz, register `0x0538880A`), equal to `de25_map.vh`'s
  `DE25_PIX_TX_PS`. The window at route A's site, `IOPLL_X106_Y53_N346`, is 5600..5760 ps, the middle of what 168
  fits leave (docs/DE25-VIDEO-INTERFACE.md section 4, "Why 5681 ps"). `de25_lw.sdc`'s output delays are the ADV7513's setup
  1.8 ns and hold 1.3 ns, another project's reading of the datasheet paired with its board sweep (de25-nano-debian,
  MIT: `fpga/constraints/hdmi_io.sdc:4-6,13-14`; we do not hold the sheet). `hdmi_tx_clk` takes outclk1's waveform (no
  phase in the SDC). `lint-a5.sh` (T) fails a `PIX_TX_PS` outside the window or not `DE25_PIX_TX_PS`, and, after a
  fit, a report without exactly one `de25_pll_pix` PLL or an outclk1 phase outside the window or more than half a
  step from `PIX_TX_PS` (an IP not regenerated). `build.sh`'s compile step refuses a generated `de25_pll_pix.ip` whose
  outclk1 phase is not `PIX_TX_PS` ps (`de25/ip` is gitignored): run from `ipgen`.
- The scan-out block (`sys/de25/de25_fb_regs.sv`, LW `0x1_2000`) is built under `MISTER_DE25_VIDEO` with `SHELL_CAPS`
  bits 1 (DDR), 2 (scan-out, HDMI), 3 (audio) and 4 (the ADV7513 words `HDMI_CTL` and `HDMI_ST`, below). The other
  bits: 0 the pair (always), 5 CORE_RAM and 6 CORE_RAM_CPU (the fabric-side LPDDR4, `MISTER_DE25_DDRAM2` and `_CPU`),
  7 the PCLK page at `0x1_3000` (with the video macro) and 8 SI5332 (with `MISTER_DE25_SI5332`). `SHELL_STAT` is
  `{27'd0, CRAM_FAIL (4), CRAM_READY (3), released (2), ddr_idle (1), 0}`, and `CRAM_STAT` at shell `0x020` the fabric
  memory's status (docs/DE25.md, "A second DDR port").

## The video path (`MISTER_DE25_VIDEO`)

- `ascal` is upstream's file but for `OHRESC` (its output counters): scratch at core `0x1E00_0000` (CPU `0x9E00_0000`), `RAMSIZE` 8 MiB, so it
  uses `[0x9E00_0000, 0x9F80_0000)` (three buffers; `tb/de25/ascal_ddr_tb.sv` and the top bench's F2SDRAM model
  assert every write inside it). A larger `RAMSIZE` needs that much more of BR's `mister-scaler` region below
  `0xA000_0000`: 3 x `RAMSIZE` from `0x9E00_0000` must stay below the framebuffer and inside `ddr_axi4`'s window.
  `N_BURST` is `sys_top_de25`'s one parameter `ASCAL_BURST`, as upstream's text sets it: 2048 under `MENU_CORE`
  or `MISTER_DE25_FB_LONG_BURST`, 256 otherwise (the measurement: `tb/de25/ascal_ddr.sh`).
- The scan-out block is the framebuffer's only writer: command 0x2F is accepted and ignored (its `LFB_*` reach emu,
  never `ascal`); the PLL words of 0x20 go to `de25_pclk`, which reconfigures `pll_pix` (docs/DE25-VIDEO-INTERFACE.md),
  and there is no direct video. `CTRL`, `BASE` (CPU
  address; `ascal` gets `BASE - 0x8000_0000`), `WIDTH`, `HEIGHT`, `STRIDE` are latched at a frame boundary (the HDMI
  vsync, taken two `clk_lw` cycles after the last store at the latest) by `de25_fb_scan` and cross to `ascal`'s
  framebuffer nets on `clk_sys` at the boundary only, format XRGB8888. Valid: BASE_HI 0, WIDTH 1-1920, HEIGHT 1-1080,
  STRIDE < 16384 and >= WIDTH x 4, and the region `ascal` reads inside `[0x9F80_0000, 0xC000_0000)`: from BASE (at or
  above the end of `ascal`'s scratch, both bounds from `sys_top_de25`'s `ASCAL_RAMBASE`, `ASCAL_RAMSIZE` and
  `DDR_WIN_*`) to BASE + (HEIGHT + 1) x STRIDE + ceil(WIDTH x 4 / `N_BURST`) x `N_BURST`: `ascal` reads up to line
  HEIGHT + 1 (with the visible lines numbered 0 to HEIGHT - 1, that is two lines past the last) when its window is at
  least three times the frame's height, and never a later line, each in whole `N_BURST`-byte bursts (`ascal.vhd`'s
  `o_adrs` and `o_vacpt`; the derivation is `de25_fb_scan`'s contract). The bench's 4x frame ending exactly at
  `0xC000_0000` is read with `oob` unmoved. The bound holds while `ascal` keeps up: an underrunning `ascal` (a line
  shorter than its burst fetch) reads on past the frame, so `oob` can move at the top edge for an accepted frame; those
  reads are dropped, reported in STATUS bit 1, and stay inside reserved memory. An invalid setting with `CTRL` set shows
  black and is not accepted. The output window is the largest one of the framebuffer's aspect, centred. STATUS: frames
  (31:16), the ADV7513 walk done (7) and NACKed (8), scale 0 (6:4), accepted (3), idle (2: set only after a whole
  interval between two frame boundaries in which `vbuf` took no read outside `ascal`'s scratch while the block owned
  `ascal`'s framebuffer mode, so the block's reads have stopped; a core's own `MISTER_FB` reads do not hold it), read
  error (1: `ddr_axi4`'s `rerr`, or its `oob` count moving, from any port), underrun (0: never set). The scan-out latch
  is new logic on `clk_lw` (BF23). A read error reaches STATUS bit 1 through `lw_xfer` (`ev_xfer`), coalescing, none
  lost.
- The ADV7513 is initialised after the audio domain's reset from `de25_hdmi_out`'s table (Buildroot's
  `de25_adv7513_init.v`, GPL, plus Main_MiSTer's I2S audio registers): RGB 4:4:4, HDMI mode, I2S 16-bit 48 kHz.
  Nothing else writes it. Register `0xBA` (table entry 38) is the input clock delay, the knob if the picture
  sparkles: the host sets it and walks the table again through `HDMI_CTL`, and reads the chip's state in `HDMI_ST`
  (the section below). With neither touched the bus carries the table once, then the readback.
  `HDMI_TX_CLK` is DJ24 at 1.1 V in bank 2A_T, not the manual's 3.3 V: our pin report (the bank's
  supply), the vendor's project qsf and Buildroot's `docs/de25-base-image.md` agree (unverified on a board).
- The top bench's `v50`/`v100` arms run `ascal` as GHDL's netlist with every register, memory and input X read as 0 (as
  Verilator's `--x-initial 0`; the device powers up at 0), and `sys/osd.v` from a copy whose registers without an
  initial value get 0; nothing else of either file changes. They check the frame boundary, BASE's offset, idle (and a
  core's own framebuffer not holding it), the R/B order and two-clock latency on the pins, the core's picture with
  `CTRL` 0, black for each refused setting, the region's top edge, 0x2F ignored, `HDMI_TX_CLK` rising `PIX_TX_PS` after
  the pixel clock, RUN, a SLVERR read, and the scratch rule, each with a mutant in `tb/de25/top_faults.txt`. `v50` has
  an ADV7513 model (`tb/de25/adv7513_model.sv`) that ACKs, records the table and serves the readback; `v100` has none
  (the walk and the readback end NACKed). Arm `h` (`tb/de25/hdmi.sh`) benches `de25_hdmi_out` with the register file
  alone. The Template core's counters skip to a 33 x 18 frame (its lfsr held at 0), and the bench's F2SDRAM slave keeps
  what is written to the scratch, so the core's picture reaches the pins.
- `ddr_axi4` (FB's) has `RD_OUT` 4, `WR_OUT` 4, `MAXB` 16 (its hazard compares, 12 at `WR_OUT` 4, are a timing item for
  compile 2); ram1 is the core's `DDRAM_*` on `DDRAM_CLK`, ram2 `ddr_svc` on `clk_audio` (the framebuffer palette; ALSA
  is not built: the DE10's rides the HPS SPI master this HPS subsystem does not export), vbuf `ascal`. `DDR_CTRL.RUN`
  and `SHELL_STAT.ddr_idle` cross between `clk_br` and `clk_ddr` through `lw_cdc` cells. `SHELL_STAT.ddr_idle` reads 1
  before `released` (a host sets RUN only after it), follows `ddr_axi4`'s idle, and also reads 1 when RUN
  has been 0 for 64 `clk_br` cycles and the master has never been out of reset with RUN since the configuration
  (`ddr_ran_lwx`, cleared by `ninit_done` alone): it issued nothing, and a later lock lets it start only at RUN. Its client clocks (`DDRAM_CLK`, `clk_audio`) must stay at or below 160 MHz: its Gray buses' 5 ns
  skew groups. `de25_lw.sdc` binds each bus whose two ends are in the netlist; a bus a build sweeps (a pointer that
  never moves, or a side on a constant clock: ram1's whole client side when a core ties `DDRAM_CLK` to 0, as the
  Template does) is listed in one warning, with the handshake codes, and a critical warning is kept for what sweeping
  cannot explain: a Gray register or first stage under `ddr_axi4` that no pattern covers, or no bus bound at all.
- `DDR_STAT` (shell word `0x01C`, from shell version 2, `SHELL_GEN` `0x0001_0002`; version 1 reads 0 there): read
  only, stores dropped, 0 at reset and without the video macro. Bits 15:0 `ddr_axi4`'s `oob` count (saturating),
  16 its sticky `rerr`, 17 ram1's cross-clock port open, 18 ram2's (`port_open`; the Template ties `DDRAM_CLK` to
  0, so its ram1 stays closed), 31:19 the PLLs' state on `clk_br` alone (`pll_st`, `de25_pll_guard`; docs/DE25.md,
  "When a core does not start"). `pll_ddr`'s users see `ddr_locked`, the lock masked during a recalibration. The bits cross from `dstat_lwx` (`clk_ddr`) through `lw_sync`, the count through one
  `lw_xfer` (`doob_xfer`); while `clk_ddr` is stopped the word holds its last value. The timing analyser's CDC-50007
  (a multi-bit bus through synchronizer chains with no skew bound) on `dstat_lwx` and on `lw_evt`'s `lvl_lwx` is
  expected: each bit is an independent level, meaningful alone, so no skew bound applies.

## The ADV7513 words (host ABI, with `SHELL_CAPS` bit 4)

Two words of the scan-out page that BR's block leaves reserved (read 0, stores ignored), so a host that knows
only BR's version 3 map is unaffected: `VERSION` stays 3. BR's version 3 block reads 0 there and ignores stores. A
framework shell without bit 4 is built without the video macro and has no scan-out block: the whole page belongs to
the LW window, which reads `0xDEADBEEF` there and drops stores. The page answers only after the release, like the
rest of the block.

| LW offset | word | access | reset | meaning |
|---|---|---|---|---|
| `0x1_2020` | 8 `HDMI_CTL` | R/W, byte enables | `0x0000_0060` | 7:0 `BA`: the value every walk that starts after the store writes to the ADV7513's register `0xBA` (input clock delay; `0x60`, the table's own, from reset). 16 `REWALK`: a 1 stored requests one walk of the whole table; reads 0; a 0 does nothing. 17 `NO_INT`: `HDMI_TX_INT` starts no walk. 18 `NO_POLL`: no periodic readback (one still follows each walk). 17 and 18 read back and are 0 from reset (both features on); a store with byte 2 enabled writes 16 to 18 together. Other bits read 0 |
| `0x1_2028` | 10 `HDMI_ST` | R | BUSY | 7:0 the chip's `0x42` (bit 6 HPD, bit 5 monitor sense), 15:8 `0x3E` (bits 7:2 the detected VIC), 23:16 `0x9E` (bit 4 PLL locked), as the last readback got them. 24 `VALID`: the last readback since the last walk started was ACKed throughout. 25 `READ_NACK`: the last readback was NACKed (no chip answering). 26 `WALK_NACK`: the last walk had a NACK. 27 `BUSY`: a walk or readback is running or due, or a `REWALK` has not reached the I2C engine yet (from the cycle after its store). 31:28 `WALKS`: walks completed, modulo 16 |

- **A walk** is the whole table, `0x98` first and `0xAF` last, each register a START, `0x72`, register, value, STOP,
  at Standard-mode timing (QDIV 62 at 24.576 MHz: 99.10 kHz, a quarter-bit 2.523 us; tHD;STA, tSU;STA, tSU;STO,
  tLOW and tHIGH 5.05 us, SCL period 10.09 us, tBUF about 25 us; COMPUTED): 54 registers in about 17.4 ms, the first
  walk with the fan entries about 20.7 ms; the readback about 1.2 ms. One
  runs `WAIT` (200 ms) after the audio domain's reset, then only on request: a `REWALK`, or `HDMI_TX_INT` low (a
  re-plug, below) unless `NO_INT` is set. A walk is never interrupted. `REWALK`s that arrive before a walk starts
  merge into it; one that arrives during a walk is held, and exactly one more walk runs after that walk's readback,
  with `BA` as stored last. `BA` stored without `REWALK` changes the chip at the next walk of any kind. Storing the
  value already there and `REWALK` walks again all the same.
- **The fan controller.** The same bus carries the board's AMC6821 at `0x2E` (`0x5C` write). The first walk after
  the audio domain's reset ends with its 10 writes (`de25_hdmi_out` entries 54 to 63, CONF1 last), which start the
  chip's stand-alone auto temperature-fan mode; later walks skip them, and the chip keeps the curve across core
  loads until a power cycle. A fan NACK sets STATUS bit 9 (sticky to reset) and nothing else: not bit 8, not
  `WALK_NACK`. The values are starting points; polarity, remote-sensor offset and the minimum duty want the board.
- **The readback** reads `0x42`, `0x3E` and `0x9E` (START `0x72` register, repeated START, `0x73`, one byte, NACK,
  STOP) after every walk, and about once a second when nothing else is due unless `NO_POLL` is set. A NACK ends it
  at once.
- **The two switches.** `NO_INT` and `NO_POLL` are read only between transfers: a store during a walk or readback
  lets it finish, whole and well formed, and takes effect at the next choice. With `NO_INT` only the first walk and
  `REWALK`s walk the table; with `NO_POLL` the bus is quiet between walks except for each walk's one readback, so
  `HDMI_ST` is still valid after every walk. Clearing `NO_POLL` more than a second after the last readback starts one
  at once. With both set the bus carries exactly the walks the host asks for, each with its readback.
- **Re-plug.** The table sets `0xD6` = `0xC0` (HPD forced high), so `0x42`'s HPD bit no longer follows the cable;
  the chip's interrupt pin still does: two public DE25 designs with the same `0xD6` re-walk when it falls (that its
  monitor-sense and HPD interrupts are enabled from the chip's reset is the programming guide's, unverified here).
  `HDMI_TX_INT` low for 10 ms is an event; the walk's `0x96` = `0xFF` clears
  the chip's interrupt bits, so one event costs one walk. No INT walk starts within 1 s of the end of the last walk,
  so an INT held low costs at most one walk a second. During a walk the fabric's pixel output does not change;
  what the chip shows while its registers are rewritten with the same values is not measured.
- **Nothing hangs.** The I2C engine waits on no pin (no clock stretching, no arbitration): a walk or readback ends in
  a fixed time whatever the chip does, and the LW read of either word is answered in the firewall's fixed cycles.
- **The sweep:** read `HDMI_ST` (note `WALKS`); store `HDMI_CTL` = `0x0001_0000 | v` (`BA` and `REWALK` in one store,
  with bits 17 and 18 as wanted: the store writes them too); poll `HDMI_ST` until `WALKS` has moved and `BUSY` is 0
  (about 17.4 ms); then `VALID` 1 and bit 20 (`0x9E` bit 4, PLL locked), bits 15:10 (the VIC; 16 for 1080p60) and bit 5
  (monitor sense) describe the chip with `0xBA` = v. `WALK_NACK` or `READ_NACK` set means the chip did not answer:
  nothing was changed. Step v through `0x20`, `0x40`, `0x60`, `0x80`, `0xA0` (bits 7:5 select the delay in 400 ps
  steps, `0x60` none) and keep `0x60` unless it sits at an edge of the clean span. The bit meanings in `HDMI_ST` are
  the programming guide's, not yet seen on a board.
- Crossings: `HDMI_CTL` (`clk_lw`) and `HDMI_ST` (`clk_audio`, the I2C engine's) each cross in one continuous
  `lw_xfer` (`hdmi_out|x_ctl`, `hdmi_out|x_st`), the INT and SDA pins through `hdmi_out|pin_sync`; `lw_bridge.sdc`'s
  patterns bound them and `de25_lw.sdc` says if one is missing. `STATUS` bits 7 and 8 keep their meaning: bit 7, a
  walk is complete and none running; bit 8, a walk byte was NACKed since the reset (sticky).

## Divergences (from the DE10 build and from BR's `docs/de25-base-image.md`)

| what | here | why |
|---|---|---|
| `hdmi_audio_96k`, `dvi_mode`, `hdmi_limited` | not honoured: I2S at 48 kHz, HDMI mode, full range | the ADV7513 table is fixed in the fabric (the host sets only `0xBA`); no host I2C here |
| scan-out STRIDE | 16384 and above refused (black, not accepted); BR accepts it | `ascal`'s stride has 14 bits |
| scan-out BASE | below `0x9F80_0000` refused; BR's window starts at `0x8000_0000` | `ddr_axi4`'s window and `ascal`'s scratch: such a frame could not be read whole |
| scan-out top end | a frame whose (HEIGHT + 1) x STRIDE + line fetch passes `0xC000_0000` refused (about the last 15 KB at 1080p); BR's HEIGHT x STRIDE + 256 accepts it | `ascal` reads line HEIGHT + 1 at 3x and above, past the window |
| direct video, ALSA, analog, S/PDIF | none | the HDMI picture is always the scaler's; the HPS SPI master is not exported; no such outputs |
| command `0x40` word 2 | top bit is `scan_en` (the scan-out block owns the framebuffer), not `LFB_EN` | intended (parity.allow); the other 7 words answer as on the DE10 |

## Open items

- The IOPLLs on `CLK_50M` (`pll_audio`, `pll_up`, the core's `pll`) take a reference that starts at the release,
  outside Altera's rule that a reference runs when configuration starts. They locked in every load on record but
  one: on 2026-12-05 (before route A, when `pll_pix` was on `CLK_50M` too) one load showed `pll_pix`, `pll_audio`
  and the core's `pll` unlocked (VCOs near 1.0 GHz, lock never seen), on a boot where the
  host had loaded twice 25 ms apart and which later panicked; twelve loads after a power cycle did not repeat it.
  Moving them to `PLL_REFCLK` with gated outputs would put every PLL inside the rule; a core's SDRAM clock phase
  against a gated clock must then be measured again. No PLL's lock is reported to the host.
- No write fence on `vbuf`: the scaler's writes stay in its scratch by `ascal`'s arithmetic (the generics
  check in the bench wrapper, `ascal_ddr`'s measurement, the top bench's scratch rule), not by construction;
  `ddr_axi4`'s window reaches only tiles reserved from Linux.
- The PLL sites are device sites: `IOPLL_X106_Y53_N346` (bank 6D) is where the baseline's own fit places its
  fabric-feeding `sys_pll` on V16 (from the pin), and route A puts `pll_pix` there, on V16's pad; `pll_ddr` sits at
  `IOPLL_X121_Y31_N846` (HVIO, bank 6H) on `clk_br`; `IOPLL_X63_Y0_N0` (`pll_audio`) and `N91` (the core's `pll`)
  are bottom-edge IO96B sites, not bank 3A, which the public DE25 port's projects use with a reference in their own
  bank. `pll_audio` and the core's `pll` take BF23 through the global clock network there, as `pll_ddr` does at
  its site; `lint-a5.sh --fit-report` checks each fit against its assignment. The route-A sites are COMPILE-shown
  in the probe and PSX fits; the Template's own route-A fit is owed.

## Shared-file sites (each under `MISTER_DE25`; Rules A and B check the DE10 text)

- A: `sys/hps_io.sv` `byte_cnt` declared before the generate that reads it.
- B: `ps2skip`, `old_status_set` at module scope. C: the `LW_UIO_FLAGS_X` registers at module scope.
- D, E: the `video_calc` blocks' registers with initial values in named scopes of their own.
- F: `Template.sv` `old_rd`, `old_btn` at module scope. G: `Template.sv` `clk_sys` declared before `hps_io`.
- H: `sys/hps_io.sv` the PS/2 devices' nets (`kbd_*`, `mouse_*`) at module scope, the generate block's own
  declarations kept for the DE10; with `PS2DIV` = 0 the two `*_data_host` wires are tied to 0.
- I: `(* ramstyle = "M10K" *)` in `sys/lw_pad.sv` (2), `lw_sector.sv`, `lw_lane.sv` (2) and `lw_osd.sv` reads
  `"M20K"`: this family has no M10K, and Quartus Pro rejects the value (272006), not ignores it.
- J: `sys/ddr_svc.sv` `ram_bcnt` is `output reg`: Quartus Pro refuses a procedural assignment to a net (13386).
- K: Warning 16754's seven sites: `sys/osd.v` `highres` and `cnt` at module scope, `sys/audio_out.sv` `div`, `add`,
  `cnt`, `dly1`, `dly2` in named scopes outside their always blocks. Quartus Pro applies an initial value declared
  inside an always block on every clock: compile 3, built with them inside, shows in its `syn.rpt` `a_en1` stuck at 0
  (2535 nodes swept, HDMI audio's filter chain gone, `audio_out` left with 74 combinational ALUTs) and
  `hdmi_osd|pixsz[*]` and `audio_out|cnt[*]` among the registers removed (the OSD's pixel sizing a constant).
  `tb/de25/same16754.sh` (top.sh's arm `e`) runs both files with and without `MISTER_DE25`: the same outputs on every
  clock.
- L: `sys/video_mixer.sv` `R_in`, `G_in`, `B_in` (declared in a generate block, read outside it) are module nets of
  one width (Quartus Prime Pro scopes a generate block's net to the block: error 13406); `sys/hq2x.sv` `Blend`'s
  `Result` is `output reg` (13386). A core that instantiates `video_mixer` lists it, `video_freak`, `video_freezer`,
  `gamma_corr`, `scandoubler` and `hq2x` in its `files_de25.qip` (de25.qip does not).
- N: nets connected to a port before their declaration (a 1-bit implicit net, the later declaration dropped: Warning
  16746): `sys/audio_out.sv` `al`, `ar`; `sys/iir_filter.v` `tap1`, `tap2`, `ch`; `sys/scandoubler.v` `ce_x4o`,
  `sd_line`; `sys/hq2x.sv` `offs`; declared above the instance.
- O: `sys/gamma_corr.sv` `ctr` (Warning 16754) at module scope.
- P: `sys/ocram_axi.sv` `LW_OCRAM_AXI_HI` (`16'hFFFF` on the DE10, `16'h0000` here) and its AxPROT non-secure here;
  `sys/hps_ocram_master.sv` holds the RUN edge through the HPS reset; `sys/ocram_cfg.vh` `OCRAM_FIO_SELS` `0111` with
  `MISTER_OCRAM_UIO` (one osd). `tb/offstate.sh` checks the DE10 text of L, N, O (and J, K).
- Q: `sys/emu_ports.vh` has ports more under `MISTER_DE25`: `PLL_REFCLK` and `PLL_REFRST` (Clocks and resets), and
  the `DDRAM2_*` port under `MISTER_DE25_DDRAM2` (docs/DE25.md).
- R, S, T, U, V: `sys/arcade_video.v`, `sys/video_cleaner.sv`, `sys/sd_card.sv`, `hps_io`'s mount word above slot 6 and
  `sys/ltc2308.sv`: docs/DE25.md, "The guarded shared-file sites". `sys/de25/sync_fix.sv` is `sys_top.v`'s `sync_fix`; a core
  with a module of that name drops its own.
- Not edited, listed: `rtl/lfsr.v` (the Template core's) is a free-running `lcell` ring oscillator: it runs
  from configuration, before the release, which the gates cannot stop; it is the core's text, not the shell's.

## Porting a core

1. Copy `Template_DE25.qpf`/`.qsf` as `<core>_DE25.qpf`/`.qsf` (its `PROJECT_REVISION` too; the tools take the one
   `*_DE25.qpf` in the root); keep the `SOURCE_TCL_SCRIPT_FILE`, `SDC_FILE` (ahead of every `IP_FILE` line, the core's
   PLL's too), `IP_FILE`, `set_location_assignment` (the core `pll`'s path changed to its own instance path),
   `VERILOG_INPUT_VERSION SYSTEMVERILOG_2005` and `QIP_FILE` lines, and put the core's own macros (the LW tiers it
   builds) beside the six the Template sets (`MISTER_DE25`, `MISTER_LW`, `MISTER_LW_PAD`, `MISTER_LW_EVT`,
   `MISTER_DE25_VIDEO`, `MISTER_DE25_SI5332`; `MISTER_DE25_FULL_HRES` is there commented out). A core's DE25 files
   are its `<core>_DE25.qpf`/`.qsf`, `de25/files_de25.qip`, `de25/rtl/pll.sv` (and any `pll2.sv`), `de25/core_mhz`
   or `de25/core_up`, the `ram_a5` list, and `de25/sdc_disposition`; the framework's are `de25/de25.qip`,
   `de25.sdc`, `de25_lw.sdc`, the pins, `de25/tools/` and the fetched baseline.
2. Write the core's `files_de25.qip` from its `files.qip`. A Cyclone V PLL (`altera_pll`) has no Agilex 5 model:
   replace it with a module of the same name and ports around `de25_pll_core`, the IOPLL make-ip.sh generates (as
   `de25/rtl/pll.sv` does for the Template's one 20 MHz output); its frequencies are `de25/core_mhz` (make-ip.sh's
   `CORE_MHZ`, `F@Pps` for a phase). Its reference is `CLK_50M` (BF23), gated until the release, never `pll_pix` or
   V16; build.sh generates it at 50 MHz. Each extra PLL of the core needs a location assignment outside bank 3A; a
   second PLL (`de25/vid_mhz`) at an HVIO site takes `PLL_REFCLK` and `PLL_REFRST` and gates its outputs (Clocks and
   resets). MiSTer's `rtl/dpram.vhd` wrappers: list `de25/rtl/ram_a5.{vhd,sv}` instead.
3. Run `de25/tools/lint-a5.sh`: no `altsyncram`, `altddio_*` or `cyclonev_*`; no register declared with an
   initial value inside an `always` block; no true-dual-port RAM on two clocks.
4. Move every register declared with an initial value inside an `always` block to module scope, under
   `` `ifdef MISTER_DE25 `` with the original kept under `` `ifndef MISTER_DE25 `` (as `Template.sv` and
   `sys/hps_io.sv` do), so the DE10 build reads the same text (Rule A, `tb/offstate.sh`; for the LW/OCRAM stream,
   Rule B, `tb/de25/de10_same.sh`).
5. Declare every net before its first use, above all inside `generate` blocks (Quartus Prime Pro makes a 1-bit or an
   undriven net otherwise, Warnings 16746 and 16788; `tb/de25/top.sh` fails on an implicit net Icarus or verilator
   sees, and on any verilator error).
6. Add `AXI:40000:80000:LW` to `CONF_STR` (with `` `SYS_LW_CAPS ``), as on the DE10 with the LW bridge.
7. Account for every DE10 `SDC_FILE` the DE25 build does not list in `de25/sdc_disposition`, one line each:
   `<path>|dropped|<reason>` or `<path>|ported as <de25 path>`. `port-check.py` (run by build.sh before and after
   the compile) fails on one left out, on an emu port list copied instead of included, and on a PLL location
   assignment whose instance path names nothing (or a placed PLL without one).

## Licence

Every new DE25 file is GPL-3.0-or-later (its SPDX header says so); `COPYING.GPL3` at the root is the licence text.
The DE10 files keep their headers and licences unchanged. Altera's baseline is fetched, never committed.
