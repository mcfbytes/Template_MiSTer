# Pin scan board run, 2026-12-09

Board: the owner's DE25-Nano, with nothing on the GPIO headers. `pinscan.sh raw` was read twice (`raw.txt`).
The tool's `scan` table and `watch` printed no rows on the board: BusyBox awk has no `2 ^ n` (no libm).
The raw counts below are read directly; the table needs a host awk, or `2 ^ gl` replaced by a literal.

| channel | pin | count per gate (x3, both reads) | meaning |
|---|---|---|---|
| 0 | BF23 CLOCK2_50 | 1048576 | gate reference, exact by construction |
| 1 | DJ35 CLOCK0_50 | 1048576 | 50 MHz, 0 ppm against BF23 (same HSDIV1) |
| 98 | V16 (internal) | 16777216 | 50 MHz, 0 ppm against BF23 (ID1 ÷50, same VCO) |
| 2-97 | every other scanned pin | 0 | quiet: no clock and no chatter |

Result: OUT0B and OUT3B reach none of the 96 scanned pins (bank 2A spares, named-unused nets, both GPIO headers).
They go nowhere, to a test pad, or to pins this scan cannot read (MIPI D-PHY, HPS).
