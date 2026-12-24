# Owed: the optional shared files (A5, B4, B8)

Nothing here has run: no simulator, no Verilator, no Quartus, no board. The code and the benches were traced by hand.
What did run, on the host with python3 only: `lint-a5.sh`'s source rules over a file list that names every optional
`sys/` file, the DE10 token stream of the edited files against 152b982 (equal, by `offstate.sh`'s tokenizer), the
bench script's own text generator, `sh -n` and `shellcheck`.

`IMG` is an image with Icarus Verilog 12 or later, Verilator and python3. Run each through the machine's slot script.

## Run first

| Command | Expected |
|---|---|
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh V` | 8 `ok   V` lines (video_cleaner and arcade_video, four polarities), then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh R` | every `ok   R` line, then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh S` | 8 `ok   S` lines (four clock pairs, `WIDE` 0 and 1), each 0 errors, then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh E` | 12 `arcade_video` lines, `screen_rotate`, `video_cleaner`, 3 `sd_card`, the control naming `sync_fix`, then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh F` | 13 `ok   F ...: red` lines, one a fault, then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/de10_same.sh` | `PASSED`, no new allowlisted delta |
| `tb/offstate.sh` (after request 1) | `PASSED` |
| `DE25_TB_IMAGE=$IMG tb/de25/all.sh quick` | as before this branch |

Arm E is the least certain: no script had put `video_mixer` through Verilator before. If it stops on an error in
`video_mixer.sv`, `scandoubler.v` or `hq2x.sv`, that is the tool and those files, not this change; the finished ports
built them with Quartus.

## A5: `arcade_video`, `screen_rotate`, `video_cleaner`

- The planted faults are the DE10's text read as Quartus Prime Pro reads it (`cleaner_pro`, `rotate_pro`), and
  `sync_fix` with a dead polarity or its ports in another order.
- `same16754.sh` was left alone: `shared.sh` arm V makes its comparison (every output, every clock, both texts) for
  these files, in both sync polarities, and arm R checks the rotated picture itself.
- Owed in Quartus: one synthesis of a core that lists `arcade_video.v` (AY-3-8500 without its private copy). No
  Warning 16754, 16746 or 16788 may name `arcade_video.v`, `video_cleaner.sv` or `sync_fix.sv`.
- Owed on a board: C16 (active-low syncs through `video_cleaner`) shows a picture.

## B4: `screen_rotate` waits for the DDR

Pixels go through a queue of 512 (two M20K, about 60 ALMs, an estimate) that holds a write while BUSY is high. The
buffer number travels with the pixel, so what waits at VSync still goes to the finished frame. A pixel that finds the
queue full is lost, as every pixel that met BUSY was before, and sets `wq_lost`.

What the queue can do, by arithmetic from the measured 72 ns a write on DDRAM and 256 of 384 pixels shown a line:

| Picture | Offered in a line, then on average | On DDRAM (13.8 million a second) | With `MISTER_DE25_DDRAM_LL` (29 ns, 34 million) |
|---|---|---|---|
| 6 MHz, 2x | 12, 8 million | whole | whole |
| 8 MHz, 2x, 384 of 512 | 16, 12 million | whole; 55 pixels wait at most | whole |
| 6 MHz, HQ2x | 24, 16 million | about 13 % lost (it was 40 % or more) | whole |
| 8 MHz, HQ2x, 384 of 512 | 32, 24 million | about 42 % lost | whole, if 29 ns holds on the board |

- **The queue alone does not cure HQ2x.** A vertical core that offers HQ2x sets `MISTER_DE25_DDRAM_LL`. The fault C13
  is about reads: `screen_rotate` never reads, so it can use `_LL` before that fix. The core's other DDR clients cannot.
- A cheaper cure for later: the scandoubler sends every line pair to neighbouring pixels of one 64-bit word. Keeping one
  line and writing pairs would halve the writes (8 million a second on average for 6 MHz HQ2x), without `_LL`. Not done.
- `wq_lost` has no way out: the ports are the DE10's, and many cores connect them with `.*`. It is kept for Signal Tap.
- Arm F's `rotate_busy` is the DE10's text on this board's memory, in the 8 MHz 2x picture: a pixel every 6 clocks, a
  write every 7, so it must lose every second pixel (`6144 of 12288 pixels missing`). At 6 MHz 2x a pixel comes every 8
  clocks, that text loses nothing here, and the fault would stay green. The four `wq_` faults are the queue's own.
- What each case of arm R shows, from a cycle model in Python of the port and the queue (no simulator):

  | Case | A pixel, a write (clocks) | Shows |
  |---|---|---|
  | `6MHz_1x`, `6MHz_2x` | 16 or 8, 7 | whole, and nothing ever waits |
  | `8MHz_2x`, `_ccw`, `_flip` | 6, 7 | whole with a backlog that crosses VSync (about 52 pixels), in all three modes |
  | `6MHz_hq2x_29ns`, `8MHz_hq2x_29ns` | 4 or 3, 3 | `_LL`'s rate is enough and nothing waits; the 8 MHz one is exactly at the limit |
  | `8MHz_hq2x_40ns` | 3, 4 | HQ2x whole with a backlog (about 190 at VSync): the queue at a rate a little below `_LL`'s |
  | `6MHz_hq2x_72ns` | 4, 7 | the queue full: pixels lost, `wq_lost` set, whole again after the load |

  `+wait=1` in the four cases with a backlog fails a run in which nothing waits at VSync. The `ok` line prints the count.
- Owed in Quartus: `wq` inferred as M20K, and `wq_lost` kept (the attribute has not been tried on 26.3).
- Owed on a board: a vertical game with HQ2x, without and with `MISTER_DE25_DDRAM_LL`: no specks or stale pixels with it.

## B8: `sd_card`

The DE10's text has one RAM with two write ports on two clocks, which this device does not have. Here there are two
RAMs, one for each direction: the host writes `h2s` and the SPI side reads it, the SPI side writes `s2h` and the host
reads it. The read latencies and every other line are the DE10's. It costs 2 M20K (3 with `WIDE=1`).

- **Not built from `a5_dpram_difclk`,** as the audit suggested: that module is in `de25/rtl/ram_a5.sv`, which a core lists
  itself, so `sd_card` would break in a core that does not. The RAMs are inferred, as `gamma_corr`'s two-clock RAM is in
  the fitted NES and SNES.
- **What differs:** a port no longer reads back what it wrote itself. Neither side does that for a sector: after CMD17
  or CMD18 the card sends only what the host loaded, and after CMD24 or CMD25 the host reads only what the card received.
  A host that raised the ack and sent no data would show older data, on both boards, but not the same older data.
- **Byte order with `WIDE=1`** (QL, ZXNext): the low byte of the host's word is the even byte of the sector, which is
  altsyncram's order for ports of unequal width. The bench's altsyncram model has that order from the documentation;
  no Cyclone V run was compared.
- The bench covers `OCTAL=0` only; `OCTAL=1` (no core in the clones sets it) is in arm E.
- An upstream point, the same on both boards and not changed: an ack still under way when CMD12 stops a read can end
  after the next command and count as that command's first block. The bench waits for the host between commands.
- Owed in Quartus: one synthesis of a core that lists it (AcornAtom, or QL for `WIDE=1`): `h2s` and `s2h` as M20K.
- Owed on a board: a card image that boots, and a file written and read again after a remount, on one core with
  `WIDE=0`, on QL, and on MSX (two clocks).

## Requests: files of other groups

1. `tb/offstate.sh`: add `'sys/arcade_video.v'`, `'sys/video_cleaner.sv'` and `'sys/sd_card.sv'` to `STOCK` and to check 1's list in the
   header. Check 4 fails without it, because it wants every other `sys/` file byte for byte upstream's.
2. `tb/de25/all.sh`: `one shared tb/de25/shared.sh` in `quick`, `one shared_F tb/de25/shared.sh F` in `full`.
3. `docs/DE25.md`, "The guarded shared-file sites", and the same list in `de25/CLAUDE.md`:
   - R: `sys/arcade_video.v`. `screen_rotate`'s counters move to module scope (Warning 16754) and its nets above their
     first use; `arcade_video` ties `video_mixer`'s `HDMI_FREEZE`, which the DE10's text leaves open.
     `sys/video_cleaner.sv`: `s_fix`'s counters at module scope, the same reason.
   - S: `sys/arcade_video.v`, `screen_rotate`: a queue of 512 pixels between the picture and the DDR port, which can be
     busy for longer than a pixel on this board. The DE10's text drives each pixel for one clock and ignores BUSY.
   - T: `sys/sd_card.sv`: the sector buffer is two one-way RAMs in place of altsyncram's two write ports on two clocks.
   - `sys/de25/sync_fix.sv` is `sys_top.v`'s `sync_fix`, read by every core. A core with a module of that name drops its own.
   - The sentence "Every such site of the framework's is guarded" is true again for each file a DE25 core may list.
4. `docs/DE25-PORTING-LESSONS.md`: a core that lists `sys/arcade_video.v`, `sys/video_cleaner.sv` or `sys/sd_card.sv` takes them
   as they are, in its `de25/files_de25.qip`.
   A vertical core with HQ2x sets `MISTER_DE25_DDRAM_LL` (B4 above). `jtframe` has a `screen_rotate` of its own: the
   same two faults, the same cure.
5. The ports with private copies drop them when they take this framework. There are two cases:
   - **A private `sync_fix` stops the build,** because `de25.qip` now lists that module for every core: AY-3-8500
     (`de25/rtl/arcade_video_a5.v`, which holds `arcade_video` too: list `sys/arcade_video.v` in its place) and jtcores
     (`hdl/sync_fix.sv`, for its de25 target; the DE10's target keeps it).
   - **A private copy of the others gives no error,** because `de25.qip` does not list the shared files: the port keeps its
     old text until `files_de25.qip` names the `sys/` file in the copy's place.

     | Port | Remove | List | Kept silently if not done |
     |---|---|---|---|
     | SMS | `de25/rtl/screen_rotate_a5.sv` | `sys/arcade_video.v` | a rotation without the write queue (C14) |
     | BBCMicro, MSX | `de25/rtl/sd_card_a5.sv` | `sys/sd_card.sv` | a copy that later fixes miss |
     | NeoGeo | `de25/rtl/video_cleaner_a5.sv` | `sys/video_cleaner.sv` | the same |
     | jtcores | `jtframe_de25_rotate` in `hdl/jtframe_de25_video.v` (its `arcade_video` copy stays: it carries `JTFRAME_NOHQ2X`) | `sys/arcade_video.v`, for `screen_rotate` | a rotation without the write queue (C14) |

   Each port's own checks that name the copy (`sd_card_copy.sh` in BBCMicro and MSX, `ay_text.py` in AY-3-8500) go with
   it. The list is from a search of the clones on 2026-12-24 for the four module names outside `sys/`; other ports were
   still being written, so search again before the framework update.

No entry for `tb/de25/de10_same.allow` is needed: every edit is under `MISTER_DE25`, and the three files hold no LW or
OCRAM text. The DE10's `screen_rotate` ignores BUSY too, but that is upstream's text, which stays as it is.

## Scan of the other optional `sys/` files

Read as this build reads them, for initial values in always blocks, Cyclone V atoms, `M10K`, a procedural assignment
to a net, a net of a generate block read outside it, and names used above their declaration.

| File | Result |
|---|---|
| `video_mixer.sv`, `scandoubler.v`, `hq2x.sv`, `gamma_corr.sv`, `video_freezer.sv`, `video_freak.sv`, `mt32pi.sv` | clean |
| `scandoubler.v:119` | `hbo[0]&hbo[8]` is in a port connection above `hbo`'s declaration. Quartus Prime Pro resolves it: no 16746 or 16788 in the NES and SNES reports, and `read_x`, which it drives, is there. Not changed |
| `ltc2308.sv` | no trap of this kind; the ADC itself is C22 |
| `alsa.sv` (6 registers), `mcp23009.sv` (4) | initial values in always blocks. No part for them on this board; no DE25 file list may name them |
| `f2sdram_safe_terminator.sv` | five outputs are nets assigned in `always_comb` (error 13386). Cyclone V only |
| `vga_out.sv`, `yc_out.sv`, `i2c.v` | no trap; analog output and the DE10's I2C, not used here |
| `sys_top.v`, `sysmem.sv`, `hps_lw_bridge.sv`, `pll_*` | Cyclone V only, never listed here |

`lint-a5.sh` stops a build that lists `alsa.sv` or `mcp23009.sv`, and Quartus stops on `f2sdram_safe_terminator.sv`,
so none of them can go wrong silently.
