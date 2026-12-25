# The LW bridge framework

An optional extension of `sys/` that gives the HPS a second, memory-mapped path into the core, beside the GPO/GPI ("SPI") link that `hps_io` decodes. It lives on the Cyclone V **HPS-to-FPGA lightweight bridge** (`lwhps2fpga`, physical `0xFF200000`, 2 MB). The HPS stores pads, OSD pixels and disk blocks as plain 32-bit writes, and reads the core's status back-channel and block requests as registers. Interrupt lines tell it when to look. An optional frame lane carries whole link transactions, and their replies, over the same bridge.

- **The core sees nothing new.** Pads land in the same `hps_io` registers (`joystick_0`, ...), blocks arrive as the same `sd_ack`/`sd_buff_wr`/`sd_buff_dout` strobes, and the status back-channel is the stock `status_in`/`status_set` handshake.

## Adopting it in a core

1. **The defines.** In the core's `.qsf` (in `Template.qsf` the lines are already there, commented out): the floor, then each tier the core wants. Every tier is opt-in, and a tier macro without `MISTER_LW` stops the build with an error naming `lw_tier_needs_MISTER_LW`.

### Macros

| macro | default | effect |
|---|---|---|
| `MISTER_LW` | off | the floor: the bridge, the window, its directory, the host enable and GPI bits 25, 24 and 22 |
| `MISTER_LW_PAD` | absent | with `MISTER_LW`: the PAD block (`lw_pad.sv`) and `hps_io`'s LW write arm |
| `MISTER_LW_SAVE_STAT` | absent | PROVISIONAL. With `MISTER_LW`: the word SAVE_STAT, "the core's save memory has changed", and `hps_io`'s input `save_idle` ("The shell page") |
| `MISTER_WIDE_MOUNT` | absent | PROVISIONAL. With `MISTER_LW`: `hps_io` decodes the mount of block slots 7 to 9, and the shell page says so ("The shell page") |
| `MISTER_LW_EVT` | absent | with `MISTER_LW`: the EVT block (`lw_evt.sv`): `hps_io`'s status, block-request, info and upload flags as causes, `hps_io`'s exports and its line |
| `MISTER_LW_OSD` | absent | with `MISTER_LW`: the OSDBUF block (`lw_osd.sv`) and a write port into each `osd`'s `osd_buffer` |
| `MISTER_LW_SECTOR_SLOT` | absent | the `hps_io` slot the SECTOR block feeds, 0-15; its presence builds the block |
| `MISTER_LW_SECTOR_FRAME` | 128 | 32-bit words per primary frame, 1-4096 (128 = one 512-byte block) |
| `MISTER_LW_SECTOR_GAP` | 2 | `clk_sys` cycles between write strobes, and from the ack to the first, 2-15 |
| `MISTER_LW_BLKSZ` | 2 | the core's `hps_io` `BLKSZ`, reported in the GET_SDSTAT words; a value other than `hps_io`'s stops the build at `lw_blksz_differs_from_hps_io` |
| `MISTER_LW_SAVE0_SLOT`, `_WSRC`, `_EXTENT` | absent | save slot 0 (slot index 1): `hps_io` slot (0-15), DDR image base, image bytes |
| `MISTER_LW_SAVE0_FRAME` | 256 | its 32-bit words per frame, 1-510 (the FIFO's entries - 2; 256 = one 1 KB block) |
| `MISTER_LW_SAVE0_LBA_BITS` | 32 | its LBA bits kept, crossed and compared, 1-32 |
| `MISTER_LW_SAVE1_SLOT`, `_WSRC`, `_EXTENT`, `_FRAME`, `_LBA_BITS` | absent, 256, 32 | save slot 1 (slot index 2), likewise |
| `MISTER_LW_LANE` | absent | with `MISTER_LW`: builds the frame lane (LANE block) and its link front, `lw_link` |
| `MISTER_LW_WORDS` | absent | PROVISIONAL. With `MISTER_LW`: the WORDS block (`lw_words.sv`) with this many roles, 1-15, and the core's `LW_WORDS_*` ports |
| `MISTER_LW_KBM_CODES` | 0 | PROVISIONAL. The key store's code set in PAD K9 bits 2:1: 0 PS/2, 1 the core's own (Minimig: Amiga keycodes); bit 3 is `MISTER_DISABLE_SPI_KBM`'s flag (the link's key, mouse and trigger arms not built) |

A save slot is declared by its `_SLOT` macro, needs its `_WSRC` and needs `MISTER_LW_SECTOR_SLOT` too. **An unservable geometry stops the build** (in synthesis too), naming the undefined module `lw_sector_unservable_geometry`: a primary frame outside 1-4096 words, a save slot's outside 1-510, an LBA width outside 1-32, a gap outside 2-15, an `hps_io` slot above 15, two slots on one `hps_io` slot, or a save slot without an image base. Frames are one fixed length per slot; a slot whose requests vary in length or use `sd_blk_cnt` stays on SPI by not being declared.

### Tiers and their cost

A core pays only for what its `.qsf` names. Every figure is **ESTIMATED**: registers counted from the RTL, ALMs by analogy with a fit of an earlier revision. None of this revision has been fitted.

