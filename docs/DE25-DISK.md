<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
# The disk lane of the DE25: every `sd_*` slot over the OCRAM mailbox

`MISTER_OCRAM_DISK` carries the block requests of `hps_io` (reads and writes, up to 10 slots, up to 16 KB a request) over
the mailbox of [OCRAM_MAILBOX.md](OCRAM_MAILBOX.md) instead of the serial link. The core's text does not change, and
the link stays as the fallback. Without the macro nothing is built.

Status: **written and read through by hand. No simulation, no lint, no elaboration, no Quartus build and no board run
has been made.** Main has no support for it. What is owed, and the patch that connects it, is in
[tb/de25/OWED-disk.md](../tb/de25/OWED-disk.md). Times here are computed, areas estimated.

Why: a link word must be acknowledged on the DE25. If two stores and two reads cost what they cost on the other
HPS bridge, that is about 2.8 us a word, so 8 KB on an 8-bit core takes about 23 ms (4.3 ms measured on the DE10).

## The files

| file | clock | what it does |
|---|---|---|
| `sys/de25/de25_disk_hps.sv` | `clk_sys` | the module `hps_io` in this build: the stock one (now `hps_io_link`) and `de25_disk_sys` |
| `sys/de25/de25_disk_sys.sv` | `clk_sys` | picks a slot, holds its request, makes the strobes, samples a write's buffer |
| `sys/de25/de25_disk.sv` | both | in `sys_top_de25`: the ring half and all the crossings |
| `sys/de25/de25_disk_ring.sv` | mailbox | reads ring 4 on consumer port 1, writes the lane's EVT records |

The halves meet on `HPS_BUS`: to the core `[131:95]` = {bind, enable, code[2:0], d[31:0]}, from it `[218:132]` =
{BLKSZ, on, answer[31:0], ok, go, tag, wr, rd, slot, blk_cnt, lba, go}. These are the block slots' wires of the LW and
SECTOR tiers, so the lane cannot be built with those. A mix stops the build with a module name that says why.

## Macros

| macro | value | meaning |
|---|---|---|
| `MISTER_OCRAM_DISK` | defined or not | build the lane. Needs `MISTER_DE25`, `MISTER_LW`, `MISTER_OCRAM` |
| `MISTER_OCRAM_DISK_GAP` | 3 to 15, default 4 | clocks from one `sd_buff_wr` to the next. Address and data are steady one clock before and after it |
| `MISTER_OCRAM_DISK_WGAP` | 3 to 31, default 8 | clocks each write address stays. `sd_buff_din` may follow it by up to this less 2 |

