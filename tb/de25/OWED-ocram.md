# Owed: the mailbox, LW SECTOR and lw_gp fixes

The first simulation run is done; what has passed is no longer listed. Nothing here has been synthesised or run on a
board. Delete a line when its run has passed.

Set `LW_TB_IMAGE` and `DE25_TB_IMAGE` to the bench image if the host has no Icarus Verilog 12. Run from the
repository root.

## 1. Runs that ended early

Arms O, J, A, I and R12 need more than 50 minutes in one piece. Seed 1 has passed: O, J, A and I without the
crossing models, R12, and O's sec33 with them under seed 2. `LW_TB_SHAPES` and `LW_TB_XING` select a part; `LW_TB_OUT`
gives each part its own directory. The seeds run side by side: allow three cores. Expected: `PASSED` and 0 failures,
and for arm J also `0 mismatches` in every shape. The minutes are for one seed on a busy PC, the `cdc` ones estimated.

| Arm | `LW_TB_XING` | `LW_TB_SHAPES` | Minutes |
|---|---|---|---|
| O | plain, then cdc | `diag osd33 osd20 sec33 sec20 fio33 fio20` | 17, 24 |
| O | plain, then cdc | `mnt33 mnt20 mntlw33` | 22, 31 |
| O, `LW_TB_OCRAM_DEFS=-DMISTER_DE25` | the same four parts | | the same |
| A | plain, then cdc | `lane33 lane20 lanens33` | 30, 39 |
| I | plain, then cdc | `evt33 evt20 evtns33` | 26, 37 |
| J | (not used) | `diag osd33 osd20 sec33 sec20 fio33 fio20 uio33 uio20 uion33 yosd` | 26 |
| J | (not used) | `mnt33 mnt20 ymnt` | 22 |
| J | (not used) | `lean33` | 22 |
| J | (not used) | `lane33 lane20` | 28 |
| J | (not used) | `evt33 evt20 yevt` | 38 |
| R12 | (not used) | (not used; one seed at a time, `LW_TB_SEEDS=1`, then 2, 3) | 40 |

Example: `LW_TB_OUT=tb/out/O1 LW_TB_XING=plain LW_TB_SHAPES="mnt33 mnt20 mntlw33" LW_TB_ARMS=O sh tb/run.sh`

`sh tb/de25/de10_same.sh` fails until section 4 is decided, on `sys/hps_ocram_rx.sv` and `sys/ocram_blk_req.sv` alone.

## 3. Synthesis and board

- **lw_gp's queue:** synthesise the DE25 Template before and after "the GPO queue in an MLAB". Expected: `mem` in the
  RAM summary as MLAB, 16 x 32, no "uninferred RAM" message, no message that its initial 0 is ignored, and about
  150 ALMs less (ESTIMATE, never measured).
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
sys/hps_ocram_rx.sv|MISTER_OCRAM|C12|7691d53|NEEDS THE OWNER'S SIGN-OFF|a word popped in the cycle its frame turns to a fill is answered, and a reset in the cycle the frame's last word ends starts no fill; normal path unchanged, both need a consumer reset or a cut in that cycle; bench: ocram_tb S18, sfeed_tb's reset sweeps
sys/ocram_blk_req.sv|MISTER_OCRAM|C15|e04730c, 869d1f7|NEEDS THE OWNER'S SIGN-OFF|a held request whose LBA, block count or direction has differed from the record last launched is sent again, also if it came back; normal path unchanged, a request that does not move crosses once, in the same cycle; bench: ocram_tb S19, M8 and M10
sys/ocram_ring_rd.sv|MISTER_OCRAM|C15|e04730c, 7c319cf|NEEDS THE OWNER'S SIGN-OFF|a mount record that lands while its WRITE's head crosses counts as landing at the refusal, and a WRITE is published with the LBA and block count its head was launched with; normal path unchanged, the same record in the same cycle; bench: ocram_tb M8 and M9
sys/hps_ocram_master.sv|MISTER_OCRAM|C15|e04730c|NEEDS THE OWNER'S SIGN-OFF|the disc REQUEST's LBA is taken at the record's start, not at its payload store; normal path unchanged, the same word unless a new record lands between the two; bench: ocram_tb S19
sys/lw_sector.sv|MISTER_LW_SECTOR_SLOT|C30|a16dcfc|NEEDS THE OWNER'S SIGN-OFF|a reset in the cycle the frame's last word ends starts no fill, and a BEGIN or WACK popped as a fill begins is rejected; normal path unchanged, both need a consumer reset or a cut in that cycle; bench: lw_tb sec_end_cases, sfeed_tb's last-word sweep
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
