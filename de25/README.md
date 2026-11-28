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
| `de25/de25_pins.tcl` | the fabric pins: clocks, keys, switches, LEDs (each checked against the manual and the baseline) |
| `de25/de25.sdc`, `de25/de25_lw.sdc` | clocks and the shell's constraints; the crossings' bounds are `sys/lw_bridge.sdc`'s |
| `de25/ip/make-ip.sh` | writes the shell's IP variants (the clock gate `de25_clkgate`) with `ip-deploy` |
| `de25/tools/fetch-baseline.sh` | fetches Altera's baseline at the pinned commit, writes `de25/baseline_hps.tcl` |
| `de25/tools/lint-a5.sh` | the Agilex 5 traps over the build's file list, and the bank check of the pins |
| `de25/tools/build.sh` | the build: ipgen, compile, asm, pfg, the HPS IO hash, the manifest |
| `tb/de25/top.sh` | the top-level bench: `de25_top` and the Template against a bench HPS |

Nothing of Altera's is committed: `de25/baseline/` and `de25/baseline_hps.tcl` are fetched and generated.

## Fetch, lint, bench

```sh
de25/tools/fetch-baseline.sh          # clones github.com/altera-fpga/agilex5-ed-hps-baseline at QPDS26.3_REL_BASELINE_PR
de25/tools/lint-a5.sh                 # --manual <manual.txt> prints each pin's line from the board manual
DE25_TB_IMAGE=<an image with Icarus 12> tb/de25/top.sh
```

`fetch-baseline.sh` refuses a clone that is not commit `8d88fc5aaa42…` or has local changes, and `--check`
re-checks one in place. `lint-a5.sh` fails on a trap in the shell's own files or on a pin in an HPS or EMIF bank,
and lists what it finds in the shared `sys/` files (which keep upstream's text). The bench runs the bridge clock at
50 and 100 MHz with the shell's registers starting at X, and once with their initial values.

## Build (one at a time, and only when approved)

```sh
export QUARTUS_LICENSE=<licence files, colon-separated> QUARTUS_MAC=<the licence's NIC ID>
de25/tools/build.sh                   # Template_DE25: check prep ipgen compile asm pfg info hash manifest
de25/tools/build.sh --ipgen-only      # or --no-asm, --from STEP, --to STEP
de25/tools/build.sh --detached        # prints the `docker run -d` form for a run that must outlive the shell
```

It runs through the Buildroot tree's `fpga/de25-base/tools/quartus-run.sh` (`QUARTUS_RUN`) with the pinned image
(`QUARTUS_IMAGE`, default `de25/quartus-pro:26.3.0.114-agilex5`; the `check` step refuses another Quartus build).
Products in `output_files/`: `<rev>.core.rbf` (HPS-first core image), `<rev>.core.rbf.info`, `<rev>.core.json`.
The HPS IO hash is a measurement: it is read from the assembler report, the pfg log and `quartus_pfg -i`, the
build fails if they disagree or none prints one, and it is compared only when `DE25_EXPECT_HPS_IO_HASH` is set.
The manifest names the BuildGeneration (Quartus build, baseline commit, HPS IO hash, measured), the
LwMapGeneration (`lw_map_generation`, the register map's), the shell version, the LW map, `scanout` and the rbf's
SHA-256. `build_id.v` is written by the `prep` step (the DE10's `sys/build_id.tcl` is not run).

## Clocks and resets

- `clk_br` = CLOCK1_50 (V16) through a clock gate, no PLL: the bridges, the firewall, the pair, the LW window. The
  manual says 50 MHz, Altera's baseline 100 MHz; nothing depends on it and the SDC constrains it at 10 ns.
- `clk50` = CLOCK2_50 (BF23) through a second gate: the core's `CLK_50M`.
- Both gates stay shut while the reset-release IP's `ninit_done` is high, so no register sees a clock edge before
  the whole fabric is in user mode. Every domain has its reset, asserted asynchronously while `ninit_done` is high
  and released synchronously; every register of the shell is reset by its domain's.

## Porting a core

1. Copy `Template_DE25.qpf`/`.qsf` under the core's name; keep the `SOURCE_TCL_SCRIPT_FILE` and `QIP_FILE` lines,
   and put the core's own macros (the LW tiers it builds) beside the four the Template sets.
2. Write the core's `files_de25.qip` from its `files.qip`. A Cyclone V PLL (`altera_pll`) has no Agilex 5 model:
   replace it with an IOPLL of the same module name and ports, or (for a 50 MHz core) a pass-through like
   `de25/rtl/pll.sv`. Its reference is `CLK_50M`, gated until the release.
3. Run `de25/tools/lint-a5.sh`: no `altsyncram`, `altddio_*` or `cyclonev_*`; no register declared with an
   initial value inside an `always` block; no true-dual-port RAM on two clocks.
4. Declare every net before its first use, above all inside `generate` blocks (Quartus Prime Pro makes a 1-bit or an
   undriven net otherwise, Warnings 16746 and 16788; `tb/de25/top.sh` lists the ones Icarus sees).
5. Add `AXI:40000:80000:LW` to `CONF_STR` (with `` `SYS_LW_CAPS ``), as on the DE10 with the LW bridge.

## Licence

Every new DE25 file is GPL-3.0-or-later (its SPDX header says so); `COPYING.GPL3` at the root is the licence text.
The DE10 files keep their headers and licences unchanged. Altera's baseline is fetched, never committed.
