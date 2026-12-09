# The DE25-Nano I2C probe

A framework core that scans the two FPGA-side I2C buses read-only. It looks for a path to the board's Si5332B clock
generator (U24) that the documentation does not show. The Si5332B's I2C is believed to reach only test pads. The HPS
side was scanned separately: only i2c1 is pinned out, and its only device is the LIS2DW12 at `0x19`.

This branch (`de25-i2c-probe`) is the Template core with the macro `MISTER_DE25_I2C_PROBE` set in
`Template_DE25.qsf`. Everything else is the framework, so the shell, the scan-out block and HDMI work as in any core.
Without the macro, the RTL preprocesses to `de25-framework`'s (the pin script then names two ports that do not exist).

**v1 ran on the board on 2026-12-08** (`board-run-20261208.txt`): the Si5332 answers at `0x6A` on CAM_I2C. **v2**,
below the v1 sections ("v2: a host-driven master on CAM_I2C"), replaces the scan with a master that Linux drives
register by register, with a write guard in RTL. The branch's `Template_DE25.qsf` now builds v2. v2 has not yet run
on a board.

## What it does

`sys/de25/de25_i2c_probe.sv` is an I2C master on `clk_lw` (V16, 50 MHz). It drives both lines open-drain only (a
pull to 0 or released, never a driven 1), at 50 kHz (100 kHz if V16 were 100 MHz). It scans two buses, one after the
other, 100 ms after the fabric's release, and again on request:

| bus | pins (manual table 3-7) | expected |
|---|---|---|
| 0 CAM_I2C | SCL `BP2`, SDA `BP1`, 3.3 V | nothing without a MIPI module; perhaps no pull-ups at all |
| 1 HDMI_I2C | SCL `BT1`, SDA `BW2`, 3.3 V | the ADV7513 (`0x39`, and its maps `0x38`, `0x3C`, `0x3F`), the AMC6821 fan controller (`0x2E`) |

For each bus:

1. **The HDMI bus is borrowed, never shared.** The probe raises a request to `de25_hdmi_out`. The table walker grants
   it only while idle with nothing due: after its first walk and readback, no host walk pending, no INT walk due.
   While granted, the walker starts nothing and its own pulls stay released. The probe's pulls reach the pins only
   while the grant is up. The probe waits two bit times after the grant, and drops the request only after it has
   released both lines. A walk the host asks for during the scan runs right after it. The grant is waited for at
   most 5 s (status bit 7).
2. **Idle check.** Both lines must read high for 1 ms. If SCL is low, the bus is abandoned. If SDA is low with SCL
   high, the probe clocks SCL nine times with SDA released, sends a STOP, and checks again. A second failure abandons
   the bus.
3. **Address scan, 0x03 to 0x77.** Each address gets START, address+READ. On an ACK, the probe reads one byte, NACKs
   it, and sends STOP. On a NACK it sends STOP. No write of any kind here, not even a zero-length one.
4. **Identity reads.** These go to every responder that is not a known device, at most two per bus. The Si5332 needs
   a register address before a read, so this step makes the only write the probe ever does: the one-byte register
   pointer. Each register is START, address+WRITE, the register address, repeated START, address+READ, one byte,
   NACK, STOP. No data byte ever follows the pointer. The guard is checked again immediately before every
   address+WRITE.
   - **Known devices** never get a pointer write. They are the ADV7513 maps `0x39`, `0x3F`, `0x38` and `0x3C`, the
     DDC addresses `0x50`, `0x30` and `0x3A`, and the AMC6821 `0x2E`. The fan controller is on this bus, and the
     walker writes it at the first walk.
   - **The registers read:** `0x00`, `0x05`, `0x06`, `0x07`, `0x08`, `0x0D`, `0x0E`, `0x0F`, `0x10`, `0x11`, `0x12`,
     `0x17`, `0x18`, `0x19`, `0x21` and `0x23`. These are the Si5332 common registers (Skyworks *Si5332 Reference
     Manual* rev 0.6, §10 and Table 11.1): one 8-bit address space with no page register, DEVICE_PN_BASE `0x0D`,
     DEVICE_REV `0x0E`, DEVICE_GRADE `0x0F`, FACTORY_OPN `0x10`-`0x12`, DESIGN_ID `0x17`-`0x19`, and I2C_ADDR `0x21`,
     whose reset value is `0x6A`. USYS_STAT `0x07` reads `0x02` in ACTIVE. The manual gives no value for
     DEVICE_PN_BASE.
   - **Turning the pointer writes off:** the status word records whether they were used, and how many. They can be
     turned off before a rescan, below.
