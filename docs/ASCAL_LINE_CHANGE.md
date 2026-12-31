# The scaler's change from one line to the next

`sys/ascal.vhd` copies each line of the picture from its burst buffer into one of four line buffers, pixel by pixel. In upstream's
text three things of the next line are taken at once when a copy begins, while the last pixels of the old line are still in the
pipeline, or before. They then go wrong when a line's copy ends late:

| what | upstream | what goes wrong |
|---|---|---|
| the mark "first pixel of a line" (`o_first`), which copies a pixel to its left for the picture's edge | set as soon as the next line heads the queue; pixels are six clocks behind | the old line's last pixel is replaced by the word behind it: the first pixel of the next line, or padding |
| the line buffer's select, in the pipeline (`o_altx`) | reaches the write enable after 3 clocks; pixels take 17 | the old line's last pixels, up to about a dozen, go to the next line's buffer |
| the line buffer's select, at its source (`o_alt`) | read when a block's copy begins; it moves on when the next line wants to read | a whole block goes to the next line's buffer, when that line is asked for before the block's copy begins |

## The framework's text

Each travels with what it belongs to:

- **The select is queued with its block.** When a block's read is issued, `o_alt` goes into the queue beside `o_primv`, `o_lastv` and
  `o_bibv` (`o_altv`). The reader handles one line at a time and turns to the next only after the last block of this one has been issued,
  so at that moment `o_alt` is this block's line. The copy takes it from the head of the queue.
- **It goes beside the pixels.** From there it passes the same 16 stages as `o_copyv`, the pixels' write enable (`o_altxv`). It changes
  only in the gap between two blocks (a copy starts only when `o_copyv(0)` has been 0), and the gap reaches the write enable as a gap.
- **The mark goes the pixels' six stages** (`o_firsts_v`). It is given out in the gap, so it arrives at least one clock after the old line's
  last pixel and at least one before the new line's first.

There is no new condition to wait for, so no line starts later than before and nothing can stop. It costs about 80 registers.

## Simulated

`tb/de25/ascal_mark.sh` of the DE25 framework: the real `ascal`, 1920x1080p60, memory at 100 MHz. For every pixel written it checks the
line buffer against the one the block was read for, and for every line the mark. Wrong pixels in one frame of a framebuffer,
2048-byte bursts, latency 8 clocks plus 0 to 8:

| framebuffer | single late reads | upstream | framework |
|---|---|---|---|
| 1920x1080, 32 bits | none | 18 | 0 |
| 1920x1080, 32 bits | one in 16, 100 clocks later | 717 | 0 |
| 1920x1080, 32 bits | one in 16, 200 clocks later | 13,146 | 0 |

With only one of the three put back as upstream has it (200 clocks): the mark 346, the select in the pipeline 1,766, the select at its
source 11,165 wrong pixels.

Upstream's file with upstream's settings (256-byte bursts, a plain in-order memory) shows the mark's fault too:

| framebuffer | latency, 100 MHz clocks | upstream | framework |
|---|---|---|---|
| 32 and 64 wide, 32 bits | 16 to 32 at random | every line's last pixel | 0 |
| 1920x1080, 32 bits | 16 to 32 at random | 139 lines' last pixel | 0 |
| 1920x1080, 32 bits | 8 to 24 at random; steady 24 | 0 | 0 |
| 1280x720, 32 bits; 1920x1080, 16 bits | 16 to 32 at random | 0 | 0 |

At 8 and 16 bits the mark comes too early as well, but on a pixel that is no longer shown.

At 1920x1080 a core's own picture is the same in either text, pixel by pixel: nearest and every filter, up and down, interlaced, low
latency, with bursts of 256 and 2048 bytes; and so are rotated and scaled framebuffers but for the last column.

Random sizes and latencies (`tb/de25/ascal_eq.sh`, output lines of a few hundred pixels) find more: with 2048-byte bursts upstream's
text goes wrong in a core's own picture too, 17 to 4,915 pixels in the frames compared, and most of them flicker. Every case where the two texts
differ was compared with the same case behind the quickest memory: the framework's text gives that picture, upstream's does not.
Left out: an input larger than the output in a core without the downscaler (`DOWNSCALE` false). Neither text gives a steady picture there,
not even behind the quickest memory.

**The limit.** When the memory cannot deliver the picture at all (1920x1080 at 32 bits with one read in 16 400 clocks late, or with
256-byte bursts and 200 clocks), the picture is wrong in either text: lines are not read in time. Not tried on a board yet.
