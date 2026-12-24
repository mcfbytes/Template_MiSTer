# Owed runs: the DDR ports (`ddr_ll`, `ddr_axi4`, `de25_ddram_split`)

Written without a simulator, Quartus or a board. Every fix and every bench case below was traced by hand only: **nothing
here has been compiled or run**, except where a line says so. Item numbers are the framework audit's of 2026-12-24.

Run from the repository root. The simulations need Icarus Verilog 12 or later, or docker and `DE25_TB_IMAGE`. On a shared
machine put each command behind its job limiter. No file the DE10 build reads is changed, so `tb/de25/de10_same.allow`
needs no entry and no sign-off for this group.

## First: arm H's directed pairs are new runs

In 152b982 a flag that the start-up reset sets (`op_hrst`) made `do_write` leave at once until the random traffic cleared
it. So the directed pairs of arms H1 and H4 only ever read, arms B and G as first written here would have failed on good
RTL with no write at all, and arm T's write figures would have hung. The flag is now cleared for each pair and each
operation of arm T.

- **H1 and H4 have never passed with their writes going out.** Read their first run as the first run of a new arm: a red
  one may be a fault in the bench, or a real one in 152b982. To tell which, run `DDR_TB_RTL=<152b982's ddr_axi4.sv>`:
  that needs this bench's hierarchical names removed first (the `hz` compare and `wmid` in `DEP_PORT`).
- Every pair now checks that the port took all its write beats; "client N wrote 0 of its M words" is a hollow bench. H
  also fails when no directed read met the hazard, B when no word came with a write in flight.
- `ddr_faults.sh` counts a mutant as red only with an ERROR line in its log, and only after the unmodified file passed
  the same arms ("not judged" otherwise).

| Command | Expected |
|---|---|
| `sh tb/de25/run_ddr.sh H1 H4` | 6 `PASS` lines; each log has "the pairs wrote N words of N" and a count of hazard clocks above 0 |
| `sh tb/de25/run_ddr.sh T` | 2 `PASS` lines, and the write figures in MB/s above 0 |

## A7 (C13): `ddr_ll` held BUSY high while it delivered a long read

**Change.** `c_waitrequest` rises only for a command: with neither RD nor WE it is 0 on an open port. With a command up it
is what it was, so nothing inside the port changes.

**Trace.** A 255-word read from lane 3 is 65 beats. Two bursts of 16 go out and `room` falls, so `rp_v` stays 1 and
`rblk` with it until 16 beats have been handed over. The first words come in that time: before, BUSY was 1 and the
client lost them; now RD is 0, so BUSY is 0. In the old text the bench's arm B sees BUSY with every such word.

**`ddr_axi4` does not have the fault** for a client with one operation up at a time. Its waitrequest without a command
is `cf_full | wf_full`. The read was taken with both 0, nothing is pushed after it, and both counts only fall. No change
there.

| Command | Expected |
|---|---|
| `sh tb/de25/ddr_ll.sh T` | 4 lines "MAXB N is refused", `ok` for 105 runs (5 builds, 7 arms, 3 seeds), then `PASS`. New: the 15 runs of arm B (and of W, below) |
| `sh tb/de25/ddr_ll.sh F` | `ok` for each mutant, after 12 runs of the unmodified files (a line only if one fails). New: `busy-in-read`, red in 3 of 3 with "a read word came while BUSY" |
| `sh tb/de25/run_ddr.sh B` | 3 `PASS` lines; each log has "130560 read words", more than 0 of them with a write in flight, and more than 60,000 words written |
| `sh tb/de25/ddr_faults.sh axi-busy-in-read` | `ok`, red |
| `sh tb/de25/lp4b.sh L` and `sh tb/de25/top.sh vl100` | as before: `PASS` |

**Check in each core that sets `_LL`:** BUSY now depends on RD and WE in every state, so RD or WE made from BUSY without a
register is a combinational loop. And BUSY low with no command up is no promise that the next command is taken at once:
RD or WE must stay up until a clock with BUSY low, as on the DE10.

## B5 (C25): `ddr_ll` could refuse a waiting write for good after 16 later reads

**Change.** No new AR leaves while the AW at its FIFO's head has let 12 reads pass (`ar_hold`, a register).

**It differs from the audit's text on purpose.** The audit counts reads *answered*. That does not stop it: at 11 answered,
8 one-line reads (16 when they cross a page) can be in flight, and the count still passes 15. So the reads *issued* are
counted. The register lets one more go: at most 13 pass, inside the window of 16. A small count model in Python (300 runs
for each of 6 cases) agreed: at most 13 with this rule, and a locked port in every run with the audit's.

**It cannot lock.** The hold is on only when more reads were issued than the write waits for, so all of those are already
on the bus and will be answered. The head AW then needs only AWREADY and a B, and no read takes part in either.

| Command | Expected |
|---|---|
| `sh tb/de25/ddr_ll.sh T` | the 15 runs of arm W are `ok` (AWREADY low for 2,000 clocks, 12 times a run) |
| `sh tb/de25/ddr_ll.sh F` | new: `no-read-hold` and `hold-on-answers`, each red with "words owed" or "TIMEOUT" |

