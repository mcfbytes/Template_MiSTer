# The DE25-Nano I2C probe

A framework core that scans the two FPGA-side I2C buses read-only. It looks for a path to the board's Si5332B clock
generator (U24) that the documentation does not show. The Si5332B's I2C is believed to reach only test pads. The HPS
side was scanned separately: only i2c1 is pinned out, and its only device is the LIS2DW12 at `0x19`.

This branch (`de25-i2c-probe`) is the Template core with the macro `MISTER_DE25_I2C_PROBE` set in
`Template_DE25.qsf`. Everything else is the framework, so the shell, the scan-out block and HDMI work as in any core.
Without the macro, the RTL preprocesses to `de25-framework`'s (the pin script then names two ports that do not exist).

**Nothing here has run on a board.** The bench results are in "The bench" below.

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
