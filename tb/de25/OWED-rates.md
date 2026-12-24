<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# Owed: several clock rates in one core

What it is: [docs/DE25-RATES.md](../../docs/DE25-RATES.md). The three modules pass their bench in Icarus Verilog 12
(2026-12-24: `rates.sh T N O V W D E`, the same but T with `-DLW_TB_CDC`, and F's 28 faults). The shell's
part has passed `top.sh`'s run `r50` with a forced core. **Nothing has been synthesised or run on a board.**

## 1. The shell

Merged on 2026-12-24 on `de25_pll_guard`. The numbers are settled: LW page `0x1_5000`, `SHELL_CAPS` bit 9 (the serial port has
10). `emu_ports.vh` changes under `MISTER_DE25` alone.

## 2. Checked before the first simulation

- `tb/de25/rates.sh T`: the three tables are what `pll-rates.py` gives; twelve wrong files are refused, each for its own reason.
- Patch A applied to a copy of that tree, with the new files: `static.sh` passes; `lint-a5.sh --allow-missing` passes as is and
  with the Template's qsf set for this feature, and refuses a `rate_rows` without its IP lines and macro. Patch B: a stale table is refused.
- `make-ip.sh` against a stand-in for `ip-deploy`: the parameters of both IP, one row and four, no timed row, the file removed again.
- `de25_rates.sdc` in a Tcl interpreter with stand-ins for Quartus's commands: exclusive sets with `home core`; with a parking clock the
  spare PLL's outputs asynchronous to every other clock.
- The patch was applied to a copy of that tree and changed there: the core's claim has its own register, without a reset, and its own
  synchroniser to the guard. `static.sh` and `lint-a5.sh` have not been run again on it.

What the first simulation found, all of it mended: with `LOCK_DROP` 1 a detour that ended at home (a failed row) raised `locked` while the
memories already ran (case 20; fault `detour_bare`). The rest was the bench: case 8 changed the counter word before the model took its clocks
from it; case 20 had no rule for that detour with `LOCK_DROP` 2; and a row of zeros gave the model a period that is no number, so F hung.

## 3. Simulations owed

| Run | Expect |
|---|---|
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
