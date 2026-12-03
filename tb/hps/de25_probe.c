/*
 * de25_probe: the HPS side of the DE25-Nano measurement cores (docs/DE25-PROBES.md): PROBE 1 (the SDRAM memtest,
 * the Probe_SDRAM_DE25_* revisions) and PROBE 2 (F2SDRAM ram1 and F2H OCRAM latency, Probe_F2S_DE25). It speaks
 * only the framework's stock LW tiers: commands go in as PAD stores (hps_io joystick_0..5: j1..j5 the arguments,
 * then j0 the control word {0xA5, cmd, seq, page}), results come back as the EVT block's four STATUS words, one
 * 96-bit page at a time. The scan-out block's registers set the load condition, and PROBE 2's OCRAM session is the
 * DIAG build's MARK records (docs/OCRAM_MAILBOX.md).
 *
 *   de25_probe prep                       SHELL_MAGIC, RELEASE, the core's reset released (GPO 0 then bit 31), the
 *                                         window's ENABLE, DDR_CTRL.RUN; then page 0 (which probe, its clock, state)
 *   de25_probe stop                       before loading another bitstream: the OCRAM master's stop proof if its
 *                                         RUN is set, then DDR_CTRL.RUN 0 and SHELL_STAT.ddr_idle read 1
 *   de25_probe page N [M]                 pages N..M as three words each
 *   de25_probe cmd C [J1 J2 J3 J4 J5]     one raw command; waits for it (page 0's done_seq)
 *   de25_probe sdram run [opts]           one memtest run, then its results
 *   de25_probe sdram sweep [opts] --points N [--down] [--nshift K] [--cnt C]
 *                                         N x (a run, its error count into the table, K phase steps); the table
 *   de25_probe sdram step N [--down] [--nshift K] [--cnt C]     N x K phase steps of SDRAM_CLK
 *   de25_probe sdram zero                 the phase position counter to 0
 *     run options: --cl N --rcd N --rp N --ras N --wr N --rfc N (clk cycles) --extra N (the capture: CL + N clk
 *                  cycles after the READ's launch; default 1) --bl 1|2|4|8 --emrs V (13 bits) --start B --len B
 *                  (bytes; 0 = to the end of the 128 MB) --pat MASK (bit 0 walk1 1 walk0 2 addr-lo 3 addr-hi
 *                  4 LFSR 5 ~addr-lo 6 checker; default 0x3F) --passes N --seed S
 *   de25_probe f2s rdlat|wrtp|rdtp|raw [--bc N] [--n N] [--region L] [--gap G] [--shift S] [--random] [--seed S]
 *                                         one engine run on ram1, then its results and the latency histogram
 *   de25_probe scanout off|tiny|fb1080|show  CTRL 0 (the core's picture through ascal, scaled to 1080p) | the
 *                                         framebuffer at 1x1 (stride 256; near-idle) | the framebuffer at 1920x1080,
 *                                         stride 7680, at BASE 0xA0001000 (the heavy 1080p scan-out) | the registers
 *   de25_probe status                     DDR_STAT, the scan-out STATUS (sticky read error, frame count), the
 *                                         frame rate over one second, and V16's frequency (TICKS against the host)
 *   de25_probe ocram [--seconds N]        PROBE 2 only: one OCRAM mailbox session of the DIAG build: the RUN edge,
 *                                         the hello and its echo, the EVT ring drained for N s (default 5), the stop
 *                                         proof; the last MARK record's read and write latency (clk_ddr = 10 ns)
 *
 * Run it as root on the DE25-Nano with the probe's .rbf loaded and NO MiSTer process running (it refuses while
 * one is: Main's GPO and PAD stores would race it). It maps two ranges of /dev/mem and nothing else: the LW bridge
 * (0x2000_0000, 1 MiB) and the first 64 KiB of OCRAM (0x0, the mailbox's reach; BL31's 0x7EFF0..0x7EFFF and the
 * SPL's 0x7F000 are outside the map). It stores OCRAM only in `ocram`, and only the control page (0x0..0xFF) and
 * the EVT ring the hello's C_RING[3] declares (inside 0x0..0xEFFF; it refuses any other). Before loading another
 * bitstream run `de25_probe stop` (docs/DE25.md: no transaction may be in flight on either fpga2hps port).
 * Exit status: 0 done; 1 a check failed; 2 it could not run.
 * Build (target): aarch64-buildroot-linux-gnu-gcc (the DE25 Buildroot tree's output-de25/host/bin; or
 *   aarch64-linux-gnu-gcc) -std=c11 -O2 -Wall -Wextra -Werror -o de25_probe de25_probe.c
 * Desk build: cc -std=c11 -O2 -Wall -Wextra -Werror -o de25_probe de25_probe.c (it builds and refuses to run)
 */
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64
#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define LW_BASE     0x20000000u
#define LW_SIZE     0x00100000u
#define OCRAM_PHYS  0x00000000u
#define OCRAM_MAP   0x00010000u   /* the mailbox's 16-bit reach */
#define OCRAM_TOP   0x0000F000u   /* every ring ends below this (docs/DE25.md "The addresses") */

