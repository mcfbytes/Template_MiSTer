# Several clock rates in one core: `de25_rates`

For a core whose DE10 version rewrites its PLL while it runs (PAL and NTSC, 50 and 60 Hz modes, a video clock per
screen mode). The three modules pass their bench in Icarus Verilog (`tb/de25/rates.sh`);
the shell's part passes `tb/de25/top.sh`'s run `r50`. **Nothing here has been in a Quartus build or on a board yet**: the list of owed runs is
[tb/de25/OWED-rates.md](../tb/de25/OWED-rates.md). Off by default: a core that lists none of these files is unchanged.
Marks: FIT (a fit report), BOARD (seen on a board), CALC (arithmetic), EST (an estimate), OPEN (nobody has shown it).

## In short

- The core has two PLLs. **Home** is fixed. **Away** can be rewritten, and is rewritten only while nobody uses it.
- One glitch-free two-input selector per clock picks the set. While the selectors move, the core stands still (about 3 us, CALC).
- From one away rate to another: move to home, rewrite away (0.13 to 1.1 ms, CALC), move back. The core runs on home in
  between, so the SDRAM is refreshed and the host's link stays up.
- Any number of rates needs the PLL sites and selectors of a PAL/NTSC core (Minimig's set, FIT).
- The PC computes every row of counters. The FPGA holds them as constants and does no arithmetic.

| Kind of core | Home | Set | Needs |
|---|---|---|---|
| Two fixed rates (C64, VIC20, C16, C128) | the first rate | one row | the files; no macro, no shell change, no register page |
| Several rates (Atari800) | one of the rates; it may use the one cascade | 2 to 14 rows (up to 126 with `RW` 7) | `MISTER_DE25_RATES` |
| Several video clocks (X68000, Archie, MacLC) | a parking clock, `CLK_50M` | 2 or more rows, `PARK_ONLY` | `MISTER_DE25_RATES` |

## Files

| File | What |
|---|---|
| `sys/de25/de25_rates.sv` | selectors, the switch, the status words. The core's `pll.sv` instantiates it |
| `sys/de25/de25_rate_seq.sv` | writes a row through the PLL's reconfiguration port and reads it back |
| `sys/de25/de25_rate_shell.sv` | in the shell: one PLL rewritten at a time, and the register page |
| `de25/de25_rates.qip`, `de25/de25_rates.sdc` | the core's qsf lists the qip **after** `de25.qip` |
| `de25/rate_rows` (the core's) | the rows |
| `de25/rtl/rates_table.vh` (the core's, generated, committed) | their register words |
| `de25/tools/pll-rates.py` | checks the rows, prints each error in ppm, writes the table; `--check` compares it |

`de25/ip/make-ip.sh` makes two IP from `de25/rate_rows`: `de25_pll_rate`, and `de25_clksel`, a selector **without** a
clock enable. With the enable port a second selector does not place beside the shell (five failed Minimig builds, FIT).

### `de25/rate_rows`

```
home core                                             # core, vid, clk50, or: other <MHz>
- ntsc   114.54544   252 5  22  88  22@6000ps  44     # name, wanted MHz, M, N, C0, C1, C2, C3
- pal    113.50064   227 4  25 100  25@6000ps  50
T n5994  114.578432   55 1  24  96  24@6000ps  48
- pal50  113.8176    173 4  19  76  19@6000ps  38
```

- `home core`: `de25_pll_core` (from `core_up` or `core_mhz`). `vid`: `de25_pll_vid`. `clk50`: a parking clock.
- `home other`: another clock as the parking clock; prefer `clk50` (see "Sites and timing").
- `T` is the timed row: the IP is generated from it and the timing analyser sees only it. No row may be faster on any output.
- Every row, and home, must keep the same ratios between its clocks. `ratios free` on a line of its own lifts that.
- Give the timed row's phase in whole steps of an eighth of its VCO period. The tool refuses a phase near half a step.
- `de25/tools/pll-search.py` finds counters. The rows above are Atari800's: `clk_mem`, `clk_sys`, the SDRAM clock and
  `CLK_VIDEO`, which is twice `clk_sys`. With `de25/core_up` `57 1 157 139 1 22 88 22@6000ps 44`:
  +0.13, -5.6, +42.8 and -15.9 ppm, and home (60 Hz) -0.09 ppm (CALC).

## The core's side

```verilog
`include "rates_table.vh"        // inside the module: RATES_* and RATE_<name>
de25_pll_core home(.refclk(PLL_UPCLK), .rst(por != 0), .permit_cal(PLL_UPLOCKED), .outclk_0(h[0]), .outclk_1(h[1]),
                   .outclk_2(h[2]), .outclk_3(h[3]), .locked(h_lk));
de25_pll_rate away(.refclk(PLL_REFCLK), .rst(PLL_REFRST), .outclk_0(a[0]), .outclk_1(a[1]), .outclk_2(a[2]),
                   .outclk_3(a[3]), .locked(a_lk),
                   .core_avl_clk(CLK_50M), .core_avl_address(aa), .core_avl_read(ar), .core_avl_write(aw),
                   .core_avl_writedata(awd), .core_avl_readdata(ard));       // no core_avl_* ports with one row
de25_rates #(.NOUT(RATES_NOUT), .ROWS(RATES_ROWS), .RW(RATES_RW), .TIMED(RATES_TIMED), .RECONF(RATES_RECONF),
             .HOME_HZ(RATES_HOME_HZ), .TABLE(RATES_TABLE), .LOCK_DROP(2), .PH_OUT(2)) rates
	(.clk(CLK_50M), .hclk(h), .h_locked(h_lk), .aclk(a), .a_locked(a_lk), .outclk({clk_vdo, clk_sdram, clk_sys, clk_mem}), ...
	 .req(RATE_REQ), .gnt(RATE_GNT), .stat(RATE_STAT), .ctl(RATE_CTL), ...);
```

`RATE_*` are ports of `emu` with the macro. With one row, leave `req` and `stat` open and tie `gnt`, `ctl` and `core_avl_readdata` to 0.

| Port | Dir | Meaning |
|---|---|---|
| `want` | in | the row wanted, from any clock. A core that has no saved choice yet gives its default: it runs from power-up. All ones is home |
| `hold` | out | stop. Synchronise it (`lw_sync`) |
| `parked` | in | a register, from any clock: stopped. Tie to 1 where nothing has to stop (a video clock) |
| `now`, `now_hz` | out | the row that runs, and clock 0's made frequency. They change only while `hold` is 1 |
| `locked` | out | the running PLL's lock. Synchronise it |
| `busy` | out | the wanted row does not run yet |
| `fail` | out | the wanted row could not be had: home runs |

Everything above runs on `CLK_50M`. Parameters worth knowing: `LOCK_DROP` 1 or 2 holds `locked` low from the first standstill
to the end, so the core resets as it does on the DE10 when its PLL loses lock; the number is the order at the end (next section). `PH_OUT`
is the SDRAM clock's output, for the bench's phase sweep. `STATS=0` leaves out the counters (EST 90 ALMs).

### The order at the end of a change

A core whose reset comes from `locked` must choose. The two edges are `POST_N` cycles apart (128: 2.6 us), at the power-up too.

| `LOCK_DROP` | First | Then | For |
|---|---|---|---|
| 0 | - | `hold` falls (at the power-up, as 1) | a core that is not reset by a change |
| 1 | `locked` rises: the core's reset ends, and the reset pulse some cores make after it runs | `hold` falls: the memories run | Minimig, C64, VIC20: that pulse reaches the memory controllers, and would cut a running one |
| 2 | `hold` falls: the memories run | `locked` rises: the core starts | Atari800: the CPU reads its reset vector from the SDRAM, and the controller is never reset |

With 1, the core's reset and that pulse must be over within `POST_N` cycles after `locked` rises; set `POST_N` higher if they are not.
With 2, the controller's first refreshes must be. During a detour `locked` stays low while `hold` falls and rises again.
A detour can also end at home: the row failed, or home was wished meanwhile. The memories run there already. With 1, `hold` then rises once
more and `parked` is awaited before `locked` rises, so the reset pulse still finds them standing; with 2, `locked` rises after the 128 cycles.

### `hold` and `parked`: the contract

1. `hold` rises. The core stops starting requests at a point its machine defines. It never cuts one in half.
2. The memory controller finishes, sends PRECHARGE ALL, waits tRP, and sends only NOP with CKE high. Then it raises `parked`.
3. `parked` falls in the same clock in which the controller leaves that state, before any command.
4. After `hold` falls the controller refreshes first. It does not repeat its start-up sequence.
5. A controller held in reset must report `parked`. Otherwise a core with `LOCK_DROP`, or one still in reset, waits for ever.
6. While `hold` is 1 keep `ioctl_wait` up. Words from the host wait in the shell.
7. `want` must not depend on the core's reset. If the reset that `LOCK_DROP` causes changes it, the rate flips without end.
8. **The DDR counts too.** `parked` also means that the core's DDR clients owe nothing and are owed nothing. Never reset the DDR port for a change.
   Bring both signs into one clock, AND them, and give `parked` from a register.
9. **Nothing crosses between two clocks of the set.** The selectors do not move in the same cycle, so the clocks of a set are not aligned while
   they move. Every register that one clock of the set writes and another reads holds its value from `parked` until `hold` has fallen: enables off,
   in the video path as well. A core that only freezes (SMS, SGB, MegaDrive, Saturn) has to see to this itself; one in reset needs its
   reset on both sides of each crossing.
10. **A controller whose contents must survive follows `hold` alone.** It must not take `locked` as a reset after the first lock: `locked` is low for
   the whole detour (about 65 ms after three failed tries, longer if `pll_pix` holds the port), and the SDRAM has to be refreshed within 64 ms.
   It refreshes whenever `hold` is 0. Only a controller whose contents the core loads again may be reset.
11. The clocks of a set stay aligned after a change, but a faster clock may have had extra edges. A counter that assumes a phase of `clk_sys`
    must learn it again after `hold`.

`parked` must be seen for 48 cycles in a row before the select moves. That covers a controller that had just begun to leave the
parked state, for clocks down to 5 MHz. **There is no time limit**: a core whose controller never parks stays on its old
rate with `busy` and `hold` set, because a forced move could cut an SDRAM command.

A core that must not run at the home rate in between (Saturn) freezes its machine while `hold` or `busy` is 1. Its memory
controller follows `hold` alone, so it refreshes during the rewrite.

## The switch

| State | Code | Does | Next |
|---|---|---|---|
| BOOT | 0 | home selected, `hold` 1, `locked` 0; `want` is sampled | LOOK once home has locked |
| LOOK | 1 | compares the row that runs with the row wanted | itself (nothing to do), POST (nothing to do, `locked` still low), PROG or PARK (also with `LOCK_DROP` 1, a detour that ended at home) |
| PROG | 2 | home runs; the away PLL is rewritten | LOOK |
| PARK | 3 | `hold` 1; waits for 48 cycles of `parked` | SEL, or LOOK if the target has lost its lock or runs already |
| SEL | 4 | the select, `now` and `now_hz` change | RUN |
| RUN | 5 | 16 cycles, then each output must show two changes of a level that turns every 8 clocks | SETTLE |
| SETTLE | 6 | 32 cycles | LOOK |
| POST | 7 | the first of `locked` and `hold` is released; 128 cycles; then the other | LOOK; with `LOCK_DROP` 2 at once if the wish has changed |

The bench holds three rules: the selected PLL is never written; a PLL without lock is never selected; the select moves only
with `hold` and `parked` both 1.

- The 16 cycles in RUN matter. A change of the old clock's level can still be in the synchroniser, and at most one more can come
  from its last edges. Without the wait those two would pass for the new clock.
- If the running away PLL loses its lock, `locked` falls, the core goes home, the row is written again, and the core returns.
- **A lock that comes late.** With two rates, a spare PLL without lock for 21 ms gives `fail`. If it locks after all and stays locked for 21 ms, the
  switch goes there then. A core with `LOCK_DROP` resets at that moment. Without the port nothing can recalibrate that PLL. A core that wants
  this lists its one row twice, under two names: it then has the port, the three tries and the page, for the cost of several rates.
- A core without the page must show `fail` somewhere it can be read: a status word or the OSD's info line.
- An unselected input of the selector may run wild: its flops hold 0 and load 0. A selector cannot leave a clock that has
  stopped, which is why the running PLL is never touched.

### Writing a row

One access takes 22 cycles, as in `de25_pll_seq`. Every register is read until two reads agree and are not all ones, changed in
the listed bits, and written back. `0x048`, `0x080` and `0x088` are read **before** the PLL's reset. From the reset until both calibration bits
are 0 again the port is only written, from those values: nobody has shown what it reads in that time. `de25_pll_guard` does the same.

`0x010`[0] = 1; `0x058`[7], [21] = 0; `0x040`; `0x044`; `0x05C` and on (one per output); `0x080`[2] = 1, 64 cycles, 0;
`0x048`[14] = 1; `0x088`[11] = 1; at least 100 us, then the lock, 20 ms at most; `0x088`[11] = 0; `0x048`[14] = 0; the row is read back.

- A register that gives no two equal reads for 20 ms ends that try (RESULT 6). It never happens with the PLL in reset.
- Three tries. A failure leaves the core on home with `fail`. With `PARK_ONLY` it is tried again every 84 ms, because
  without a video clock there is no picture. Otherwise the next change of `want` tries again. `PORT_OK` stays 1.
- **First use:** the compiled row is compared with `de25/rtl/rates_table.vh` before anything is written. If it differs, or the port does not
  answer, nothing is ever written (`PORT_OK` 0) and only home and the compiled row can be had. This is the check that the outputs
  sit on the counters C0 and on; only C0 and C1 have been written on this board so far (BOARD, `pll_pix`); Atari800 needs C2 and C3.
- The compared words leave out the counts of a divider that is bypassed (N 1): the IP may put anything there.

### One PLL at a time

The device allows one HVIO IOPLL to be reconfigured at a time. Three users exist: `de25_pll_guard` (`pll_ddr`), `de25_pll_seq`
(`pll_pix`) and this one. `de25_rate_shell` first raises its claim, which stops `pll_pix`'s sequencer from starting, then waits 32
cycles and for the others to finish. If the guard wants the port in that time, the claim is dropped and the guard goes first.
A video mode set by Main meanwhile is kept and applied after the row (at most about 65 ms later, after three tries without lock).

## Registers

With `MISTER_DE25_RATES`, LW page `0x1_5000` and `SHELL_CAPS` bit 9. Read only, except CTL. Codes of rows: 0 and on; `0xFF` home; `0xFE` none.

| Offset | Name | Contents |
|---|---|---|
| `0x000` | MAGIC | `0x52415445` ("RATE") |
| `0x004` | INFO | 31:24 version 1; 23:16 rows; 15:8 outputs; 3 `LOCK_DROP`; 2 `PARK_ONLY`; 1 reconfiguration; 0 CTL works |
| `0x008` | STATUS | 0 home locked; 1 away locked; 2 BUSY; 3 HOLD; 4 on away; 5 PORT_OK; 6 a code of no row was asked (sticky); 7 the running away PLL lost its lock (sticky); 8 FAIL; 9 the port is asked for or held; 14:12 RESULT; 18:16 state; 23:20 step of the row being written |
| `0x00C` | ROW | 7:0 now; 15:8 wanted; 23:16 in the away PLL |
| `0x010` | COUNT | 7:0 moves of the select; 15:8 rows written; 23:16 second and third tries; 31:24 failures (each wraps) |
| `0x014` | HZ | clock 0's made frequency |
| `0x018` | TIME | 15:0 the last write, 1.28 us units; 31:16 the last `hold`, 20 ns cycles (both stop at the top) |
| `0x01C` | LAST | the last register word read from the PLL: after a failure, the one that did not agree |
| `0x020` | CTL | only with `MISTER_DE25_RATES_BENCH`: 7:0 row, 8 force it; 26:16 the phase of output `PH_OUT` in eighths of a VCO period plus 8, 31 use it |

RESULT: 0 none, 1 written and locked, 4 no lock, 5 the read-back differs, 6 the port did not answer (`PORT_OK` 1: this time; 0: until the next core load).

CTL moves the SDRAM clock's phase without a new build: today each phase of a sweep is one build.

## Main

Main is developed elsewhere; this is what it may rely on. **No change of Main is needed for a rate change.** The core takes
the rate from its own status bits or registers, as on the DE10. Main never writes this page. Linux and U-Boot need nothing.

| State | Main sees | Main does | Next |
|---|---|---|---|
| M0 loaded | `SHELL_CAPS` bit 9 is 0, or MAGIC or the version is unknown | never reads the page | - |
| M1 idle | bit 9 set, MAGIC, version 1, BUSY 0 | may show ROW, HZ, RESULT and COUNT in its debug output | M2, M4 |
| M2 option changed | nothing yet | sends `status` as on the DE10. Sends no `0x20` because of the option | M3 |
| M3 changing, for up to 1 s | BUSY 1; `ioctl_wait` may be up for some microseconds; a core with a reset resets as on the DE10 | keeps its transfers waiting. No transfer may time out in under 1 s | M1 (BUSY 0, FAIL 0, the frame count is the same), M4, M5, M7 |
| M4 changed | the core's frame-time count differs, perhaps twice within a few milliseconds | takes the new count after two equal readings, then sends one `0x20` if its video settings ask for it. The pixel page's BUSY may stay up to 65 ms | M1 |
| M5 failed | BUSY 0 (1 with `PARK_ONLY`), FAIL 1 | logs RESULT, ROW and LAST once. Does not retry. Reads the core's rate again | M1 (FAIL 0: a late lock), M2, M3 |
| M6 lock lost | STATUS bit 7 | logs it once for each core load | M1 |
| M7 stuck | BUSY 1 for over 1 s and FAIL 0. State 3 (PARK): the core never parked; state 2: the port is not granted or the write hangs; state 0: home has no lock | logs STATUS and ROW once. Does not retry, write the page or reset the core. Tells the user that the core must be loaded again | M1 if BUSY falls after all; else a new core load |

**The rate a core reports to Main** (Atari800's `STATUS3`): the core gives the row it **asks for**, its own `want` register, while `fail` is 0, and
`now` (home) while `fail` is 1. Not `now` alone: Main's `reboot_800()` clears the core's reset and reads the rate at once, but a change takes 3 us
to 1.1 ms (CALC). It would keep the old rate or home's for all tape timing: 0.92 % off after a change from PAL to NTSC, 0.13 % with home's.
Not a choice by `busy` either: `busy` rises some cycles after `want` changes.

- The reported code is the DE10's (`000` 59.92, `001` 59.94, `010` 60, `100` 49.86, `101` 50 Hz), as Main's table expects, never the row number:
  the core maps rows to codes in the same `case` that maps options to rows. Home is 60 Hz in the example, so `010`.
- Until a failure is known (up to about 65 ms, or longer while the port is busy) the reported rate is the one asked for. **Asked of Main:** read the
  rate again at the start of each tape job. Without that, only a change that failed gives wrong tape timing, until the next core reset.

## Sites and timing

| | Without the fabric memory | With it |
|---|---|---|
| home (`de25_pll_core`) | `IOPLL_X63_Y0_N91` | the same |
| away (`de25_pll_rate`) | `IOPLL_X106_Y2_N346` on `PLL_REFCLK` and `PLL_REFRST` | the same |
| `pll_up`, if home is cascaded | `IOPLL_X63_Y0_N84` | `IOPLL_X63_Y0_N0` |
| `pll_audio` | `IOPLL_X63_Y0_N0` | `IOPLL_X121_Y6_N846` |
| `pll_ddr` / `pll_pix` | `IOPLL_X1_Y3_N346` / `IOPLL_X106_Y53_N346` | the same |

- The away PLL runs from user mode, before the release. It needs no clock gate: the selectors point home until the switch moves
  them, and home has no edge before the release.
- Three outputs reach the fabric from `IOPLL_X106_Y2_N346` (FIT, Minimig). Three outputs **with** the reconfiguration port there,
  and four outputs or four selectors at all, are OPEN. **Atari800 needs four of each with the port**: if that does not fit, its extra three
  rates cannot be had through this block. That is the first probe build.
- `de25_rates.sdc` makes output k of home and output k of away exclusive, for the outputs the rows have. A further output of home
  that is used at every rate stays timed against both sets. A clock the core's SDC generates from one of them needs its own group.
- Apply every constraint of the core to both sets. Its names: `*|de25_pll_core_outclk<k>` and `*|de25_pll_rate_outclk<k>`.
- With a parking clock `de25_rates.sdc` makes the spare PLL's outputs asynchronous to every other clock, the core's own included. `de25_lw.sdc`
  does not: both PLLs are inside `emu`, one group. So every crossing between the video domain and the core needs a real synchroniser.
  A clock that the core's SDC creates must exist before this file is read, or that SDC adds the group itself.
- `home clk50`: the video domain is also timed at 50 MHz, in `CLK_50M`'s group. Read the hold slack of `clk_bf23` in the fit.
- `home other`, with a clock of the core as the parking clock: the video domain is also timed **on that clock**, as one domain with the core, and its
  crossings show false failures. The core's SDC then puts a generated clock on the selector's output for each input and makes both asynchronous
  to the core's clocks. Use `clk50` unless there is a reason.
- Read the hold slack between the clocks of each set: Minimig had 0.000 to 0.001 ns.
- The reconfiguration port has no timing model. The read-back is its proof.

## Cost

EST, none measured but the selector: a selector 3.0 to 3.2 ALMs (FIT, Minimig); two rates 60 to 80 in all; several rates with three
clocks 380 to 480 with counters and page, about 25 more for a fourth. No M20K, no DSP. Without the files and the macro: none.

## What a porter does

1. Write `de25/rate_rows`; run `python3 -I de25/tools/pll-rates.py`; commit the table.
2. In the qsf: `QIP_FILE de25/de25_rates.qip` after `de25.qip`; `IP_FILE` lines for `de25/ip/de25_pll_rate.ip` and
   `de25/ip/de25_clksel.ip`; the away site; with more than one row the macro `MISTER_DE25_RATES`.
3. Wrap `de25_rates` in `pll.sv` as above. Map the core's options to rows in one `case` with a safe default. Choose `LOCK_DROP` by the
   table above, and show `fail`.
4. Add `hold` and `parked` to the memory controllers. Use `now_hz` where a constant assumes the clock.
5. Port the SDC to both sets. Bench a change with traffic against a strict SDRAM model, with the core's real
   reset logic, and check that no reset reaches a running controller.
6. Find the SDRAM phase of every rate on a board. Home sits at another site, so its phase is a measurement of its own.
