# DE25 PLL probes: which arrangements fit beside a cascaded core clock

**The question.** `vsync_adjust=1` and the mode's own pixel clock need an HDMI pixel PLL that can be retuned while
the core runs: an HVIO IOPLL with `gui_en_hvio_reconf` (DE25-PIXEL-CLOCK.md 5.2). Today `pll_pix` is a fixed IO96B
PLL, and it is also the cascade upstream of the PSX core's clock (`de25/core_casc`; DE25_PLL.md 2.4, caveat 2). An
HVIO site cannot be an upstream (Error 175005). Which arrangement keeps both, with PSX's full clock set: the cascaded
core PLL, `vid`, `vid_alt`, `pll_audio`, `pll_ddr` and the fabric LPDDR4 (LPDDR4B)?

- **C:** `pll_pix` stays fixed at IO96B as the upstream; a second, reconfigurable HVIO PLL makes the HDMI clock.
- **B:** a dedicated fixed IO96B upstream with a free VCO feeds only the cascade; the pixel PLL moves to HVIO and is
  reconfigurable.

Tags as in DE25_PLL.md: **COMPILE** (Quartus Prime Pro 26.3.0 build 114 reported it, 2026-12-08, branch
`de25-pll-probes`), **COMPUTED**, **INFERRED** (read from the above, not shown by a fit of its own). Nothing here ran
on a board.

## In short

- **Both arrangements fit** with PSX's full clock set and the LPDDR4B EMIF, and meet timing once the probe carries
  the PSX core's own clock groups (COMPILE): C worst setup +0.278 ns, B +0.130 ns, hold 0.000 ns or better on every
  clock. The HPS IO hash of C is the expected `DF9589F2…4B1F`.
- **The device has 11 IOPLLs:** 6 IO96B, all `CAN_CASCADE` (3 in bank 2A, 3 in the HPS's bank 3A), and 5 HVIO
  fabric-feeding, none `CAN_CASCADE` (COMPILE, Interface Planner). The eleventh, never seen before, is
  `IOPLL_X63_Y53_N91` in bank 3A.
- **Both use 9 of 11:** every bank-2A IO96B site and every HVIO site. The two left are in bank 3A, which costs the
  HPS pairing. So no project with LPDDR4B and PSX's clocks has a spare PLL site, and there is still one cascade.
- **A non-`pll_pix` IOPLL can be the upstream** (B: `de25_pll_up`, one output, accepted at `IOPLL_X63_Y0_N0`). There
  is no second free IO96B upstream site in bank 2A: B uses the one `pll_pix` leaves.
- **A free upstream VCO** puts the PSX core clock at +0.049 ppm (or +0.019 ppm with a 10.1 MHz reference) against
  today's −11.2 ppm (COMPUTED).
- **HVIO count:** exactly enough. `pll_ddr`, `pll_audio`, `vid`, `vid_alt` and the reconfigurable pixel PLL take
  all five HVIO sites.
- **HDMI_TX_CLK from `IOPLL_X1_Y3_N346` at 5261 ps closes** (setup +0.278 / +0.130 ns, hold +0.586 / +0.678 ns),
  no worse than today's +0.137 ns at `N0`.
- **Recommendation: B**, with the HDMI PLL at `IOPLL_X1_Y3_N346`. Section 5 gives the cost.

## 1. The probes

Revisions of the Template project (`probe/pll/mkrev.sh` writes them from `Template_DE25.qsf`):

- The shell as built with `MISTER_DE25_DDRAM2_CPU`: the LPDDR4B EMIF (`de25_emif_b`, IOPLL `X63_Y0_N84`) with no
  core port, the shell's `pll_ddr` and `pll_audio` at the sites the PSX build uses.
- `PROBE_PLL` (`Template.sv`): the PSX core's clock set. `pll` (`probe/pll/pll.sv`): `de25_pll_core` on
  `PLL_CASCCLK` with `permit_cal`, four outputs (1x, 2x, 3x, 3x at 4921 ps to `SDRAM_CLK`). `pll2`
  (`probe/pll/pll2.sv`): `de25_pll_vid` 53.693182 MHz and `de25_pll_vid_alt` 53.205128 MHz on `PLL_REFCLK`, through
  `de25_clkmux`; the Template core runs on that clock. The core clocks drive toggles only.
- `PROBE_PLL_HV` (`sys/de25/sys_top_de25.sv`): the HDMI clock from `de25_pll_hdmi`, E1's IP
  (`gui_en_hvio_reconf=true`, 148.5 MHz and 148.5 MHz at 5260 ps) on `clk_br`, its `core_avl_*` port driven by
  E1's idle stub (`probe/pll/avl_stub.sv`). The instance keeps the name `pll_pix`, so `de25_lw.sdc`'s
  `hdmi_tx_clk` constraints apply unchanged. The upstream is a separate instance, `pll_up`:
  - C: `de25_pll_casc`, `pll_pix`'s own counters (50 × 297 ÷ 5 = 2970 MHz; C 20, 20@5008 ps, 57), outputs 0 and 1
    unconnected; core `2970/57 × 39 ÷ 60 30 20`.
  - B (`PROBE_PLL_B`): `de25_pll_up`, one output: 50 × 237 ÷ 4 = 2962.5 MHz ÷ 110 = 26.931818 MHz; core × 83 ÷ 66
    33 22 (section 4).
- `probe/pll/make-ip.sh` writes the probe's IP after `de25/ip/make-ip.sh` (a hook in `build.sh`'s ipgen step);
  `probe/pll/probe_pll.sdc` carries the PSX core's own clock groups.