5. **Clock stretching** is honoured up to 10 ms (status bit 5). If a line does not do what the probe left it doing
   (a released `1` reads `0`), the bus is abandoned (status bit 6). After an abandoned bus, if a slave still holds
   SDA, the probe tries one nine-clock recovery. The lines are released and the HDMI bus handed back in every case.

## Reading the results

The results are 64 words in the scan-out page, bytes `0x100`-`0x1FF`, at LW `0x1_2100` (CPU `0x2001_2100`). The
framework's scan-out registers (`0x1_2000`-`0x1_203F`) are unchanged. On the board, as root, with the probe core
loaded and the fabric released (the host Main does this when it loads a core):

```sh
sh i2cprobe-read.sh              # waits for the first scan, then decodes both buses
sh i2cprobe-read.sh --raw        # the same, plus all 64 words
sh i2cprobe-read.sh --rescan     # scan again (pointer writes on), then print
sh i2cprobe-read.sh --rescan-noptr   # scan again with no pointer write at all
```

By hand, `devmem 0x20012100` must read `0x49324350` ("I2CP"); then `devmem 0x20012120` (CAM status) and
`devmem 0x20012180` (HDMI status).

| word (byte offset from `0x2001_2100`) | contents |
|---|---|
| 0 (`0x00`) | MAGIC `0x49324350` |
| 1 (`0x04`) | STATUS: 0 done (a full pass has completed), 1 busy, 2 identity reads on, 3 bus being scanned, 15:8 passes completed, 31:24 version (1) |
| 2 (`0x08`) | CTRL: reads bit 8 = pointer writes off. A store with 31:24 = `0xA5`: bit 8 sets that, bit 0 = 1 starts a rescan (`0xA5000001`, or `0xA5000101` with pointer writes off) |
| 3 (`0x0C`) | the bit rate in Hz at a 50 MHz V16 (50000) |
| 8-26 (`0x20`-`0x68`) | bus 0, CAM_I2C (block below) |
| 32-50 (`0x80`-`0xC8`) | bus 1, HDMI_I2C |

The block for each bus, as word offsets from its first word:

| offset | contents |
|---|---|
| +0 | STATUS: 0 scanned, 1 aborted, 2 SCL low at idle, 3 SDA low at idle, 4 nine-clock recovery issued, 5 stretch timeout, 6 SDA mismatch, 7 no grant from the HDMI walker, 15:8 responders, 23:16 pointer writes (saturating), 24 pointer write used, 25 more than 8 responders, 26 more than 2 identity targets, 27 identity reads skipped (off), 31:28 bus (1 CAM, 2 HDMI) |
| +1..+4 | ACK map: word k bit j = address 32k+j ACKed its address+READ |
| +5..+8 | the first 8 responders, two per word ([15:0], then [31:16]): bit 15 valid, 14:8 address, 7:0 the byte read |
| +9 | identity device 0: 6:0 address, 7 valid, 8 pointer write used, 9 address+WRITE NACKed, 31:16 one bit per register read cleanly |
| +10..+13 | its 16 register bytes in the order above, register i in word +10+i/4 at bits 8*(i%4) |
| +14, +15..+18 | identity device 1, the same |

**Reading the result:** an ACK at `0x6A` or `0x6B` (or at an unexplained address whose `0x21` reads its own
address) on either bus is the finding. Only the known devices on HDMI_I2C, and nothing or aborted-at-idle on
CAM_I2C, means the Si5332B is not on these buses either.

## Files

- `sys/de25/de25_i2c_probe.sv`: the master, the scan and the result words.
- `sys/de25/de25_hdmi_out.sv`, `sys/de25/sys_top_de25.sv`, `de25/de25_top.sv`: under the macro, the walker's grant,
  the result words' decode, and the CAM_I2C ports.
