# The DE25-Nano measurement cores

Two small cores, built from this project as revisions of the Template, measure on a board what the big-core ports
need first and what no bench can give: the SDRAM's phase window and CAS latency at each core's frequency (PROBE 1),
and what a core sees on the F2SDRAM port through `ddr_axi4`'s ram1, beside the HPS OCRAM over fpga2hps (PROBE 2).
They answer items 1–3 of the scope's board unknowns (`de25-big-cores/SCOPE.md` §7), and give readings toward items 5
and 6 on the way. Neither changes a shell file: each is an `emu` with its own qip on the stock framework, its host
side the stock LW tiers.

**Nothing here has run on a board.** What follows is what the RTL does in the benches (`tb/probe/run.sh`); every
number a probe exists to measure is unmeasured until the board run.

## The revisions

| revision | `de25/core_mhz.<rev>` | measures |
|---|---|---|
| `Probe_SDRAM_DE25_062M5` | `62.5 62.5@4000ps 31.25 dps` | N64's SDRAM clock |
| `Probe_SDRAM_DE25_085M9` | `85.909091 85.909091@2910ps 42.954546 dps` | NES's (the NES port's known-good point: a control) |
| `Probe_SDRAM_DE25_101M6` | `101.6 101.6@2461ps 50.8 dps` | PSX's, at CL2 |
| `Probe_SDRAM_DE25_106M75`, `_107M5`, `_113M75`, `_114M55` | likewise | Saturn's candidates, with RASCAS_DELAY 2 (tRCD 17.46 ns at 114.55) |
| `Probe_F2S_DE25` | `125 62.5` | ram1 latency and throughput, OCRAM latency (`MISTER_OCRAM`, `MISTER_OCRAM_DIAG`) |

