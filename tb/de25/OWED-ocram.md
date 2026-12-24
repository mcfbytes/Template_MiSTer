# Owed: the mailbox, LW SECTOR and lw_gp fixes

Nothing here has been simulated, synthesised or run on a board. The fixes and benches were traced by hand; only
host-side checks ran (`tb/de25/static.sh`, `tb/de25/manifest.sh`, `tb/de25/powerup.sh`,
`tb/de25/ocram_faults.sh --list-only`, `tb/golden/freeze.sh`). Delete a line when its run has passed.

Set `LW_TB_IMAGE` and `DE25_TB_IMAGE` to the bench image if the host has no Icarus Verilog 12. Run from the
repository root.

## 1. The fixes' own runs, in this order

| Command | Expected |
|---|---|
| `LW_TB_ARMS="C" sh tb/run.sh` | `arm C: PASSED`. New: the reset at every phase of a word and of the last word, at GAP 2 and 5, wide and byte; every entry answered once; twin mismatches 0 |
| `LW_TB_ARMS="O" sh tb/run.sh` | `arm O: PASSED`. New: S18, S19 (sec, mnt shapes), M8, M9, M10 (mnt shapes). M9 must reach a WRITE accepted with another LBA in the record, S19 a frame refused and asked for again |
| `LW_TB_OCRAM_DEFS=-DMISTER_DE25 LW_TB_ARMS="O" sh tb/run.sh` | `arm O: PASSED`. New: case 33 (lock loss). GPO now falls to 0 with each HPS reset in this build |
| `LW_TB_ARMS="J" sh tb/run.sh` | `arm J: PASSED`, `0 mismatches` in every shape: with held requests the pair is unchanged cycle for cycle. S18, S19, M8, M9 and M10 do not run here |
| `LW_TB_ARMS="0 1 G L" sh tb/run.sh` | each `PASSED`. New: "the primary's reset at every phase of ..." |
| `sh tb/de25/ocram_faults.sh` | `PASS ocram_faults: 21 mutants, each caught` |
| `sh tb/de25/run.sh V C Q P` | each arm `PASSED`. New: P2d in arm C; in arm Q RUN in the words, a store in the cycle after rst, `lw_hrst` at a full queue |
| `sh tb/de25/run.sh F` | `arm F: PASSED (49 mutants, each caught ...)` |

If S18 fails only at a phase late in the word, look first at the bench's wait for `u_osd.s_v`: phase 0 is meant to be
the cycle the feeder pops the word. If M9 or S19 fails only its last check (the sweep did not reach the case), widen
the phase range before suspecting the RTL. If arm O ends in `FAILED: timeout`, raise the bench's limit (300 ms in the
mount shapes): M9 and M10 add an estimated 5 to 10 ms.

## 2. Regressions

| Command | Expected |
|---|---|
| `LW_TB_ARMS="N E V I A LE U Y D WD W R12 R33 R100 R150" sh tb/run.sh` | each `PASSED`; arm V also lints the new registers |
| `sh tb/offstate.sh` | passes: the stock DE10 text is unchanged |
| `sh tb/de25/parity.sh`, `sh tb/de25/top.sh` | pass |
| `sh tb/de25/de10_same.sh` | fails until section 4 is decided, on `sys/hps_ocram_rx.sv` and `sys/ocram_blk_req.sv` alone |

## 3. Synthesis and board

- **lw_gp's queue:** synthesise the DE25 Template before and after "the GPO queue in an MLAB". Expected: `mem` in the
  RAM summary as MLAB, 16 x 32, no "uninferred RAM" message, and about 150 ALMs less (ESTIMATE, never measured).
- **ocram_blk_req:** the records it keeps cost an estimated 25-35 ALMs for each built block slot. Measure it on both
  boards, with the 49 bits `ocram_ring_rd` keeps for a mount WRITE (mount builds only); check the `clk_sys` slack of `moved` (a 39-bit compare).
- **Board, lock loss:** end the DDR clock's lock with a session up, if the build has a way to. C_HELLO must read
  `0x51540000` once the lock is back. After a warm reboot the page must not be written.
- **Board, stop with `clk_sys` stopped:** store 17 or more GPO words with the core clock stopped, the last with bit 28
  at 0. GPO must read back with bit 28 at 0 and C_HELLO must become `0x51540000`.