#define SHELL_MAGIC 0x10000u
#define SHELL_GEN   0x10004u
#define SHELL_STAT  0x1000Cu
#define FABRIC_CTRL 0x10014u
#define TICKS       0x10018u
#define DDR_CTRL    0x10010u
#define DDR_STAT    0x1001Cu
#define GPO         0x10100u
#define GPI         0x10104u
#define FB          0x12000u
#define WIN         0x40000u
#define WIN_ENABLE  (WIN + 0x18u)
#define WIN_OPEN    (WIN + 0x2Cu)
#define EVT         0x43000u
#define PAD         0x80000u
#define PAD_A(op)   (PAD + ((uint32_t)(op) << 10))

#define GPO_IOVIEW  (1u << 31)
#define GPO_RUN     (1u << 28)
#define GPI_OCRAM   (1u << 26)
#define KEY         0xA5u
#define ID_SDRAM    0x51u
#define ID_F2S      0x52u

/* the OCRAM mailbox (docs/OCRAM_MAILBOX.md), layout 1 */
#define H_HELLO     0x00u
#define H_LINE      0x08u
#define H_IDX(r)    (0x10u + 4u * (r))
#define C_HELLO     0x80u
#define C_STATE     0x8Cu
#define C_IDX(r)    (0x90u + 4u * (r))
#define C_RING(r)   (0xB0u + 4u * (r))
#define R_EVT       3u
#define V_ARMED     0x4F430000u
#define V_STOPPED   0x51540000u
#define K_MARK      0x23u
#define MARK_LEN    40u

static volatile uint32_t *lw, *oc;
static unsigned n_fail;
static uint32_t cur_cmd, cur_seq;   /* the control word's command and seq this run stores with every page */
static int cur_valid;

#define LW(off) (lw[(off) / 4])
#define OC(off) (oc[(off) / 4])

static void fail(const char *fmt, ...)
{
	va_list ap;
	va_start(ap, fmt);
	fputs("FAIL ", stdout);
	vprintf(fmt, ap);
	va_end(ap);
	n_fail++;
}

static int64_t now_ns(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static void sleep_us(long us)
{
	struct timespec t = { us / 1000000, (us % 1000000) * 1000 };
	nanosleep(&t, NULL);
}

static int main_running(void)
{
	DIR *d = opendir("/proc");
	struct dirent *e;
	int found = 0;
	if (!d) return 0;
	while ((e = readdir(d)) && !found) {
		char p[64], comm[32] = "";
		FILE *f;
		if (!isdigit((unsigned char)e->d_name[0])) continue;
		snprintf(p, sizeof p, "/proc/%.20s/comm", e->d_name);
		if (!(f = fopen(p, "r"))) continue;
		if (fgets(comm, sizeof comm, f) && (!strcmp(comm, "MiSTer\n") || !strcmp(comm, "mister\n"))) found = 1;
		fclose(f);
	}
	closedir(d);
	return found;
}

static volatile uint32_t *map_phys(uint32_t phys, uint32_t len)
{
	static int fd = -1;
	void *p;
	if (fd < 0 && (fd = open("/dev/mem", O_RDWR | O_SYNC)) < 0) { perror("/dev/mem"); exit(2); }
	p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, (off_t)phys);
	if (p == MAP_FAILED) { perror("mmap"); exit(2); }
	return (volatile uint32_t *)p;
}

/* ---- the probe's host interface ---- */

struct pg { uint32_t w0, w[3]; };

/* the page `p` as published after this call (two publications: the first may predate the selection) */
static int page_read(unsigned p, struct pg *out)
{
	int64_t t_end = now_ns() + 200000000;   /* a publication is every 4096 probe cycles: tens of us */
	uint32_t s0;
	unsigned seen = 0, cnt = 0;
	if (!cur_valid) { cur_cmd = 0; cur_seq = (uint32_t)(now_ns() >> 10) & 0xFFu; cur_valid = 1; }
	LW(PAD_A(0x02)) = KEY << 24 | cur_cmd << 16 | cur_seq << 8 | (p & 0xFFu);
	while (now_ns() < t_end) {
		s0 = LW(EVT + 0x08);
		if ((s0 & 0xFFu) == (p & 0xFFu) && ((s0 >> 24) == ID_SDRAM || (s0 >> 24) == ID_F2S)) {
			if (!seen) { seen = 1; cnt = (s0 >> 16) & 0xFFu; }
			else if (((s0 >> 16) & 0xFFu) != cnt) {
				out->w0 = s0;
				out->w[0] = LW(EVT + 0x0C);
				out->w[1] = LW(EVT + 0x10);
				out->w[2] = LW(EVT + 0x14);
				return 0;
			}
		}
		sleep_us(20);
	}
	fail("page %u: no publication of it within 200 ms (STATUS[0] 0x%08x): is a probe loaded and prepared?\n", p,
	     LW(EVT + 0x08));
	return -1;
}