| tier | macro | builds | cost (ESTIMATED) |
|---|---|---|---|
| L0 floor | `MISTER_LW` | the firewall, the decode, the directory and its header words, the host enable, GPI bits 25, 24 and 22, the 384-bit `HPS_BUS` | 150-200 ALMs, no block memory |
| L1 pads | `MISTER_LW_PAD` | the PAD block, `hps_io`'s LW write arm | 150-185 ALMs, 1 M10K |
| L1 words (PROVISIONAL) | `MISTER_LW_WORDS` | the WORDS block: its role table, a mirror and a store slot a role, two `lw_xfer` handshakes | 20-40 ALMs and a 32-bit mirror register a role; the store slots may take an MLAB |
| L2 events | `MISTER_LW_EVT` | the EVT block, `hps_io`'s event exports, line 2 | 85-120 ALMs, 132 of its registers being the status hold on `clk_sys`; no block memory |
| L3 SECTOR | `MISTER_LW_SECTOR_SLOT` and its geometry | the SECTOR block and its enable link, line 1, the core-side muxes, `hps_io`'s commit mark | 325-400 ALMs and about 12 per mux, 3 M10K |
| L3 lane | `MISTER_LW_LANE` | the LANE block and its enable link, `lw_link`, line 3 | 225-255 ALMs, 3 M10K |
| L3 OSD | `MISTER_LW_OSD` | the OSDBUF block and its enable link, a second write source in each `osd` | 75-100 ALMs, 2 M10K |

### Beside the window: the OCRAM mailbox (proposed)

`docs/OCRAM_MAILBOX.md` proposes a third carrier for bulk data, beside SPI and this window. The HPS writes records into its own 64 KB on-chip RAM, and the core fetches them as a master on the FPGA-to-HPS bridge, which `sys/` already instantiates with no port connected. The payload waits in the HPS's RAM, so its tiers cost logic and no block memory, and the HPS never issues an access the fabric must answer. **Its floor, OSD tier and SECTOR tier are built, for test cores only; its other tiers are a design.**

| function | carrier proposed | why |
|---|---|---|
| pads | the PAD block here | one store per change, proven on hardware; a mailbox pad arrives one poll period late |
| status and `hps_io`'s flags | the EVT block here | no block memory already; the mailbox version exists for a core with no LW bridge |
| the OSD image | the mailbox | OSDBUF's FIFO is two block memories; a mailbox row is 65 memory stores and publishes whole |
| block reads | the mailbox | SECTOR's FIFO is block memory; a mailbox frame is whole by construction, and blocks may be queued ahead of the core's requests |
| save slots | the SECTOR block here, or SPI | a save block must reach the core whole or not at all, which needs the block's FIFO; the mailbox has none |
| link frames | either | the LANE block's FIFOs are block memory; the mailbox keeps the same player |

## Discovery and safety

An LW access the fabric does not answer **hangs the SoC**. Nothing here is probed, so the HPS must know the window exists before it touches it:

- **`CONF_STR` field 1, `AXI:40000:80000:LW`:** a window at LW offset `0x40000`, `0x80000` bytes long.

### When a store is in effect

**A store is a single-beat write** (`AWLEN` 0). The beats of a burst write are accepted, answered OKAY and dropped, so a `memcpy` into the window, or a write-combined or cached mapping that merges stores into bursts, loses them.

**A store is in effect once its write response has returned.** The fabric applies a store in the cycle its data beat is accepted and answers it in the next; a read samples its word one cycle after its address is accepted. The read and write channels are independent, and the fabric orders nothing between them, so between a store and any read whose meaning depends on it the host must have the store's response. Map the window strongly ordered, where each access completes before the next begins (on ARMv7 Linux an `mmap` of `/dev/mem` or a UIO mapping, both non-cached), or, with a Device mapping (`ioremap`), issue a DSB after the store. A write-combined, cached or Normal-memory mapping is never legal: its stores may merge into bursts, reorder or repeat.

## The window

Offsets are from the window start; absolute LW offset = `0x40000` + offset. An address in no block that is built reads `0xDEADBEEF` and drops stores, inside the window or outside it, and an unassigned offset inside a block reads 0 and ignores stores.

| window offset | absolute LW | size | block |
|---|---|---|---|
| below it | `0x10000` | `0x1000` | the shell page (with `MISTER_LW_SAVE_STAT` or `MISTER_WIDE_MOUNT`, PROVISIONAL): not in the directory |
| `0x00000` | `0x40000` | `0x1000` | directory: header and entries; the rest of the page reads 0 |
| `0x01000` | `0x41000` | `0x0100` | WORDS (with `MISTER_LW_WORDS`, PROVISIONAL) |
| `0x03000` | `0x43000` | `0x1000` | EVT (with `MISTER_LW_EVT`) |
| `0x04000` | `0x44000` | `0x2000` | OSDBUF (with `MISTER_LW_OSD`) |
| `0x06000` | `0x46000` | `0x1000` | LANE (with `MISTER_LW_LANE`) |
| `0x08000` | `0x48000` | `0x8000` | SECTOR (with `MISTER_LW_SECTOR_SLOT`): registers at `+0x0000`, DATA at `+0x4000` |
| `0x20000` | `0x60000` | `0x20000` | reserved for a core's own blocks; not decoded in this revision |
| `0x40000` | `0x80000` | `0x40000` | PAD (with `MISTER_LW_PAD`) |