**Owed in Quartus:** `ar_ok` has one more input, and `ar_i - awq` is a new path from `f_aw`'s entries to a register. The
SDC's data-delay bound covers it by pattern. Compile a core with `_LL` and `_FAST` and read `ddr_ll`'s worst paths at
200 and 266.67 MHz before and after: no new path of `ar_hold` may be the worst one.

**`MAXB` is 16 only now.** With a smaller one more than 16 ARs can be out ahead of a write, and the 5-bit window then
lets the write pass reads it must wait for. A Python search with `ddr_ll`'s rules (8 commands, a push only while `resv`
is at most 32 - `MAXB`, cuts at 4 KiB) gave 32, 23, 19, 17 and 16 ARs for `MAXB` 1, 2, 4, 8 and 16: only 16 fits. The
guard refuses the others. Every instance in the shell sets 16. The bench's build `e` had 4 and has 16 now, so its runs
are new ones.

## B11 (C28): `de25_ddram_split` hid the words owed at a core reset

**Change.** `rst` no longer clears the counters. Words owed are counted and passed on through a core reset, as the ports
deliver them. An open write burst runs out one beat a clock. Only after 4,096 clocks of `rst`
with no word and no command taken (a warm reboot, which resets the ports too) are the counters cleared.

Ignoring `rst` altogether, as the audit suggested, would have left two faults: a burst cut by the reset would have sent
the next write to the wrong port, and a warm reboot with words owed would have blocked the other port for good.

**Limit, now in the header:** the split cannot see a port's empty beats wait. With its write FIFO full a port ends the cut
burst later than the split's counter does, and would take the first beats of a new write as the old burst's. So RESET must
last until the ports have ended it. The ports drop writes in RESET anyway. How long the shell holds RESET was not checked.

**PSX checked** (at 1cb5370; the only port that connects `rst`, to RESET through two registers; N64 and Minimig tie it
to 0 and see no change until they connect it, request 6). Its savestate machine has no reset and waits for each word
(`LOAD_RESETSSCHECK`, `LOADMEMORY_READ`): a RESET in that time hid the word, and the machine would have waited for ever.
The GPU's machine resets and now sees the late words during RESET, as it does on the DE10 and at every reset from the
OSD, which never reached the split.

**A Python model** of the split and the bench's memories ran the bench's three new phases with 6 seeds: this text passes
all, the old text fails the first, `split-burst-stays-open` the second and `split-never-clears` the third. The Verilog
has not run.

**Phase C changed after that:** the memories' empty beats now wait at random, and RESET ends in the clock they are done.
A second Python model of this phase alone (200 seeds, writes only) ended with both memories right in every run, the
split done first in 37 to 40 of the 40 bursts; with `split-burst-stays-open` and `split-burst-ends-late` they were wrong
in every run.

| Command | Expected |
|---|---|
| `sh tb/de25/lp4b.sh D` | 3 seeds `ok`; each log has a line "resets: ... pulses with words owed, 40 bursts cut (at least 200 clocks waited), 4 warm reboots ..." (3 or 4) |
| `sh tb/de25/ddr_faults.sh split-reset-clears split-burst-stays-open split-burst-ends-late split-never-clears` | four `ok`, red |
| `sh tb/de25/lp4b.sh F` | `no-hold` and `burst-follows-address` still red |