static int command(uint32_t c, const uint32_t j[5], int64_t timeout_ns)
{
	struct pg g;
	uint32_t seq;
	int64_t t_end;
	LW(PAD_A(0x03)) = j[0];
	LW(PAD_A(0x10)) = j[1];
	LW(PAD_A(0x11)) = j[2];
	LW(PAD_A(0x12)) = j[3];
	LW(PAD_A(0x13)) = j[4];
	/* a selection (command 0: nothing) with a seq of ours, then the command with the next: whatever seq the
	 * control word held before, the second store is a change, and the probe starts exactly one command */
	seq = (uint32_t)(now_ns() >> 10) & 0xFFu;
	LW(PAD_A(0x02)) = KEY << 24 | 0u << 16 | seq << 8;
	sleep_us(1000);
	seq = (seq + 1) & 0xFFu;
	cur_cmd = c; cur_seq = seq; cur_valid = 1;
	LW(PAD_A(0x02)) = KEY << 24 | c << 16 | seq << 8;
	t_end = now_ns() + timeout_ns;
	while (now_ns() < t_end) {
		if (page_read(0, &g)) return -1;
		if ((g.w[0] >> 24) == seq) return 0;
		sleep_us(2000);
	}
	fail("command 0x%02x seq %u: not done within %.1f s\n", c, seq, timeout_ns / 1e9);
	return -1;
}

static int probe_id(void)
{
	struct pg g;
	if (page_read(0, &g)) return -1;
	return (int)(g.w0 >> 24);
}

static void page0_say(void)
{
	struct pg g;
	unsigned id;
	if (page_read(0, &g)) return;
	id = g.w0 >> 24;
	printf("probe 0x%02x (%s): clock tag %.2f MHz, measured %.3f MHz; last cmd 0x%02x seq %u done; runs %u;"
	       " locked %u, busy %u%s\n", id, id == ID_SDRAM ? "PROBE 1, SDRAM" : id == ID_F2S ? "PROBE 2, F2SDRAM" : "?",
	       (g.w[1] & 0xFFFF) / 100.0, g.w[2] * 50.0 / 1048576.0, (g.w[0] >> 16) & 0xFF, g.w[0] >> 24,
	       g.w[0] & 0xFF, (g.w[0] >> 10) & 1, (g.w[0] >> 13) & 1, id == ID_SDRAM && ((g.w[0] >> 14) & 1) ? ", DPS built" : "");
	if (id == ID_SDRAM) printf("  SDRAM_CLK phase position %d steps from the last zero\n", (int16_t)(g.w[1] >> 16));
}

/* ---- prep ---- */

static int prep(void)
{
	uint32_t v;
	int64_t t_end;
	v = LW(SHELL_MAGIC);
	if (v != 0x41355348u) { fail("SHELL_MAGIC 0x%08x (expected 0x41355348): not a DE25 framework core\n", v); return 1; }
	printf("SHELL_GEN 0x%08x, SHELL_STAT 0x%08x\n", LW(SHELL_GEN), LW(SHELL_STAT));
	LW(FABRIC_CTRL) = 1;
	for (t_end = now_ns() + 100000000; !(LW(SHELL_STAT) & 4u) && now_ns() < t_end;) sleep_us(100);
	if (!(LW(SHELL_STAT) & 4u)) { fail("SHELL_STAT.released never set\n"); return 1; }
	/* the core's reset: GPO bits 31:30 from 00 to 10 (the reset latch's rising edge, then the hold) */
	LW(GPO) = 0;
	LW(GPO) = GPO_IOVIEW;
	sleep_us(100000);   /* the core is held 2,000,000 window cycles, 20 ms at 100 MHz */
	LW(WIN_ENABLE) = 0x4C570001u;
	for (t_end = now_ns() + 100000000; !(LW(WIN_OPEN) & 1u) && now_ns() < t_end;) sleep_us(100);
	if (!(LW(WIN_OPEN) & 1u)) { fail("the window's OPEN bit 0 (PAD) never set (ENABLE 0x%08x)\n", LW(WIN_ENABLE)); return 1; }
	/* DDR_CTRL.RUN: ddr_axi4 starts AXI transactions (without it ram1 and the scaler read zeros) */
	LW(DDR_CTRL) = 1;
	printf("released, the core out of reset, the window enabled, DDR RUN set (GPI 0x%08x)\n", LW(GPI));
	page0_say();
	return n_fail != 0;
}

/* ---- PROBE 1 ---- */

static const char *const pat_names[7] = { "walk1", "walk0", "addr-lo", "addr-hi", "lfsr", "~addr-lo", "checker" };

struct sdopt {
	unsigned cl, rcd, rp, ras, wr, rfc, extra, bl, emrs, emrs_en, pat, passes, seed, points, down, nshift, cnt;
	uint32_t start, len;
	int extra_set;
};

static uint32_t sd_j1(const struct sdopt *o)
{
	unsigned blc = o->bl == 1 ? 1 : o->bl == 2 ? 2 : o->bl == 4 ? 3 : 0;
	return (o->cl & 15) | (o->rcd & 15) << 4 | (o->rp & 15) << 8 | (o->ras & 15) << 12 | (o->wr & 15) << 16 |
	       (o->extra_set ? ((o->extra + 1) & 15) : 0) << 20 | (o->rfc & 15) << 24 | blc << 28 |
	       (o->emrs_en ? 1u : 0u) << 31;
}

static uint32_t sd_j5(const struct sdopt *o, unsigned n)
{
	unsigned ns = o->nshift ? o->nshift : 1;
	return (o->seed & 0xFFFF) | (n & 0xFF) << 16 | (o->cnt & 31) << 24 | (o->down ? 0u : 1u) << 29 | ((ns - 1) & 3) << 30;
}