- `de25/de25_pins.tcl`, `de25/de25_banks.txt`, `de25/de25_lw.sdc`: the two CAM_I2C pins (bank 6F, unused by the
  baseline) and their false paths. Without the macro the ports do not exist.
- `probe/i2c/i2cprobe-read.sh`: the readout.
- `tb/i2cprobe/`: the bench.

## The bench

`tb/i2cprobe/run.sh` runs four scenarios under Icarus 12 (in `de25-tb-iv:local` when the host has none). Each one
runs the probe beside the real `de25_hdmi_out`, on bench slaves that count every write:

- **FULL**, at 250 kHz:
  - **Devices.** CAM has an unexplained device at `0x10` and a Si5332 model at `0x6B`. HDMI has the ADV7513's four
    maps, the fan controller, an EDID EEPROM at `0x50`, and a clock-stretching Si5332 model at `0x6A`.
  - **Scan and identity reads.** The checks are the ACK maps, the slots, the identity bytes against each model's
    registers, and exactly 16 pointer writes per identity target.
  - **No write beyond the pointer.** No write addressing of any known device, no data byte anywhere, and the
    monitors see no address+WRITE outside the allowed responders.
  - **The walker.** Its pulls never move while granted. A rewalk requested during the scan runs after it, ACKed
    throughout.
  - **A second scan** with pointer writes off makes no pointer write.
- **SC_CAM_LOW**: the CAM lines are pulled low, so status reads `0x1000000E` (aborted at idle). HDMI is scanned as
  in FULL.
- **SC_CAM_STUCK**: CAM SDA is held low, so the nine-clock recovery is tried and the bus is abandoned (`0x1000001A`).
- **SC_RATE**: at the build's 50 kHz, every SCL high and low lasts at least 10 µs.

## v2: a host-driven master on CAM_I2C

v1 proved the Si5332 is on CAM_I2C. v2 lets Linux read any register, and write the four scratch registers, with no
rebuild per experiment. Its build sets `MISTER_DE25_I2C_HOST` beside `MISTER_DE25_I2C_PROBE`. The PROBE macro still
gives the CAM_I2C ports, pins and false paths. HOST swaps v1's scan for `sys/de25/de25_i2c_host.sv` in the same LW
words. HDMI_I2C drops out: the walker's request input is tied low, so it is the walker's alone, as in the framework.
Without HOST the branch builds v1. Without either macro the RTL is the framework's.

The master is v1's open-drain bit engine on `clk_lw` (V16, 50 MHz). It runs at 100 kHz, or 50 kHz per command. It
honours clock stretching for up to 10 ms. It checks that SCL and SDA idle high for 100 µs before each START. If
SDA is held low, it clocks nine times, sends a STOP and checks again once.

### The write guard

Data bytes reach the bus only when every one of these holds. Each is checked in RTL, whatever the host writes:

1. **Whitelist** (`sys/de25/de25_i2c_guard.sv`). The slave must be `0x6A` and the register one of `0x09`-`0x0C`
   (USER_SCRATCH0-3: volatile, reset 0, no clock effect; *Si5332 Reference Manual* rev 0.6, Table 11.1).
   - **One data byte per write transaction** (`MAXN = 1`), so auto-increment can never reach an unchecked register.
     The guard checks the whole command when GO is taken. A second instance checks each data byte again just
     before it is sent, and the sequencer cannot emit a byte past `MAXN`.
   - **Widening it later** is a parameter: `WL` holds `N` ranges of `{slave, first, last}`, and `MAXN` sets the
     bytes per write. The bench proves a two-range, 16-byte instance as well. v2's build has the scratch range only.
