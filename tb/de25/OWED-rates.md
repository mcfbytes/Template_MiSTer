<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: several clock rates in one core

What it is: [docs/DE25-RATES.md](../../docs/DE25-RATES.md). **No Verilog here has been compiled, simulated, synthesised or run.**

## 1. The patches

They are kept apart because other branches edit these files. The new files do nothing until patch A is in.

**A**, on the branch that adds `de25_pll_guard` and `de25_pll_seq`'s `hold` and `own` (its working tree of 2026-12-24, not yet a commit).
Without that branch only the two-rate form works, with the hunks of `make-ip.sh` and `inputs-stamp.sh` alone.

    sed -n '/^```patch-a/,/^```$/p' tb/de25/OWED-rates.md | sed '1d;$d' | git apply

**B**, on the branch that adds `wanted_plls` to `port-check.py` (3d36bea): the row table is checked, and the fitted PLL against the timed row.

    sed -n '/^```patch-b/,/^```$/p' tb/de25/OWED-rates.md | sed '1d;$d' | git apply

- `SHELL_CAPS` bit 10 and page `0x1_5000` were free on 2026-12-24. The serial-port design asks for bit 9 and `0x1_8000`. Whoever merges assigns the numbers.
- `emu_ports.vh` changes under `MISTER_DE25` alone, so `de10_same.sh` must stay green.
- `sys_top_de25.sv` and `win_rdata`: a second lane with a page chains in the same place.

## 2. Checked without a simulator

- `tb/de25/rates.sh T`: the three tables are what `pll-rates.py` gives; twelve wrong files are refused, each for its own reason.
- Patch A applied to a copy of that tree, with the new files: `static.sh` passes; `lint-a5.sh --allow-missing` passes as is and
  with the Template's qsf set for this feature, and refuses a `rate_rows` without its IP lines and macro. Patch B: a stale table is refused.
- `make-ip.sh` against a stand-in for `ip-deploy`: the parameters of both IP, one row and four, no timed row, the file removed again.
- `de25_rates.sdc` in a Tcl interpreter with stand-ins for Quartus's commands: exclusive sets with `home core`; with a parking clock the
  spare PLL's outputs asynchronous to every other clock.
- The three modules and the port model were copied cycle by cycle into Python (not kept) and traced through cases 0 to 14, 16 and 20 (the
  clocks themselves left out): all as the bench expects. 17 of the 20 planted faults were tried there and seen; `settle_blind`, `no_drop` and
  `fail_kept` were only read through. That tests the logic, not the Verilog, and not the bench.
- **Changed after that trace, and traced by hand only:** the POST state and `LOCK_DROP` 2, the late lock, the sequencer's writes without a read
  after the PLL's reset, a read timeout as a failed try, cases 17, 18, 20 and W2, arms O and E, and seven more faults (27 in all).
  Each fault line does change its file. The patch was applied to a copy of that tree and changed there: the core's claim has its own register,
  without a reset, and its own synchroniser to the guard. `static.sh` and `lint-a5.sh` have not been run again on it.

## 3. Simulations owed

| Run | Expect |
|---|---|
| `tb/de25/rates.sh N O V W D E` | PASS; first in Icarus, then once with `-DLW_TB_CDC` added for late synchronisers |
| `tb/de25/rates.sh F` | all 27 faults red |
| After patch A: `static.sh`, `lint-a5.sh`, `top.sh` lint and a run with `MISTER_DE25_RATES`, with a small `emu` that drives `RATE_*` | the page reads, CAPS bit 10, a store to the page reaches no other block, CTL only in a bench build; LW reset during a row's write: the guard still sees the claim |
| `parity.sh`, `de10_same.sh`, `pll_guard.sh T F`, `pclk.sh`, `offstate.sh` | as before |
| `pll_seq_tb` and `pll_guard_tb` joined with `de25_rate_shell` in place of the stand-ins | never two at once; a kept `0x20` frame is applied |
| The generated `de25_clksel` RTL in place of the model | `rates.sh N V` unchanged |
| Each core: its controller's `hold` and `parked` on a strict SDRAM model, contents compared across changes | no command while parked, no lost word, refresh first |

## 4. Builds owed, before any core uses it

1. A clock skeleton on the Template, Atari800's: home cascaded, **four outputs, four selectors**, away at `IOPLL_X106_Y2_N346` **with** the port;
   with and without the fabric memory. Read: placement, the HPS IO hash, that the port's nets are connected, hold inside each set, the ALMs.