static void sd_results(void)
{
	struct pg g1, g2, g3, g4, g5, g6;
	unsigned k, nf;
	if (page_read(1, &g1) || page_read(2, &g2) || page_read(3, &g3) || page_read(4, &g4) || page_read(5, &g5) ||
	    page_read(6, &g6)) return;
	printf("errors %u (chip 0 %u, chip 1 %u); failing DQ mask 0x%04x\n", g1.w[0], g1.w[1], g1.w[2], g2.w[0] & 0xFFFF);
	printf("words written %u, read %u; refreshes %u; %u cycles\n", g2.w[1], g2.w[2], g3.w[0], g3.w[1]);
	printf("per pattern:");
	for (k = 0; k < 7; k++) {
		uint32_t e = k < 6 ? (k & 1 ? g4.w[k / 2] >> 16 : g4.w[k / 2] & 0xFFFF) : g5.w[0] & 0xFFFF;
		printf(" %s=%u%s", pat_names[k], e, e == 0xFFFF ? "+" : "");
	}
	printf("\nthe run's j1 0x%08x j4 0x%08x\n", g5.w[1], g5.w[2]);
	nf = g6.w[2] & 7;
	for (k = 0; k < nf && k < 4; k++) {
		struct pg g;
		uint64_t e;
		if (k == 0) g = g6;
		else if (page_read(6 + k, &g)) return;
		e = (uint64_t)g.w[1] << 32 | g.w[0];
		printf("first error %u: %s word 0x%07llx (chip %u, byte 0x%08llx) expected 0x%04x got 0x%04x\n", k,
		       pat_names[(e >> 61) & 7] , (unsigned long long)((e >> 32) & 0x3FFFFFF), (unsigned)((e >> 57) & 1),
		       (unsigned long long)(((e >> 32) & 0x3FFFFFF) * 2), (unsigned)((e >> 16) & 0xFFFF), (unsigned)(e & 0xFFFF));
	}
}

static int sd_main(int argc, char **argv)
{
	struct sdopt o;
	uint32_t j[5];
	const char *what;
	int i, n = 0;
	memset(&o, 0, sizeof o);
	o.cnt = 1;
	if (argc < 1) return 2;
	what = argv[0];
	if (!strcmp(what, "step")) { if (argc < 2) return 2; n = atoi(argv[1]); i = 2; } else i = 1;
	for (; i < argc; i++) {
		const char *a = argv[i];
		unsigned long v = i + 1 < argc ? strtoul(argv[i + 1], NULL, 0) : 0;
		if (!strcmp(a, "--down")) { o.down = 1; continue; }
		if (i + 1 >= argc) { fprintf(stderr, "de25_probe: %s needs a value\n", a); return 2; }
		i++;
		if (!strcmp(a, "--cl")) o.cl = v; else if (!strcmp(a, "--rcd")) o.rcd = v; else if (!strcmp(a, "--rp")) o.rp = v;
		else if (!strcmp(a, "--ras")) o.ras = v; else if (!strcmp(a, "--wr")) o.wr = v; else if (!strcmp(a, "--rfc")) o.rfc = v;
		else if (!strcmp(a, "--extra")) { o.extra = v; o.extra_set = 1; }
		else if (!strcmp(a, "--bl")) o.bl = v; else if (!strcmp(a, "--emrs")) { o.emrs = v; o.emrs_en = 1; }
		else if (!strcmp(a, "--start")) o.start = v; else if (!strcmp(a, "--len")) o.len = v;
		else if (!strcmp(a, "--pat")) o.pat = v; else if (!strcmp(a, "--passes")) o.passes = v;
		else if (!strcmp(a, "--seed")) o.seed = v; else if (!strcmp(a, "--points")) o.points = v;
		else if (!strcmp(a, "--nshift")) o.nshift = v; else if (!strcmp(a, "--cnt")) o.cnt = v;
		else { fprintf(stderr, "de25_probe: unknown option %s\n", a); return 2; }
	}
	if (o.extra_set && o.extra > 14) { fprintf(stderr, "de25_probe: --extra is 0..14\n"); return 2; }
	if (o.nshift > 4) { fprintf(stderr, "de25_probe: --nshift is 1..4\n"); return 2; }
	if (probe_id() != ID_SDRAM) { fail("page 0 is not PROBE 1's (load a Probe_SDRAM_DE25_* .rbf, then prep)\n"); return 1; }
	j[0] = sd_j1(&o);
	j[1] = o.start;
	j[2] = o.len;
	j[3] = (o.pat & 0x7F) | (o.passes & 0xFF) << 8 | (o.emrs & 0x1FFF) << 16;
	if (!strcmp(what, "run")) {
		j[4] = sd_j5(&o, 1);
		if (command(0x01, j, 600000000000LL)) return 1;
		sd_results();
	} else if (!strcmp(what, "sweep")) {
		struct pg g;
		unsigned k, p, pts = o.points ? o.points : 16;
		int pos0;
		if (pts > 128) { fprintf(stderr, "de25_probe: --points is 1..128\n"); return 2; }
		if (page_read(0, &g)) return 1;
		pos0 = (int16_t)(g.w[1] >> 16);
		j[4] = sd_j5(&o, pts);
		if (command(0x03, j, 3600000000000LL)) return 1;
		printf("sweep: %u points from phase position %d, %s %u step(s) each (cntsel %u)\n", pts, pos0,
		       o.down ? "down" : "up", o.nshift ? o.nshift : 1, o.cnt);
		for (p = 0; p * 6 < pts; p++) {
			if (page_read(16 + p, &g)) return 1;
			for (k = 0; k < 6 && p * 6 + k < pts; k++) {
				unsigned e = (g.w[k / 2] >> (16 * (k & 1))) & 0xFFFF;
				int pos = pos0 + (o.down ? -1 : 1) * (int)((p * 6 + k) * (o.nshift ? o.nshift : 1));
				printf("  point %3u  phase %+5d  errors %u%s\n", p * 6 + k, pos, e, e == 0xFFFF ? "+" : "");
			}
		}
		page0_say();
		if (page_read(3, &g) == 0)
			printf("DPS: %u operations, %u timeouts, phase_done seen low %u\n", g.w[2] & 0xFFFF, g.w[2] >> 24,
			       (g.w[2] >> 16) & 1);
	} else if (!strcmp(what, "step")) {
		if (n < 1 || n > 255) { fprintf(stderr, "de25_probe: step N is 1..255\n"); return 2; }
		j[4] = sd_j5(&o, (unsigned)n);
		if (command(0x02, j, 10000000000LL)) return 1;
		page0_say();
	} else if (!strcmp(what, "zero")) {
		j[4] = 0;
		if (command(0x04, j, 1000000000LL)) return 1;
		page0_say();
	} else return 2;
	return n_fail != 0;
}