Build one with `de25/tools/build.sh <revision>`; the manifest lands beside the `.rbf` as for any core. All of them
live in `Template_DE25.qpf`, the Template's own revision last (the default). `probe/mkrev.sh` writes each `.qsf`
from `Template_DE25.qsf` (the core qip replaced, the probe's macros added after `MISTER_DE25_VIDEO`) and each
`de25/core_mhz.<rev>`; `probe/mkrev.sh --check` (bench arm R) fails if any differs from what it writes, so a change
to the Template's qsf reaches the probes by rerunning it. The layout is revisions, not a project per probe, because
a revision shares the Template's pins, baseline, IP and every build step unchanged; what that needed from the tools:

- `build.sh` takes the core PLL's frequencies from `de25/core_mhz.<rev>` when the revision has one, else
  `de25/core_mhz`, and gives `clock-ip.py` and `lint-a5.sh` the revision's own qips (`lint-a5.sh --rev R`).
- `make-ip.sh` takes a `dps` token in CORE_MHZ: `de25_pll_core` is made with `gui_en_dps_ports=true`, the IOPLL's
  dynamic phase-shift ports. Only the probe revisions use it; `gui_en_reconf` stays false, and no shared PLL changes.

Each probe's IOPLL sits at the Template's site (`IOPLL_X63_Y0_N91`, instance `emu|pll`), and the HPS IP is the
baseline's, so the HPS IO hash stays generation 1; the build's hash step shows it.

**The `dps` ports are compile-unverified.** The wrapper (`probe/sdram/probe_sdram_pll.sv`) names the IOPLL IP's
phase-shift ports `scanclk`, `phase_en`, `updn`, `cntsel[4:0]`, `num_phase_shifts[2:0]` and `phase_done`. If
`ip-deploy` names them otherwise, or refuses `gui_en_dps_ports` without `gui_en_reconf`, the first SDRAM compile
stops in elaboration. The fallback is fixed phases: drop `dps` from the CORE_MHZ line and `PROBE_SDRAM_DPS=1` from
the macros in `probe/mkrev.sh`, rerun it, and build one revision per phase (`F@Pps` in the second entry). Without
DPS the probe runs unchanged and page 0 shows DPS not built.

## Driving a probe from Linux

`tb/hps/de25_probe.c` is the host side; the comment at its top is its manual. It refuses while a MiSTer process
runs, and maps only the LW bridge and OCRAM's first 64 KiB. Build it with the DE25 Buildroot tree's
`aarch64-buildroot-linux-gnu-gcc -std=c11 -O2 -Wall -Wextra -Werror`. On the board, as root:

```sh
cp Probe_SDRAM_DE25_101M6.core.rbf /run/fpga/ && echo Probe_SDRAM_DE25_101M6.core.rbf > /sys/class/misc/de25-fpga-load/load
cat /sys/class/fpga_manager/fpga0/state          # operating
./de25_probe prep                                # release, core reset, window ENABLE, DDR RUN; page 0
./de25_probe status                              # V16's frequency, DDR_STAT, the scan-out STATUS
./de25_probe stop                                # before loading another .rbf
```

**The interface.** Commands go in as PAD stores, results come out as the EVT block's STATUS words, both stock tiers,
so a probe needs nothing the Template's qsf does not already build:

- j1..j5 (PAD opcodes `0x03`, `0x10`..`0x13`, LW `0x8_0C00`, `0x8_4000`..`0x8_4C00`) are the arguments; j0
  (opcode `0x02`, LW `0x8_0800`) is the control word `{0xA5, cmd, seq, page}`. A new `seq` starts a command
  256 probe cycles after the probe sees it, with the arguments sampled then. Command `0x00` does nothing, so a host
  selects a page with a `seq` of its own. Before a command the tool stores a selection, waits 1 ms, then the command
  with the next `seq`, so exactly one command starts whatever the control word held.
- Every 4096 probe cycles the probe publishes the selected page through `status_in`: STATUS[0] at LW `0x4_3008` is
  `{probe id, publish count, 0, page}` (id `0x51` PROBE 1, `0x52` PROBE 2), and STATUS[1..3] at `0x4_300C`..`0x4_3014`
  are the page's three words. A page is read after its publish count has moved once since it was selected. A
  command is done when page 0's `done_seq` (word 1, bits 31:24) equals its `seq`.
- By hand, with devmem (each line one 32-bit store or load at `0x2000_0000` + the offset):

```sh
devmem 0x20080C00 32 0x00000002                  # j1: CL2, the other timings their defaults
devmem 0x20084000 32 0x03FFFE00; devmem 0x20084400 32 1024     # j2 start, j3 length (bytes)
devmem 0x20084800 32 0; devmem 0x20084C00 32 0   # j4 patterns (0: all six), j5
devmem 0x20080800 32 0xA5000700                  # select page 0 with seq 7
devmem 0x20080800 32 0xA5010800                  # RUN with seq 8
devmem 0x2004300C                                # page 0 word 1: done_seq in bits 31:24 reads 0x08 when done
devmem 0x20080800 32 0xA5010801; devmem 0x2004300C   # page 1 (same cmd and seq: nothing starts): errors
```

**The picture.** Each probe also shows its pages as hex on HDMI, through ascal: 30 rows of
`PP WWWWWWWW WWWWWWWW WWWWWWWW` (the page number, then words 1..3), the host's selected page in yellow. PROBE 1
shows pages 0–29, or from ten below the selected page when that is 30 or more (the sweep table); PROBE 2 pages 0–29.

## PROBE 1: the SDRAM memtest (§7 item 3)

`probe/sdram/sdram_tester.sv` drives the two IS42VM16320G chips as MiSTer's 128 MB module (chip 1 on `addr[26]`,
`SDRAM_nCS` high) on the controller clock F; `SDRAM_CLK` is the PLL's second output, F at a phase, through
`de25_sdram_clk`. Every burst is ACTIVE, READ or WRITE, PRECHARGE (closed page), refresh every 7.8 µs served before
the next burst, both chips refreshed together. A run writes the region with one pattern and reads it back, for
each pattern in the mask: walking one, walking zero, address low, address high, LFSR, ~address low, checkerboard.
Errors are counted overall, per chip and per pattern (saturating at 65535), the failing DQ bits are ORed, and the
first four errors are kept with their word address, expected and read words.