2. **The key.** `UNLOCK` must hold `0x53435257` ("SCRW"). The end of every transaction clears it, reads included.
3. **The identity latch.** 10 ms after the release, before any host transaction, the master reads `0x0E`, `0x0F`,
   `0x10`, `0x11`, `0x12`, `0x21` and `0x07` from `0x6A` at 50 kHz. It compares them with `21 01 38 66 01 6A 02`,
   v1's board read (DEVICE_REV, DEVICE_GRADE, FACTORY_OPN, I2C_ADDR, USYS_STAT = ACTIVE). Any mismatch, NACK or
   bus fault turns writes off until the core is reloaded. This also keeps writes away from a camera-module device at
   `0x6A`. GO is ignored (STATUS bit 15) until the latch is done, which takes about 15 ms.
4. **No violation since the load.** Any refused write sets a sticky violation bit, and from then on every write is
   refused until the core is reloaded. That includes a write without the key.

**Not guarded:** pointer-only writes (START, address+W, register, STOP) and the pointer phase of a read may go to
any slave and any register. Reads may go anywhere. A refused write puts nothing on the bus: it is refused before
START. This follows `docs/DE25-SI5332.md` §7.1-§7.2, less its plan latch, which matters only once dividers are
written.

### The LW words

64 words at LW `0x1_2100` (CPU `0x2001_2100`), where v1's results were, in the scan-out page. The framework's
scan-out registers are unchanged. Word index (byte offset):