- Builds: `de25/tools/build.sh --to compile <rev>` (synthesis, fit, STA; no assembler).

Sites, every PLL assigned:

| PLL | site | kind |
|---|---|---|
| `pll_ddr` | `IOPLL_X106_Y53_N346` | HVIO fabric-feeding |
| `pll_up` (upstream) | `IOPLL_X63_Y0_N0` | IO96B fabric-feeding |
| LPDDR4B EMIF | `IOPLL_X63_Y0_N84` | IO96B I/O bank (the IP's own) |
| core `pll` | `IOPLL_X63_Y0_N91` | IO96B I/O bank |
| `pll_pix` (HDMI, reconfigurable) | `IOPLL_X1_Y3_N346` | HVIO fabric-feeding |
| `pll_vid` | `IOPLL_X106_Y2_N346` | HVIO fabric-feeding |
| `pll_vid_alt` | `IOPLL_X121_Y31_N846` | HVIO fabric-feeding |
| `pll_audio` | `IOPLL_X121_Y6_N846` | HVIO fabric-feeding |
| HPS LPDDR4A EMIF | `IOPLL_X63_Y53_N84` | IO96B I/O bank (the HPS's) |

## 2. Results

Four fits (each `--to compile`), one assembler and image run, three Interface Planner runs. Logs and reports are
kept with the bench notes (`pll-probe/`).

| probe | fitter | sites | timing (worst setup / hold, all corners) | `hdmi_tx_clk` setup / hold | HPS IO hash |
|---|---|---|---|---|---|
| C, first fit | accepted: periphery placement, place and route all pass | as section 1, all honoured | −11.668 / −2.955 ns: a probe fault, below | +0.278 / +0.586 ns | not run |
| B, first fit | accepted | as section 1 | −11.522 / −2.871 ns: the same fault | +0.130 / +0.678 ns | not run |
| C (`580fbce`) | accepted | as section 1 | **+0.278 / 0.000 ns: met** | **+0.278 / +0.586 ns** | `DF9589F2…4B1F` (pfg log, Info 19848), the expected |
| B (`580fbce`) | accepted | as section 1 | **+0.130 / 0.000 ns: met** | **+0.130 / +0.678 ns** | not run; INFERRED the same (the same sites, none in bank 3A) |

- **What the fitter built** (COMPILE, B's `PLL Usage Summary`): `pll_up` at `IOPLL_X63_Y0_N0`, "IO96B
  Fabric-Feeding", 50 MHz × 237 ÷ 4 = 2962.5 MHz, C 110 = 26,931,818 Hz; the core PLL at `N91` on 26,931,818 Hz,
  VCO 2,235,340,894 Hz, M 83, outputs 33,868,801, 67,737,602, 101,606,404 and 101,606,404 Hz at 4921 ps; `pll_pix`
  (`de25_pll_hdmi`) at `IOPLL_X1_Y3_N346`, "HVIO Fabric-Feeding", 2970 MHz, M 297, N 5, 148.5 MHz at 0 and 5261 ps.
  C's core PLL: 2970 ÷ 57 × 39 ÷ 60, 30, 20, as the PSX build. "Total PLLs 9 / 11" in both.
- **No placement error in either:** the cascade from `X63_Y0_N0` to `N91`, the HVIO reconfiguration port at
  `X1_Y3_N346` (its `core_avl_*` driven from the fabric), `de25_clkmux` after `vid`/`vid_alt` and the EMIF at `N84`
  all coexist. Periphery placement took 2 min 32 s.
- **The first fits' failures were the probe's, not the arrangement's.** The Template core ran on `de25_clkmux`'s
  output with no constraint saying the NTSC and PAL clocks are exclusive, so STA timed `pll_vid` → `pll_vid_alt`
  paths (−11.7 ns), and the router then left hold failures on same-clock paths (`ddr_axi4` → `ascal` on `pll_ddr`
  −0.898 ns, the LW bridge on `clk_v16` −0.502 ns). The PSX core's own `PSX_DE25.sdc` groups, added to
  `probe/pll/probe_pll.sdc`, cleared all of them in the second fits.
- **Clock gates:** both fits place `de25_clkmux` and the shell's three gates; the HDMI PLL needs none.
- **The shell's post-fit lint fails on these revisions**, as E1's did: this branch's `lint-a5.sh` reads
  `Template_DE25.qsf`, not the revision's qsf, so it reports the probe's PLLs as unassigned and finds no
  `de25_pll_pix` IP (rules P and T). The fit reports show every PLL at its assigned site. A production change must
  teach rules P and T the new PLL (section 5).

## 3. The site census

COMPILE: the Interface Planner on C's snapshot (`probe/pll/census.tcl`: `blueprint::initialize`,
`periph::update_plan`, `periph::get_placements`, `periph::get_location_info -properties`). The resource tags are the
device's; "kind" is the fit report's IOPLL Type; the occupant is C's and B's.

| site | bank | kind | `CAN_CASCADE` | other tags | occupant (C / B) |
|---|---|---|---|---|---|
| `IOPLL_X63_Y0_N0` | 2A | IO96B fabric-feeding | yes | `IOPLL-FBR` | the upstream (`pll_up`) |
| `IOPLL_X63_Y0_N84` | 2A | IO96B I/O bank | yes | `IOPLL-A`, `USEABLE_EXTCLKS`, `ZDB_EXT_FEEDBACK` | LPDDR4B EMIF (only site it fits) |
| `IOPLL_X63_Y0_N91` | 2A | IO96B I/O bank | yes | `IOPLL-B`, `USEABLE_EXTCLKS`, `ZDB_EXT_FEEDBACK` | the core `pll` (cascade downstream) |
| `IOPLL_X63_Y53_N84` | 3A (HPS) | IO96B I/O bank | yes | `IOPLL-A` ... | HPS LPDDR4A EMIF |
| `IOPLL_X63_Y53_N91` | 3A (HPS) | IO96B | yes | `IOPLL-B` ... | **free**; never seen in a fit before |
| `IOPLL_X63_Y53_N0` | 3A (HPS) | IO96B fabric-feeding | yes | `IOPLL-FBR` | **free** |
| `IOPLL_X106_Y53_N346` | 6D | HVIO fabric-feeding | no | `HVIO_IOPLL` | `pll_ddr` |
| `IOPLL_X121_Y6_N846` | 6F | HVIO fabric-feeding | no | `HVIO_IOPLL` | `pll_audio` |
| `IOPLL_X106_Y2_N346` | 6F | HVIO fabric-feeding | no | `HVIO_IOPLL` | `pll_vid` |
| `IOPLL_X121_Y31_N846` | 6H | HVIO fabric-feeding | no | `HVIO_IOPLL` | `pll_vid_alt` |
| `IOPLL_X1_Y3_N346` | bottom left | HVIO fabric-feeding | no | `HVIO_IOPLL` | the reconfigurable `pll_pix` |

- Bank 3A's three sites carry no `SAFE_PARTITION_ID` tag; the other eight do. Their kind is INFERRED for `N91` from
  its tags (the same as `X63_Y0_N91`'s); no fit has placed anything there.
- **`CAN_CASCADE` is exactly the IO96B set.** Bank 3A's two free sites could be an upstream as far as the tag goes,
  but a PLL of ours there changed the HPS IO hash in the PSX build of 2026-12-06 (DE25_PLL.md 1.1), so they are not
  usable. INFERRED for `N91`, which no build has tried.
- Without LPDDR4B, `N84` is free too: then bank 2A has three IO96B sites for two cascade ends, and one is spare.
- Which banks the bank column names for the HVIO sites is DE25_PLL.md 1.1's reading, not re-checked here.

## 4. A free upstream VCO (COMPUTED)

`de25/tools/pll-search.py --up` searches the upstream too: 50 MHz × M1 ÷ N1 (VCO 600–3200 MHz, N1 1–5), ÷ D into
the core IOPLL (reference 10–325 MHz, N 1, which loses nothing as in `--casc`), × M2, ÷ C0, C1, C2 with the 1:2:3
ratios exact. Three seconds on a desktop.

```sh
python3 de25/tools/pll-search.py --up 33.8688 67.7376 101.6064 101.6064@4921ps
```

| upstream VCO (M1 / N1) | D | core reference | core VCO (M2) | C0 C1 C2 | 1x (MHz) | error |
|---|---|---|---|---|---|---|
| today: 2970 (297 / 5), `pll_pix` | 57 | 52.105263 | 2032.105263 (39) | 60 30 20 | 33.868421 | −11.19 ppm |
| 2440 (244 / 5) | 241 | 10.124481 | 2844.979253 (281) | 84 42 28 | 33.868801 | +0.019 ppm |
| **2962.5 (237 / 4)** | **110** | **26.931818** | **2235.340909 (83)** | **66 33 22** | **33.868802** | **+0.049 ppm** |
| 2537.5 (203 / 4) | 159 | 15.959119 | 3048.191824 (191) | 90 45 30 | 33.868798 | −0.058 ppm |
| 1100 (22 / 1) | 83 | 13.253012 | 609.638554 (46) | 18 9 6 | 33.868809 | +0.253 ppm |

- Every row keeps 1x : 2x : 3x exact; the SDRAM clock is 3x. The best is +0.019 ppm, but its core reference sits
  1.2% above the 10 MHz phase-detector floor. The probe takes the second, +0.049 ppm with a 26.9 MHz reference, the
  core VCO in the middle of its range and the upstream VCO near `pll_pix`'s.
- The search finds no exact set: 33.8688 = 21168 / 625, and the 5^4 the dividers must hold does not fit beside
  the VCO and phase-detector limits.
- Against today's −11.2 ppm the gain is about 11 ppm: below V16's own unmeasured tolerance (DE25_PLL.md 3). The
  case for B is not the ppm; it is that the core clock no longer depends on the pixel PLL (section 5).
- The video clocks cannot use this: `vid` and `vid_alt` sit at HVIO sites, which cannot be a cascade's downstream
  (Error 175005, the PSX core's trials). For the record, `--up` finds PAL 53.203425 MHz at +0.002 ppm against
  today's +32 (COMPUTED); it would need a fourth IO96B site in bank 2A, and there is none (section 3).

## 5. Recommendation

**Adopt B for the pixel-clock wave**, with `pll_pix` reconfigurable at `IOPLL_X1_Y3_N346` on `clk_br`, and a fixed
upstream at `IOPLL_X63_Y0_N0` only in projects that cascade.

Why B over C. Both cost the same sites and both close timing. B's upstream exists only for the cascade, so:

- the core clock no longer depends on the HDMI PLL's counters, which C keeps pinned at 2970 MHz to serve both;
- its VCO is free: PSX's clock at +0.049 ppm instead of −11.2 ppm (section 4), a small gain, but at no extra cost;
- a project without `core_casc` has no upstream at all, and `pll_pix` is the same HVIO PLL in every project, so
  the sequencer, the lint rules and the phase rule have one PLL and one site to cover. In C a project without a
  cascade would place `pll_pix` differently from one with.

What it costs:

- **Sites:** every bank-2A IO96B site and all five HVIO sites in a project with LPDDR4B and PSX's clocks. No core
  that needs a third HVIO PLL, or a second cascade, fits beside LPDDR4B. Without LPDDR4B one IO96B site is spare.
- **`pll_vid` moves:** the reconfigurable PLL takes `IOPLL_X1_Y3_N346`, and `IOPLL_X106_Y2_N346` stays the core's.
  E1 put `pll_pix` at `X106_Y2` instead; this keeps the PSX core's sites unchanged.
- **Framework:** `make-ip.sh` writes `de25_pll_pix` with `gui_en_hvio_reconf` (E1's IP) on `clk_br`, and, for
  `core_casc`, a new upstream IP. `de25/core_casc` takes the upstream's counters: `M1 N1 D M N C0 C1 ...` in place
  of `D M N C0 ...`, so PSX's line changes (`237 4 110 83 1 66 33 22 22@4921ps`). `sys_top_de25.sv` gains the
  `pll_up` instance and gives `PLL_CASCLOCKED` its `locked`. `de25_lw.sdc` needs no change if the instance keeps the
  name `pll_pix`. `lint-a5.sh` rule P must accept `pll_pix` at an HVIO site on `clk_br` and rule T must read the
  E1 window (4167..5317 ps) for `de25_pll_pix`. `pll-search.py --up` prints the new line.
- **Cores:** PSX regenerates its core PLL (VCO 2032 → 2235 MHz; the SDRAM clock 101.605263 → 101.606404 MHz at the
  same 4921 ps, one 55.9 ps step finer). The SDRAM phase is a board result (DE25_PLL.md 5.4): re-run PSX's board
  check. MemTest's cascaded build likewise.
- **`HDMI_TX_CLK`:** 5260 ps, as E1. Setup slack +0.130 to +0.278 ns at 148.5 MHz across two fits: thin, as
  today's +0.137 ns is. The sequencer rewrites outclk1's phase on each retune (DE25-PIXEL-CLOCK.md 5.7).

Rejected: keeping `pll_pix` at IO96B and retuning it through the EMIF calibration IP (DE25-PIXEL-CLOCK.md 3.5): it
would move the cascaded core clock with every retune (caveat 2), which is the problem this wave must avoid.

## 6. What is still unknown

- **Every board behaviour.** None of the four images ran. Owed: the HVIO `pll_pix` locking on `clk_br` at
  `X1_Y3_N346`, a picture through it, the cascade locking from a non-`pll_pix` upstream (`permit_cal` from its
  `locked`), and PSX's SDRAM at the new core VCO.
- **The retune itself:** the sequencer (DE25-PIXEL-CLOCK.md 5.3) is not built; only E1's idle stub drives the port.
  Whether a retune of `pll_pix` disturbs the other PLLs on `clk_br` (`pll_ddr`, `pll_audio`, `vid`, `vid_alt`) is
  untested.
- **`HDMI_TX_CLK` at other frequencies and on the board:** STA timed 148.5 MHz only; the board's clock path delay
  is unknown (DE25-PIXEL-CLOCK.md 5.7).
- **Bank 3A's `N91` and `N0` as upstreams:** tagged `CAN_CASCADE`; the hash cost is shown for `N0` only, from the
  PSX build, not for `N91`.
- **B's HPS IO hash:** inferred from C's (same sites), not run.
- **Jitter** of a free-VCO cascade against today's, and the +0.019 ppm option's 10.1 MHz phase-detector input.
- **Lint:** rules P and T do not read a revision's qsf on this branch, so the probes were checked against the fit
  reports by hand.

## Sources

- This branch: `probe/pll/` (the probe core, IP script, revision writer, census script), `Probe_PLL_*_DE25.qsf`,
  `sys/de25/sys_top_de25.sv` (`PROBE_PLL_HV`), `Template.sv` (`PROBE_PLL`), `de25/tools/pll-search.py` (`--up`),
  `de25/tools/build.sh` (the ipgen hook).
- Fit and timing reports and build logs: `output_files/Probe_PLL_*` of each build, kept outside the repository with
  the bench notes.
- DE25_PLL.md 1.1, 2.4, caveats 1–2; DE25-PIXEL-CLOCK.md 3.5, 5.2, 5.7, 5.10, 6.1; the E1 builds (branch
  `de25-e1-pllpix`); the PSX build `de25-psx-r4-casc` (`PSX_DE25.fit.rpt`, `PSX_DE25.sta.rpt`, `PSX_DE25.sdc`).