**The register bus.** Behind the firewall every block sits on one bus and keeps two rules: it answers every address combinationally from `clk_100m` registers and constants, and it never back-pressures. The bus has no read strobe, so no read of any address, size or burst changes anything. Each block's select compares the address's high bits with a constant, the selects are disjoint, each block's word is 0 unless it is selected, and the read word is one AND-OR of the block words and the `0xDEADBEEF` default. A block added later keeps the same rules.

### Directory

**Header** (16 words, read-only except as noted):

| offset | word | value |
|---|---|---|
| `0x00` | MAGIC | `0x5244574C` ("LWDR"); it does not change in a later major |
| `0x04` | VERSION | `0x00020000`: major 2 `[31:16]`, minor 0 `[15:0]` |
| `0x08` | LAYOUT | `{entry_stride[31:16], header_len[15:0]}` in bytes: `0x00800040` |
| `0x0C` | COUNT | entries present, one per block built, at most 31 |
| `0x10` | WIN_BASE | `0x00040000`: the window's absolute LW offset; equals the token's |
| `0x14` | WIN_SIZE | `0x00080000`; equals the token's |
| `0x18` | ENABLE | read/write: the host enable (below) |
| `0x1C` | - | 0, reserved |
| `0x20` | PENDING | bit *i* = entry *i*'s CAUSE word is non-zero, enabled or not |
| `0x24` | OWNED | bit *i* = entry *i*'s block has not yet returned to SPI: its core-clock half has not acknowledged rest since the enable last fell (or since configuration), or the enable fell before the half answered its rise; only blocks with an enable link (SECTOR, OSDBUF, LANE) ever set it |
| `0x2C` | OPEN | bit *i* = entry *i*'s block takes stores now: the enable for a block without an enable link, and for SECTOR, OSDBUF and LANE the enable and the block's core-clock half having answered its rise; a store to a linked block before its bit is set is dropped and sets `stale` |
| `0x30` | LINE_EN | read/write while enabled: bit *i* = entry *i*'s cause may raise its line; reads 0 whenever the enable does, and after every ENABLE taken |
| `0x34` | RESETS | `{freed[15:8], hrst[7:0]}`: the firewall's state machines freed at a reset's release, and the HPS resets the fabric saw; each counts from configuration and stops at 255 |
| `0x38`-`0x3C` | - | 0, reserved |

**Entries.** Entry *i* is at `header_len + i x entry_stride`, `0x40 + 0x80 x i` in this revision: 8 common words, then the kind's own words K0-K23. The table is compact and in ascending kind order, listing only the blocks this bitstream builds, so an entry's index (and its PENDING, OWNED and OPEN bits) depends on the core's configuration.

| word | offset | name | value |
|---|---|---|---|
| 0 | `+0x00` | KIND | `[15:0]`: 0 = empty, skip; `0x0001`-`0x7FFF` framework kinds; `0x8000`-`0xFFFF` a core's own |
| 1 | `+0x04` | VERSION | `{major[31:16], minor[15:0]}` of the kind's register map |
| 2 | `+0x08` | OFFSET | the block's start, window-relative |
| 3 | `+0x0C` | SIZE | the block's length in bytes |
| 4 | `+0x10` | CAUSE | the window-relative offset of the block's CAUSE word; 0 = none |
| 5 | `+0x14` | LINE | `[7:0]` the line ordinal (below); 0 = no line |
| 6 | `+0x18` | CAUSE_BITS | the CAUSE event bits this build can raise |
| 7 | `+0x1C` | TAG | 0 for a framework kind; for a core's own kind, a tag the core chooses (a FourCC) |
| 8-31 | `+0x20` | K0-K23 | per kind; unused words read 0 |

| kind | block | version | offset / size | CAUSE | LINE | CAUSE_BITS | kind words |
|---|---|---|---|---|---|---|---|
| 2 | SECTOR | `0x00020000` | `0x08000` / `0x08000` | `0x08000` | 1 | bit *k* per wired slot (`0x1`-`0x7`) | see SECTOR |
| 4 | EVT | `0x00020000` | `0x03000` / `0x01000` | `0x03000` | 2 | `0xF` | K0 = 4: the status words |
| 5 | LANE | `0x00010002` | `0x06000` / `0x01000` | `0x06024` | 3 | `0x7` | see LANE |
| 6 | WORDS | `0x00020000` | `0x01000` / `0x00100` | 0 | 0 | 0 | none; the block's own table (see WORDS) |

### The host enable

**No store has effect without the host enable, except a store to ENABLE itself.** Every other store, to any block or header word, is answered and dropped, and ENABLE's `stale` bit records it. Every block is off until a host that knows this window enables it and then binds each block with its own stores (SECTOR's EN, OSD image stores, lane frames, LINE_EN, pad stores), so a stock program that never touches the window meets a stock core.

**ENABLE** is set by a single full-word store of exactly `0x4C570001`; any other store to it is ignored. The store is taken only while the enable is clear, `quiet` is 1, no HPS reset is seen and GPO bit 31 is 1. Then the enable is set, `stale` and `burst` clear, LINE_EN reads 0, and the causes are reloaded (below).

