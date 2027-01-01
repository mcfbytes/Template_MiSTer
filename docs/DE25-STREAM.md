# The core's sound for Linux on the DE25-Nano (`MISTER_DE25_STREAM`)

The final audio mix goes to the ADV7513 only; the HPS cannot read it. With this macro the shell also writes it to a ring
in reserved HPS DDR, with a header that says which picture HDMI shows. A Linux program that records or streams the
machine reads both with plain loads: no fabric register, no interrupt, no change in Main.

**Status (2026-12-30): run on a DE25-Nano in builds of the Template, NES, SNES, C64 and other cores (Quartus Pro 26.3.0).
A 440 Hz left and 880 Hz right test tone in the Template came back at 48 kHz with every period of six seconds complete
and the channels in place. The latency below is simulated, not measured.** The macro is off by default and costs
nothing when off.

## In a core

Add `set_global_assignment -name VERILOG_MACRO "MISTER_DE25_STREAM=1"` to `<Core>_DE25.qsf`, beside
`MISTER_DE25_VIDEO`, which it needs. Nothing changes in the core. `SHELL_CAPS` bit 12 is set.

`sys/de25/de25_stream.sv` shares `ddr_axi4`'s ram2 port with `ddr_svc`'s palette reads. `audio_out` and that port both
run on `clk_audio`, so there is no new DDR master and no audio clock crossing. `ddr_axi4`'s RUN, idle and reset rules
hold for it: with RUN 0 its writes are dropped.

Cost: the block takes about 185 ALMs and 330 registers in a fit of the Template. ram2's write side, removed today because
nothing writes there, adds about 9 Kbit of block memory in four shallow FIFOs.

## Addresses (CPU physical)

| What | Address | Size | In `/dev/mister/scaler` (base `0x9E00_0000`) |
|---|---|---|---|
| Header | `0x9F80_0000` | 32 bytes | `+0x0180_0000` |
| Audio ring | `0x9F82_0000` | 128 KiB: 16384 records of 8 bytes, 341 ms | `+0x0182_0000` |
| Kept for this block | `0x9F80_0000` to `0x9F83_FFFF` | 256 KiB | |

This is the first memory past `ascal`'s three buffers, inside the 32 MiB the device tree reserves for the scaler. The
scan-out block accepts a framebuffer from `0x9F80_0000` up: with this macro a host keeps `BASE` at or above
`0x9F84_0000`. Main's framebuffers start at `0xA000_0000`.

Map `/dev/mister/scaler` read-only and `MAP_SHARED` (write-combining, so uncached: no cache maintenance).
Use aligned 64-bit loads. Each is single-copy atomic; nothing larger is.

## Header: four little-endian 64-bit words, rewritten every 4 samples (83 us)

| Word | Bits | Field | Value |
|---|---|---|---|
| 0 | 31:0 | magic | `0x53353244` (bytes `D 2 5 S`) |
| 0 | 39:32 | version | 1 |
| 0 | 47:40 | log2 of the records in the ring | 14 |
| 0 | 55:48 | log2 of a record's bytes | 3 |
| 0 | 63:56 | reserved | 0, ignore |
| 1 | 31:0 | `widx`: sequence number of the next record to come | multiple of 4, wraps at 2^32 (24.9 h) |
| 1 | 63:32 | sample rate, Hz | 48000 |
| 2 | 0 | `fb_on`: HDMI shows the framebuffer below, not the core | |
| 2 | 1 | `osd_on`: the classic fabric OSD is drawn over the picture | |
| 2 | 31:8 | framebuffer address bits 31:8 (CPU physical; bits 7:0 are 0) | valid when `fb_on` |
| 2 | 43:32 | framebuffer width, pixels | valid when `fb_on` |
| 2 | 59:48 | framebuffer height, lines | valid when `fb_on` |
| 3 | 13:0 | framebuffer stride, bytes | valid when `fb_on` |
| 3 | 63:14 | reserved | 0, ignore |

All other bits are reserved: ignore them. Words 2 and 3 are separate loads, so read word 2, word 3, word 2 again,
and retry if word 2 changed.

## Record `n`, at `ring + (n mod 16384) * 8`

| Bits | Field |
|---|---|
| 15:0 | left, signed 16-bit |
| 31:16 | right, signed 16-bit |
| 63:32 | `n`, the record's own sequence number |

