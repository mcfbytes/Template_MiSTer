<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# The DE25-Nano (Agilex 5) build

The same `emu` a DE10-Nano core has, built for the Terasic DE25-Nano with Quartus Prime Pro 26.3. The core's
link to the HPS is the LW bridge: a register pair (GPO/GPI) and the LW window, behind a firewall that answers
every access in fixed cycles. This revision has no video, audio, DDR or on-board SDRAM yet (the `VIDEO:`, `AUDIO:`
and `DDR:` places in `sys/de25/sys_top_de25.sv`).

## Files

| file | what |
|---|---|
| `Template_DE25.qpf`, `Template_DE25.qsf` | the project; the device, HPS and EMIF come from Altera's baseline |
| `de25/de25.qip` | the framework: `de25_top.sv`, `sys/de25/*`, the shared `sys/` files this build reads, the SDCs |
| `de25/files_de25.qip` | the core's files (the Template's, with `de25/rtl/pll.sv` for its Cyclone V PLL) |
| `de25/de25_top.sv` | the board top: pins, Altera's `hps_subsys`, the clock gates and resets, `sys_top_de25` |
| `de25/de25_pins.tcl` | the fabric pins: V16, keys, switches, LEDs (each checked against the manual and the baseline) |
| `de25/de25_banks.txt` | each of those pins' bank and VCCIO and the baseline's signal there, from the baseline's .pin |
| `de25/de25.sdc`, `de25/de25_lw.sdc` | clocks and the shell's constraints; the crossings' bounds are `sys/lw_bridge.sdc`'s |
| `de25/ip/make-ip.sh` | writes the shell's IP variants (the clock gate `de25_clkgate`) with `ip-deploy`; the script is their source |
| `de25/tools/fetch-baseline.sh` | fetches Altera's baseline at the pinned commit, writes `de25/baseline_hps.tcl` |
| `de25/tools/lint-a5.sh` | the Agilex 5 traps over the build's file list, and the bank check of the pins |
| `de25/tools/build.sh` | the build: ipgen, compile, asm, pfg, the HPS IO hash and its offset, the manifest |
| `de25/tools/{powerup,clock-ip,manifest}.py` | build.sh's power-up report, clock-IP list and manifest (schema 1) |
| `de25/manifest.example.json` | the manifest fixture: manifest.py's output on the baseline's own reports |
| `tb/de25/manifest.sh` | the fixture reproduced from the baseline's outputs, the schema check and its negatives |
| `tb/de25/top.sh` | the top-level bench: `de25_top` and the Template against a bench HPS |
| `tb/de25/de10_same.sh` | the DE10 build of every shared file this branch edits is the base revision's token stream |

Nothing of Altera's is committed: `de25/baseline/` and `de25/baseline_hps.tcl` are fetched and generated.

## Fetch, lint, bench

```sh
de25/tools/fetch-baseline.sh          # clones github.com/altera-fpga/agilex5-ed-hps-baseline at QPDS26.3_REL_BASELINE_PR
de25/tools/lint-a5.sh                 # --baseline-pin <baseline_a55.pin> proves the pin delta; --manual <manual.txt>
DE25_TB_IMAGE=<an image with Icarus 12> tb/de25/top.sh
DE25_TB_IMAGE=<an image with Icarus 12> tb/de25/de10_same.sh
```

