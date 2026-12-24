# Owed: the serial port (`MISTER_DE25_UART`, `docs/DE25-UART.md`)

The module's bench has passed: `sh tb/de25/uart.sh T` (3 seeds, plain and with the synchronisers' delay model) and `F` (all
33 faults red). The shell has the port since the merge of 2026-12-24 (`top.sh`, run `u50`). **Neither the Linux patch nor a
Quartus build nor a board run has been made.**
On a shared machine put each command behind its job limiter. The simulations need Icarus Verilog 12 or later, or docker
and `DE25_TB_IMAGE`.

`tb/de25/OWED-uart-linux.patch` waits for Buildroot_MiSTer. No file the DE10 build reads is changed, so
`tb/de25/de10_same.allow` needs no entry.

## 1. The shell

Merged. The numbers are settled: LW page `0x1_8000`, `SHELL_CAPS` bit 10, `f2h_irq[22]`. Without the macro `UART_CTS` and
`UART_DSR` now read 1 (the framework audit's item C24). Still open: `de25/tools/port-check.py --pre` could print an info line
when `emu`'s `CONF_STR` has `UART` or `MIDI` in its first field and the qsf lacks the macro, and the reverse.

## 2. Runs owed

| Command | Expected |
|---|---|
| `de25/tools/lint-a5.sh --strict` | as before: no initial value sits inside an always block |

**Quartus**, one core with the macro and without: the real size (estimate 200 to 280 ALMs, 2 M20K); both RAMs as M20K; the
LW read path, which has one more multiplexer; `pin_sync` among the cells `de25_lw.sdc` finds. No new SDC line is expected.

**Linux**: apply the second patch, build the kernel module and the device tree, `make check` of the repository. Then on the
board attach and detach 1,000 times with a reader and a writer open, and load a core while `pppd` holds the port.

**The detach with output unsent** (the module's `de25_serial_stop_drain`, traced in 7.4, not compiled). A core that keeps
`UART_RTS` off; `stty -F /dev/ttyS1 2400 crtscts`; a program writes 4 KiB and is killed with KILL; at once write `0` to
`serial`, and in a second run a core's name to `load`. Expected: the `0` returns within 0.5 s, and the load takes as long as
without the program. Again without `crtscts` at 1200 baud, and with the program alive. Then attach and read
`/sys/class/tty/ttyS1/closing_wait`: 3000 as before.
The test must fail (up to 30 s) with the call of `de25_serial_stop_drain` taken out.

**Board, in this order:**

1. A core with the macro; `echo 1 > /sys/class/misc/de25-fpga-load/serial`; set loopback with `TIOCMSET` (`TIOCM_LOOP`);
   send; the line's count in `/proc/interrupts` rises. This confirms SPI 39.
2. Loopback at each rate of the cores (110 to 3125000), 10 MB at the fast ones: no error, no byte lost.
3. The time of one LW read and one LW write. They replace the assumed figures in the document.
4. 1,000,000 pairs of an SCR store and an SCR read: each read returns its store. Needs a test program that maps the page,
   with the port detached.
5. **One way only, host to core, 20 MB at 3.125 Mbaud**: no "nobody cared" or "Disabling IRQ" in the kernel's log.
6. Twenty core loads with MidiLink, PPP and a console running.
7. NES or Minimig with MIDI into FluidSynth; then modem mode; then PPP with ao486.
8. 3.125 Mbaud both ways (StudioII, or ao486's turbo mode): bytes lost and CPU load.

## 3. What differs from the design, and why

| Design | Now | Reason |
|---|---|---|
| `altr,16550-FIFO128`, transmit watermark registers AFR and TX_LOW | `ns16550a` with `fifo-size` 128, no watermark | that type's interrupt handler reports every transmit-only interrupt as unhandled; the kernel would disable the line after 100,000. Read in 7.4: `serial8250_tx_threshold_handle_irq`, `serial8250_interrupt`, `note_interrupt` |
| status reads clear their bits | they clear only what they returned | the read word is one clock old: an overrun or a line change in that clock would have been lost |
| RTS falls away at the trigger | at 96 bytes | at trigger 1 (MIDI, and every rate below 2400) the core would stop after each byte |
| LSR bit 7 with any error | only with the FIFOs on | LSR can then not read `0xFF` at an open, where the driver takes it for "no UART" |
| DTR returns as DSR and DCD in loopback, MCR 3:2 stored only | OUT1 as RI, OUT2 as DCD | a 16550's own loopback |
| 16-bit count of lost bytes | 8 bits, stops at 255 | smaller |
| `tb/static.sh` needs a rule for line 22 | it does not | that script reads the DE10's top. `top_tb` checks this board's lines, and the patch adds this one |
| `SHELL_CAPS` bit 9 | bit 10 | proposed twice |
| the detach is a plain removal of the device | it drops unsent output first | the last close waits up to 30 s with the lock the hangup needs, and the load would wait with it |
| `rx_trig_bytes` 1 and 64 | `1` and `8` | the names of a plain 16550A for the same two codes |

## 4. Traces by hand

- **Bit length.** `tx_tmr` is loaded with 8D - 1 and the next bit is taken at 0: 8D clocks. The next character is loaded in
  the last clock of the stop bit, so frames follow each other without a gap.
- **D = 0.** `bit_n` wraps to 524287, 8 x 65536 clocks; `half_n` is its upper 18 bits, 262143, 4 x 65536. For every other D
  that is (8D - 1) / 2 rounded down, 4D - 1.
- **Sampling.** The start edge is seen in clock t, checked at t + 4D, bit k sampled at t + 4D + 8D(k + 1): its middle.
- **RBR.** `rd_q` in clock t takes the word and the FIFO steps. `rx_q` has the next byte at t + 2 and LSR shows it at t + 3,
  the earliest clock of the next read.
- **A byte into an empty FIFO.** Written in clock t, in `rx_q` and counted at t + 2, in LSR and RBR at t + 3, together.
- **A byte stored.** `tx_cnt` counts it at t + 1, LSR and IIR show it at t + 2; a read after the store's answer is at t + 3.
- **THRE test of the driver.** IER 0 to 2 with an empty FIFO sets the cause; IIR reports and clears it; IER 0, then 2, sets
  it again. Both reads say "pending", so the driver does not start its timer.
- **A detach during a close** (7.4). The closer holds `tty_lock` in `tty_wait_until_sent`: first for the buffer, which
  `tty_driver_flush_buffer` empties, waking it; then in `uart_wait_until_sent` for the chip, which returns when the tty
  has `TTY_IO_ERROR`. With `CRTSCTS` that second wait has the full 30 s too, so the flush alone is not enough. Only the last
  close waits, so no other writer can refill the buffer. A close that starts later finds `closing_wait` at "none". The
  hangup then gets the lock. The next open clears `TTY_IO_ERROR`, and the detach puts `closing_wait` back.
- **Overfill.** The driver writes 128 bytes only when LSR.THRE is 1, which is "FIFO empty". So no byte can be dropped.

A text check of this branch counted `begin`/`end`, `case` and brackets, and showed that each of the 33 faults changes one line.
