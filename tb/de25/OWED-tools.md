# Owed: the build and porting checks (A1 to A4)

Run so far, on the host only: `tb/de25/tools.sh` (169 cases) and `tb/de25/tools.sh F` (65 planted faults, each
caught), with Quartus stubbed and reports cut from saved 26.3 builds; `build.sh --from reports` with all its real tools
on the saved menu, MemTest, NES, SNES and N64 builds (before the review's fixes) and on the saved Template build (after
them: exit 0), and `port-check.py --post` on the saved Minimig build in its own tree. **No Quartus, no container and no board has run any of it.**

Nothing here touches text the DE10 build reads: no entry for `tb/de25/de10_same.allow` is proposed.

## To run later

| | Command | Expected |
|---|---|---|
| 1 | `tb/de25/tools.sh; tb/de25/tools.sh F` (host, about 6 minutes) | `PASS ... 169 cases`, `PASS ... 65 faults, each caught` |
| 2 | `de25/tools/quartus-run.sh sh -c 'command -v awk find sed sort sha256sum'` | five paths. The container steps now use them all; one missing fails the compile step's timing verdict |
| 3 | `de25/tools/build.sh` (the Template, about 10 minutes) | `lint-a5: PASS ... on the sources` before the compile, `timing met`, `(e) this core does not use the SDRAM`, `HPS IO hash: the expected one`, `DONE (check..manifest)`, exit 0; `output_files/Template_DE25.{ipgen.log,prelint.txt,image,verdict}` |
| 4 | after 3: `de25/tools/build.sh --from compile --to asm`, then `de25/tools/build.sh --from reports` | the second one: `FATAL: no ....image, so nothing ties an image to ...`, exit 1. Then `--from pfg`: exit 0 |
| 5 | after 3: the command `de25/tools/build.sh --detached` prints, then `--from reports` | the same results as 3, the timing verdict in the container's log |
| 6 | `echo "20.123457" > de25/core_mhz; de25/tools/build.sh --ipgen-only; rm de25/core_mhz` (about 2 minutes) | `de25_pll_core\|0 misses the frequency asked for`, exit 1, no `de25/ip/inputs.sha256`. If it passes, the IP's message has another form for the core's PLL: only `pll_audio`'s has been seen |
| 7 | a scratch core with `reg d; always @(posedge clk_sys) d <= ~d; always @(posedge d) q <= ~q;` and `q` on a pin | `clocks NOT CONSTRAINED: Unconstrained Clocks 1`, with the node's name. The 332060 line in the bench is made up; correct it from this report |
| 8 | in the same core, `set_false_path -to [get_registers {*gone*}]` in the core's SDC | `constraints NOT APPLIED`, with 332174 and 332049. Their form is from DE10 builds' logs |
| 9 | a core that takes `reg [2:0] st = 3'd4;` inside an `always` block | stops before the compile, naming `FILE\|reg [2:0] st = 3'd4;` |
| 10 | in the core of 7, a line `gone_command` at the top of its SDC, before `create_generated_clock` | exit 1 with `constraints NOT APPLIED`, naming 332000's or 332008's text. Those two and 332012 are matched from memory: no saved 26.3 log has one, and 26.3 may stop by itself. If it carries on and the build says `timing met`, correct the numbers in `sta-verdict.sh` from the report |

## What each port must add

- `de25/de10_revision`: the DE10 revision's name (required; without it `port-check.py` fails and names the candidates).
- `de25/macro_disposition`, where a DE10 macro is not set alike: `<MACRO>|not set|<reason>`. Found so far: NES
  `LW_DIAG`, `MISTER_LW_OSD`; SNES `MISTER_SMALL_VBUF` (inert on this board, docs/DE25.md); scv `EPOCHTV1_HIDE_OVERSCAN`
  (a feature: look at it); Studio-II `MISTER_DIRECT_VIDEO`. PCXT also needs `source profiles/<its profile>.tcl` in
  `de25/de10_revision`.
- Only where the build asks for them: `de25/sdc_messages.allow` (the message as printed), `de25/init16754.allow`
  (`FILE|TEXT` as printed), in both a line for each site even where two have the same words, `de25/pll_accept` (`<IP>|<output>|<MHz>|<reason>`), `de25/sdram_io.allow` (`<pin>|<reason>`).
- An `output_files/` made before this change has no `<rev>.image`: one `build.sh --from pfg` (or a new build) makes it.

## The review's findings (2026-12-24), all four accepted

1. An SDRAM tied to `'Z` was reported as 37 pins without a register: fixed. The fit report's "TRI Primitive" alone does
   not count, as the review offered: synthesis must also list `SDRAM_CLK` under 13010. A pin at `'Z` beside a running
   clock is still reported, because it floats at the memory.
2. A `DDRAM_CLK` behind a clock switch: fixed, each clock is held against the limit.
3. 332054, 332000, 332008, 332012, and a listed SDC file that is not there (`--pre`): fixed; run 10 is owed for the forms.
4. One line in `de25/init16754.allow` accepted every register with its text: fixed, and the same in `de25/sdc_messages.allow`.

## Requests for other groups' files

- `tb/de25/all.sh`: `one tools tb/de25/tools.sh` in the quick set, `one tools_F tb/de25/tools.sh F` in the full one.
- `de25/tools/lint-a5.sh`, `de25/ip/make-ip.sh`: **no patch is needed.** The bank-3A sites are refused in
  `port-check.py`, the core-file 16754 rule reads lint's `  LIST FILE:LINE: (1) ...` lines (keep their form; the A3
  cases check it on the real lint), and lint before the compile runs in a directory of links without `output_files/`.
- `de25/README.md` 6.4 and `de25/CLAUDE.md` (Build): the texts say that the hash is compared only when
  `DE25_EXPECT_HPS_IO_HASH` is set, and that `port-check.py` checks three things. Now: generation 1's hash is the
  default and `any` turns it off; (a) covers macros and the DE10 qsf; (d), (e), (f) are new; the files above; exit 3
  comes from every `--from` step; `<rev>.sta.rpt` problems, a changed image and an unlisted SDC message stop the build.
  `de25/tools/sta-verdict.sh` needs a row in both tool tables.
- `docs/DE25-PORTING-LESSONS.md` step 11 and 2.9: the same, with `de25/de10_revision` among the per-core files.

## Limits

- (d) compares with what `de25/`'s files ask for. A mistyped frequency that the PLL can make is not found.
- (f) takes each port's clock from the Design Assistant's crossing rows; if a later Quartus drops them, the check
  fails with "no CDC row" and does not pass quietly.
- (a) reads Tcl line by line: an assignment inside a one-line `if`, or a `source` line it cannot read, is an error; one
  in a multi-line `if` counts as active.
