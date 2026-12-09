# DE25-Nano Si5332 test kit (read-only)

Does your DE25-Nano's Si5332B clock generator (U24) answer on the FPGA's `CAM_I2C` pins (SCL `BP2`, SDA `BP1`) at
address `0x6A`? On the reference board it does, and its whole clock plan reads back over that bus. This kit checks a
second board in about two minutes. Results go to
[mcfbytes/Buildroot_MiSTer#318](https://github.com/mcfbytes/Buildroot_MiSTer/issues/318).

**It is read-only.** The test writes nothing to the clock chip. The core can write only the chip's four user-scratch
registers (`0x09`-`0x0C`), guarded in RTL behind a key, and the kit never uses that path. A reboot restores the Menu.

## What you need

- A DE25-Nano booted from the
  [de25-test-20261208](https://github.com/mcfbytes/Buildroot_MiSTer/releases/tag/de25-test-20261208) card, reachable
  over SSH as root (password `1`).
- Nothing on the MIPI camera connector (if something is plugged in, say so in your report).

## Files

| file | what |
|---|---|
| `I2C_Probe2_20261208.rbf` | the probe core (in the release zip; built from this branch, see below) |
| `si5332.sh` | the host tool: `status`, `dump` and other reads through the core (BusyBox sh + devmem); in the repo it is `../si5332.sh` |
| `run.sh` | does everything below in one go and saves the results |
| `compare.sh` | compares your dump with `reference-dump.txt` and prints PASS or the differing registers |
| `reference-dump.txt` | the reference board's dump, registers `0x00`-`0xC1`, 2026-12-08 |
| `SHA256SUMS` | checksums; `run.sh` checks them first |

## Run it

From your PC, copy the unzipped kit folder to the card, then run it on the board:

```sh
scp -r si5332-kit root@<board>:/media/fat/
ssh root@<board> sh /media/fat/si5332-kit/run.sh
```

It stops the Menu, loads the core, runs `status` and `dump`, compares, and saves everything in
`/media/fat/si5332-kit/results-<date>/`. Then `reboot` the board.

The same steps by hand, if you prefer:

```sh
killall MiSTer; sleep 1
cp /media/fat/si5332-kit/I2C_Probe2_20261208.rbf /run/fpga/p.core.rbf
echo p.core.rbf > /sys/class/misc/de25-fpga-load/load
sleep 5
cat /sys/class/fpga_manager/fpga0/state          # operating
devmem 0x20010000                                # 0x41355348
devmem 0x20010014 32 1                           # release the fabric
sh /media/fat/si5332-kit/si5332.sh status
sh /media/fat/si5332-kit/si5332.sh dump /media/fat/si5332-dump.txt
sh /media/fat/si5332-kit/compare.sh /media/fat/si5332-dump.txt
reboot
```

## Reading the result

- `status` prints **`identity latch: OK (… read 21 01 38 66 01 6A 02)`**: a Si5332 answers at `0x6A` on `CAM_I2C`.
- `compare.sh` prints **`RESULT: PASS`**: same part, same factory clock plan, byte for byte.
- **`RESULT: DIFFERENT`**, or identity differences: a different factory part or plan. Interesting; please post it.
- **NACKs, `identity latch: FAILED`, or read failures:** your board isn't wired this way. Just as useful to know.

`compare.sh` ignores the scratch registers. If the chip was trimmed since power-up (only the v3 probe does that),
`0x35` and `0x4E`-`0x5F` differ; power-cycle and run again.

## Please post on #318

`si5332-status.txt`, `si5332-dump.txt` and `compare.txt` from the results folder, plus the U24 marking and the model line
from your box label (for example "DE25-Nano (0C)" or "DE25-Nano (EN30A)"), if you can read them. Do not post
serial or lot numbers.

## Build the core yourself

The core is the Template core with the DE25 framework, plus the probe under the macros `MISTER_DE25_I2C_PROBE` and
`MISTER_DE25_I2C_HOST` (set in `Template_DE25.qsf`). Branch `de25-si5332-test` of mcfbytes/Template_MiSTer is commit
`ef9274f` plus this folder, so its RTL is exactly what built the released image.

- The RTL: `sys/de25/de25_i2c_probe.sv` (the master), `sys/de25/de25_i2c_host.sv` (the host-driven transactions),
  `sys/de25/de25_i2c_guard.sv` (the write guard); their benches are in `tb/i2cprobe/`.
- Design, register map, guard and bench results: [`probe/i2c/README.md`](../README.md).
- Build: `de25/tools/build.sh Template_DE25` with Quartus Pro 26.3.0 Build 114 (the container setup is in `de25/README.md`,
  "Quartus container"). The released image is 1,703,936 bytes, sha256
  `5df65f269e6398106a448c85419179a000018f44b3bbf0327b7e503144bdc84b`. Your own build should behave the same but need
  not be byte-identical. To test it, put it in this folder as `I2C_Probe2_20261208.rbf`; the folder in the
  repo has no `SHA256SUMS`, so `run.sh` skips the check.

Later probes (v3, the live trim of `CLOCK1_50`) are on branch `de25-i2c-probe`; they can write the clock chip and
are not part of this kit.