Not with: `MISTER_OCRAM_SECTOR_SLOT`, `MISTER_OCRAM_MOUNT0/1_SLOT`, `MISTER_LW_SECTOR_SLOT`, `MISTER_OCRAM_DIAG`,
`MISTER_OCRAM_FIO_RING` 13 (it lies in ring 4's words), `MISTER_DISABLE_SPI_BLK` (a cut transfer ends over the link).

## Registers

| offset | word | bits used |
|---|---|---|
| `0x0C` | H_SECTOR | bit 3: Main asks for the lane |
| `0x1C`, `0x20` | H_IDX[3], H_IDX[4] | Main's tail of the EVT ring, its head of ring 4 |
| `0x88` | C_CAPS | bit 13: the lane is built. Bit 4: ring 4 exists |
| `0x8C` | C_STATE | bit 11, bit 12: the EVT ring, ring 4 stopped on a fault until the next hello |
| `0x9C`, `0xA0` | C_IDX[3], C_IDX[4] | the EVT ring's head, ring 4's tail |
| `0xA4` | C_BIND | bit 3: the lane has the slots |
| `0xC0` | C_RING[4] | `0x38341C00`: kind 7 (disk), 8,192 words at `0x7000` |

## Records

The first word is {kind[31:24], arg[23:16], length in words[15:0]}. `tag` is arg[3:0].

| ring | kind | arg | length | meaning |
|---|---|---|---|---|
| EVT | `0x2B` DREQ | tag | 2 | a request: the word `GET_SDSTAT` would return, then the LBA |
| EVT | `0x2C` DWSEG | {last, 0, tag} | 32 to 128 | the next words of a write, first byte in [7:0]. **Length 0 is legal: skip it** |
| 4 | `0x12` DSEG | {last, 0, tag} | 1 to 8,191 | the next words of a read's answer |
| 4 | `0x13` DSKIP | tag | 0 | no answer now: go on to the other slots |
| 4 | `0x14` DTAKE | tag | 0 | Main takes this write |

The fabric skips any other record on ring 4 by its length, and any with a tag that is not the open request's.
Example: `0x2B030002, 0x0000BE45, 0x00000022` is tag 3, slot 1, a read of 32 blocks of 256 bytes from LBA 0x22.

## What the fabric does

1. **Pick.** It looks at the slots in turn. A request must hold still for 64 clocks; then DREQ is posted.
2. **Wait.** `sd_ack` stays low. If the core changes or withdraws the request, the tag is spent: the old answer is
   skipped and the new request is posted. The LBA may therefore settle late, for writes as well.
3. **Skip.** After DSKIP the slot is left alone for up to 65,536 clocks (2 ms at 32 MHz), then asked again.
4. **Read.** `sd_ack` rises with the first DSEG. 32 clocks later the strobes start; 32 clocks after the last, it falls.
   Main sets the length: the answer ends with `last`. The address stops at its top, as in `hps_io`.
5. **Write.** `sd_ack` rises with DTAKE. The fabric counts `(count + 1) << (BLKSZ + 7)` bytes, at most 16,384.
   `sd_ack` falls only after Main's H_IDX[3] has passed the last DWSEG.
6. **Hold.** A slot just served is not looked at for 128 clocks, since a core may drop its request late.

**Cut transfers.** If the session ends in a transfer (Main died, RUN or the I/O view fell, a ring fault), `sd_ack` stays
up and `GET_SDSTAT` on the link shows that request and no other. The next block command finishes it. A read's
strobes that were already made are not repeated; a write is sent whole again. A mount on that slot also ends it, without
the write: old data must not reach a new image. On ring 4's fault a write in progress still finishes on the EVT ring.
The `clk_sys` half watches RUN and the view itself, so this holds if the mailbox's clock has died.

**Errors on the on-chip RAM.** A failed read or store is made again; the eighth failure in a row stops ring 4. A failed
head store of a request posts it again. A failed one of a write's last segment posts a DWSEG of length 0.

**The crossings.** One word at a time goes to `clk_sys`, and the next only after its answer; that round trip is longer than
the handshake needs. Two requests are at least 64 `clk_sys` apart. So no launch meets a busy crossing; the bench checks it.

## Times (computed)

Word time = the largest of (strobes x GAP clocks), (about 45 ns + 5.5 clocks) and one ring read. The ring read has not been
measured on this board; above the first figure (500 ns at 32 MHz, 8-bit) it sets the pace.

| | clock | lane | link here |
|---|---|---|---|
| 8 KB read, 8-bit, GAP 4 | 32 MHz | 1.02 ms | 23 ms |
| the same | 28 MHz | 1.17 ms | 23 ms |
| 16 KB read, 8-bit, GAP 3 | 14.3 MHz | 3.4 ms | 46 ms |
| 8 KB write, 8-bit, WGAP 8 | 32 MHz | 2.05 ms and Main's drains | 23 ms |

Main's time comes on top. The fabric reads H_IDX[3] at the poll period (41 us), so each wait for Main's tail adds up to that.

## Cost (estimated)

Plan with 700 ALMs (550 with 2 slots, 680 with 10), no M20K, DSP or PLL. The mailbox's first tier needed five times its
estimate. A core without `MISTER_OCRAM` pays the mailbox's floor as well.

## Moving a core

1. Add `MISTER_OCRAM_DISK` beside `MISTER_LW` and `MISTER_OCRAM` in the DE25 `.qsf`. Remove the block-slot macros above and any
   `lw_blk_mux` or `lw_save_mux`; `sd_*` goes straight to `hps_io`. Tie `sd_blk_cnt` where it is not used.
2. **WGAP:** count the clocks from `sd_buff_addr` to `sd_buff_din`; it must be at most WGAP - 2. A buffer on another clock
   or in SDRAM needs its own count. **GAP:** nothing in the core may need more clocks a strobe.
3. The write buffer must be final when `sd_wr` rises, as the link requires too.
4. Check that Main serves **every** slot of the core through its common block service. Where a handler calls the link
   itself (WOZ, IIgs, Mac, C64 GCR, N64 saves), or a write's length is not the formula above, Main must not bind yet.
5. First build without the lane, second with it. Then time `sd_rd` to the fall of `sd_ack` on both carriers.

Not carried: disks on `EXT_BUS` (ao486, PCXT, Minimig, Archie's hard disks), the AtariST's ACSI, sectors sent as downloads.
The PSX stays on the SECTOR and mount tiers.

## Main's side

Main sees one more transport under its present block service. What a block means stays where it is.

Rules:

1. **Bind only if** C_CAPS bits 13 and 4 are 1, C_RING[4] is `0x38341C00`, and every handler of this core uses the common service.
2. **To bind:** finish the link's block work, set H_SECTOR bit 3, and send no block command (`0x16`, `0x17`, `0x18`) until
   C_BIND bit 3 reads 1. The fabric binds only while the link is quiet. If it is not 1 within 10 ms, clear the bit, wait at
   least 1 ms, read C_BIND bit 3 = 0, do one normal `GET_SDSTAT` round, and try again later.
3. **Answer every DREQ** with DSEGs, DTAKE or DSKIP. An unanswered one blocks all the other slots. A handler that returns
   without data means DSKIP. After a read error send the link's filler data.
4. **Only the newest DREQ counts.** Look for a newer one before each DSEG. If it has another tag, leave the old answer where it
   is. If it has the same tag and the answer has begun, it is a repeat: ignore it.
5. Store the words, then a write barrier, then H_IDX[4] = head + length + 1 (modulo 2^16). Use aligned stores of 4, 8 or 16
   bytes: the mapping is Device memory. Room = 8,192 - ((head - C_IDX[4]) & 0xFFFF). Send the first 128 words
   at once, then segments of up to 512.
6. **Writes:** copy the words out, then store H_IDX[3]. That store releases the core, so make no file access before it for the
   last segment. The EVT ring holds 15 full segments. Check the total against the formula; if it differs, log and discard.
7. While bound, send no block command on the link.
8. **Unbind before** a mount, an eject, an identification, a core reset or a core load.
9. Always send an answer that has begun to its end while the lane is bound or unbinding.

| state | event | action | next |
|---|---|---|---|
| **S** link serves | rule 1 holds | rule 2 | S |
| S | C_BIND bit 3 = 1 | note the EVT tail; stop `GET_SDSTAT` | **I** |
| **I** idle | DREQ, read | decide the length, get the data | **R** |
| I | DREQ, write | DTAKE, expect the formula's length | **W** |
| I | DREQ, no answer possible | DSKIP; it comes again within about 65,536 clocks | I |
| **R** | data ready | DSEGs, `last` on the final one | I |
| R | a newer DREQ, another tag | stop; serve the newer one | R or W |
| **W** | DWSEG with the tag | append (length 0: skip) | W |
| W | DWSEG with `last` | store H_IDX[3], then hand the block to its handler | I |
| W | a newer DREQ | the core withdrew before the take: discard | R or W |
| R, W, I | mount, eject, reset, load wanted | clear H_SECTOR bit 3 | **U** |
| **U** unbinding | records | finish W, or the answer begun; begin nothing new; still drain the EVT ring | U |
| U | C_BIND bit 3 = 0 | one `GET_SDSTAT` round, serve what it shows, then the mount or reset | S |
| U | not 0 after 100 ms | log. End the session (RUN 0), serve the link's round, then go on | S |
| any | the hello's echo is gone, or C_STATE bit 11 or 12 is 1 | see below | S |

On the last row: with bit 12 alone, first finish W. Then discard a partial write, forget all tags, and serve `GET_SDSTAT`:
a cut request shows there. A write that Main took whole just before may be shown once more; it is the same data.

An older Main never sets the bit, so the link serves. A newer Main on an older core finds C_CAPS bit 13 at 0 and does the same.

## What changed against the first design

- One empty drive would have blocked all the others for good: DSKIP, and rule 3.
- A write whose LBA settles late was a known hole: DTAKE makes a write wait and cancel as a read does.
- The commit mark is gone. An unanswered link request would have held it up and the bind would never have happened.
- `hps_io` is wrapped, not edited inside, so the fallback is the stock text.
- The BIND records, C_CAPS bit 10 and the C_K words are not needed.
- GAP 2 is not offered: it leaves no clock of address and data on both sides of the strobe.
- A cut transfer counts as rest for the hello; otherwise a restarted Main would never get its echo.