| field | meaning |
|---|---|
| `en` | the enable is set; GPI bit 22 shows the same register |
| `quiet` | every enable link is at rest: an ENABLE may be taken. A block that cannot return (a stopped core clock, or a core that never answers the link) holds it at 0 for every host; OWNED names it |
| `stale` | a store other than to ENABLE was dropped since the last ENABLE taken |
| `burst` | a beat of a burst write was dropped since the last ENABLE taken |
| `hrst` | the fabric sees the HPS reset now; no ENABLE is taken while it is 1 |
| `idv` | GPO bit 31 reads 0 now (the ID view, or the core reset through GPO); no ENABLE is taken while it is 1 |

**When the enable falls,** the SECTOR and LANE players start a frame only while their link is open to new starts (`hgo_s`, a level with its own synchroniser, low from the cycle the link leaves OPEN), so a frame queued behind the fall never starts: SECTOR pops a BEGIN_S or WACK_S it meets after the fall unserved, its request standing for SPI, and LANE holds its queue until the discard. Only a frame already playing completes; every entry queued behind it is discarded unplayed, committed or not.

### Interrupt lines

A line is declared in one place: the LINE word of the entry it serves. Ordinal *k* is `f2h_irq[7 + k]`, the GIC's shared interrupt 47 + *k*, and no two entries name the same ordinal.

| ordinal | f2h line | GIC SPI | entry in this revision |
|---|---|---|---|
| 1 | `f2h_irq[8]` | 48 | SECTOR |
| 2 | `f2h_irq[9]` | 49 | EVT |
| 3 | `f2h_irq[10]` | 50 | LANE |
| 4-15 | `f2h_irq[11]`-`[22]` | 51-62 | framework kinds to come |
| 16-31 | `f2h_irq[23]`-`[38]` | 63-78 | a core's own kinds |

### PAD block (kind 1)

One store **is** one SPI set-command: a full 32-bit word (all four byte enables) at `PAD + (opcode << 10) + (index << 2)`.

| opcode | index | lands in |
|---|---|---|
| `0x02`, `0x03`, `0x10`-`0x13` | 0 | `joystick_0` ... `joystick_5`, all 32 bits |
| `0x1A` | 0-5 | `joystick_l_analog_<index>` ← `data[15:0]` |
| `0x1A` | `{p, 15}` | `index[7:4]` = *p*: `paddle_<p>` (0-5) or `spinner_<p-8>` (8-13) ← `data[7:0]` |
| `0x3D` | 0-5 | `joystick_r_analog_<index>` ← `data[15:0]` |
| `0x05` (`MISTER_LW_KBM`) | 0 | `ps2_key`, from the key frame's bytes, last byte lowest (as the link's frame leaves them in `ps2_key_raw`), formed and toggled as the link's frame end does it |
| `0x04` (`MISTER_LW_KBM`) | 1 | `ps2_mouse_ext` ← `data[15:0]` |
| `0x04` (`MISTER_LW_KBM`) | 0 | `ps2_mouse[23:0]` ← `data[23:0]`, and bit 24 toggles |
| `0x46` (`MISTER_LW_KBM`) | 0-5 | `{joystick_rt_analog_<index>, joystick_lt_analog_<index>}` ← `data[15:0]` |

- **Every level is latest-wins:** each of the 24 levels (the six digital pads, both sticks and the paddle of each player) keeps one slot, so a burst of stores delivers the last and nothing absolute is ever dropped, even while `clk_sys` is stopped.
- **LW over SPI in one cycle:** `hps_io`'s LW write block follows the SPI arms, so when an LW word and an SPI word write the same register in the same `clk_sys` cycle, the LW word wins (both are latest-wins levels, so this only decides which of two simultaneous values stands).

### OSDBUF block (kind 3)

Image stores written into `osd_buffer` itself, in each `osd` instance (HDMI and VGA), through one write port beside the SPI one.

| offset | register | |
|---|---|---|
| `0x0000`-`0x13FF` | IMAGE | W: byte *a* = `osd_buffer[a]`, row `a[12:8]`, column `a[7:0]`: one byte = 8 vertical pixels. Rows 16-19 (the `MENU_CORE` header rows) only with `MENU_CORE`. Byte enables honoured; reads 0 |
| `0x1800` | STATUS | R: `{7'd0, level[24:16], drops[15:0]}`: entries waiting (0-256); stores dropped on a full FIFO, free-running |
| `0x1804` | ID | `0x3244534F` ("OSD2") |

- **The FIFO:** each store takes one entry `{byte enables, word, data}` of a 256-entry FIFO; a store that finds it full is dropped and counted. The address rides each entry, so a dropped store loses only its own word and storing it again repairs it.

### EVT block (kind 4, "EVT2"): the core's flags

`hps_io`'s core-to-host flags as causes on one line (ordinal 2, `f2h_irq[9]`), so a host need not poll `0x16`, `0x29`, `0x36` or `0x3C` on any core, including one whose blocks stay on SPI. The SPI arms still answer as before, and serving them is how a host clears the levels.