2. Only if 1 does not place: the same with three outputs and three selectors, then four without the port (Atari800's two rates).
3. One video clock with `CLK_50M` as the parking clock: the hold slack of `clk_bf23`.

If only three outputs place, **Atari800's five rates cannot be had through this block**: it needs the fourth clock (`CLK_VIDEO`, twice `clk_sys`),
and its two rates stay as they are. If three do not place either, only the two-rate form and one video clock are left.

## 5. Board tests owed

1. Every row counted against BF23. The compiled row's first comparison passes (`PORT_OK` 1 after the first write); if not, LAST shows the word.
2. 10,000 random changes: no failure. TIME recorded: the true lock time is not known.
3. Clock 1 aligned with clock 0 and the SDRAM phase right after each write (C2 and C3 have never been written on this board).
4. SDRAM filled at one rate and verified at every other; an OCRAM download and DDR traffic across changes.
5. Video modes changed in a loop at the same time; `pll_audio`, in the same bank with the fabric memory, keeps its lock.
6. Twenty cold power-ons, and warm reboots during a change.
7. The SDRAM phase swept with CTL, at each rate and on home.

## 6. Not decided

- Atari800: home at 60 Hz (as in the example) or at PAL. With PAL as home the 60 Hz mode is 111 ppm fast.
- Errors of 10 to 43 ppm on X68000, Archie, MacLC and the extra Atari800 modes.
- Whether PSX's fast-forward and MemTest's steps are wanted. MemTest needs `RW` 7 and a file of up to 126 rows.

```patch-a
diff --git a/de25/CLAUDE.md b/de25/CLAUDE.md
index bb6c924..86f9bed 100644
--- a/de25/CLAUDE.md
+++ b/de25/CLAUDE.md
@@ -87,6 +87,7 @@ too (the directory then reads `0xDEADBEEF` and a store is answered and dropped);
 | `de25/tools/pll-search.py` | the Integer-N counters nearest a core's clocks, their ppm, and the `core_mhz` or `core_up` line (`--up`); docs/DE25_PLL.md, "For a porter" |
 | `de25/core_mhz` (a core's, optional) | the core's `pll` outputs as make-ip.sh's `CORE_MHZ` (`F` or `F@Pps` per outclk); build.sh passes it |
 | `de25/core_up` (a core's, optional, in place of `core_mhz`) | `UM UN UC M N C0 C1 ...`: the core's `pll` cascaded from `pll_up` on BF23 (macro `MISTER_DE25_UP`, emu's `PLL_UPCLK` and `PLL_UPLOCKED`, `de25/ip/de25_pll_up.ip` and an IO96B site for each in the qsf; lint-a5.sh (U)); docs/DE25_PLL.md section 2.4 |
+| `de25/rate_rows`, `de25/rtl/rates_table.vh` (a core's, optional) | the rates of a core with several clock sets, and the table `de25/tools/pll-rates.py` makes of them; `de25_pll_rate`, `de25_clksel`, `de25/de25_rates.qip`, and with more than one row `MISTER_DE25_RATES` (lint-a5.sh (U)); docs/DE25-RATES.md |
 | `de25/core_casc` (a core's, optional, in place of `core_mhz`) | REFUSED on route A: make-ip.sh exits and `MISTER_DE25_CASC` stops elaboration (a core clock may not follow `pll_pix`; docs/DE25-VIDEO-INTERFACE.md section 9 lists the options) |
 
 Nothing of Altera's is committed: `de25/baseline/` and `de25/baseline_hps.tcl` are fetched and generated.
diff --git a/de25/ip/inputs-stamp.sh b/de25/ip/inputs-stamp.sh
index 558dc6c..c7c752c 100755
--- a/de25/ip/inputs-stamp.sh
+++ b/de25/ip/inputs-stamp.sh
@@ -7,7 +7,7 @@
 #   sh de25/ip/inputs-stamp.sh --emif                 exit 0 when the project's qsf lists de25/ip/de25_emif_b.ip
 # make-ip.sh writes the stamp to de25/ip/inputs.sha256 at the end of a run; build.sh's compile step recomputes it and
 # refuses a missing or different one. Covered: make-ip.sh's bytes, REF_MHZ, CORE_MHZ, the bytes or absence of
-# de25/core_mhz, core_up, vid_mhz, vid_casc, vid_alt_mhz, vid_alt2_mhz, core_casc, ddr_fast_mhz and emif_b_mhz, and whether the qsf lists the fabric EMIF.
+# de25/core_mhz, core_up, vid_mhz, vid_casc, vid_alt_mhz, vid_alt2_mhz, core_casc, rate_rows, ddr_fast_mhz and emif_b_mhz, and whether the qsf lists the fabric EMIF.
 set -eu
 prog=${0##*/}
 # the qsf's IP_FILE line for the fabric EMIF as Quartus reads it: leading blanks, a "quoted" or {braced} path, ./
@@ -30,7 +30,7 @@ part() {
 	part de25/ip/make-ip.sh
 	echo "REF_MHZ $(printf '%s' "$REF_MHZ" | h)"
 	echo "CORE_MHZ $(printf '%s' "$CORE_MHZ" | h)"
-	for f in de25/core_mhz de25/core_up de25/vid_mhz de25/vid_casc de25/vid_alt_mhz de25/vid_alt2_mhz de25/core_casc de25/ddr_fast_mhz de25/emif_b_mhz; do
+	for f in de25/core_mhz de25/core_up de25/vid_mhz de25/vid_casc de25/vid_alt_mhz de25/vid_alt2_mhz de25/core_casc de25/rate_rows de25/ddr_fast_mhz de25/emif_b_mhz; do
 		part "$f"
 	done
 	if emif; then echo "de25_emif_b listed"; else echo "de25_emif_b not listed"; fi
diff --git a/de25/ip/make-ip.sh b/de25/ip/make-ip.sh
index 2389776..5b1f6e5 100755
--- a/de25/ip/make-ip.sh
+++ b/de25/ip/make-ip.sh
@@ -28,6 +28,8 @@
 #   de25_pll_vid    de25/vid_mhz a core's second PLL, only when that file exists (the core's own module wraps it)
 #   de25_pll_vid_alt  de25/vid_alt_mhz  a second fixed rate for that clock, only when that file exists (below)
 #   de25_pll_vid_alt2 de25/vid_alt2_mhz a third fixed rate, with de25_clkmux4 in place of de25_clkmux (below)
+#   de25_pll_rate   de25/rate_rows the other clock set of a core with several rates (docs/DE25-RATES.md), from the
+#                   timed row, with the HVIO reconfiguration port when the file has more than one row; and de25_clksel
 #
 # de25/core_up (a core's, optional, in place of de25/core_mhz): `UM UN UC M N C0 C1 ...`, the core's `pll` cascaded
 # from de25_pll_up on BF23 (docs/DE25_PLL.md, "A closer core clock"). de25/core_casc, from pll_pix, is refused.
@@ -36,7 +38,8 @@
 #
 # Every input (REF_MHZ, CORE_MHZ, de25/core_mhz, core_up, vid_mhz, vid_casc, vid_alt_mhz, vid_alt2_mhz, core_casc) is
 # checked before any IP is written. An optional IP whose input is absent (de25_pll_up; de25_pll_vid; de25_pll_vid_alt
-# and de25_clkmux; de25_pll_vid_alt2 and de25_clkmux4; de25_emif_b) is removed with its generated RTL. The run deletes de25/ip/inputs.sha256 first and writes it last
+# and de25_clkmux; de25_pll_vid_alt2 and de25_clkmux4; de25_pll_rate and
+# de25_clksel; de25_emif_b) is removed with its generated RTL. The run deletes de25/ip/inputs.sha256 first and writes it last
 # (de25/ip/inputs-stamp.sh: a sha256 over this script and those inputs), so a run that stops leaves none; build.sh's
 # compile step refuses de25/ip when it is missing or is not the stamp of the inputs as they are now.
 #
@@ -60,6 +63,9 @@
 # de25_clkmux4 (only with de25/vid_alt2_mhz): NUM_CLOCKS 4, otherwise de25_clkmux's settings; ports inclk0x..inclk3x,
 # clkselect[1:0] (n = inclknx), ena, outclk.
 #
+# de25_clksel (only with de25/rate_rows): de25_clkmux without ENABLE, so soft logic and no clock gate: the shell leaves
+# a place for one selector with ENABLE, not for a set. Ports inclk0x, inclk1x, clkselect, outclk.
+#
 # PIX_TX_PS: HDMI_TX_CLK's phase, ps after clk_hdmi's rising edge, a TIME, kept in every mode (de25_pll_seq rounds it
 # up to the VCO's 1/8 step); route A's site IOPLL_X106_Y53_N346 needs 5400..6000 (lint-a5.sh (T); docs/DE25-VIDEO-INTERFACE.md).
 # 5555 = 16.5 VCO periods at 2970 MHz; it must equal de25_map.vh's DE25_PIX_TX_PS.
@@ -157,6 +163,22 @@ if [ -s de25/vid_alt2_mhz ]; then
 	[ "$vid_alt" = 1 ] || die "de25/vid_alt2_mhz without de25/vid_alt_mhz"
 	vid_alt2=1; alt2_freqs=$(cat de25/vid_alt2_mhz); freqs_ok de25/vid_alt2_mhz "$alt2_freqs"
 fi
+# a core with several clock rates (de25/rate_rows): the timed row makes de25_pll_rate; pll-rates.py has the full checks
+rate=0
+if [ -e de25/rate_rows ]; then
+	rate=1
+	rate_n=$(awk '{ sub(/#.*/, "") } $1 == "-" || $1 == "T" { n++ } END { print n + 0 }' de25/rate_rows)
+	rate_row=$(awk -v n="$rate_n" '{ sub(/#.*/, "") } $1 == "T" || ($1 == "-" && n == 1) { $1 = $2 = $3 = ""; print }' de25/rate_rows)
+	[ "$(printf '%s\n' "$rate_row" | grep -c '[^[:space:]]')" = 1 ] || die "de25/rate_rows has not exactly one timed row (T)"
+	read -r rt_m rt_n rt_cs <<-EOF
+		$rate_row
+	EOF
+	case $rt_m$rt_n in ''|*[!0-9]*) die "de25/rate_rows: the timed row's M or N is not a whole number";; esac
+	[ -n "$rt_cs" ] || die "de25/rate_rows: the timed row names no output counter"
+	awk -v r="$REF_MHZ" -v m="$rt_m" -v n="$rt_n" 'BEGIN { if (n < 1 || m < 4 || m > 320) exit 1
+		pfd = r / n; vco = pfd * m; if (pfd < 10 || vco < 600 || vco > 3200) exit 1 }' ||
+		die "de25/rate_rows: the timed row is outside an IOPLL's limits"
+fi
 # the fabric EMIF: only when the project's qsf lists its IP (the same test the input stamp makes); its memory clock
 # is 1066.667 MHz, or de25/emif_b_mhz's 1333.333
 emif=0; if sh de25/ip/inputs-stamp.sh --emif; then emif=1; fi
@@ -185,6 +207,7 @@ drop() {
 [ "$vid_alt" = 1 ] || drop de25_pll_vid_alt de25_clkmux
 [ "$vid_alt2" = 1 ] || drop de25_pll_vid_alt2 de25_clkmux4
 [ "$vid_alt2" = 0 ] || drop de25_clkmux
+[ "$rate" = 1 ] || drop de25_pll_rate de25_clksel
 [ "$emif" = 1 ] || drop de25_emif_b
 rm -rf de25/ip/de25_pll_core.ip de25/ip/de25_pll_core
 
@@ -294,6 +317,20 @@ if [ "$vid_alt" = 1 ]; then
 	echo "$prog: de25/ip/$mux.ip written"
 fi
 
+if [ "$rate" = 1 ]; then
+	set --
+	[ "$rate_n" = 1 ] || set -- --component-parameter=gui_en_hvio_reconf=true
+	rm -rf de25/ip/de25_pll_rate.ip de25/ip/de25_pll_rate
+	mkpll_adv de25_pll_rate "$REF_MHZ" "$rt_m" "$rt_n" "$rt_cs" "$@"
+	ip-deploy --component-name=intelclkctrl --output-name=de25_clksel --output-directory=de25/ip \
+		--family="Agilex 5" --part=A5EB013BB23BE4SCS \
+		--component-parameter=NUM_CLOCKS=2 \
+		--component-parameter=GLITCH_FREE_SWITCHOVER=true \
+		--component-parameter=ENABLE=false
+	[ -f de25/ip/de25_clksel.ip ] || { echo "$prog: ip-deploy wrote no de25/ip/de25_clksel.ip" >&2; exit 1; }
+	echo "$prog: de25/ip/de25_clksel.ip written"
+fi
+
 # de25_emif_b (only when the project lists it): the fabric-side LPDDR4's EMIF, "External Memory Interfaces
 # (EMIF) IP - LPDDR4", with the parameters of Terasic's bank-B variant (RTL_LPDDR4_AXI4_Test, EMIF_Qsys_emif_ddr4a_0),
 # except the two equalisation stages of calibration, which are off (as in the HPS's EMIF): with them the board took
diff --git a/de25/tools/lint-a5.sh b/de25/tools/lint-a5.sh
index 7d50151..152fea9 100755
--- a/de25/tools/lint-a5.sh
+++ b/de25/tools/lint-a5.sh
@@ -538,6 +538,16 @@ alt2 = [os.path.exists(os.path.join(root, 'de25/vid_alt2_mhz')), 'de25/ip/de25_p
 if len(set(alt2)) != 1:
     err('(U) de25/vid_alt2_mhz (%s), the qsf\'s de25/ip/de25_pll_vid_alt2.ip (%s) and de25/ip/de25_clkmux4.ip (%s) '
         'lines do not go together' % tuple('present' if x else 'absent' for x in alt2))
+# a core with several clock rates (docs/DE25-RATES.md): the file, the IP, the qip and, with more than one row, the macro
+rate = [os.path.exists(os.path.join(root, 'de25/rate_rows')), 'de25/ip/de25_pll_rate.ip' in IPS, 'de25/ip/de25_clksel.ip' in IPS,
+        re.search(r'^\s*set_global_assignment\s+-name\s+QIP_FILE\s+"?(\./)?de25/de25_rates\.qip', '\n'.join(no_comment(qsf)), re.M) is not None]
+if len(set(rate)) != 1:
+    err('(U) de25/rate_rows (%s) and the qsf\'s lines for de25_pll_rate.ip (%s), de25_clksel.ip (%s) and de25_rates.qip (%s) '
+        'do not go together' % tuple('present' if x else 'absent' for x in rate))
+rate_n = sum(l.split('#')[0].split()[:1] in (['-'], ['T']) for l in open(os.path.join(root, 'de25/rate_rows'))) if rate[0] else 0
+if (rate_n > 1) != ('MISTER_DE25_RATES' in DEFS):
+    err('(U) de25/rate_rows has %d rows and MISTER_DE25_RATES is %s: the macro goes with more than one row' % (
+        rate_n, 'set' if 'MISTER_DE25_RATES' in DEFS else 'not set'))
 
 # ---- (P) after a fit: every PLL and clock-control cell, its site and bank; BR's hash-preservation rule
 fit = fit_report or os.path.join(root, 'output_files', PROJ + '.fit.rpt')
@@ -627,6 +637,9 @@ if os.path.exists(fit):
                 and DEFS & {'MISTER_DE25_DDRAM2', 'MISTER_DE25_DDRAM2_CPU', 'MISTER_DE25_LP4B_PROBE'}):
             err('(P) PLL %s fitted at %s (%s): with the fabric memory it needs an HVIO site (its reconfiguration port)' % (
                 q['name'], q.get('site', '?'), q.get('type', '?')))
+        if mine and rate_n > 1 and re.search(r'\|de25_pll_rate(\||$)', q['name']) and not q.get('type', '').startswith('HVIO'):
+            err('(P) %s fitted at %s (%s): only an HVIO IOPLL has the reconfiguration port' % (
+                q['name'], q.get('site', '?'), q.get('type', '?')))
         if mine and re.search(r'(^|\|)pll_up\|', q['name']) and not q.get('type', '').startswith('IO96B'):
             err('(U) pll_up fitted at %s (%s): a cascade\'s upstream needs an IO96B site' % (q.get('site', '?'), q.get('type', '?')))
         if (mine and casc_file and re.search(r'\|de25_pll_(core|vid)(\||$)', q['name'])
diff --git a/docs/DE25-PIXEL-CLOCK.md b/docs/DE25-PIXEL-CLOCK.md
index d20145c..55859cf 100644
--- a/docs/DE25-PIXEL-CLOCK.md
+++ b/docs/DE25-PIXEL-CLOCK.md
@@ -931,7 +931,8 @@ an Agilex 5 clock selector feeding DJ24 and its own timing work. It is a separat
 
 The UG allows only one HVIO IOPLL to be reprogrammed at a time (§6.2.1), and Retro25 measured what happens otherwise:
 with two HVIO PLLs reprogrammed together, writes were lost and the HDMI picture stayed black (Retro25
-`sys/de25/README.md:116-120`). So the framework reserves run-time reconfiguration for `pll_pix`; cores keep fixed PLLs.
+`sys/de25/README.md:116-120`). So one PLL is rewritten at a time: `pll_pix`, or a
+core's spare PLL ([DE25-RATES.md](DE25-RATES.md)), which takes turns with it.
 
 COMPILE (2026-12-08): a reconfigurable `pll_pix` at `IOPLL_X1_Y3_N346` fits beside PSX's cascaded core clock if the
 cascade takes its own fixed upstream at `IOPLL_X63_Y0_N0` (arrangement B; `HDMI_TX_CLK` at 5261 ps, +0.130 ns
diff --git a/docs/DE25.md b/docs/DE25.md
index ccbf0b1..3a19659 100644
--- a/docs/DE25.md
+++ b/docs/DE25.md
@@ -113,6 +113,7 @@ otherwise puts a clock of its own there. `de25/tools/lint-a5.sh` checks that ord
 | `MISTER_LW_EVT` | the EVT block: status, block-request, info and upload flags as causes with a line; needs `MISTER_LW`. It is built and listed in the directory; the host of this version does not serve it |
 | `MISTER_DE25_VIDEO` | the picture and the DDR master, described below the table; sets `SHELL_CAPS` bits 1 to 4 and 7 (the PCLK page at `0x1_3000`, route A's pixel clock) |
 | `MISTER_DE25_SI5332` | with the video macro: the Si5332 master on `CAM_I2C` and `vsync_adjust=2` through a trim of V16 (docs/DE25-VIDEO-INTERFACE.md); sets `SHELL_CAPS` bit 8 |
+| `MISTER_DE25_RATES` | with the video macro: emu's `RATE_*` ports and the page at `0x1_5000`, for a core that rewrites a PLL of its own ([DE25-RATES.md](DE25-RATES.md)); sets `SHELL_CAPS` bit 10. `MISTER_DE25_RATES_BENCH`: the page can force a row |
 | `MISTER_DE25_FULL_HRES` | not set by the Template (commented out in its qsf): `ascal` keeps upstream's `OHRES` 2304; without it `sys_top_de25` passes `OHRES` 2048 (see "Video and audio in this version"). Needs `MISTER_DE25_VIDEO` to matter |
 
 The Template sets six: `MISTER_DE25`, `MISTER_LW`, `MISTER_LW_PAD`, `MISTER_LW_EVT`, `MISTER_DE25_VIDEO` and
@@ -192,7 +193,7 @@ and dropped). Offsets below are LW byte offsets (`sys/de25/de25_map.vh`).
 |---|---|---|---|
 | `0x1_0000` | SHELL_MAGIC | R | `0x41355348` ("A5SH"); fixed for every map generation |
 | `0x1_0004` | SHELL_GEN | R | `{map generation[31:16], shell version[15:0]}` = `0x0001_0002`; fixed for every map generation |
-| `0x1_0008` | SHELL_CAPS | R | bit 0 pair, 1 DDR master, 2 scan-out block at `0x1_2000`, 3 audio, 4 the scan-out block's ADV7513 words (`HDMI_CTL`, `HDMI_ST`), 5 CORE_RAM (the fabric-side memory), 6 CORE_RAM_CPU (the bridge window is that memory), 7 PCLK (the page at `0x1_3000`, with the video macro), 8 SI5332 (`MISTER_DE25_SI5332`); the Template's `0x19F`, without the video macro `0x1` |
+| `0x1_0008` | SHELL_CAPS | R | bit 0 pair, 1 DDR master, 2 scan-out block at `0x1_2000`, 3 audio, 4 the scan-out block's ADV7513 words (`HDMI_CTL`, `HDMI_ST`), 5 CORE_RAM (the fabric-side memory), 6 CORE_RAM_CPU (the bridge window is that memory), 7 PCLK (the page at `0x1_3000`, with the video macro), 8 SI5332 (`MISTER_DE25_SI5332`), 10 RATES (`MISTER_DE25_RATES`, the page at `0x1_5000`); the Template's `0x19F`, without the video macro `0x1` |
 | `0x1_000C` | SHELL_STAT | R | bit 4 `CRAM_FAIL`, bit 3 `CRAM_READY` (both 0 without the fabric-side memory), bit 2 `released`, bit 1 `ddr_idle`; the rest 0 |
 | `0x1_0010` | DDR_CTRL | RW | bit 0 `RUN`, reset 0, cleared by an HPS reset |
 | `0x1_0014` | FABRIC_CTRL | RW | bit 0 `RELEASE`: a store of 1 sets it; a store of 0 is ignored; cleared only by a shell reset |
diff --git a/docs/DE25_PLL.md b/docs/DE25_PLL.md
index 7e503e5..fa795d7 100644
--- a/docs/DE25_PLL.md
+++ b/docs/DE25_PLL.md
@@ -339,8 +339,8 @@ bit 25 shows `pll_audio`'s lock.
 
 ### 2.7 What is not offered
 
-No fractional PLL, no run-time retune of a core's PLL, no dynamic phase shift, no fourth rate, no second cascade.
-`pll_pix` alone is retuned, by the shell (DE25-VIDEO-INTERFACE.md).
+No fractional PLL, no dynamic phase shift, no second cascade. A core's running PLL is never retuned: a core with several
+rates has a second one that is rewritten while nothing uses it ([DE25-RATES.md](DE25-RATES.md), not built or run yet).
 
 ## 3. How close the clocks get
 
diff --git a/sys/de25/de25_map.vh b/sys/de25/de25_map.vh
index 02781a1..4505b25 100644
--- a/sys/de25/de25_map.vh
+++ b/sys/de25/de25_map.vh
@@ -105,6 +105,8 @@
 // PCLK: the page DE25_PCLK_PAGE (route A's pll_pix, vsync_adjust=2); SI5332: its Si5332 words (docs/DE25-VIDEO-INTERFACE.md)
 `define DE25_CAP_PCLK           7
 `define DE25_CAP_SI5332         8
+// RATES: the page DE25_RATE_PAGE, a core's clock rates (sys/de25/de25_rate_shell.sv, docs/DE25-RATES.md)
+`define DE25_CAP_RATES          10
 
 // SHELL_STAT bits: {27'd0, cram_fail, cram_ready, released, ddr_idle, 1'b0}; released is RELEASE as stage 2 sees
 // it, never the gate enable. CRAM_READY: the fabric-side memory serves (calibrated, the fabric released). CRAM_FAIL:
@@ -145,6 +147,8 @@
 `endif
 // bench (MISTER_DE25_LP4B_PROBE): de25_lp4b_probe's page
 `define DE25_LP4B_PAGE          9'h014
+// a core's clock rates (MISTER_DE25_RATES), LW 0x1_5000: de25_rate_shell's page
+`define DE25_RATE_PAGE          9'h015
 
 // The scan-out block's two ADV7513 words (with SHELL_CAPS bit DE25_CAP_HDMI_CTL; byte offsets in its page).
 // HDMI_CTL, R/W, reset 0x00000060: 7:0 the value written to the ADV7513's register 0xBA (input clock delay) by every
diff --git a/sys/de25/sys_top_de25.sv b/sys/de25/sys_top_de25.sv
index 6baa936..339efee 100644
--- a/sys/de25/sys_top_de25.sv
+++ b/sys/de25/sys_top_de25.sv
@@ -64,6 +64,7 @@
 // MISTER_DE25_DDRAM2_SELF_HOLD (with DDRAM2): RESET does not wait for calibration; the core holds what uses DDRAM2.
 // MISTER_DE25_DDRAM2_LL, MISTER_DE25_DDRAM_LL: that port's core client is ddr_ll (docs/DE25-DDR-LATENCY.md).
 // MISTER_DE25_DDRAM2_FAST (with DDRAM2_LL): the fabric EMIF's port on pll_ddr's second output (de25/ddr_fast_mhz).
+// MISTER_DE25_RATES: a core that reconfigures a PLL of its own; _BENCH: its page can force a row (docs/DE25-RATES.md).
 // MISTER_DE25_DDRAM2_AP (with DDRAM2_LL): the memory closes the row after each read of one line.
 `ifdef MISTER_DE25_DDRAM2
 `define DE25_LP4B
@@ -1164,6 +1165,11 @@ MISTER_DE25_DDRAM2_FB_needs_MISTER_DE25_DDRAM2 de25_ddram2_fb_guard();
 MISTER_DE25_DDRAM2_SELF_HOLD_needs_MISTER_DE25_DDRAM2 de25_ddram2_self_hold_guard();
 `endif
 `endif
+`ifdef MISTER_DE25_RATES
+`ifndef MISTER_DE25_VIDEO
+MISTER_DE25_RATES_needs_MISTER_DE25_VIDEO de25_rates_guard();
+`endif
+`endif
 `ifdef MISTER_DE25_DDRAM2_LL
 `ifndef MISTER_DE25_DDRAM2
 MISTER_DE25_DDRAM2_LL_needs_MISTER_DE25_DDRAM2 de25_ddram2_ll_guard();
@@ -1293,9 +1299,21 @@ localparam [31:0] DE25_CAP_SI = 32'd1 << `DE25_CAP_SI5332;
 `else
 localparam [31:0] DE25_CAP_SI = 32'd0;
 `endif
+// page 0x1_5000 (DE25_RATE_PAGE): a core with several clock rates (de25_rate_shell, docs/DE25-RATES.md)
+`ifdef MISTER_DE25_RATES
+localparam [31:0] DE25_CAP_RT = 32'd1 << `DE25_CAP_RATES;
+wire        rate_rsel = (lw_raddr[20:12] == `DE25_RATE_PAGE);
+wire        rate_wsel = (lw_waddr[20:12] == `DE25_RATE_PAGE);
+wire [31:0] rate_rdata;
+wire [31:0] sysr_rdata = rate_rsel ? rate_rdata : sysw_rdata;
+`else
+localparam [31:0] DE25_CAP_RT = 32'd0;
+wire        rate_wsel = 1'b0;
+wire [31:0] sysr_rdata = sysw_rdata;
+`endif
 localparam [31:0] DE25_CAPS = (32'd1 << `DE25_CAP_PAIR) | (32'd1 << `DE25_CAP_DDR) | (32'd1 << `DE25_CAP_HDMI) |
                               (32'd1 << `DE25_CAP_AUDIO) | (32'd1 << `DE25_CAP_HDMI_CTL) | DE25_CAP_CRAM |
-                              (32'd1 << `DE25_CAP_PCLK) | DE25_CAP_SI;
+                              (32'd1 << `DE25_CAP_PCLK) | DE25_CAP_SI | DE25_CAP_RT;
 // page 0x1_3000 (DE25_PCLK_PAGE): de25_pclk's, read in place of the scan-out block's page
 wire        pclk_rsel = (lw_raddr[20:12] == `DE25_PCLK_PAGE);
 wire        pclk_wsel = (lw_waddr[20:12] == `DE25_PCLK_PAGE);
@@ -1313,13 +1331,13 @@ wire [15:0] fbr_stride;
 wire        lp4b_rsel = (lw_raddr[20:12] == `DE25_LP4B_PAGE);
 wire        lp4b_wsel = (lw_waddr[20:12] == `DE25_LP4B_PAGE);
 wire [31:0] lp4b_rdata;
-assign win_rdata   = fbr_rsel ? fbr_rdata : lp4b_rsel ? lp4b_rdata : sysw_rdata;
-assign sysw_write  = win_write  & ~fbr_wsel & ~lp4b_wsel;
-assign sysw_wburst = win_wburst & ~fbr_wsel & ~lp4b_wsel;
+assign win_rdata   = fbr_rsel ? fbr_rdata : lp4b_rsel ? lp4b_rdata : sysr_rdata;
+assign sysw_write  = win_write  & ~fbr_wsel & ~lp4b_wsel & ~rate_wsel;
+assign sysw_wburst = win_wburst & ~fbr_wsel & ~lp4b_wsel & ~rate_wsel;
 `else
-assign win_rdata   = fbr_rsel ? fbr_rdata : sysw_rdata;
-assign sysw_write  = win_write  & ~fbr_wsel;
-assign sysw_wburst = win_wburst & ~fbr_wsel;
+assign win_rdata   = fbr_rsel ? fbr_rdata : sysr_rdata;
+assign sysw_write  = win_write  & ~fbr_wsel & ~rate_wsel;
+assign sysw_wburst = win_wburst & ~fbr_wsel & ~rate_wsel;
 `endif
 
 wire [15:0] scan_frames;
@@ -2258,6 +2276,9 @@ end
 // de25_pll_guard watches pll_ddr's lock and recalibrates it when it does not come (docs/DE25_PLL.md, 2.6); only
 // with DE25_LP4B_PINS, where make-ip.sh gives the IP its reconfiguration port
 wire        ddr_prst, avl_hold_lwx, pix_own;
+`ifdef MISTER_DE25_RATES
+wire        rate_own;                // a core's de25_rate_seq is at work on its PLL
+`endif
 wire  [8:0] ddr_avl_address;
 wire        ddr_avl_read, ddr_avl_write;
 wire  [7:0] ddr_avl_writedata;
@@ -2279,6 +2300,17 @@ reg         pix_own_lwx;             // de25_pll_seq at work on pll_pix; 0 while
 always @(posedge clk_lw or posedge rst_lw)
 	if (rst_lw) pix_own_lwx <= 1'b0;
 	else pix_own_lwx <= pix_own;
+`ifdef MISTER_DE25_RATES
+// a core's sequencer runs on through a warm reboot, so its claim has no reset, and a synchroniser of its own
+reg         rate_own_lwx = 1'b0;
+always @(posedge clk_lw) rate_own_lwx <= rate_own;
+wire  [1:0] own_br;
+lw_sync #(.W(2)) own_br_sync(.clk(clk_br), .d({rate_own_lwx, pix_own_lwx}), .q(own_br));
+reg         guard_own = 1'b0;
+always @(posedge clk_br) guard_own <= |own_br;
+`else
+wire        guard_own = pix_own_lwx;
+`endif
 wire        ddr_lock_s, ddr_lost, avl_hold;
 wire  [1:0] ddr_tries;
 wire  [4:0] ddr_tlock;
@@ -2287,7 +2319,7 @@ lw_sync        avl_hold_sync(.clk(clk_lw), .d(avl_hold_lwx), .q(avl_hold));
 lw_sync #(.W(2)) oth_lock_sync(.clk(clk_br), .d({aud_locked, pix_locked}), .q(oth_lock_s));
 de25_pll_guard #(.RECAL(DDR_RECAL)) ddr_guard
 (
-	.clk(clk_br), .rst(rst_pllddr), .locked(ddr_lock), .ran(ddr_ran_lwx), .hold_lwx(avl_hold_lwx), .own(pix_own_lwx),
+	.clk(clk_br), .rst(rst_pllddr), .locked(ddr_lock), .ran(ddr_ran_lwx), .hold_lwx(avl_hold_lwx), .own(guard_own),
 	.recal(ddr_recal), .dead(ddr_dead), .pll_rst(ddr_prst), .lock_s(ddr_lock_s), .lost(ddr_lost), .tries(ddr_tries),
 	.t_lock(ddr_tlock), .core_avl_address(ddr_avl_address), .core_avl_read(ddr_avl_read),
 	.core_avl_write(ddr_avl_write), .core_avl_writedata(ddr_avl_writedata), .core_avl_readdata(ddr_avl_readdata)
@@ -2342,6 +2374,27 @@ localparam integer PCLK_SI = 1;
 `else
 localparam integer PCLK_SI = 0;
 `endif
+// one HVIO IOPLL is reconfigured at a time: the guard's, pll_pix, or a core's (docs/DE25-RATES.md)
+wire        pix_hold;
+`ifdef MISTER_DE25_RATES
+wire         rate_req, rate_gnt;
+wire [223:0] rate_stat;
+wire  [31:0] rate_ctl;
+`ifdef MISTER_DE25_RATES_BENCH
+localparam integer RATE_BENCH = 1;
+`else
+localparam integer RATE_BENCH = 0;
+`endif
+de25_rate_shell #(.BENCH(RATE_BENCH)) rate_shell
+(
+	.clk(clk_lw), .rst(rst_lw), .req(rate_req), .gnt(rate_gnt), .stat(rate_stat), .ctl(rate_ctl),
+	.guard_hold(avl_hold), .pix_own(pix_own), .pix_hold(pix_hold), .own(rate_own),
+	.rword(lw_raddr[11:2]), .rdata(rate_rdata), .wr(win_write & rate_wsel), .wword(lw_waddr[11:2]), .wdata(lw_wdata),
+	.be(lw_be)
+);
+`else
+assign pix_hold = avl_hold;
+`endif
 de25_pclk #(.SI(PCLK_SI), .TX_PS(`DE25_PIX_TX_PS)) pclk
 (
 	.clk(clk_lw), .rst(rst_lw),
@@ -2350,7 +2403,7 @@ de25_pclk #(.SI(PCLK_SI), .TX_PS(`DE25_PIX_TX_PS)) pclk
 	.be(lw_be),
 	.core_avl_address(pix_avl_address), .core_avl_read(pix_avl_read), .core_avl_write(pix_avl_write),
 	.core_avl_writedata(pix_avl_writedata), .core_avl_readdata(pix_avl_readdata), .pix_locked(pix_locked),
-	.pll_hold(avl_hold), .pll_own(pix_own),
+	.pll_hold(pix_hold), .pll_own(pix_own),
 	.clk_pix(clk_hdmi), .locks({ddr_locked, aud_locked, pix_locked}), .i_clk(clk_ihdmi), .lltune(lltune),
 	.scl_pin(CAM_I2C_SCL), .sda_pin(CAM_I2C_SDA), .scl_oe(cam_scl_oe), .sda_oe(cam_sda_oe),
 	.lowlat(lowlat_lw), .rewalk(pclk_rewalk), .led_locked(pclk_led)
@@ -3376,6 +3429,12 @@ emu emu
 `ifdef MISTER_DE25_UP
 	.PLL_UPCLK(clk_up),
 	.PLL_UPLOCKED(up_locked),
+`endif
+`ifdef MISTER_DE25_RATES
+	.RATE_REQ(rate_req),
+	.RATE_GNT(rate_gnt),
+	.RATE_STAT(rate_stat),
+	.RATE_CTL(rate_ctl),
 `endif
 	.RESET(reset),
 	// HPS_BUS[383:46]: the LW window's clk_sys lines (lw_sys_window's hps_lw; bit map: docs/LW_BRIDGE.md)
diff --git a/sys/emu_ports.vh b/sys/emu_ports.vh
index 0c7d535..37628fd 100644
--- a/sys/emu_ports.vh
+++ b/sys/emu_ports.vh
@@ -30,6 +30,13 @@ input         PLL_CASCLOCKED,
 input         PLL_UPCLK,
 input         PLL_UPLOCKED,
 `endif
+`ifdef MISTER_DE25_RATES
+// de25_rates' four shell signals, all on CLK_50M: the turn to reconfigure a PLL, its status page, the bench's word
+output        RATE_REQ,
+input         RATE_GNT,
+output [223:0] RATE_STAT,
+input  [31:0] RATE_CTL,
+`endif
 `endif
 
 //Async reset from top-level module.
diff --git a/tb/de25/all.sh b/tb/de25/all.sh
index 508def8..67380f9 100755
--- a/tb/de25/all.sh
+++ b/tb/de25/all.sh
@@ -5,7 +5,7 @@
 # status of its own) prints a FAIL verdict or no PASS one, is a FAIL; exit 2 (a tool or input is missing) shows as
 # DID NOT RUN and fails the whole.
 #   quick  tb/de25/top.sh (its default top_tb runs, hdmi, same16754, lint, legacy), top.sh S, run.sh, lp4b.sh S L D G,
-#          ddr_ll.sh, pll_guard.sh T F, pclk.sh's
+#          ddr_ll.sh, pll_guard.sh T F, rates.sh T N O V W D E F, pclk.sh's
 #          shorter benches (pll_seq, pclk_A, pclk_TOGGLE, pclk_ABSENT, pclk_OFF, pclk_HOLD), si5332.sh, hdmi.sh,
 #          same16754.sh, f2h_ocram.sh, manifest.sh, powerup.sh, de10_same.sh, de10_same_faults.sh, parity.sh, static.sh
 #   full   quick, then run_ddr.sh, pclk.sh vadj vadj_SLOW (about 45 minutes each), ascal_ddr.sh (GHDL), and the
@@ -50,6 +50,7 @@ one run tb/de25/run.sh
 one lp4b tb/de25/lp4b.sh S L D G
 one ddr_ll tb/de25/ddr_ll.sh T
 one pll_guard tb/de25/pll_guard.sh T F
+one rates tb/de25/rates.sh T N O V W D E F
 one pclk tb/de25/pclk.sh pll_seq pclk_A pclk_TOGGLE pclk_ABSENT pclk_OFF pclk_HOLD
 one si5332 tb/de25/si5332.sh
 one hdmi tb/de25/hdmi.sh
diff --git a/tb/de25/parity.allow b/tb/de25/parity.allow
index dc118aa..de17b9c 100644
--- a/tb/de25/parity.allow
+++ b/tb/de25/parity.allow
@@ -39,4 +39,6 @@
 -|MISTER_DE25_DDRAM2_FAST|macro|DE25 only: the LPDDR4B's port at 200 MHz
 -|MISTER_DE25_DDRAM2_AP|macro|DE25 only: the LPDDR4B closes the row after a one-line read
 -|MISTER_DE25_DDRAM_LL|macro|DE25 only: ddr_ll on the HPS's DDR
+-|MISTER_DE25_RATES|macro|DE25 only: a core that reconfigures a PLL of its own
+-|MISTER_DE25_RATES_BENCH|macro|DE25 only: its bench word
 -|MISTER_DE25_LP4B_PROBE|macro|DE25 only: the LPDDR4B probe
```

```patch-b
diff --git a/de25/tools/port-check.py b/de25/tools/port-check.py
index fb55828..f806e67 100644
--- a/de25/tools/port-check.py
+++ b/de25/tools/port-check.py
@@ -18,6 +18,7 @@
 # lists are de25/tools/qfiles.py's.
 import os
 import re
+import subprocess
 import sys
 
 ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
@@ -615,6 +616,11 @@ def wanted_plls():
         v = numbers('de25/%s_mhz' % name)
         if v:
             w['de25_pll_' + name] = outputs(v, float)
+    if os.path.exists(os.path.join(ROOT, 'de25/rate_rows')):      # the timed row (docs/DE25-RATES.md)
+        rows = [x.split('#')[0].split() for x in read('de25/rate_rows').split('\n')]
+        rows = [x for x in rows if x and x[0] in ('-', 'T')]
+        t = next(x for x in rows if x[0] == 'T' or len(rows) == 1)
+        w['de25_pll_rate'] = outputs(t[5:], lambda c: REF_MHZ * float(t[3]) / float(t[4]) / c)
     w['de25_pll_ddr'] = [(100.0, 0.0)] + outputs(numbers('de25/ddr_fast_mhz') or [], float)
     return w
 
@@ -789,6 +795,11 @@ def main():
         finish()
     defs = qfiles.macros(e25)
 
+    if os.path.exists(os.path.join(ROOT, 'de25/rate_rows')):      # the row table is what the file gives
+        r = subprocess.run([sys.executable, '-I', os.path.join(ROOT, 'de25/tools/pll-rates.py'), '--check'], cwd=ROOT,
+                           capture_output=True, text=True)
+        if r.returncode:
+            err('(d) de25/rate_rows: %s' % r.stderr.strip())
     e10 = de10_entries()
     core = sdc_disposition([x for x in e10 or [] if x.kind == 'SDC_FILE'], e25, eq) if e10 is not None else []
     if e10 is not None:
```
