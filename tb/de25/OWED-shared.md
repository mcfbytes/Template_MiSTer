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
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh E` | 12 `arcade_video` lines, `screen_rotate`, `video_cleaner`, the control naming `sync_fix`, then `PASS` |
| `DE25_TB_IMAGE=$IMG tb/de25/shared.sh F` | one `ok   F ...: red` line a fault, then `PASS` |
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

## Requests: files of other groups

1. `tb/offstate.sh`: add `'sys/arcade_video.v'` and `'sys/video_cleaner.sv'` to `STOCK` and to check 1's list in the
   header. Check 4 fails without it, because it wants every other `sys/` file byte for byte upstream's.
2. `tb/de25/all.sh`: `one shared tb/de25/shared.sh` in `quick`, `one shared_F tb/de25/shared.sh F` in `full`.
3. `docs/DE25.md`, "The guarded shared-file sites", and the same list in `de25/CLAUDE.md`:
   - R: `sys/arcade_video.v`. `screen_rotate`'s counters move to module scope (Warning 16754) and its nets above their
     first use; `arcade_video` ties `video_mixer`'s `HDMI_FREEZE`, which the DE10's text leaves open.
     `sys/video_cleaner.sv`: `s_fix`'s counters at module scope, the same reason.
   - `sys/de25/sync_fix.sv` is `sys_top.v`'s `sync_fix`, read by every core. A core with a module of that name drops its own.
   - The sentence "Every such site of the framework's is guarded" is true again for each file a DE25 core may list.
4. `docs/DE25-PORTING-LESSONS.md`: a core that lists `sys/arcade_video.v` or `sys/video_cleaner.sv` takes them as they are.
5. The ports with private copies drop them when they take this framework: AY-3-8500 (`de25/rtl/arcade_video_a5.v`), SMS
   (`de25/rtl/screen_rotate_a5.sv`), jtcores (`hdl/sync_fix.sv` on the de25 target). With both, `sync_fix` or
   `screen_rotate` is defined twice.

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