On a board: PSX, 50 resets by the host (not the OSD's) in the first second after a start. Each must boot.

## C-1 (S2): the read hazard's compares

**Change.** The compares are over the write queue's four places, each with a page equality and two 7-bit ranges, in a
module of its own (`ddr_axi4_hz`). Before, a multiplexer turned the queue so that the oldest came first, and the compares
were 28 bits wide. `wq_e` keeps 8 bits a write, not 28 (80 registers fewer). No AXI burst crosses 4 KiB, so writes and
splits meet only inside one page.

**Checked by a Python script**: the window of places for every pair of pointers; the ranges for every start and length
with a page of 32 beats and page distances 0 to 2 (1.7 million cases); and 2 million random cases with the real page of
128.

| Command | Expected |
|---|---|
| `PATH=<oss-cad-suite>/bin:$PATH sh tb/de25/ddr_hz.sh` | the proof: `ok` for WR_OUT 1 to 4, four states that show it is not empty, 5 faults with a counterexample each, `PASS` |
| `sh tb/de25/run_ddr.sh` | all arms `PASS`; each now also compares `hz` with the old form at every clock a split is offered |
| `sh tb/de25/ddr_faults.sh axi-hz-never axi-hz-any-page axi-hz-short-end` | three `ok`, red |
| `sh tb/de25/top.sh` | as before (its X check lists `wq_e` by name, so the width may change) |

**Owed in Quartus:** one synthesis of a core before and after. The audit's estimate is 200 to 350 ALMs an instance with
`WR_OUT` 4, which is what the shell builds. With `WR_OUT` 1 the change could cost a little: 12 compares, not 3.

## C-2, first half (S3): reads carry one flag for "zeros"

**Change.** The read FIFO stores a flag beside each beat, set for a read outside the window or with `run` 0 and for a beat
with a bad RRESP. The client's side gives zeros for it. Before, 256 AND gates sat before the FIFO in each port and 256
more on the bus. The FIFO is 263 bits wide, not 262: still 7 M20K.

**Trace.** The flag travels in the beat's own entry, so it cannot meet another beat. `c_readdata` has one source, and the
flag is in it. The words, their count and their clock are the same.

| Command | Expected |
|---|---|
| `sh tb/de25/run_ddr.sh D1 D4 R1 E ER N X S` | all `PASS`: zeros outside the window, with `run` 0, for bad RRESP, and for a reset request |
| `sh tb/de25/ddr_faults.sh axi-zero-not-for-rresp axi-zero-not-for-window axi-zero-not-read` | three `ok`, red |

**Owed in Quartus:** the saving (120 to 130 ALMs a port by the audit's estimate) and that the zero gate, now on the
client's clock before `c_readdata`, is no worse than the lane multiplexer it follows.

## C-2, second half (S6): writes go straight into one RAM a lane

**Change.** Each client word is written into its own lane's RAM as it comes. The 288 registers that collected an entry and
the multiplexer behind them are gone from each port. An entry's first beat also writes the other lanes, with strobes 0,
so a lane no beat reaches keeps nothing from the entry's last use. `ddr_afifo` has a parameter `L` (lanes) and a port
`w_we` for this; its other users write all lanes with the push, as before. `ddr_ll`'s instance changes only by that port.

**Different on the bus, by intent:** a byte whose strobe is 0 now carries the client's data, not 0.

**Trace.** The entry at `wp` is written only while the FIFO is not full, and `wp` moves with the entry's last beat, so the
reader sees no part of an entry before all of it is written. "Full" cannot rise in the middle of an entry, as `wp` stands
still. A burst always ends with a push, so the next one starts on a clean entry; a reset clears `wmid`.

**A Python model** of the old and the new packing agreed on every entry of 30,000 random bursts, cut ones included, for
2 and 4 lanes, and told each of the three faults below apart. The Verilog has not run.

| Command | Expected |
|---|---|
| `sh tb/de25/run_ddr.sh` | all arms `PASS`, new arm G ("288 short writes over used FIFO entries", 5584 words written) among them |
| `sh tb/de25/ddr_faults.sh axi-lane-keeps-strobes axi-first-beat-always axi-empty-beat-writes` | three `ok`, red |
| `sh tb/de25/ddr_ll.sh T`, `sh tb/de25/lp4b.sh S L`, `sh tb/de25/top.sh`, `sh tb/de25/ascal_ddr.sh` | as before |

**Owed in Quartus:** the fit report's RAM summary must show each `f_wr` as 4 (vbuf: 2) simple dual-port M20K RAMs, 8 M20K
in all, with no lane in registers; then the saving (120 to 145 ALMs a writing port by the audit's estimate).

## Everything at once

After the single items: `sh tb/de25/all.sh full`, then `sh tb/de25/ddr_faults.sh` (14 faults) and `sh tb/de25/ddr_hz.sh`.
Then one build of NES or SNES (both `ddr_axi4` changes) and one of a core with `_LL`, and a DDR soak on a board.

## Requests to the owners of other files

1. `tb/de25/all.sh`: in `full`, add `one ddr_faults tb/de25/ddr_faults.sh`, and `one ddr_hz tb/de25/ddr_hz.sh` where
   yosys is on PATH (it exits 2 without). `ddr_ll.sh T` and `lp4b.sh D` in `quick` pick up the new arms by themselves.
2. `docs/DE25.md`, the splitter's bullet, add: "Connect `rst` to the shell's RESET, synchronised to `clk`. With 0, a
   warm reboot that loses words blocks the other port for good. A core reset does not cancel reads: every word owed
   still comes, so a master with no reset of its own does not hang."
3. `docs/DE25-DDR-LATENCY.md`: under "Design notes": "BUSY rises only for a command: with RD and WE low it is 0, also
   while a long read delivers. RD or WE made from BUSY without a register is a loop." and "A read waits when 12 reads
   have passed the oldest waiting write." In "Checks": arms B and W, fifteen faults in place of twelve.
4. `de25/CLAUDE.md`, the bench table: `tb/de25/ddr_faults.sh`, `tb/de25/ddr_hz.sh`, and arms B and G of `run_ddr.sh`.
5. `docs/DE25-PORTING-LESSONS.md`: `_LL` is usable again for a core that takes data only while BUSY is low, once these
   runs pass; until then not.
6. The N64 and Minimig ports: both tie the split's `rst` to 0. Connect RESET, through two registers on the split's
   `clk`, when they take this framework version.
7. A core or shell file that sets `ddr_ll`'s `MAXB`: 16 is the only value it takes now. No instance here has another.