**The capture is a cycle count, and the phase sweep moves the window to it.** Read word k is taken by the I/O input
register at controller edge L + CL + extra + k, L the edge that launched the READ. So one knob, `--extra` (default
1), says which edge captures; the SDRAM_CLK phase decides whether the data is valid at that edge. The answer the
board gives for each frequency is the pair (extra, phase window) that reads zero errors at the chosen CL.

**Commands.** `0x01` RUN; `0x03` SWEEP: N times a run, its error count into the table, then one phase-shift
operation of K steps; `0x02` STEP: N operations; `0x04` ZERO the position counter (the phase does not move). One
phase step is 1/8 of the IOPLL's VCO period; the VCO is in the fit report's PLL summary (`lint-a5.sh --fit`
prints each PLL's outputs). Each operation is `phase_en` high until `phase_done` falls, then the wait for its rise,
both bounded; a timeout is counted (page 3), never waited out. The counter chosen is `--cnt` (default 1, the
SDRAM_CLK output's C1).

| word | bits |
|---|---|
| j1 | CL[3:0] (3), tRCD[7:4] (3), tRP[11:8] (3), tRAS[15:12] (6), tWR[19:16] (2), extra+1[23:20] (0: extra 1), tRFC[27:24] (10), BL[30:28] (1→1, 2→2, 3→4, else 8), EMRS[31] (all in clk cycles; 0 = the default in brackets) |
| j2, j3 | the region: start and length in bytes (0 length: to the end of the 128 MB), whole bursts |
| j4 | pattern mask [6:0] (0: bits 0–5), passes [15:8] (0: one), EMRS value [28:16] (BA 2: the partial-array and drive-strength word) |
| j5 | seed [15:0], N [23:16], cntsel [28:24], up [29], steps per operation − 1 [31:30] |

| page | words 1, 2, 3 |
|---|---|
| 0 | `{done_seq, cmd, 0, DPS built, busy, DPS busy, run busy, locked, 00, runs}`, `{phase position (signed), clock tag (10 kHz)}`, F's cycles per 2^20 CLOCK1_50 cycles (F = word × 50 / 2^20 MHz if V16 is 50) |
| 1 | errors, chip 0's, chip 1's |
| 2 | `{pattern now, failing DQ mask}`, words written, words read |
| 3 | refreshes, run cycles, `{DPS timeouts[31:24], phase_done seen low[16], DPS operations[15:0]}` |
| 4, 5 | per-pattern errors (16 bits each, walk1 first); page 5 words 2, 3: the run's j1 and j4 |
| 6–9 | first errors 0–3: `{pattern[63:61], chip..address[57:32] (word address), expected[31:16], read[15:0]}` (page 6 word 3: how many) |
| 10 | `{phase position at the sweep's start[31:16], points left[15:8], points done[7:0]}`, the region's first word, its length in words |
| 16–37 | the sweep table, six 16-bit error counts a page |

**The recipe for one frequency**, e.g. PSX at CL2:

```sh
./de25_probe sdram zero
./de25_probe sdram sweep --cl 2 --pat 0x10 --len 0x100000 --points 128 --nshift 2   # 256 steps up, LFSR on 1 MiB
./de25_probe sdram step 128 --down --nshift 2                                         # back to the start
./de25_probe sdram step 40 --nshift 1                                                 # the middle of the window
./de25_probe sdram run --cl 2                                                         # every pattern, all 128 MB
```

A clean window is a run of zero-error points; a window that is empty at every point at extra 1 is retried at
`--extra 0` and `--extra 2`. Saturn's revisions are run with `--rcd 2` (RASCAS_DELAY 2): its tRCD of 17.46 ns at
114.55 MHz is the question, and a chip that needs more reads errors on the address patterns first.

## PROBE 2: F2SDRAM ram1 and the OCRAM (§7 items 1 and 2)

`probe/f2s/f2s_engine.sv` is a core's DDRAM master on `DDRAM_CLK` = 125 MHz, measuring in its own cycles (8 ns)
what a core sees on ram1. **Every address is inside the 16 MiB at core `0x3000_0000`** (CPU `0xB000_0000`, the
Buildroot layout's core_hi region): the engine ORs a 21-bit word offset into that base, whatever the arguments, and
bursts are aligned to their power-of-two length, so none crosses 4 KiB. It never addresses BL31's or the
kernel's memory.

| mode (`f2s`) | does | reports |
|---|---|---|
| `rdlat` | one read of `--bc` words at a time, `--gap` idle cycles between | first-word latency (from the accepted command to the edge that takes the word): min, max, mean, 64-bin histogram (bin = cycles >> `--shift`); last-word max and mean |
| `wrtp` | N write bursts back to back, each beat presented as soon as the last was taken; then one read of the last word written | cycles to accept every beat (the offered rate), cycles until that read returns (every earlier write has its B by ddr_axi4's order rule: the completed rate), the word checked |
| `rdtp` | N read bursts, each command as soon as the last was taken | cycles from the first command to the last word: the sustained read rate |
| `raw` | N times a one-word write, then a one-word read of it presented the next cycle | the read's latency (histogrammed) and its word checked: the read-after-write wait |

All modes also give the command wait (cycles a command or beat waits for `waitrequest`): its sum and maximum.

**The conditions** come from the scan-out block, so one bitstream measures all three; HDMI is always 1080p60 here
(`pll_pix` is fixed), so ascal always scans out at 1080p:

- `de25_probe scanout tiny`: the framebuffer at 1×1, stride 256: ascal reads almost nothing (the idle case).
- `de25_probe scanout off`: the core's 320×240 picture through ascal's buffer, scaled to 1080p (a core's normal load).
- `de25_probe scanout fb1080`: the framebuffer at 1920×1080, stride 7680, at `0xA000_1000`: ascal reads about
  500 MB/s, the heavy case. ascal has priority over ram1 in `ddr_axi4`.

**Scaler underflow** has no flag of its own (ascal has no underrun output; STATUS bit 0 never sets). What the shell
observes is the scan-out STATUS's sticky read error (bit 1), `DDR_STAT`'s read error (bit 16) and out-of-window
count, and the frame count's rate: `de25_probe status` prints all of them and V16's frequency. A starved
scan-out shows on HDMI as tearing or repeated lines, which only the operator sees.

**The recipe** (each line under each condition):

```sh
./de25_probe f2s rdlat --bc 1 --n 65536 --region 24 --random
./de25_probe f2s rdlat --bc 8 --n 65536 --region 24 --random --shift 1
./de25_probe f2s rdlat --bc 16 --n 65536 --region 24 --random --shift 1
./de25_probe f2s wrtp --bc 1 --n 65536          # N64's question: single-word writes under WR_OUT 4
./de25_probe f2s rdtp --bc 16 --n 65536
./de25_probe f2s raw --n 65536 --region 24 --random
./de25_probe status                              # after each heavy run: read errors, frame rate
```

| page | words 1, 2, 3 |
|---|---|
| 0 | `{done_seq, cmd, 00, running, 0, engine busy, locked, 00, runs}`, clock tag 12500, clk cycles per 2^20 CLOCK1_50 cycles |
| 1 | count, first-word latency sum, last-word latency sum |
| 2 | `{max, min}` first-word, `{last-word max, command wait max}`, command wait sum |
| 3 | t_acc, t_done, words |
| 4, 5, 6 | mismatches, first one's offset, expected; read word, j1, j2; j3, j4, j5 |
| 16–26 | the histogram, six 16-bit bins a page |

**The OCRAM beside it.** The revision builds the OCRAM floor with `MISTER_OCRAM_DIAG`, so the mailbox master's own
traffic is the measurement, with no probe-only RTL: in a session it polls the control page and writes EVT records,
single-beat 32-bit AXI3 transactions through `de25_f2h_ocram` to OCRAM at `0x0`..`0xEFFF` (the master's 16-bit
offset cannot reach BL31's `0x7EFF0`..`0x7EFFF`). Its MARK records carry the read and write latency in `clk_ddr`
cycles (10 ns) from the address handshake to the R or B handshake: min, max, sums and 16-bin histograms (bin edges
0, 8, …, 64, 128, …, 65536). `de25_probe ocram --seconds 30` runs one session (the RUN edge, the hello and its echo,
the EVT ring drained, the stop proof) and prints the last MARK. Run it under each scan-out condition beside the
ram1 numbers. The comparison it settles: whether OCRAM's read latency is meaningfully lower, or its spread narrower,
than ram1's single-word reads, for a core-side cache. The two are measured from different points (ram1 from the
core's accepted command, so it includes `ddr_axi4`'s two clock crossings; OCRAM from the AXI address handshake), so
a fair comparison adds the OCRAM path's crossing, a few `clk_ddr` cycles, to its figure; a core using OCRAM as a
cache would pay that too. `de25_probe stop` (RUN 0 and the stop proof, then DDR RUN 0 and `ddr_idle`) comes before
loading anything else.

## The benches

`tb/probe/run.sh` (Icarus 12; it moves into `de25-tb-iv:local` when the host has none), one line per case:

- **R** `probe/mkrev.sh --check`.
- **U** `probe_dps` against a phase-shift model, normal, with `phase_done` stuck high and stuck low (four timeouts
  counted, none waited out); `probe_io`: a wrong key starts nothing, one start per seq, an argument stored inside
  the settle window is taken.
- **S** `sdram_tester` against two `tb/probe/sdram_model.sv` chips (CL and BL from the mode register, tRCD, tRP,
  tRAS, tWR, tRFC and the refresh gap checked, read data valid from tAC to tOH): clean at BL8 CL3, CL2 BL1, BL4, and
  the capture a cycle early and late, each of which must read errors. Then the model's faults, each of which must
  read as errors: a stuck DQ bit (named in the DQ mask), an aliased column bit (the address pattern catches it), a
  chip slower than the tester's tRCD.
- **F** `f2s_engine` on ram1 of the real `ddr_axi4.sv` with the shell's parameters, against an AXI slave LAT cycles
  late that fails any address outside the probe's 16 MiB: the latency at burst 1 and 8, throughput both ways,
  read-after-write, random addresses over 16 MiB, a region argument past the clamp, and a vbuf client reading back to
  back (the mean latency must rise); a slave that corrupts reads must give mismatches.
- **T** each probe inside `de25_top` against `hps_subsys_bfm`, driven over the LW bridge as `de25_probe` drives the
  board: PROBE 1 with two model chips on the pins (RUN at CL2 with every pattern over both chips, a capture fault,
  SWEEP, STEP), PROBE 2 against the no-video stand-in, then as its revision builds it (video, OCRAM, DIAG) through
  `ddr_axi4` to the BFM's F2SDRAM slave with every probe address checked at the port (needs `tb/de25/top.sh`'s
  generated video files, else DID NOT RUN).

With the bench slave 30 `clk_ddr` cycles late (300 ns), ram1's first word arrives 52–56 cycles of 125 MHz after the
command is accepted (416–448 ns): the fabric's own share, the two crossings and `ddr_axi4`'s pipeline, is about
120–150 ns on top of whatever the HPS's DDR answers in. That share is a bench figure; the board gives the total.