/* ---- PROBE 2 ---- */

static int f2s_main(int argc, char **argv)
{
	static const char *const modes[5] = { "", "rdlat", "wrtp", "rdtp", "raw" };
	unsigned mode = 0, bc = 1, n = 1000, region = 20, gap = 0, shift = 0, rnd = 0, seed = 0, k;
	struct pg g[7], h;
	uint32_t j[5], hist[66];
	double cyc_ns = 8.0;   /* clk_ram 125 MHz; page 0's measurement is printed beside it */
	int i;
	if (argc < 1) return 2;
	for (k = 1; k < 5; k++) if (!strcmp(argv[0], modes[k])) mode = k;
	if (!mode) return 2;
	for (i = 1; i < argc; i++) {
		const char *a = argv[i];
		unsigned long v = i + 1 < argc ? strtoul(argv[i + 1], NULL, 0) : 0;
		if (!strcmp(a, "--random")) { rnd = 1; continue; }
		if (i + 1 >= argc) { fprintf(stderr, "de25_probe: %s needs a value\n", a); return 2; }
		i++;
		if (!strcmp(a, "--bc")) bc = v; else if (!strcmp(a, "--n")) n = v; else if (!strcmp(a, "--region")) region = v;
		else if (!strcmp(a, "--gap")) gap = v; else if (!strcmp(a, "--shift")) shift = v;
		else if (!strcmp(a, "--seed")) seed = v;
		else { fprintf(stderr, "de25_probe: unknown option %s\n", a); return 2; }
	}
	if (bc < 1 || bc > 128 || (bc & (bc - 1))) { fprintf(stderr, "de25_probe: --bc is a power of two, 1..128\n"); return 2; }
	if (n < 1 || n > 65536 || region < 12 || region > 24 || shift > 15) {
		fprintf(stderr, "de25_probe: --n 1..65536, --region 12..24 (log2 bytes), --shift 0..15\n");
		return 2;
	}
	if (probe_id() != ID_F2S) { fail("page 0 is not PROBE 2's (load Probe_F2S_DE25's .rbf, then prep)\n"); return 1; }
	j[0] = mode | bc << 8 | shift << 16 | rnd << 20;
	j[1] = n & 0x1FFFF;
	j[2] = region;
	j[3] = gap;
	j[4] = seed;
	if (command(0x01, j, 60000000000LL)) return 1;
	for (k = 0; k < 7; k++) if (page_read(k, &g[k])) return 1;
	printf("%s: burst %u, %u transactions over %u KiB at core 0x30000000%s; clk %.3f MHz (%.2f ns/cycle used)\n",
	       modes[mode], bc, n, (1u << region) / 1024, rnd ? ", random" : "", g[0].w[2] * 50.0 / 1048576.0, cyc_ns);
	if (mode == 1 || mode == 4) {
		uint32_t c = g[1].w[0];
		printf("reads %u: first word min %u max %u mean %.2f cycles (%.0f / %.0f / %.1f ns)", c, g[2].w[0] & 0xFFFF,
		       g[2].w[0] >> 16, c ? (double)g[1].w[1] / c : 0.0, (g[2].w[0] & 0xFFFF) * cyc_ns,
		       (g[2].w[0] >> 16) * cyc_ns, c ? (double)g[1].w[1] / c * cyc_ns : 0.0);
		if (mode == 1) printf("; last word max %u mean %.2f", g[2].w[1] >> 16, c ? (double)g[1].w[2] / c : 0.0);
		printf("\n");
	}
	printf("command wait: max %u, sum %u cycles; words %u\n", g[2].w[1] & 0xFFFF, g[2].w[2], g[3].w[2]);
	if (mode == 2)
		printf("writes: all %u accepted in %u cycles (%.1f MB/s offered), completed (last word read back) at %u (%.1f MB/s)\n",
		       g[3].w[2], g[3].w[0], g[3].w[0] ? g[3].w[2] * 8.0 / (g[3].w[0] * cyc_ns) * 1000.0 : 0.0, g[3].w[1],
		       g[3].w[1] ? g[3].w[2] * 8.0 / (g[3].w[1] * cyc_ns) * 1000.0 : 0.0);
	if (mode == 3)
		printf("reads: %u words in %u cycles: %.1f MB/s sustained\n", g[3].w[2], g[3].w[1],
		       g[3].w[1] ? g[3].w[2] * 8.0 / (g[3].w[1] * cyc_ns) * 1000.0 : 0.0);
	if (g[4].w[0] || mode == 2 || mode == 4)
		printf("data mismatches %u%s (first: offset 0x%x expected 0x%08x got 0x%08x)\n", g[4].w[0],
		       g[4].w[0] ? "" : " (none)", g[4].w[1], g[4].w[2], g[5].w[0]);
	if (g[4].w[0]) fail("%u read words differ from the written ones\n", g[4].w[0]);
	if (mode == 1 || mode == 4) {
		for (k = 0; k < 11; k++) {
			if (page_read(16 + k, &h)) return 1;
			hist[6 * k + 0] = h.w[0] & 0xFFFF; hist[6 * k + 1] = h.w[0] >> 16;
			hist[6 * k + 2] = h.w[1] & 0xFFFF; hist[6 * k + 3] = h.w[1] >> 16;
			hist[6 * k + 4] = h.w[2] & 0xFFFF; hist[6 * k + 5] = h.w[2] >> 16;
		}
		printf("first-word latency histogram (bin = cycles >> %u; the last bin is everything above):\n", shift);
		for (k = 0; k < 64; k++)
			if (hist[k])
				printf("  %5u%s cycles (%7.1f ns): %u%s\n", k << shift, k == 63 ? "+" : "  ", (k << shift) * cyc_ns,
				       hist[k], hist[k] == 0xFFFF ? "+" : "");
	}
	return n_fail != 0;
}

