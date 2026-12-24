# The core's serial port on the DE25-Nano (`MISTER_DE25_UART`)

On the DE10-Nano the core's `UART_*` pins go to the HPS's second UART, Linux's `/dev/ttyS1`: modem, MIDI, PPP, console.
On this board that UART cannot reach the fabric without changing the HPS I/O hash, which every loaded core must share. So
the shell has a UART of its own, `sys/de25/de25_uart.sv`, on the lightweight bridge. Linux drives it with its standard
8250 driver, and the port is again `/dev/ttyS1`.

**Status (2026-12-24): in the shell; the module passes its bench, `tb/de25/uart.sh`, and `top.sh`'s run `u50`. Not built, not run
on a board, and the kernel's part is not merged.** The Linux patch and the runs owed are in `tb/de25/OWED-uart.md`. The macro is off by
default and costs nothing when off.

## In a core

1. Add `set_global_assignment -name VERILOG_MACRO "MISTER_DE25_UART=1"` to `<Core>_DE25.qsf`.
2. Keep the `UART...` or `MIDI` text of `CONF_STR`'s first field, after `` `SYS_LW_CAPS `` if the core has it.
3. Leave the core's `UART_*` logic as upstream wrote it. Where a port had compiled it out, take that out again.
4. Look at how the core samples `UART_RXD`, `UART_CTS` and `UART_DSR`. They come from registers on the 50 MHz clock and
   are asynchronous to the core's clocks, as on the DE10.

All six lines work, with break, 5 to 8 data bits, every parity and 1, 1.5 or 2 stop bits. MT32-pi does not: it needs the
user port, which this board lacks. Without the macro the core sees idle lines: `UART_RXD`, `UART_CTS` and `UART_DSR` at 1.

Cost, an estimate until the first synthesis: 200 to 280 ALMs, about 240 registers and 2 M20K. No PLL, no DSP.

## Pins

Levels are as on the DE10: data idles at 1, the four control lines are asserted at 0.

| `emu` pin | Direction | Host's side |
|---|---|---|
| `UART_TXD` | core to host | receive data |
| `UART_RXD` | host to core | transmit data |
| `UART_RTS` | core to host | CTS |
| `UART_CTS` | host to core | RTS |
| `UART_DTR` | core to host | DSR and DCD |
| `UART_DSR` | host to core | DTR |

The core's reset does not touch the port. Configuration and an HPS reset do: all pins to the core return to 1.

## Registers

One 4 KiB page at LW `0x1_8000` (CPU `0x2001_8000`), present when `SHELL_CAPS` bit 10 is 1. The registers are a 16550A's
with 128-byte FIFOs, one 32-bit word each, data in the low bits and 0 above. A store acts only as one whole word.

**Reads below `0x800` change the state.** This is the only such page in the shell. Nothing but the kernel driver may read
it: a tool that dumps the LW window must skip `0x1_8000` to `0x1_87FF`. A burst read returns words and changes nothing.

| Offset | Read | Write |
|---|---|---|
| `0x00` | RBR: the oldest byte, **removed**; 0 when empty. With LCR bit 7: DLL | THR; dropped when full. With LCR bit 7: DLL |
| `0x04` | IER 3:0. With LCR bit 7: DLM | the same |
| `0x08` | IIR; **clears THRE's cause if it reports it** | FCR |
| `0x0C` | LCR | LCR |
| `0x10` | MCR 5:0 | MCR |
| `0x14` | LSR; **clears the OE, and the PE, FE and BI, that it returned** | ignored |
| `0x18` | MSR; **clears the change bits that it returned** | ignored |
| `0x1C` | SCR | SCR |
| `0x800` | ID `0x54524155` ("UART") | ignored |
| `0x804` | VERSION `0x0001_0080`: version 1, 128-byte FIFOs | ignored |
| `0x808` | LEVELS `{0, bytes lost [23:16] (stops at 255), TX level [15:8], RX level [7:0]}` | ignored |
| `0x80C` | PINS: 5 `UART_DSR`, 4 `UART_DTR`, 3 `UART_CTS`, 2 `UART_RTS`, 1 `UART_RXD`, 0 `UART_TXD` | ignored |
| other | 0 | ignored |