- **Board, a CD core:** 200 core resets under disc load; the disc and the OSD must still work after each.

## 4. Proposed entries for tb/de25/de10_same.allow -- needs the owner's sign-off

Not added to the file. The first two are what `de10_same.sh` needs; the other three files already have entries, and
theirs are for the record. Each is the same text on both boards.

```
sys/hps_ocram_rx.sv|MISTER_OCRAM|C12|7691d53|NEEDS THE OWNER'S SIGN-OFF|a word popped in the cycle its frame turns to a fill is answered, and a reset in the cycle the frame's last word ends starts no fill; normal path unchanged, both need a consumer reset or a cut in that cycle; bench: ocram_tb S18, sfeed_tb's reset sweeps, written, not yet run
sys/ocram_blk_req.sv|MISTER_OCRAM|C15|e04730c, 869d1f7|NEEDS THE OWNER'S SIGN-OFF|a held request whose LBA, block count or direction has differed from the record last launched is sent again, also if it came back; normal path unchanged, a request that does not move crosses once, in the same cycle; bench: ocram_tb S19, M8 and M10, written, not yet run
sys/ocram_ring_rd.sv|MISTER_OCRAM|C15|e04730c, 7c319cf|NEEDS THE OWNER'S SIGN-OFF|a mount record that lands while its WRITE's head crosses counts as landing at the refusal, and a WRITE is published with the LBA and block count its head was launched with; normal path unchanged, the same record in the same cycle; bench: ocram_tb M8 and M9, written, not yet run
sys/hps_ocram_master.sv|MISTER_OCRAM|C15|e04730c|NEEDS THE OWNER'S SIGN-OFF|the disc REQUEST's LBA is taken at the record's start, not at its payload store; normal path unchanged, the same word unless a new record lands between the two; bench: ocram_tb S19, written, not yet run
sys/lw_sector.sv|MISTER_LW_SECTOR_SLOT|C30|a16dcfc|NEEDS THE OWNER'S SIGN-OFF|a reset in the cycle the frame's last word ends starts no fill, and a BEGIN or WACK popped as a fill begins is rejected; normal path unchanged, both need a consumer reset or a cut in that cycle; bench: lw_tb sec_end_cases, sfeed_tb's last-word sweep, written, not yet run
```

The commit names are this branch's; correct them after a rebase or merge.

## 5. Requests for files of other groups

- `docs/DE25-PORTING-LESSONS.md`, the porting checklist: "**Hold a block request still.** `sd_lba`, `sd_blk_cnt` and
  the direction must not change from the rise of `sd_rd` or `sd_wr` to `sd_ack`. The mailbox asks again if they do, at
  the cost of a refused frame; SPI may serve either value."
- `docs/DE25.md`, the GPO queue: a dropped store with bit 28 at 0 still clears bit 28 of GPO (the mailbox's RUN).
- `tb/de25/all.sh`: `ocram_faults.sh --list-only` in `quick`, `ocram_faults.sh` in `full`.
- `tb/run.sh`, arm J's header: the frozen `lw_sector` has freeze.sh's ENDFIX.
- `sys/de25/de25_map.vh`: a name for GPO bit 28, now `RUN_B` in `lw_gp.sv`.
- Main: before it sets a mount slot's H_SECTOR bit again, wait for C_IDX[0] = H_IDX[0]; accept a second REQUEST for one
  slot, the last one valid.

## 6. Known limits, not fixed

- RUN cleared by the host while the DDR clock's lock is lost gets no terminal store: it cannot be told from an HPS
  reset, after which the page must not be written.
- A mount request whose block count moves in the few cycles in which its frame or WRITE is accepted: a read can leave
  the feeder waiting for words, and a WRITE is published whole but with the count its head was launched with. The
  core's rule in `docs/OCRAM_MAILBOX.md` forbids it. The Template ties the count to 0.
- A one-cycle move of a held request costs a second REQUEST for the same LBA, and so perhaps one skipped frame.
  Sending the record only while the request still differs (mutant `move_back_ignored`) would avoid it, but then a
  frame refused in that cycle is never asked for again.
- A mount frame queued for such a second REQUEST can answer a later read of the same LBA if it is still in ring 0
  then. It needs a core that breaks the hold rule, writes that block and reads it back before the frame is walked.
- S18 does not reach the same lost answer behind a cut (the bind or the enable falling); it is the same branch of the
  same case statement.