/* ---- the load condition and what the shell observes ---- */

static int scanout(const char *how)
{
	if (!strcmp(how, "show")) {
		/* nothing to store */
	} else if (!strcmp(how, "off")) {
		LW(FB + 0x08) = 0;
	} else if (!strcmp(how, "tiny")) {
		LW(FB + 0x0C) = 0xA0001000u; LW(FB + 0x10) = 0; LW(FB + 0x14) = 1; LW(FB + 0x18) = 1; LW(FB + 0x1C) = 256;
		LW(FB + 0x08) = 1;
	} else if (!strcmp(how, "fb1080")) {
		LW(FB + 0x0C) = 0xA0001000u; LW(FB + 0x10) = 0; LW(FB + 0x14) = 1920; LW(FB + 0x18) = 1080;
		LW(FB + 0x1C) = 7680;
		LW(FB + 0x08) = 1;
	} else return 2;
	printf("scan-out: MAGIC 0x%08x CTRL %u BASE 0x%02x%08x %ux%u stride %u STATUS 0x%08x\n", LW(FB + 0x00), LW(FB + 0x08),
	       LW(FB + 0x10), LW(FB + 0x0C), LW(FB + 0x14), LW(FB + 0x18), LW(FB + 0x1C), LW(FB + 0x24));
	return 0;
}

static int status(void)
{
	uint32_t d = LW(DDR_STAT), s0 = LW(FB + 0x24), s1, k0, k1;
	int64_t t0, t1;
	t0 = now_ns(); k0 = LW(TICKS);
	sleep_us(1000000);
	t1 = now_ns(); k1 = LW(TICKS);
	s1 = LW(FB + 0x24);
	/* TICKS counts the bridge clock, V16 through a gate: its rate against CLOCK_MONOTONIC is V16's frequency */
	printf("V16 (TICKS over %.3f s): %.3f MHz\n", (t1 - t0) / 1e9, (double)(uint32_t)(k1 - k0) * 1000.0 / (double)(t1 - t0));
	printf("DDR_STAT 0x%08x: out-of-window bursts %u, read error %u, ram1 open %u, ram2 open %u\n", d, d & 0xFFFF,
	       (d >> 16) & 1, (d >> 17) & 1, (d >> 18) & 1);
	printf("scan-out STATUS 0x%08x: sticky read error %u, sticky underrun %u (never set: ascal has no underrun"
	       " output), init done %u; %u frames in 1 s\n", s1, (s1 >> 1) & 1, s1 & 1, (s1 >> 7) & 1,
	       (unsigned)(((s1 >> 16) - (s0 >> 16)) & 0xFFFF));
	if ((d >> 16) & 1) fail("DDR_STAT read error\n");
	if ((s1 >> 1) & 1) fail("scan-out sticky read error (store 2 to STATUS to clear it)\n");
	return n_fail != 0;
}

/* ---- the OCRAM DIAG session ---- */

static int64_t await_hello(uint32_t want, uint32_t *last)
{
	int64_t t0 = now_ns(), t;
	do {
		*last = OC(C_HELLO);
		t = now_ns() - t0;
		if (*last == want) return t;
	} while (t < 1000000);
	return -1;
}

static void zero64(volatile uint32_t *p, unsigned words)
{
	volatile uint64_t *q = (volatile uint64_t *)p;
	unsigned k;
	for (k = 0; k < words / 2; k++) q[k] = 0;
}