- **FCR**: 0 FIFOs on (a change empties both; off means one byte deep), 1 empties RX, 2 empties TX, 7:6 the receive
  trigger: 1, 32, 64 or 126 bytes.
- **LCR**: 1:0 length, 2 stop bits, 3 parity, 4 even, 5 stick, 6 break, 7 divisor access.
- **MCR**: 0 DTR, 1 RTS, 2 OUT1, 3 OUT2, 4 loopback, 5 automatic flow control. In loopback the pins to the core idle and
  RTS, DTR, OUT1 and OUT2 come back as CTS, DSR, RI and DCD. A break is heard in loopback too.
- **LSR** bit 7 is an error in the *oldest* byte, and only with the FIFOs on. A real 16550 looks at the whole FIFO.
- **IIR**: `6` line status, `4` trigger reached, `C` timeout, `2` THRE, `0` modem status, `1` none, in that order.
- **Divisor**: one bit is 8 x D clocks of 50 MHz, exactly the DE10's D x 160 ns. Linux is told 100 MHz and computes the
  DE10's divisors. 31250 baud is exact, 115200 is +0.47 % on both boards. D = 0 counts as 65536.

**THRE's cause**, which the driver tests at every open:

| Event | Cause |
|---|---|
| the transmit FIFO becomes empty | set |
| IER bit 1 goes from 0 to 1 while it is empty | set |
| a byte is stored | cleared |
| an IIR read that reports `2` | cleared |
| both in one clock | set |

**Receive timeout**: four character times with bytes waiting, none arriving and none read. A read ends it.

**A start needs a falling edge.** A long break, or a stop bit that stays low, enters once. A low pulse shorter than half a
bit is ignored. When the FIFO is full the new byte is lost, OE is set and LEVELS counts it.

**Automatic flow control** (MCR bit 5): a character starts only while CTS is asserted. RTS is taken away at 96 bytes and
returns below that, whatever the trigger. A real 16550 uses the trigger level; at trigger 1 that would stop the core after
every byte. 32 bytes of room are left for a core that answers late.

**Interrupt**: `f2h_irq[22]`, high while an enabled cause stands. It is ordinal 15 of `docs/LW_BRIDGE.md`, the last of
the framework's own, and GIC SPI 39 by the device tree's rule 17 + N, which no board has confirmed yet.

## How a read can change something

The register bus has no read strobe. The page makes one from the bridge's read address channel: a register that is 1 in
the clock after a single-beat address of this page is accepted. `hps_lw_bridge_a5` samples the read word in just that
clock, so the FIFO steps on the edge that takes the word. Reads are at least three clocks apart and the FIFO needs two.

LSR, MSR and IIR are answered from registers one clock behind the events. A read therefore clears only the bits it
returned. An event of the last clock stays and shows in the next read.

The host's stores and reads use separate AXI channels. The page relies on the CPU keeping its accesses to one device in
order, which Arm requires of Device memory. A board test checks it.

## Linux

`tb/de25/OWED-uart-linux.patch` is for Buildroot_MiSTer. No new driver: `8250_of` is in the kernel already.

- **Device tree**: `ns16550a` with `fifo-size = <128>` and `auto-flow-control`, alias `serial1`. The UIO node `f2h-irq22`
  goes: UIO takes its interrupt when it binds, and the port could not be opened.
- **Not `altr,16550-FIFO128`.** For that type the driver uses a second interrupt handler, for a transmit watermark. It
  reads IIR twice and returns the result of the second read (`serial8250_tx_threshold_handle_irq`, 7.4). When only the
  transmitter needs service, the second read says "none", so the kernel counts the interrupt as unhandled. After 100,000 in a
  row it disables the line: with refills of 96 bytes, 9.6 MB one way, 14 minutes at 115200 baud or 31 s at 3.125 Mbaud. With
  `ns16550a` each refill is 128 bytes after the FIFO has emptied, with a short gap, as on the DE10.
- **`de25-fpga-load` creates and removes the port.** The 8250 driver touches its registers at open, close and `ioctl`, and an
  access while the fabric loads wedges a CPU. So the module gets a file `serial` beside `load`:

