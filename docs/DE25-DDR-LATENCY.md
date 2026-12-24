# DDR latency on the DE25-Nano: `ddr_ll` and the fast port clock

What the low-latency DDR options are, how they are built, and how they are checked. All are off by default; without
their macros the build is the one described in `docs/DE25.md`. **None has been through Quartus or run on a board yet.**

## The macros

| Macro | Effect | Needs |
|---|---|---|
| `MISTER_DE25_DDRAM2_LL` | the core's `DDRAM2` port is `sys/de25/ddr_ll.sv` | `MISTER_DE25_DDRAM2` |
| `MISTER_DE25_DDRAM2_FAST` | the fabric EMIF's AXI port runs on `pll_ddr`'s second output | `_DDRAM2_LL`; not with `_CPU` or `_FB`; `de25/ddr_fast_mhz` |
| `MISTER_DE25_DDRAM2_AP` | the memory closes the row after each read of one 32-byte line (`ddr_ll`'s `AP1`) | `_DDRAM2_LL` |
| `MISTER_DE25_DDRAM_LL` | the core's `DDRAM` port is `ddr_ll`, beside `ddr_axi4` (scaler, audio) behind `sys/de25/de25_axi_join.sv` | `MISTER_DE25_VIDEO` |

`de25/ddr_fast_mhz` holds one frequency: 200 (the one to start with), 266.666667 or 320. `de25/ip/make-ip.sh` adds it
as `de25_pll_ddr`'s second output. No PLL is added, and the memory's own clock and settings do not change.

`de25/emif_b_mhz` (optional) holds the fabric memory's clock: 1066.667, the default, or 1333.333. At 1333.333 the
controller takes the parameters of Terasic's own 1333 MHz bank-B variant (`LPDDR4_Test_NiosV`, `Qsys_emif_lpddr4a_0`).
The limits: 1,333 MHz for LPDDR4 on this device group (device data sheet 813918, table 69), 1,600 MHz for the slower
grade of the memory chip (ISSI IS43/46LQ32256B, page 1), and 1333 MHz for both banks in the board's manual (section
3.7.4). So it is the FPGA's maximum, with no margin above it. Terasic's `RTL_LPDDR4_AXI4_Test` runs the bank at 1066.667.

## What `ddr_ll` changes

| | `ddr_axi4`, core port | `ddr_ll` |
|---|---|---|
| Read command | FIFO with an output register, splitter, arbiter, AR register | split on the client side, FIFO read directly into the AR register |
| Read data | FIFO with an output register, lane register | FIFO read directly into the data register |
| Writes | one transaction for each single-beat command, 4 outstanding | merged into 32-byte lines and 64-byte pairs, 16 transactions outstanding |
| A read behind writes | waits for its turn in one queue | passes writes it does not touch; waits for the B of one it does |

The contract seen by the core is unchanged: every byte reads as if commands ran in order, words return in order, and
the window, `run`, `idle`, `drained`, the reset request and the opening handshake work as in `ddr_axi4`.

**When a written line leaves:** when it is full, when a write to another line comes, when a read wants it, or 6 client
clocks after its last beat. So the host sees a write a little later than before, never out of order. Merging needs
writes no more than 6 client clocks apart.

## Design notes

- **Where the work is done.** The window check, the split into bursts, the lanes, the room in the read FIFO and the order
  rules are all settled on the client's clock. A read crosses once each way.
- **Unregistered FIFOs.** The command and read FIFOs give their head straight from the RAM. The write pointer is
  published on the push's own edge, and the reader needs two more of its edges to act on it, so the entry has had a full
  reader period to settle. That path is bounded in `de25_lw.sdc`.
- **Which reads wait.** Up to 16 written lines are remembered until their B arrives. A one-line read compares the line, a
  longer one its 4 KiB block; one that leaves its block waits for every earlier write. A false match costs time only.
- **Writes after reads.** An AW carries the count of ARs before it and waits until they are answered.
- **A client reset in mid-write** can leave a line with no AW in the write FIFO. Once the port has closed, `drained` does
  not wait for it.
- **BUSY rises only for a command.** With RD and WE low it is 0, also while a long read delivers. RD or WE made from BUSY
  without a register is a loop.
- **A read waits when 12 reads have passed the oldest waiting write.**
- **A client must finish the write burst it began.** One that drops it (a core reset on `status[0]`) blocks the port until the
  shell's own reset. Finish it with byte enables 0.
- **`de25_axi_join`** grants AR and AW in turn, holds a grant until its ready, and sends W in AW order. Both masters must
  take every B and R without waiting for each other, as `ddr_axi4` and `ddr_ll` do.
- **`AP1`** (`MISTER_DE25_DDRAM2_AP`, off) sets AxUSER bit 0, the fabric EMIF's close-the-row flag, on one-beat reads.
  It helps random reads and costs reads that stay in a row. Leave it off on the HPS port.

## Simulated figures

`tb/de25/ddr_lat.sh` runs MemTest's `ddrlat` test, the one measured on the boards, against a model of the memory
controller. The controller's fixed delay was fitted to two board figures; the other rows are checks. ns, 125 MHz client:

| | 4-word random read | Single write, in order | Mixed round, cycles |
|---|---|---|---|
| DE10-Nano, measured | 172 | 16.5 | 403 |
| `DDRAM2` today, measured / model | 409 / 412 | 45 / 47 | 772 / 780 |
| `DDRAM2_LL` | 365 | 16 | 534 |
| `DDRAM2_LL` + `_FAST` 200 MHz | 290 (318 pessimistic) | 16 | 476 (499) |
| `DDRAM` today, measured / model | 457 / 452 | 72 / 72 | 991 / 943 |
| `DDRAM_LL` | 404 | 16 | 564 |

The pessimistic figures let only 5 of the controller's 11 modelled clock cycles speed up with the AXI clock. That split
is an estimate until a board run at 200 MHz.

## Timing

- `de25/de25_lw.sdc` bounds each Gray bus of `ddr_ll` to 3 ns of skew and every path out of a FIFO entry to 5 ns of data
  delay, and raises a critical warning when a crossing is missing or unknown. The data delay is a `set_data_delay`: a
  `set_net_delay` is invalid across the read mux, and an asynchronous clock group does not cancel a data delay (Timing
  Analyzer user guide 683243). The entry has two reader periods to settle: 7.5 ns at 266.67 MHz, 6.25 ns at 320 MHz.
- `ddr_axi4` closes at 112-119 MHz in fitted cores, so it never runs on the fast clock.
- The path to watch is on the client's side: address to hazard check to command FIFO in one client clock.

## Checks

| Script | What it covers |
|---|---|
| `tb/de25/ddr_ll.sh T` | random traffic at five clock pairs, alone and joined; `run` drops, reset requests, one-sided resets, a reset in mid-write; arm B, a client that reads only while BUSY is low; arm W, a write that waits behind many reads |
| `tb/de25/ddr_ll.sh F` | fifteen faults, each of which must be caught |
| `tb/de25/lp4b.sh L` | `de25_lp4b` with `ddr_ll` joined to the bridge's and the scaler's ports, through warm reboots |
| `tb/de25/top.sh`, run `vl100` | the whole shell with `MISTER_DE25_DDRAM_LL` |
| `tb/de25/ddr_lat.sh` | the table above; needs `DDRLAT_V`, MemTest's `rtl/ddrlat.sv` |
