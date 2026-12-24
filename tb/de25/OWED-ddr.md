# Owed runs: the DDR ports (`ddr_ll`, `ddr_axi4`, `de25_ddram_split`)

Written without a simulator, Quartus or a board. Every fix and every bench case below was traced by hand only: **nothing
here has been compiled or run**, except where a line says so. Item numbers are the framework audit's of 2026-12-24.

Run from the repository root. The simulations need Icarus Verilog 12 or later, or docker and `DE25_TB_IMAGE`. On a shared
machine put each command behind its job limiter. No file the DE10 build reads is changed, so `tb/de25/de10_same.allow`
needs no entry and no sign-off for this group.

## A7 (C13): `ddr_ll` held BUSY high while it delivered a long read

**Change.** `c_waitrequest` rises only for a command: with neither RD nor WE it is 0 on an open port. With a command up it
is what it was, so nothing inside the port changes.

**Trace.** A 255-word read from lane 3 is 65 beats. Two bursts of 16 go out and `room` falls, so `rp_v` stays 1 and `rblk`
with it until 16 beats have been handed over. The first words come in that time: before, BUSY was 1 and the client lost them;
now RD is 0, so BUSY is 0. In the old text the bench's arm B sees BUSY with every such word.

**`ddr_axi4` does not have the fault** for a client with one operation up at a time. Its waitrequest without a command is
`cf_full | wf_full`. The read was taken with both 0, nothing is pushed after it, and both counts only fall. No change there.

| Command | Expected |
|---|---|
| `sh tb/de25/ddr_ll.sh T` | `ok` for 90 runs (5 builds, 6 arms, 3 seeds), then `PASS`. New: the 15 runs of arm B |
| `sh tb/de25/ddr_ll.sh F` | `ok` for each mutant. New: `busy-in-read`, red in 3 of 3 with "a read word came while BUSY" |
| `sh tb/de25/run_ddr.sh B` | 3 `PASS` lines, "130560 read words" in each log |
| `sh tb/de25/ddr_faults.sh axi-busy-in-read` | `ok`, red |
| `sh tb/de25/lp4b.sh L` and `sh tb/de25/top.sh vl100` | as before: `PASS` |

**Check in each core that sets `_LL`:** BUSY now depends on RD and WE in every state, so RD or WE made from BUSY without a
register is a combinational loop. And BUSY low with no command up is no promise that the next command is taken at once:
RD or WE must stay up until a clock with BUSY low, as on the DE10.