| word | name | contents |
|---|---|---|
| 0 (`0x00`) | MAGIC | `0x49324348` ("I2CH"; v1 reads "I2CP") |
| 1 (`0x04`) | INFO | 31:24 version (2), 23:16 whitelist ranges (1) |
| 2 (`0x08`) | CMD (rw) | 6:0 slave, 15:8 register, 19:16 count − 1 (1-16 bytes), 25:24 op, 28 = 50 kHz. Ops: 0 read (pointer write, repeated START, read count bytes, the last NACKed), 1 write (pointer, then count data bytes from WDATA; guarded), 2 pointer only, 3 bus recovery (nine clocks, STOP, idle check). Latched at GO. |
| 3 (`0x0C`) | GO (w) | bit 0 = 1 starts CMD. Ignored while busy or before the identity latch (STATUS bit 15) |
| 4 (`0x10`) | UNLOCK (rw) | write `0x53435257` to arm the next transaction (any other value disarms); reads bit 0 = armed |
| 5 (`0x14`) | STATUS | below |
| 6 (`0x18`) | COUNT | 15:0 host transactions finished, 31:16 of them refused |
| 7 (`0x1C`) | BUSW | 15:0 data bytes put on the bus since the load, 31:16 pointer bytes (the identity latch's 7 included) |
| 8, 9 (`0x20`, `0x24`) | RATES | 100000 and 50000: the two bit rates at a 50 MHz V16 |
| 10 (`0x28`) | LINES | 0 SCL, 1 SDA (synchronised), 2 SCL pulled, 3 SDA pulled; 11:8 step, 18:16 state |
| 11 (`0x2C`) | IDENT | 31 latch done, 30 identity OK, 29 running, 22:16 its slave (`0x6A`), 14:8 failed registers (bit i = the i-th of `0x0E 0x0F 0x10 0x11 0x12 0x21 0x07`), 2:0 index |
| 12-15 (`0x30`-`0x3C`) | WL | whitelist ranges 0-3: 22:16 slave, 15:8 first, 7:0 last register (`0x006A090C`) |
| 16-19 (`0x40`-`0x4C`) | RDATA | the bytes read: byte i at word 16 + i/4, bits 8(i%4)+7..8(i%4); cleared at GO |
| 20-23 (`0x50`-`0x5C`) | WDATA (rw) | the bytes to write, the same layout; not writable while busy |

STATUS (cleared at each accepted GO, except the latch bits 21-23):

| bit | meaning |
|---|---|
| 0, 1, 2 | busy; done; ok (the whole transaction ACKed) |
| 3, 4, 5, 6 | NACK of address+WRITE; of the register pointer; of a data byte; of address+READ after the repeated START |
| 7, 8, 9 | stretch timeout (10 ms); SDA mismatch (a released line read low); bus stuck (SCL low, or SDA low after the recovery) |
| 10, 11 | refused: not whitelisted (slave, register range or count); refused: no key |
| 26, 27 | refused: the identity latch failed; refused: a violation was already latched |
| 12 | a nine-clock recovery was issued |
| 13, 14, 15 | armed now; this transaction ran at 50 kHz; a GO was ignored |
| 20:16 | bytes done (data bytes ACKed, or bytes read) |
| 21, 22, 23 | identity latch done; identity OK; violation latched (writes off until reload) |
| 25:24 | the op of the last transaction |

One read by hand: `devmem 0x20012108 32 0x00000D6A` (register `0x0D`, 1 byte), `devmem 0x2001210C 32 1`, then
`devmem 0x20012114` until bit 0 is clear and bits 2:0 read `110`, then `devmem 0x20012140`, whose bits 7:0 hold the byte.

### The host tool

`probe/i2c/si5332.sh` (busybox sh and devmem, as root). Before touching the window, it checks that `fpga0` is
`operating`, `SHELL_MAGIC`, the release bit, MAGIC `I2CH` and version 2, and it waits for the identity latch.

- `status`: the identity latch, the violation bit, the counters, the line levels and the last STATUS.
- `read <reg> [n]`: n registers from reg, in reads of at most 16 bytes. A multi-byte read relies on the device's
  auto-increment, which the Si5332 manual does not document. Compare against single reads before trusting it.
- `dump [file] [--multi] [--full]`: `0x00`-`0xC1` (`--full`: to `0xFF`), each register in its own transaction
  (pointer write, repeated START, one byte). The range is read twice, and any byte that differs between the passes
  is flagged `*` and listed. NACKed or failed reads show `NA`, with their STATUS. The file ends with the count of
  data bytes put on the bus during the dump, which must be 0. `--multi` uses 16-byte reads. Default file:
  `/root/si5332-dump-<date>.txt`.
- `scratch-test`: reads `0x09`-`0x0C`, then writes `A5 5A C3 3C`, then the complement of the values found, then
  the values found (the restore). Each byte is a keyed one-byte write, read back after each pattern. It expects
  exactly 12 data bytes on the bus.
- `guard-test`: the refusals, live. It tries an unkeyed scratch write, a keyed write to `0x08`, and a keyed scratch
  write after those. All three must be refused with 0 data bytes on the bus. **It latches the violation: writes stay
  off until the core is reloaded.** Run it last.
- `recover`: the bus recovery op. Env: `SI_ADDR` (reads only, default `0x6A`), `SI_SLOW=1` for 50 kHz.

### The v2 bench

`tb/i2cprobe/run-host.sh` (Icarus 12, in `de25-tb-iv:local` when the host has none) runs `i2c_host_tb.sv` against
`si5332_model.sv`. The model has 256 registers behind an auto-incrementing pointer, the board's identity values,
writable scratch at `0x09`-`0x0C` and read-only registers elsewhere. It counts every data byte it receives, and those
to read-only registers separately. It can NACK pointers from `0xF0`, data bytes, or address+READ, and it can
stretch SCL. An EEPROM-like counting slave sits at `0x50`, and a bus monitor flags any data byte outside
`0x6A:0x09-0x0C`.

Five scenarios, all PASS (2026-12-08):

- **HOST**, 7748 checks:
  - **The guard alone, exhaustively.** 128 slaves × 256 registers × n 0-16 against a reference: 0 mismatches, and
    exactly 4 commands allowed (`0x6A`: `0x09`, `0x0A`, `0x0B`, `0x0C`, one byte each). A two-range, `MAXN = 16`
    instance matches its own reference as well, which proves the widening parameter.
  - **The identity latch.** Seven pointers and seven reads, no data byte; IDENT `0xC06A0006`.
  - **Reads of 1 to 16 bytes**, and one of 16 bytes at `0xE8`, each compared byte for byte with the model, with
    RDATA past the count reading 0. SCL high and low last at least 5 µs at 100 kHz and at least 10 µs at 50 kHz.
  - **Pointer-only writes** to `0x6A:0x21` and `0x50:0x06` go out, with no data byte.
  - **Scratch.** Four keyed one-byte writes (`AA BB CC DD` to `0x09`-`0x0C`) are read back as `0xDDCCBBAA`. The
    key clears after a write and after a read, and a wrong key does not arm.
  - **The refusals.** A keyed two-byte write inside the scratch range is refused by the guard (bit 10) and latches
    the violation. After it, a correct keyed one-byte scratch write is refused for the violation alone (bit 27).
    Then come 7680 writes: 5 slaves (`0x6A`, `0x6B`, `0x50`, `0x00`, `0x7F`) × all 256 registers × n {1-5, 16}.
    Every one is refused, every non-whitelisted one also by the guard. No START, and the model's write counter is
    unchanged.
  - **NACKs.** Address+WRITE (absent slave), pointer (model NACKs from `0xF0`), data byte (the master stops after
    it), and address+READ, each flagged in its own bit.
  - **Stretching and recovery.** 1.5 µs stretching is honoured. A 12 ms stretch times out at 10 ms with the lines
    released, and the recovery op then clears the bus. A GO while busy is ignored and flagged.
  - **The totals.** BUSW data = model = monitor = 5 (four scratch bytes and the NACKed one), with no byte to a
    read-only register.
- **SC_LOCK**, 10 checks: the first write after the latch is unkeyed and is refused by bit 11 alone, with nothing on
  the bus. A keyed write after it is refused by the sticky violation (bit 27).
- **SC_ID_BAD**, 9 checks: the model's `0x0F` reads `0x02`. IDENT shows mask `0x02` and identity not OK. A keyed
  scratch write is refused (bit 26), and reads still work.
- **SC_SDA_STUCK**, 7 checks: SDA is held low. The identity latch fails (mask `0x7F`). A read flags bus-stuck and
  recovery-issued, and the lines are released.
- **SC_SCL_LOW**, 7 checks: SCL is pulled low. The latch fails, a read flags bus-stuck with no recovery, and no START
  ever appears.

**Mutation check.** Eleven RTL mutants were run against the three main scenarios. Each turned at least one of them
red: guard always open, `MAXN` ignored, no key check, no whole-command guard, no relock, no violation latch,
identity ignored, identity always OK, ACK on every read byte, and stretching ignored. The bench caught one real bug
during development: the identity constants were in the wrong byte order. v1's bench (`tb/i2cprobe/run.sh`, four
scenarios) still passes.

