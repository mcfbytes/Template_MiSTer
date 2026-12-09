# Route A, reconfigurable pll_pix: board run 2026-12-09

Fit 10's image (`Probe_CLK_RU_DE25.core.rbf`, sha256 `a65c3f8d…`), loaded on the "(0C)" reference board with the
host Main stopped. `rutest.sh` drives the sequencer's debug window (LW `0x1_2200`); the v3 counter measures pll_pix
against BF23 (f = 50 MHz × 2^24 / count). Raw output: `run1.txt`; PLL registers after the run: `regs.txt`.

| M | N | C | target (MHz) | measured (MHz) | error (ppm) |
|---|---|---|---|---|---|
| 297 | 5 | 20 | 148.5 (compiled) | 148.500007 | +0.05 |
| 297 | 5 | 40 | 74.25 | 74.250004 | +0.05 |
| 216 | 4 | 100 | 27 | 27.000000 | −0.02 |
| 208 | 4 | 40 | 65 | 64.999999 | −0.02 |
| 192 | 4 | 32 | 75 | 74.999998 | −0.03 |
| 297 | 5 | 20 | 148.5 | 148.499981 | −0.13 |

- pll_pix locks from V16's ungated pad, and relocks after every change; the sequencer: 5 starts, 5 done, 0 timeouts,
  0 retries. ddr and audio PLLs never lost lock.
- C1 (`HDMI_TX_CLK`) is written with C0's counts and keeps its compiled phase bits (`0x60` read back).
- No Si5332 writes: data bytes 0; the v3 restore at load found nominal (0 steps).
- Not checked: a picture (nobody watching), and C1's phase per mode (open item 1 of inventory §2.4).
- The debug window returns each read one read late: read a word twice.