static int quiesce(uint32_t gpo)
{
	uint32_t last;
	LW(GPO) = gpo & ~GPO_RUN;
	if (await_hello(V_STOPPED, &last) < 0) {
		fail("the stop proof: C_HELLO 0x%08x, not 0x51540000 within 1 ms of RUN 0. Do NOT load another bitstream:"
		     " power-cycle if this persists\n", last);
		return 0;
	}
	return 1;
}

static void mark_say(const uint32_t *m)
{
	static const char *const edges[16] = { "0", "8", "16", "24", "32", "40", "48", "56", "64", "128", "256", "512",
	                                       "1024", "2048", "4096", "65536" };
	unsigned b;
	printf("OCRAM reads %u: min %u max %u mean %.2f cycles of clk_ddr (%.0f / %.0f / %.1f ns), errors %u\n", m[1],
	       m[3] & 0xFFFF, m[3] >> 16, m[1] ? (double)m[5] / m[1] : 0.0, (m[3] & 0xFFFF) * 10.0, (m[3] >> 16) * 10.0,
	       m[1] ? (double)m[5] / m[1] * 10.0 : 0.0, m[7] >> 16);
	printf("OCRAM writes %u: min %u max %u mean %.2f cycles, errors %u\n", m[2], m[4] & 0xFFFF, m[4] >> 16,
	       m[2] ? (double)m[6] / m[2] : 0.0, m[7] & 0xFFFF);
	printf("histogram (bin from-cycles): ");
	for (b = 0; b < 16; b++) printf(" %s", edges[b]);
	printf("\n  reads: ");
	for (b = 0; b < 16; b++) printf(" %u", m[8 + b]);
	printf("\n  writes:");
	for (b = 0; b < 16; b++) printf(" %u", m[24 + b]);
	printf("\n");
}

static int ocram(int seconds)
{
	uint32_t gpo, last, hello, ring, evt_off, evt_words, m[MARK_LEN], v;
	uint16_t tail = 0;
	unsigned marks = 0, records = 0, other = 0, k;
	int64_t t_end;
	int rc = 0;
	if (!(LW(GPI) & GPI_OCRAM)) { fail("GPI[26] is 0: this bitstream has no OCRAM floor\n"); return 1; }
	if (probe_id() != ID_F2S) { fail("page 0 is not PROBE 2's\n"); return 1; }
	gpo = LW(GPO) | GPO_IOVIEW;
	if (gpo & GPO_RUN) {
		printf("ocram: RUN was left set: taking the stop proof first\n");
		if (!quiesce(gpo)) return 1;
		gpo &= ~GPO_RUN;
	}
	LW(GPO) = gpo;
	sleep_us(2000);   /* the control page is zeroed no sooner than 1 ms after the first GPO store */
	zero64(&OC(0x0), 0x100 / 4);
	/* the RUN edge, the armed value, then the hello (its nonce stored last) and the echo */
	LW(GPO) = gpo;
	LW(GPO) = gpo | GPO_RUN;
	if (await_hello(V_ARMED, &last) < 0) {
		fail("the armed value 0x4F430000 not read within 1 ms (C_HELLO 0x%08x)\n", last);
		quiesce(gpo);
		return 1;
	}
	OC(H_LINE) = 0;
	hello = 0x4F430000u | (((uint32_t)now_ns() ^ (uint32_t)getpid()) & 0xFFFFu);
	if ((hello & 0xFFFF) == 0) hello |= 1;
	OC(H_HELLO) = hello;
	if (await_hello(hello, &last) < 0) { fail("the echo 0x%08x not read (C_HELLO 0x%08x)\n", hello, last); rc = 1; goto stop; }
	ring = OC(C_RING(R_EVT));
	evt_off = (ring & 0x3FFFu) * 4u;
	evt_words = 1u << ((ring >> 18) & 0xF);
	if ((ring >> 27) != 4u || evt_off + evt_words * 4u > OCRAM_TOP || evt_words > 0x4000u) {
		fail("C_RING[3] 0x%08x is not an EVT ring inside 0x0..0xEFFF\n", ring);
		rc = 1;
		goto stop;
	}
	printf("ocram: hello echoed; EVT ring %u words at 0x%04x; draining %d s\n", evt_words, evt_off, seconds);
	/* the ring was not zeroed before the hello on purpose: it is read only below the fabric's index */
	t_end = now_ns() + (int64_t)seconds * 1000000000;
	while (now_ns() < t_end) {
		uint16_t head;
		unsigned waiting;
		sleep_us(50000);
		head = (uint16_t)OC(C_IDX(R_EVT));
		waiting = (uint16_t)(head - tail);
		if (waiting > evt_words) { fail("EVT head %u tail %u: more waiting than the ring\n", head, tail); rc = 1; break; }
		while (waiting) {
			uint32_t hdr = OC(evt_off + 4u * (tail & (evt_words - 1)));
			unsigned kind = hdr >> 24, len = hdr & 0xFFFF;
			if (1u + len > waiting) { fail("EVT record 0x%08x runs past the head\n", hdr); rc = 1; goto stop; }
			if (kind == K_MARK && len == MARK_LEN) {
				for (k = 0; k < MARK_LEN; k++) m[k] = OC(evt_off + 4u * ((tail + 1u + k) & (evt_words - 1)));
				marks++;
			} else other++;
			records++;
			tail = (uint16_t)(tail + 1u + len);
			waiting -= 1u + len;
		}
		OC(H_IDX(R_EVT)) = tail;
		v = OC(C_HELLO);
		if (v != hello) { fail("C_HELLO changed under the session: 0x%08x\n", v); rc = 1; break; }
	}
	v = OC(C_STATE);
	if ((v >> 8) & 0x1F) { fail("a ring stopped on a fault (C_STATE 0x%08x)\n", v); rc = 1; }
stop:
	if (!quiesce(gpo)) rc = 1;
	else printf("ocram: RUN 0 and the stop proof read: safe to load another bitstream\n");
	printf("ocram: %u MARK records, %u other records\n", marks, other);
	if (marks) {
		unsigned hr = 0;
		for (k = 0; k < 16; k++) hr += m[8 + k];
		if (hr != m[1]) fail("the last MARK's read histogram sums to %u, its count is %u\n", hr, m[1]);
		mark_say(m);
	} else if (!rc) fail("no MARK record in %d s\n", seconds);
	return rc || n_fail;
}