| offset | register | |
|---|---|---|
| `0x00` | CAUSE | bit 0 STATUS: a status transfer landed (and at a taken ENABLE); bit 1 BLK: a slot's block request rose, or a slot's SPI ack fell with its request still raised; bit 2 INFO: `info_req` rose; bit 3 UPLOAD: `ioctl_upload_req` rose. A store clears each bit written as 1 |
| `0x04` | STFLG | `{SEQ[15:0], 8'h00, 4'hA, flag[3:0]}`: the `0x29` head byte, plus a count of status transfers |
| `0x08`-`0x14` | STATUS[0..3] | the transferred `status_req`, `[31:0]` first |
| `0x18` | PEND | levels: bit 1 a block request stands at `hps_io`, bit 2 info pending (`0x36` clears it), bit 3 upload pending (`0x3C` clears it); each bit an independent sample |
| `0x1C` | ID | `0x32545645` ("EVT2") |

- **The status crosses whole.** When the core raises `status_set`, `{status_req, flag}` crosses to the bridge in one held-data handshake: a transfer is never torn, at any `clk_sys`. Requests faster than the handshake coalesce into the latest, and the latest always arrives.

### SECTOR block (kind 2, version 2.0, "SEC3")

The block serves one primary `hps_io` read slot and up to two save slots through one feeder. Every per-slot field (the EN bit, the CAUSE bit, the slot's registers and its descriptor) is indexed by the slot index *k*: 0 the primary, 1 save slot 0, 2 save slot 1; never by the `hps_io` slot number. The feeder replays `hps_io`'s own handshake into the core: `sd_ack`, then, as `hps_io`'s `io_wide` (`WIDE`) says, two 16-bit `sd_buff_wr` strobes per 32-bit word, low half first, at the halfword index, or four 8-bit strobes, byte 0 first, at the byte index. Strobes are `strobe_gap` `clk_sys` cycles apart, and the ack leads the first by `strobe_gap`.

**Kind words** (the entry's CAUSE word gives the CAUSE register, LINE ordinal 1):

| word | value |
|---|---|
| K0 | `{fifo_entries[31:16] = 512, 0, strobe_gap[7:0]}`: `MISTER_LW_SECTOR_GAP` |
| K1 | `{0, BLKSZ[10:8], 0, wide[0]}`: 1 = 16-bit strobes, 0 = 8-bit (`hps_io`'s `io_wide`) |
| K2 | the slot descriptors that follow, 1-3 |
| K3 | 0 |
| K4 + 4*k* | `{flags[31:24], 0, hps_io slot[19:16], 0, frame_words[12:0]}`; flags bit 0 = RD, bit 1 = WR; flags 0 = declared but not wired, not servable |
| K5 + 4*k* | `{0, lba_bits[5:0]}`: 32 for the primary; a save slot's `_LBA_BITS` |
| K6 + 4*k* | DDR image base, physical (0 for the primary) |
| K7 + 4*k* | DDR image size in bytes (0 for the primary) |

| offset | register | |
|---|---|---|
| `0x000` | CAUSE | bit *k*: slot *k*'s request opened or re-opened while its EN is set (a refused or withdrawn answer re-opens it); a store clears each bit written as 1 |
| `0x004` | REQ | `{pending[31], 0, k[17:16], GET_SDSTAT word[15:0]}` of the highest-priority open request (*k* = 0, 1, 2); 0 when none |
| `0x010` | ACCEPT | `{ok[31], closed[30], 0, drops[27:16], 0, next_index[12:0]}` for the frame being stored; `ok`: every word taken (the primary), the frame committed (a save slot); `closed`: no frame is open, because the last BEGIN_S or WACK_S was refused (a full FIFO or a held ABORT) or its frame was withdrawn, or none has been taken since configuration or the enable's fall, and DATA is ignored until the next one; `drops` counts stores refused by a full FIFO. From configuration and after the enable's fall ACCEPT reads `ok` 0, `closed` 1, `next_index` 0 (`0x40000000`); `drops` keeps its value. After a WACK_S it reads `ok` (its frame has length 0) |
| `0x014` | ID | `0x33434553` ("SEC3") |
| `0x100 + 0x20k` | RSTAT_S[k] | `{offered[31], answered[30], 0, GET_SDSTAT word[15:0]}` from slot *k*'s latest request record |
| `0x104 + 0x20k` | LBA_S[k] | slot *k*'s LBA, from its latest request record |
| `0x108 + 0x20k` | BEGIN_S[k] | write the LBA: opens a READ frame of slot *k*'s frame_words |
| `0x10C + 0x20k` | WACK_S[k] | write the LBA: answers a save slot's WRITE (*k* = 1, 2) with an ack pulse and no strobes |
| `0x4000 + 4i` | DATA[i] | word *i* of the open frame, taken only at *i* = `next_index` (an earlier word's resend, a later word and a store past the frame's length are ignored) |

### LANE block (kind 5, "LAN1")

The frame lane carries link transactions over the bridge. The HPS stores a frame (BEGIN, its data words, END), and a player on `clk_sys` replays it onto `sys_top`'s link nets, so `hps_io`, `hps_ext`, both `osd` instances and `sys_top`'s own command arms each decode one ordinary link transaction. The lane adds no decoder. A frame opened with the capture bit also records the link's reply word after each of its strobes, which makes the lane a request/reply mailbox for any opcode.

| offset | access | register |
|---|---|---|
| `0x00` | W | BEGIN `{capture[18], sel[17:16], op[15:0]}`: opens a frame. sel 0 = UIO, 1 = FPGA (FIO), 2 = OSD on HDMI, 3 = OSD on VGA |
| `0x04` | W | WORD `[15:0]`: the next data word of the open frame |
| `0x08` | W | END: commits the frame |
| `0x0C` | W | RPOP: removes the oldest reply word (ignored when there is none) |
| `0x10` | R | PLAYED: frames played, free-running 16-bit; compare modulo 2^16 |
| `0x14` | R | DROPS: frames discarded whole at END because they did not fit, free-running 16-bit |
| `0x18` | R | ID `0x314E414C` ("LAN1") |
| `0x1C` | R | RSTAT `{reply_drops[31:16], replies[15:0]}`: reply words dropped on a full reply FIFO (free-running, never cleared), and waiting |
| `0x20` | R | RHEAD `[15:0]`: the oldest reply word, 0 when none is waiting. Reading it has no side effect |
| `0x24` | R, W1C | CAUSE: `[0]` PLAYED, a frame finished playing; `[1]` REPLY, a reply word landed; `[2]` DROP, a frame was discarded at END or a reply word was dropped. Clear at an ENABLE |

| word | value |
|---|---|
| K0-K7 | the UIO (sel 0) opcodes verified for write-only replay, PAD's bitmap shape: `0x01`, `0x1C`, `0x1D`, `0x1E`, `0x22`, `0x24`, `0x31`, `0x32`, `0x33`, `0x3B` |
| K8 | first-word replies the lane stands in for, one byte per opcode: `[7:0]` = 3, the reply of `sys_top`'s `0x20` arm |
| K9 | `{fifo_depth[31:16] = 1024, strobe_gap[15:0] = 4}` |
| K10 | `{reply_depth[31:16] = 256, 0}` (minor 1) |

**`ioctl_wait` has no timeout.** After each strobe the player waits with `io_wait` and `vs_wait` low, the terms that hold the link's ack, so a core that holds `ioctl_wait` high stops the frame in flight, and with it the lane (and the OCRAM download player, which shares it), as it stops a stock SPI host. The enable's fall does not cut it, since a cut would leave an `hps_io` word strobed and unacknowledged; the frame ends, and the lane returns to rest, once the core drops the wait, or at a core reset or reload.

### WORDS block (kind 6, PROVISIONAL)

A core's own LW registers, each named by a role: a host touches only the words the table lists, and a role it does not know is skipped. `MISTER_LW_WORDS=N` builds it with N roles (1-15; more stops the build at `lw_words_more_than_15_roles`). Without the macro no file carries a word of it: the window has no `WORDS_N` parameter and the download player no fence, so an LW build without WORDS preprocesses as before it.

| block offset | word |
|---|---|
| `+0x00` | count N |
| `+0x04 + 8i` | role *i*'s descriptor: `use[15:0] \| protocol[23:16] \| dir[24]` (dir 1 = the host writes it) |
| `+0x08 + 8i` | role *i*'s byte offset in the block: `0x80 + 4i` in this build |
| `+0x80 + 4i` | role *i*'s word |

Every other word reads 0. The `use` and `protocol` numbers are the host's: a core lists the roles it serves, and a host defines what each number means.

- **Reads have no side effect.** A read role's word is a mirror: a sweep on `clk_sys` sends each role's value through one held-data handshake (`lw_xfer`), so a value the core set is readable within one sweep (N handshakes, about 6 `clk_sys` cycles each). A write role reads 0. The mirrors are registers, not a RAM: the bridge reads them on its own gated clock, and an inferred dual-clock RAM would leave a read during the sweep's write undefined.
- **Stores:** a full-width store under the enable to a write role's word. Each role keeps the last word stored and a dirty bit; a drain sends one `{role, word}` at a time to `clk_sys`, where the core sees `LW_WORDS_WE` for one cycle with `LW_WORDS_WI` and `LW_WORDS_WD`. Back-to-back stores to one role may merge: the last word always arrives, in order. A store to a read role, a partial store, and a store outside the roles are ignored.
- **The core's ports** (`emu_ports.vh`): `LW_WORDS_ROLE[32N-1:0]` the descriptors (constants), `LW_WORDS_RD[32N-1:0]` the read roles' values on `clk_sys`, and the store strobe above.
- **The ring-1 fence** (with `MISTER_OCRAM_FIO`): the sweep's launch pulse (`words_tick`, one per role) goes to the download player (`hps_ocram_rx`'s `w_tick`, its `WORDS_N`). A frame's last answer, so its C_IDX[1] store, waits N + 1 launches after the select drops: every role is relaunched after the record's effect and the last one has landed in its mirror, so a WORDS read after PLAYED sees the record's effect. At N = 8 this is about 30 `clk_sys` cycles (1.1 µs at 28 MHz), once per record; N = 15 is about 2 µs.
- **A table a host refuses:** a count whose table does not fit the block, an offset not 4-aligned, inside the table or outside the block, one `{use, protocol}` named twice, or a descriptor with bits 31:25 set. The block's own offsets always pass; the descriptors are the core's, so a core lists each role once. This branch carries no tb/; the benches (`tb/words_tb.sv`, arm WD) are on de25-framework-routea.

### The shell page (PROVISIONAL)

One page at LW `0x10000` (HPS `0xFF210000`), built with `MISTER_LW_SAVE_STAT` or `MISTER_WIDE_MOUNT`; without both the address reads `0xDEADBEEF`, as it always did. It is outside the window: no directory entry, no line, and no ENABLE is needed or looked at. A host knows the page by its magic.

| offset | access | word |
|---|---|---|
| `0x000` | R | SHELL_MAGIC `0x43355348` ("C5SH") |
| `0x004` | R | SHELL_GEN `0x00010002`: map generation, shell version |
| `0x008` | R | SHELL_CAPS: bit 11 SAVE, bit 12 WIDE_MOUNT; every other bit 0 |
| `0x00C` | R | SHELL_STAT: bit 2 (released) is 1 |
| `0x024` | R, W | SAVE_STAT, with SAVE: `{0, KNOWN[1], CHANGED[0]}`; a full-word store with bit 0 set clears CHANGED |

The other words read 0. **A host reads the page only after** `CONF_STR` field 1 has named the window and GPI bit 25 reads 1 ("Discovery and safety"), then checks SHELL_MAGIC, then the CAPS bit of the function it wants. No released Main reads the page yet; an older one never does, and the core then works as without the macros.

**SAVE_STAT** saves the periodic fetch of a save that has not changed.

- **Only the value 2 (KNOWN, not CHANGED) lets a host skip a fetch.** 3 means changed, 1 that the core does not report its writes; anything else means fetch.
- **Order:** store 1, read the word back, then fetch. A write during the fetch sets CHANGED again. Clear it nowhere else, and never after a fetch. It is one bit for all the core's saves: fetch every slot.
- **A write shows** within about 7 `clk_sys` and 5 `clk_100m` cycles. CHANGED is 1 after configuration, after an HPS reset and after a mount on any slot. A core reset changes neither bit.
- **In the core:** connect `hps_io`'s `save_idle` to the inverse of the save memory's write strobe on `clk_sys`, with every writer in it (game, savestate load): `.save_idle(~sram_we)`, inside `` `ifdef MISTER_LW_SAVE_STAT ``. A save memory written on another clock takes `lw_save_wr` (`sys/lw_save_stat.sv`) between: a pulse of a faster clock can fall between two edges. The write must be in the memory within 10 us of its strobe. An input left open is safe: KNOWN stays 0.

**WIDE_MOUNT.** The mount command `0x1C` names its slot in one bit, and bit 7 is the read-only flag, so on a core with more than seven slots upstream's `hps_io` reads it wrongly: a read-only slot 0 mounts slot 7 as well, slot 7 is always read-only, and slots 8 and 9, cut off by an 8-bit host, arrive as slot 0, where a write goes to the wrong image. With the macro, on a core with VDNUM above 7:

- slots 0 to 6 are bits 0 to 6, as before; slot *k* above 6 is bit *k* + 1 of the 16-bit word; bit 7 is the read-only flag alone;
- of the 8-bit words of an older Main, bit 7 alone mounts slot 7 (read-only, as that Main sends it), and 0, which is slot 8's bit cut off, mounts slot 8. Slot 9 looks the same as slot 8 there.

A host sends the wide word only with CAPS bit 12 set. A core with VDNUM up to 7 gains nothing and is not changed.

## Hooking the SECTOR block

The block replaces the HPS side of one `hps_io` slot. The core keeps its own reader. `sys/lw_blk_mux.sv` sits between `hps_io` and that reader:

```verilog
// .qsf: VERILOG_MACRO "MISTER_LW_SECTOR_SLOT=1", "MISTER_LW_SECTOR_FRAME=128", "MISTER_LW_BLKSZ=2"
wire        blk_req, blk_ack, blk_wr;
wire [13:0] blk_addr;
wire [15:0] blk_data;
lw_blk_mux blk_lw
(
    .HPS_BUS(HPS_BUS), .reset(reset),
    .core_req(blk_req), .core_lba(sd_lba[1]), .core_ack(blk_ack), .core_wr(blk_wr), .core_addr(blk_addr),
    .core_data(blk_data),
    .hps_req(sd_rd[1]), .hps_ack(sd_ack[1]), .hps_wr(sd_buff_wr), .hps_addr(sd_buff_addr), .hps_data(sd_buff_dout)
);
// the reader takes blk_req/blk_ack/blk_wr/blk_addr/blk_data where it took sd_rd[1]/sd_ack[1]/sd_buff_wr/
// sd_buff_addr/sd_buff_dout (with WIDE = 0 the data is blk_data[7:0], the address a byte index)
```

- **A stale acknowledge is filtered.** On a save slot's LW route (`lw_save_mux`, with EN set) a core that raises a request again while the previous request's acknowledge is still high (it reset and restarted mid-block) sees no acknowledge and no strobe for it until that acknowledge has fallen, then gets it as a fresh request. The normal path, a request raised after the acknowledge fell, has the same cycles.
- **The mux only switches between requests.** While the host's EN is off, everything passes through to `hps_io` and SPI serves the slot. Each slot's mux switches only while the slot is idle and its SPI ack is low, and moves to the LW side only while `hps_io`'s commit mark reads 0: from a GET_SDSTAT answer that shows the SPI host a request until that host's block transfer ends, or until a GET_SDSTAT shows none, no slot's mux moves. One mark covers every slot, so a bind may take effect one SPI transfer late.

## Clock-domain contracts

The bridge side runs on `clk_100m` (`h2f_user0_clk`). Every crossing to the core is on the core's `clk_sys`, and every crossing is built from the cells of `sys/lw_cdc.sv`: a two-flop synchroniser, an asynchronously set reset chain, and a held-data handshake with its capture register. Nothing else crosses, and no crossing reaches a video clock.

| block | crossing | how | bound on `clk_sys` |
|---|---|---|---|
| floor | the HPS reset; GPO bit 31 | each an asynchronously set chain, then a two-flop synchroniser | none |
| floor | the enable level out and the rest acknowledge back, per linked block (SECTOR, OSDBUF, LANE) | two-flop synchronisers; the acknowledge needs four `clk_sys` cycles of rest and the bridge side ten consecutive samples of it | none; a stopped `clk_sys` holds the link (and `quiet`) where it is |
| PAD | slots and spinner events to `hps_io` | a held-data handshake, the data held until it is acknowledged | below about 220 MHz: two `clk_sys` periods must exceed the 8 ns net-delay bound plus setup |
| EVT | the status flag and the 132-bit snapshot | one held-data handshake, landing on `clk_100m`; requests coalesce into the latest | none |
| EVT | the BLK, INFO and UPLOAD pulses | a second held-data handshake; pulses coalesce into the next | none |
| EVT | the PEND levels | two-flop synchronisers | none; independent samples |
| SECTOR | each slot's request (offered, new, rejected with the rejected entry's tag, direction, LBA) | one record per slot in a held-data handshake, round robin; a change during a launch sends the slot again | none |
| SECTOR | the FIFO | dual-clock, Gray pointers | none |
| SECTOR | EN, TEST, the status bits | two-flop synchronisers | none; independent samples |
| OSDBUF | image stores | a dual-clock FIFO, Gray pointers stepping one entry per update, into the writer on `clk_sys`, which writes `osd_buffer` on `clk_sys` as the SPI path does | none |
| LANE | frames and replies | dual-clock FIFOs, Gray pointers stepping one entry per update | none |
| LANE | PLAYED and the reply-drop count | toggles, at most one per `strobe_gap + 5` and per `strobe_gap + 2` `clk_sys` cycles; each must outlast two `clk_100m` periods | below about 250 MHz |

## `HPS_BUS` with `MISTER_LW`

384 bits whatever the tiers. `lw_sys_window` owns bits `[383:46]` through one port and drives every to-core bit (0 for a tier not built); a from-core bit is driven only by the piece named, when its tier is built. A bit no piece drives reads 0. Each piece drives a constant 1 on its presence bit, and the window lists a block only when its tier is built and its presence bit reads 1 (SECTOR: `hps_io`'s commit mark and at least one slot's mux; a slot whose mux is absent has flags 0 in its descriptor and an EN bit that cannot be set). LANE and OSDBUF use no `HPS_BUS` bit and have no presence bit.

| bits | direction | content |
|---|---|---|
| `[45:0]` | both | stock |
| `[94:46]` | to core | PAD store `{we, op[7:0], idx[7:0], data[31:0]}` (`hps_io`) |
| `[95]`, `[96]` | to core | SECTOR primary `en_sys`, `ack` (`lw_blk_mux`) |
| `[97]`, `[113:98]`, `[127:114]` | to core | the shared strobe, its data `[15:0]` (`[7:0]` with byte strobes) and address `[13:0]` |
| `[128]`, `[129]` / `[130]`, `[131]` | to core | save slot 0 / 1 `en_sys`, `ack` (`lw_save_mux`) |
| `[166:132]` | from core | SECTOR primary `{lba[31:0], req, hps_ack, reset}` (bit 132 = reset) |
| `[201:167]`, `[236:202]` | from core | save slot 0, 1 `{lba[31:0], rd, wr, hps_ack}` (low bit = hps_ack; the slot's `_LBA_BITS` used) |
| `[239:237]` | from core | event pulses, one `clk_sys` cycle: `{upload, info, blk}` (`hps_io`, with `MISTER_LW_EVT`) |
| `[243:240]`, `[371:244]` | from core | `stflg[3:0]`, `status_req[127:0]` (`hps_io`, with `MISTER_LW_EVT`) |
| `[374:372]` | from core | event levels `{upload pending, info pending, a block request stands}` (`hps_io`, with `MISTER_LW_EVT`) |
| `[375]`, `[376]` | from core | presence, constant 1: `hps_io`'s LW write arm; its event exports |
| `[377]`, `[378]`, `[379]` | from core | presence, constant 1: the primary's mux; save slot 0's; save slot 1's |
| `[380]`, `[381]` | from core | SECTOR's commit mark (`hps_io`, with `MISTER_LW_SECTOR_SLOT` or `MISTER_OCRAM_SECTOR_SLOT`); presence, constant 1: the mark |
| `[382]` | to core | the OCRAM events tier's take (`sys_top` drives it, `hps_io` reads it, with `MISTER_OCRAM_EVT`); nothing else drives it |
| `[383]` | from core | 1 in a cycle without a write to the core's save memory (`hps_io`'s `save_idle`, with `MISTER_LW_SAVE_STAT`); without the macro nothing drives it and every reader ignores it |

## What a host must not assume

- that a store has effect without the enable: only the ENABLE store does;
- that a store to SECTOR, OSDBUF or LANE has effect before that entry's OPEN bit is set;
