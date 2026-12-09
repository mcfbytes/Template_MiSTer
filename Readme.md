# Template core for MiSTer

## General description
This core contains the latest version of framework and will be updated when framework is updated. There will be no releases. This core is only for developers. Besides the framework, core demonstrates the basic usage. New or ported cores should use it as a template.

It's highly recommended to follow the notes to keep it standardized for easier maintenance and collaboration with other developers.

## Proof-of-concept branches (this fork)
This fork's `master` is upstream's Template. The work of the fork is on the branches below, each an open pull request here for review. None of it is in upstream.

**[`lw-ocram-framework`](https://github.com/mcfbytes/Template_MiSTer/tree/lw-ocram-framework)** (DE10-Nano, [PR #3](https://github.com/mcfbytes/Template_MiSTer/pull/3)). Adds an optional second path between the HPS and the core: a memory-mapped window on the HPS lightweight bridge beside the SPI link that `hps_io` decodes (pads, OSD rows, the status back-channel, disk blocks and save slots), and the OCRAM mailbox tiers, rings in the HPS on-chip RAM for OSD rows, disk blocks, mounts, file downloads and events. Every tier is opt-in by macro: with none of `MISTER_LW`, `MISTER_OCRAM` and `MISTER_DISABLE_SPI_*` defined, `sys/` builds exactly as upstream. A stock Main ignores the window; using it needs a host Main that drives the LW window and the mailbox. Read [docs/LW_BRIDGE.md](https://github.com/mcfbytes/Template_MiSTer/blob/lw-ocram-framework/docs/LW_BRIDGE.md) and [docs/OCRAM_MAILBOX.md](https://github.com/mcfbytes/Template_MiSTer/blob/lw-ocram-framework/docs/OCRAM_MAILBOX.md) on that branch. On DE10 hardware the LW pad path is proven (LW_BRIDGE.md); the OCRAM SECTOR, download, mount, UIO, events and capture tiers are simulated only, not fitted or run on a board (OCRAM_MAILBOX.md). The same six commits, one tier each, are also stacked branches `e46/1-lw-pad` to `e46/6-downloads-events`; the last is `lw-ocram-framework`'s tip. [`lw-hardening`](https://github.com/mcfbytes/Template_MiSTer/tree/lw-hardening) ([PR #1](https://github.com/mcfbytes/Template_MiSTer/pull/1)) is the earlier LW-only form, without the OCRAM mailbox.

**[`de25-framework`](https://github.com/mcfbytes/Template_MiSTer/tree/de25-framework)** (Terasic DE25-Nano, Agilex 5, [PR #4](https://github.com/mcfbytes/Template_MiSTer/pull/4)). The framework building for the DE25-Nano with Quartus Prime Pro 26.3: the board's shell and build in `de25/`, `sys/de25/` and `tb/de25/`, plus guarded edits (`MISTER_DE25`) in a few shared `sys/` files that leave the DE10 build's text unchanged. It carries the LW and OCRAM work above. The board's PLLs are integer-N with no run-time reconfiguration, so the branch adds workarounds: a core PLL fed from a third output of the HDMI pixel PLL for a closer core clock (`de25/core_casc`), a second fixed rate behind a glitch-free clock switch (`de25/vid_alt_mhz`), and a reference that runs from user mode for PLLs at HVIO sites. `DDRAM2` gives a core the board's fabric-side LPDDR4 as a second DDR port, its own workspace.

- Run on one DE25-Nano since 2026-12-04: [NES](https://github.com/mcfbytes/NES_MiSTer/tree/de25-nes-r20260823) (`mcfbytes/NES_MiSTer` `de25-nes-r20260823`), [PSX](https://github.com/mcfbytes/PSX_MiSTer/tree/de25-psx) (`mcfbytes/PSX_MiSTer` `de25-psx`, using `DDRAM2`), [MemTest](https://github.com/mcfbytes/MemTest_MiSTer/tree/de25-memtest) (`mcfbytes/MemTest_MiSTer` `de25-memtest`) and [Menu](https://github.com/mcfbytes/Menu_MiSTer/tree/de25-framework) (`mcfbytes/Menu_MiSTer` `de25-framework`). One board only.
- Test SD card with those cores and a DE25 Main: [de25-test-20261208](https://github.com/mcfbytes/Buildroot_MiSTer/releases/tag/de25-test-20261208), a pre-release for bench testing, not a user release.
- Read: [docs/DE25.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-framework/docs/DE25.md) (porting a core), [de25/README.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-framework/de25/README.md) (building), [docs/DE25_PLL.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-framework/docs/DE25_PLL.md) (the PLLs against the DE10's), [docs/DE25-PIXEL-CLOCK.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-framework/docs/DE25-PIXEL-CLOCK.md) (the HDMI pixel clock).
- Main limits: HDMI output is the 1080p60 timing family only (the pixel clock is fixed at 148.5 MHz), and no PLL is retuned at run time, so a core's PAL, fast-forward or frequency-step retunes need a fixed PLL per rate or are not built. A run-time pixel-clock retune is planned (DE25-PIXEL-CLOCK.md), not built.

Probe branches for the DE25-Nano (test cores and their board results; no pull request):

- **[`de25-i2c-probe`](https://github.com/mcfbytes/Template_MiSTer/tree/de25-i2c-probe)**: the Si5332 probe. The board's clock chip answers on the FPGA's `CAM_I2C` pins at `0x6A`, its register plan is decoded, and the 50 MHz clock on V16 was trimmed live by up to ±1000 ppm, counted against the board's fixed 50 MHz pin to 0.06 ppm (one board, 2026-12-09). That gives `vsync_adjust=2` a route on the DE25; the framework change that uses it compiles and has not run on a board. Read [docs/DE25-SI5332-OVERVIEW.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332-OVERVIEW.md) (plain words), then [docs/DE25-SI5332.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-SI5332.md) and [docs/DE25-CLOCKS-INVENTORY.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-i2c-probe/docs/DE25-CLOCKS-INVENTORY.md).
- **[`de25-pin-scan`](https://github.com/mcfbytes/Template_MiSTer/tree/de25-pin-scan)**: a 98-pin input-only frequency scan for the Si5332's two undocumented outputs; neither reaches any of the 96 idle FPGA pins scanned (one board, 2026-12-09). Read [probe/pinscan/README.md](https://github.com/mcfbytes/Template_MiSTer/blob/de25-pin-scan/probe/pinscan/README.md).

## Source structure

### Legend:
* `<core_name>` - you have to use the same name where you see this in this manual. Basically it's your core name.

### Standard MiSTer core should have following folders:
* `sys` - the framework. Basically it's prohibited to change any files in this folder. Framework updates may erase any customization in this folder. All MiSTer cores have to include sys folder as is from this core.
* `rtl` - the actual source of core. It's up to the developer how to organize the inner structure of this folder. Exception is pll folder/files (see below).
* `releases` - the folder where rbf files should be placed. format of each rbf is: <core_name>_YYYYMMDD.rbf (YYYYMMDD is date code of release).

### Other standard files:
* `<core_name>.qpf`- quartus project file. Copy it as is and then modify the line `PROJECT_REVISION = "<core_name>"` according to your core name.
* `<core_name>.qsf` - quartus settings file. In most cases you don't need to modify anything inside (although you may wont to adjust some settings in quartus - this is fine, but keep changes minimal). You also need to watch this file before you make a commit. Quartus in some conditions may "spit" all settings from different files into this file so it will become large. If you see this, then simply revert it to original file.
* `<core_name>.srf` - optional file to disable some warnings which are safe to disable and make message list more clean, so you will have less chance to miss some important warnings. You are free to modify it.
* `<core_name>.sdc` - optional file for constraints in case if core require some special constraints. You are free to modify it.
* `<core_name>.sv` - glue logic between framework and core. This is where you adapt core specific signals to framework.
* `files.qip` - list of all core files. You need to edit it manually to add/remove files. Quartus will use this file but can't edit it. If you add files in Quartus IDE, then they will be added to `<core_name>.qsf` which is recommended manually move them to `files.qip`.
* `clean.bat` - windows batch file to clean the whole project from temporary files. In most cases you don't need to modify it.
* `.gitignore` - list of files should be ignored by git, so temporary files wont be included in commits.
* `jtag.cdf` - it will be produced when you compile the core. By clicking it in Quartus IDE, you will launch programmer where you can send the core to MiSTer over USB blaster cable (see manual for DE10-nano how to connect it). This file normally is not present on cleaned project and not included in commits.

### PLL:
Framework implies use of at least one PLL in the core. Framework doesn't contain this PLL but requires it to be placed in `rtl` folder, so `pll` folder and `pll.v`, `pll.qip` files must be present, however PLL settings are up to the core.

### Verilog Macros

The following macros can be defined and will affect the framework features:

Macro                    |   Effect
-------------------------|---------------------------------
MISTER_DEBUG_NOHDMI      | Disable HDMI-related modules. Speeds up compilation but only analogue/direct video is available
MISTER_DUAL_SDRAM        | Changes configuration of FPGA pins to work with dual SDRAM I/O boards
MISTER_FB                | Allows to use framebuffer from the core
MISTER_SMALL_VBUF        | Sets a smaller video buffer for the ASCAL
MISTER_DOWNSCALE_NN      | Ascal's downscale mode
MISTER_DISABLE_ADAPTIVE  | Disables adaptive scan lines
MISTER_FB_PALETTE        | Framebuffer palette


# Quartus version
Cores must be developed in **Quartus v17.0.x**. It's recommended to have updates, so it will be **v17.0.2**. Newer versions won't give any benefits to FPGA used in MiSTer, however they will introduce incompatibilities in project settings and it will make harder to maintain the core and collaborate with others. **So please stick to good old 17.0.x version.** You may use either Lite or Standard license.