| Action | Result |
|---|---|
| write `1` | checks `SHELL_MAGIC`, `released`, `SHELL_CAPS` bit 10 and the page's ID, then creates the port. `-EBUSY` during a load, `-EIO` after a failed one, `-ENODEV` without the lane, `-ENXIO` if the 8250 driver refuses it. Already there: success |
| write `0` | removes it; open handles are hung up. Already gone: success |
| read | `absent` (no device tree node), `detached` or `attached` |
| write to `load` | removes the port first, whatever the host program did |

  Writing `1` reads the fabric. It is the caller's promise that a core is loaded and answers.
- **The detach does not wait for unsent output.** The last close of a tty waits for its bytes to leave, up to 30 s
  (`closing_wait`), and holds the lock that the hangup needs. A program that `uartmode 0` killed would so hold up the
  detach, and the core load with it: 17 s for a full buffer at 2400 baud, the whole 30 s when the core keeps `UART_RTS`
  off and the program uses `CRTSCTS`. So the detach first throws the unsent bytes away and marks the tty as failed. Both
  waits then end within one poll, a fifth of a character's time (20 ms at 110 baud). The bytes lost are those that the
  leaving core had not taken.
- `closing_wait` stays 30 s at all other times, as on the DE10. With `none`, `echo text > /dev/ttyS1` would lose its end.
  A switch of mode without a detach can therefore wait in the new program's open, as on the DE10.
- While detached, `/dev/ttyS1` still opens, and reads and writes fail. **Never run `setserial /dev/ttyS1 autoconfig`**: it
  probes the remembered address even then.
- `/sys/class/tty/ttyS1/rx_trig_bytes` speaks of a plain 16550A: `1` is 1 byte, `4`, `8` and `14` are 32, 64 and 126 here.
- Never put `console=ttyS1` on the command line.

**Time.** The bridge's cost was not measured for LW. With the H2F bridge's 480 ns a write and 920 ns a read, an interrupt
costs about 3.8 us, a received byte 1.84 us and a sent byte 0.48 us:

| Baud | One byte | Room after the interrupt at 64 | One core, receiving | One core, sending |
|---|---|---|---|---|
| 31250 | 320 us | 20.5 ms | 0.6 % (1.8 % at trigger 1) | 0.2 % |
| 115200 | 86 us | 5.5 ms | 2.2 % | 0.6 % |
| 921600 | 11 us | 0.72 ms | 17 % | 4.5 % |
| 3125000 | 3.2 us | 0.20 ms | 59 % | 16 % |

A 3-byte MIDI message takes 0.96 ms on the wire. At trigger 64 the timeout adds 1.28 ms, as on the DE10; at trigger 1 a few us.

## Main: what the host program does

Main never maps, reads or writes the page. It uses `SHELL_CAPS` bit 10, the module's `serial` file and what it already
does on the DE10 (`uartmode`, the files in `/tmp`, command `0x3B`).

HAS_LANE: `SHELL_CAPS` bit 10 is 1 **and** the `serial` file exists. HAS_UI: HAS_LANE, and the core asks for a UART as on the
DE10 (a `UART` or `MIDI` token, or command `0x28`).

| State | Entered when | Main does, in this order | Next |
|---|---|---|---|
| U0 NONE | a core is adopted without HAS_LANE | shows no UART entry, whatever `CONF_STR` says; sends `0x3B` with mode 0; ignores a saved mode; runs `uartmode 0` only | U5 |
| U1 PROBE | the shell is released and identified, `CONF_STR` is read, HAS_LANE | writes `1` to `serial` | U2 on success, U6 on an error |
| U2 IDLE | the port exists, mode 0 | sends `0x3B` with mode 0; runs `uartmode 0`; if HAS_UI, reads the saved mode and rates and sets MidiLink's flag files (below), also for mode 0 | U3 if the mode is not 0; U5 |
| U3 SWITCH | the saved mode, or the user, asks for mode m and rate r | runs `uartmode 0` and waits for its end; removes MidiLink's flag files and creates the one for the MidiLink mode (below); writes `/tmp/UART_SPEED`, `/tmp/CORENAME`, `/tmp/RBFNAME`; writes `rx_trig_bytes`: `1` for mode 3, else `8`; sends `0x3B` with m and r, modes 4 and 5 as 1; runs `uartmode m` | U4; U2 if m is 0 |
| U4 RUN | `uartmode m` has returned | nothing; "Reset UART connection" and a core reset repeat U3, as today | U3; U5 |
| U5 LEAVE | a core load, the menu or a reboot is next | runs `uartmode 0` and waits for its end; writes `0` to `serial`; goes on with the load | U0 or U1 after a good load; U1 if the old core still runs (rule 3); U6 after any other failure |
| U6 FAILED | `serial` refused | logs the error; then as U0; asks again only after the next load | U5 |