/* ---- main ---- */

static void usage(void)
{
	fputs("usage: de25_probe prep | stop | page N [M] | cmd C [J1..J5] | sdram run|sweep|step N|zero [opts] |\n"
	      "       f2s rdlat|wrtp|rdtp|raw [opts] | scanout off|tiny|fb1080|show | status | ocram [--seconds N]\n"
	      "       (the options and what each does: the comment at the top of tb/hps/de25_probe.c)\n", stderr);
}

int main(int argc, char **argv)
{
	int rc;
	if (argc < 2) { usage(); return 2; }
	if (main_running()) { fprintf(stderr, "de25_probe: a MiSTer process is running: stop it first\n"); return 2; }
	lw = map_phys(LW_BASE, LW_SIZE);
	if (!strcmp(argv[1], "prep")) rc = prep();
	else if (!strcmp(argv[1], "stop")) {
		int64_t t_end;
		rc = 0;
		if (LW(GPO) & GPO_RUN) {
			oc = map_phys(OCRAM_PHYS, OCRAM_MAP);
			if (!quiesce(LW(GPO))) rc = 1;
		}
		LW(DDR_CTRL) = 0;
		for (t_end = now_ns() + 100000000; !(LW(SHELL_STAT) & 2u) && now_ns() < t_end;) sleep_us(100);
		if (!(LW(SHELL_STAT) & 2u)) { fail("SHELL_STAT.ddr_idle never read 1 after RUN 0: do not load\n"); rc = 1; }
		else printf("DDR RUN 0 and ddr_idle 1%s: safe to load\n", rc ? "" : ", the OCRAM master stopped or never run");
	}
	else if (LW(SHELL_MAGIC) != 0x41355348u) {
		fprintf(stderr, "de25_probe: SHELL_MAGIC 0x%08x: no DE25 framework core is loaded\n", LW(SHELL_MAGIC));
		return 2;
	} else if (!(LW(SHELL_STAT) & 4u) || !(LW(WIN_OPEN) & 1u)) {
		fprintf(stderr, "de25_probe: not released or the window not enabled: run de25_probe prep first\n");
		return 2;
	} else if (!strcmp(argv[1], "page") && argc >= 3) {
		unsigned a = strtoul(argv[2], NULL, 0), b = argc >= 4 ? strtoul(argv[3], NULL, 0) : a, p;
		struct pg g;
		for (p = a; p <= b && p < 256; p++)
			if (page_read(p, &g) == 0) printf("page %3u: 0x%08x 0x%08x 0x%08x (id 0x%02x)\n", p, g.w[0], g.w[1], g.w[2], g.w0 >> 24);
		rc = n_fail != 0;
	} else if (!strcmp(argv[1], "cmd") && argc >= 3) {
		uint32_t j[5] = { 0, 0, 0, 0, 0 };
		int k;
		for (k = 0; k < 5 && k + 3 < argc; k++) j[k] = strtoul(argv[k + 3], NULL, 0);
		rc = command(strtoul(argv[2], NULL, 0) & 0xFF, j, 600000000000LL) ? 1 : 0;
		if (!rc) page0_say();
	} else if (!strcmp(argv[1], "sdram") && argc >= 3) {
		rc = sd_main(argc - 2, argv + 2);
	} else if (!strcmp(argv[1], "f2s") && argc >= 3) {
		rc = f2s_main(argc - 2, argv + 2);
	} else if (!strcmp(argv[1], "scanout") && argc >= 3) {
		rc = scanout(argv[2]);
	} else if (!strcmp(argv[1], "status")) {
		rc = status();
	} else if (!strcmp(argv[1], "ocram")) {
		int s = 5;
		if (argc >= 4 && !strcmp(argv[2], "--seconds")) s = atoi(argv[3]);
		if (s < 1 || s > 3600) { usage(); return 2; }
		oc = map_phys(OCRAM_PHYS, OCRAM_MAP);
		rc = ocram(s);
	} else { usage(); return 2; }
	if (rc == 2) usage();
	if (n_fail) printf("de25_probe: %u check(s) FAILED\n", n_fail);
	return rc;
}