**Framework benches.** `tb/de25/top.sh` arms x50, x100, z50, i50, v50, v100, o50 and o100, plus `hdmi.sh` and
`same16754.sh`, run on this tree with the macros off (the framework's shape): all PASS. On this branch the script
stops at its `ddr_svc` copy check before any arm runs, because `sys/ddr_svc.sv` already declares `ram_bcnt` as
`output reg` (57cea17). That is pre-existing and not touched here. The arms were run from an uncommitted copy that
relaxes only that check, and that adds two arms: `i2c`, the v50 configuration with `MISTER_DE25_I2C_PROBE` and
`MISTER_DE25_I2C_HOST`, and `i2c1`, with PROBE alone (v1). Both elaborate and pass. The verilator lint
arm cannot run here: no verilator on this host or in `de25-tb-iv:local`.

### The v2 build

`de25/tools/build.sh Template_DE25` with run-queue.sh's environment: Quartus Pro 26.3.0 Build 114, refclk 50 MHz,
slot 1 of 2, 2026-12-08. It exits 0 with no 332148. In the timing summary, the worst setup slack is +0.310 ns
(`hdmi_tx_clk`, as in v1) and the worst hold +0.001 ns (`pll_ddr`). `clk_v16`, where the master runs, has setup
+14.294 ns. The post-fit lint passes (lint-a5: PASS, 10 listed, the framework's usual), and so does stage 1 at
10 ns (worst 4.294 ns). The HPS IO hash is `DF9589F2…4B1F` at `0x6A374` (generation 1, the same as v1). The fit
uses 10,227 ALMs (22 %). CAM_I2C_SCL and CAM_I2C_SDA sit on `BP2` and `BP1` (bidir, 3.3-V LVCMOS, bank 6F).
`de25_i2c_host` builds with `N` 1, `WL` `6A:09-0C`, `MAXN` 1. The image is 1,703,936 bytes, sha256
`5df65f26…dc84b`, staged as `I2C_Probe2_20261208.rbf`.