1. **`uartmode 0` before the detach.** It finds the programs by who holds `/dev/ttyS1`, and MidiLink spins on a hung-up
   port. The module would detach anyway; this order keeps the programs from being left behind.
2. Write `rx_trig_bytes` at every switch: it empties the FIFOs, and the driver leaves it at 1 after any rate below 2400.
3. **A refused load leaves the old core running, but the port is detached.** Before U5 Main reads `generation`; `completed`
   must equal it, or somebody else's load is in flight. If writing `load` fails, Main waits until the two are equal again:
   - `generation` has not moved (`EBUSY` because another process has a fabric window mapped; a bad name): the old core runs.
   - The error is `ENOENT` and it moved by one: no such file, the old core runs.
   - The error is `EBUSY` and it moved: somebody else's load went through or failed. Start as after any load of a new core.
   - Any other error: the fabric is not usable. U6.

   Where the old core runs, Main goes to U1 once the shell answers again, and U2 takes the mode, the MidiLink mode and the
   rates that were in force before U5 instead of the saved ones.
4. If Main starts and `serial` reads `attached`, a previous Main left it. Writing `1` succeeds; go on at U2.
5. A core reset through GPO needs nothing for the port.
6. Main computes no divisors. Rates and labels come from `CONF_STR` as on the DE10.

**The saved mode**, `uartmode.<core>`, is one 32-bit word: the UART mode m in bits 7:0, the MidiLink mode k in bits 15:8. The
DE10's corrections come first: m = 4 with k outside 4 to 6 takes k = 4; m = 3 with k above 3 takes k = 0; any other m takes
k = 0. `uartspeed.<core>` is three 32-bit rates: for modes 1 and 2, for mode 3, and for modes 4 to 6. The third at 0
means the core's first UART rate, and a rate the core does not list means the first of its list.

**When the user picks a new m** the DE10 derives k from the one in force: m = 4 takes 6 if k was 2, else 4; m = 3 takes 2 if k
was 6, 0 if k was 4 or 5, else keeps k. Any other m keeps k.

**MidiLink's flag files.** MidiLink reads them when it starts, so they are set after `uartmode 0` and before `uartmode m`.
Main removes `/tmp/ML_FSYNTH`, `ML_MUNT`, `ML_USBMIDI`, `ML_UDP`, `ML_TCP`, `ML_UDP_ALT`, `ML_TCP_ALT`, `ML_SERMIDI` and
`ML_USBSER`, all in `/tmp`, then creates one empty file. k = 6 without `/dev/ttyUSB0` counts as 4.

| k | 0 | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|---|
| File | `ML_FSYNTH` | `ML_MUNT` | `ML_USBMIDI` | `ML_UDP` | `ML_TCP` | `ML_UDP_ALT` | `ML_USBSER` |

## What can go wrong

| Failure | What happens |
|---|---|
| Something loads the FPGA without the module | a live port during a load: a wedged CPU. The rule "one writer" stays |
| `serial` = 1 with nothing in the fabric | the module's first read is fatal. Main asks only after its own checks of the shell |
| The interrupt number is wrong | nothing moves, or in lumps; the line's count in `/proc/interrupts` stays at 0 |
| Linux is late and the core ignores RTS | bytes lost, OE, counted in LEVELS; as on the DE10 |
| A tool reads the page | a byte or a status bit is gone |
| A program dies with output unsent and the core takes nothing | the detach drops the output; the load does not wait |