The low 4 bytes are one `s16le` stereo frame. It is the final mix sent to HDMI: after the filter, the DC blocker,
boost, stereo mix and **volume**. If the user mutes HDMI in the menu, the stream is silent too.

## Rules

1. **Trust a record only if its own number is the one you want.** The header can become visible before the records,
   and the fabric's writes are dropped without notice during a core reset and while Main has stopped the DDR master.
2. **"Live" means `widx` moves.** The magic stays in DDR after the core is gone. No change for 50 ms: no sound.
3. **Numbers restart at 0 with every core load.** After 50 ms without change, or if you yourself were away for more
   than 300 ms, throw your position away and start again at `widx`. A load takes about 2 s, so this always catches it.
4. **Start at the newest record, not the oldest.** Starting at `widx` costs no latency; the ring's length is only slack.
5. **Clock drift.** The rate is the board's audio clock, about 48000.6 Hz computed. Follow `widx`; do not time with the
   CPU clock.
6. **A core without this block** never moves `widx`. Same handling as "no sound".
7. Do not write anywhere in the region.

## Reader

```c
#define HDR   0x01800000u
#define RING  0x01820000u
#define MASK  16383u
#define KEY0  0x00030E0153353244ull                  /* word 0 without its reserved top byte */
static inline uint64_t rd(const volatile uint8_t *m, uint32_t off)
{   return __atomic_load_n((const volatile uint64_t *)(m + off), __ATOMIC_ACQUIRE); }

/* call every 1 to 5 ms; returns frames copied to out (s16le stereo); 0 = nothing new */
int audio_poll(const volatile uint8_t *m, struct st *s, uint32_t *out, int max, uint64_t now_ms)
{
    if ((rd(m, HDR) & 0x00FFFFFFFFFFFFFFull) != KEY0) { s->sync = 0; s->live = 0; return 0; }
    uint32_t w = (uint32_t)rd(m, HDR + 8);

    if (!s->seen || w != s->last_w) { s->live = s->seen; s->seen = 1; s->last_w = w; s->t_w = now_ms; }
    else if (now_ms - s->t_w > 50)  { s->live = 0; s->sync = 0; }
    if (now_ms - s->t_poll > 300) s->sync = 0;           /* we were away: maybe another core */
    s->t_poll = now_ms;
    if (!s->live) return 0;                              /* a leftover header alone is never live */

    if (!s->sync) { s->r = w; s->sync = 1; return 0; }   /* start at the newest */
    int32_t avail = (int32_t)(w - s->r);
    if (avail < 0 || avail > 16384 - 256) { s->r = w; s->gaps++; return 0; }  /* restart, or overrun */

    int n = 0;
    while (n < max && s->r != w) {
        uint64_t x = rd(m, RING + (s->r & MASK) * 8);
        if ((uint32_t)(x >> 32) != s->r) {
            if (++s->miss > 3) { s->r = w; s->miss = 0; s->gaps++; }  /* dropped by the fabric: skip */
            break;                                       /* else not visible yet: next poll */
        }
        s->miss = 0; out[n++] = (uint32_t)x; s->r++;
    }
    return n;
}
```

At a gap, fade or play silence for a few ms. If `avail` keeps growing, the sender is too slow: drop to `w`.

## Which picture is on HDMI

| `fb_on` | `osd_on` | HDMI shows | Read |
|---|---|---|---|
| 0 | 0 | the core | `ascal`'s frame, as today |
| 0 | 1 | the core with the classic OSD on top | `ascal`'s frame; the OSD's pixels are not in DDR |
| 1 | 0 or 1 | only the framebuffer (Main's HD menu), scaled to fit | XRGB8888 at the address, size and stride given |

The framebuffer replaces the core's picture in the scaler; there is nothing to blend. The header follows Main's flip by at
most about 85 us plus one scaler frame boundary. `fb_on` with a stopped `widx` is stale: treat it as unknown.

## Latency added by the fabric

Simulated with palette reads and scaler traffic: a record is visible 0.3 to 64 us after its sample (mean 32 us), 0 to 3
samples of batching plus the write. `widx` moves every 83 us. The rest of the delay is the reader's.

## Tests

`tb/de25/stream.sh T F` (the block alone, and its planted faults); `tb/de25/top.sh`'s run `s50` (through the shell and
`ddr_axi4` to the bench's F2SDRAM model); three mutants in `tb/de25/top_faults.txt`.