`fetch-baseline.sh` refuses a clone that is not commit `8d88fc5aaa42…` or has local changes, and `--check`
re-checks one in place. `lint-a5.sh` reads each file as the DE25 build does (the qsf's macros), fails on a trap in
the shell's own files, on a project without the baseline's `HPS_INITIALIZATION "HPS FIRST"` or without
`PROMOTE_WARNING_TO_ERROR 12677`, on an HPS or EMIF assignment that is not the baseline's, and on a pin we add that
sits in an HPS or EMIF bank or that the baseline uses for another signal; it lists what it finds in the shared
`sys/` files. The evidence differs by mode. The HPS and EMIF lines are exact by construction (extracted unchanged).
Before a compile, the banks of our pins come from `de25/de25_banks.txt`, a TRANSCRIPTION of the baseline's `.pin`
(its SHA-256 is recorded there; the fetched tree has no `.pin`). It is a PROOF only when lint reads a `.pin` itself:
`--baseline-pin` (the baseline's, checked against that SHA-256) or `--pin-report` / `output_files/<rev>.pin` (ours,
after a compile: every HPS and EMIF row compared with the baseline's, and every pin we add at its real bank). After
a fit (`--fit-report`, default `output_files/<rev>.fit.rpt`) it prints every PLL and clock-control cell with its site
and bank (the nearest placed I/O pin's: a hint, not the proof, which is the hash), and fails on a PLL that is not the
HPS/EMIF IP's own and has no location assignment in the qsf; a design with no PLL of ours passes. The qsf carries no
`CLOCK_SPINE` line (lint fails on one), and 12677 must be an error. The bench runs the bridge clock at
50 and 100 MHz with the shell's registers starting at X, and once with their initial values, in the host's order:
probe, measure TICKS, release, the link; then a warm reboot and a second release.

## Build (one at a time, and only when approved)

```sh
export QUARTUS_LICENSE=<licence files, colon-separated> QUARTUS_MAC=<the licence's NIC ID>
de25/tools/build.sh                   # Template_DE25: check prep ipgen compile asm pfg info hash manifest
de25/tools/build.sh --ipgen-only      # or --no-asm, --from STEP, --to STEP
de25/tools/build.sh --detached        # prints the `docker run -d` form for a run that must outlive the shell
```

It runs through the Buildroot tree's `fpga/de25-base/tools/quartus-run.sh` (`QUARTUS_RUN`) with the pinned image
(`QUARTUS_IMAGE`, default `de25/quartus-pro:26.3.0.114-agilex5`; the `check` step refuses another Quartus build).
Products in `output_files/`: the HPS-first core image (`<rev>.core.rbf`, or `<rev>.core.core.rbf` if 26.3 doubles
the token: the `pfg` step records which in `<rev>.rbf-name`, and that file is the one the loader is given), its
`.info`, its manifest (the image's name less `.rbf`, plus `.json`), `<rev>.powerup.txt` (every register whose initial
or power-up value synthesis reports ignored, don't-care or not implemented) and `<rev>.clocks.txt` (the PLLs and
clock IP the design adds: hash-risk items). The HPS IO hash is a measurement: it is read from the assembler report,
the pfg log and `quartus_pfg -i`, the build fails if they disagree or none prints one, and it is compared only when
`DE25_EXPECT_HPS_IO_HASH` is set; its 32 bytes are then found in the image, and the build prints the offset, whether
it is generation 1's `0x6A374` and whether the value occurs once. The manifest is schema 1 of DESIGN.md 2.9, exactly: `manifest` (1), `core`, `rbf`, `rbf_sha256`,
`base_generation` (`quartus_build`, `baseline_commit`, `hps_io_hash`, `hps_io_hash_offset`, `hps_io_hash_count`,
`hps_io_hash_source`, each source one of `asm`, `pfg`, `info`), `refclk_hz` (`DE25_REFCLK_MHZ`, default 50:
make-ip.sh's one parameter, the V16 frequency the PLLs are made for), `lw_map_generation`, `shell_version` and
`lw_map` (`shell`, `pair`, `window` {`base`, `size`}). Its fixture, `de25/manifest.example.json`, is manifest.py's
output on the baseline's own reports; `tb/de25/manifest.sh` reproduces it and checks the schema, and lint checks it.
After the fit, the `compile` step runs lint-a5.sh's post-fit mode (`<rev>.lint.txt`). `build_id.v` is written by the `prep` step
(the DE10's `sys/build_id.tcl` is not run).

## Clocks and resets

The one clock pin is CLOCK1_50 (V16). The manual says 50 MHz, Altera's baseline 100 MHz: nothing depends on it, the
SDC's 10 ns is the conservative constraint for either, and the host measures it (the shell's TICKS) before it
releases the fabric. The fabric starts in two stages (DESIGN.md 2.2):

- Stage 1, the shell (the firewall, the hps2fpga answer-all, `lw_gp`'s bridge side): `clk_br`, V16 through a clock
  gate whose enable is `~ninit_done` itself; reset `rst_shell` from `ninit_done | h2f_reset`. The four bridge
  resets of `hps_subsys` take this synchronised reset, as Altera's baseline feeds them one, never the raw level.
- Stage 2, everything else (the LW window, the scan-out block, `sys_top_de25`'s logic, the shared sys/ modules, the
  core, every PLL): V16 through a second gate, as `clk_lw` (the window's bridge side) and `clk50` (the core's
  `CLK_50M`). Its enable, `fab_clk_en & ~ninit_done`, is set by the HPS's first store to `FABRIC_CTRL.RELEASE` and
  cleared only by `ninit_done`, asynchronously. Its resets, one per domain, come from `ninit_done | h2f_reset |
  ~RELEASE`. `SHELL_STAT.released` rises only once the window's domain is out of reset, so an access that follows
  it is served. While not released, every LW address outside the shell page reads `0xDEADBEEF`.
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
- hps_io's `clk_100` slot (`HPS_BUS[43]`) is tied to 0 while there is no `pll_ddr`, never V16: the video-timing
  counts the host reads stay 0 ("no video"), never a number at the wrong scale. FC2 puts `clk_ddr` there.
- The scan-out block (`sys/de25/de25_fb_regs.sv`, LW `0x1_2000`, DESIGN.md 2.6) is built only under
  `MISTER_DE25_VIDEO`, off in this revision; `SHELL_CAPS` bit 2 follows the macro.

## Shared-file sites (each under `MISTER_DE25`; `tb/de25/de10_same.sh` proves the DE10 text unchanged)

- A: `sys/hps_io.sv` `byte_cnt` declared before the generate that reads it.
- B: `ps2skip`, `old_status_set` at module scope. C: the `LW_UIO_FLAGS_X` registers at module scope.
- D, E: the `video_calc` blocks' registers with initial values in named scopes of their own.
- F: `Template.sv` `old_rd`, `old_btn` at module scope. G: `Template.sv` `clk_sys` declared before `hps_io`.
- H: `sys/hps_io.sv` the PS/2 devices' nets (`kbd_*`, `mouse_*`) at module scope, the generate block's own
  declarations kept for the DE10; with `PS2DIV` = 0 the two `*_data_host` wires are tied to 0.
- Not edited, listed: `(* ramstyle = "M10K" *)` in `sys/lw_pad.sv`, `lw_sector.sv`, `lw_lane.sv` and `lw_osd.sv`
  is ignored on this family (it has no M10K; Quartus builds such arrays from what it has), a cost in size and
  timing, not correctness. `rtl/lfsr.v` (the Template core's) is a free-running `lcell` ring oscillator: it runs
  from configuration, before the release, which the gates cannot stop; it is the core's text, not the shell's.

## Porting a core

1. Copy `Template_DE25.qpf`/`.qsf` under the core's name; keep the `SOURCE_TCL_SCRIPT_FILE` and `QIP_FILE` lines,
   and put the core's own macros (the LW tiers it builds) beside the four the Template sets.
2. Write the core's `files_de25.qip` from its `files.qip`. A Cyclone V PLL (`altera_pll`) has no Agilex 5 model:
   replace it with an IOPLL of the same module name and ports, or (for a 50 MHz core) a pass-through like
   `de25/rtl/pll.sv`. Its reference is `CLK_50M` (V16), gated until the release; generate it for `DE25_REFCLK_MHZ`.
3. Run `de25/tools/lint-a5.sh`: no `altsyncram`, `altddio_*` or `cyclonev_*`; no register declared with an
   initial value inside an `always` block; no true-dual-port RAM on two clocks.
4. Move every register declared with an initial value inside an `always` block to module scope, under
   `` `ifdef MISTER_DE25 `` with the original kept under `` `ifndef MISTER_DE25 `` (as `Template.sv` and
   `sys/hps_io.sv` do), so the DE10 build reads the same text; `tb/de25/de10_same.sh` proves it.
5. Declare every net before its first use, above all inside `generate` blocks (Quartus Prime Pro makes a 1-bit or an
   undriven net otherwise, Warnings 16746 and 16788; `tb/de25/top.sh` fails on an implicit net Icarus or verilator
   sees, and on any verilator error).
6. Add `AXI:40000:80000:LW` to `CONF_STR` (with `` `SYS_LW_CAPS ``), as on the DE10 with the LW bridge.

## Licence

Every new DE25 file is GPL-3.0-or-later (its SPDX header says so); `COPYING.GPL3` at the root is the licence text.
The DE10 files keep their headers and licences unchanged. Altera's baseline is fetched, never committed.
