# Owed: the mailbox, LW SECTOR and lw_gp fixes

The first simulation run is done; what has passed is no longer listed. Nothing here has been synthesised or run on a
board. Delete a line when its run has passed.

Set `LW_TB_IMAGE` and `DE25_TB_IMAGE` to the bench image if the host has no Icarus Verilog 12. Run from the
repository root.

## 1. Runs that ended early

Done on the merged branch (2026-12-24): arms O (both forms, with and without the crossing models), A, I, J and R12, seeds 1 to 3,
and `ocram_faults.sh`. In parts of one shape each (`LW_TB_SHAPES`, `LW_TB_XING`, `LW_TB_SEEDS`) none takes over an hour.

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

## 4. The five entries of tb/de25/de10_same.allow

Signed off by the owner on 2026-12-24 and now in the file: `hps_ocram_rx`, `ocram_blk_req`, `ocram_ring_rd`,
`hps_ocram_master`, `lw_sector`. `de10_same.sh` passes.

## 5. Requests for files of other groups

The documents and `all.sh` were done in the merge of 2026-12-24. Open:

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
