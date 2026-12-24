#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# DE25 framework benches (tb/de25/lw_a5_tb.sv, tb/de25/axi4_m.sv), one run per arm; run from the repository root.
#   A    hps_lw_bridge_a5 under random AXI4 traffic: AW and W in either order with random gaps, every burst type,
#        LEN to 256, every size (and oversize), random IDs, random BREADY/RREADY stall modes, the 4 KB wrap, all
#        of the 512 MB, HPS resets at random instants mid-transaction (orphans freed), every register started X,
#        every state encoding of both machines forced and reset, the unused code without rst idle in one cycle,
#        half the HPS resets warm reboots (the shell's rst mid-traffic); 2 x A5_TXNS transactions; the checker matches
#        every response to its transaction (ID, RLAST, data), holds every wait to its fixed cycles and fails a
#        transaction unanswered.  A50 and A100: the bridge clock at 50 and 100 MHz, seeds 1 and 2 (one clock: the
#        rate alone would make the two runs cycle-identical)
#   B    hps_lw_bridge_a5 and the AXI3 sys/hps_lw_bridge.sv (through tb/lw_stub_atom.sv) driven by one master
#        with what both serve (LEN <= 15, below 2 MiB, HPS resets): every READY, VALID, payload and register-bus
#        signal equal in every cycle
#   C    hps_lw_bridge_a5 + lw_gp with a clk_sys link front, the crossing cells' delay models (LW_TB_CDC) and
#        seeds LW_TB_SEEDS: stage 1 alone (clk_sys without an edge: the IDs, TICKS one per bridge cycle, the
#        masked window, the directed addresses of C10 as single, single-store and 16-beat accesses, each OKAY
#        in its fixed cycles, before and after RELEASE; RELEASE sticky, SHELL_STAT.released), the shell page, P3 (GPI snapshots never torn), P2b (the acked four-phase handshake
#        with io_wait stalls: zero loss, level <= 2), P1 (bursts of up to DEPTH stores: in order, each held >=
#        MIN_HOLD), P2 (clk_sys stopped: fixed answers, DEPTH queued, the rest dropped and counted, saturating,
#        applied in order on restart), P2c (the unacked fast discipline: overflow flagged and counted, required
#        at 2 MHz), the HPS reset.  C<f>_<b>: clk_sys f = 2, 12, 21, 33, 53, 100, 150, 200 MHz (2, 12, 21.477,
#        33.8688, 53.69, 100, 150, 200, plus 50 ppm), bridge clock b = 50 or 100 MHz; last, a warm reboot (rst
#        again, clk_sys running): RELEASE, released, GPO and the queue back to idle, then a second release
#   D    axi4_answer_all at 128 bits, 38-bit addresses: arm A's torture with no bus behind it.  D50, D100 (seeds 1, 2)
#   Q    lw_gp alone at the register bus with the delay models: random GPO, W1C, RELEASE, DDR_CTRL, partial,
#        burst and aliased stores, the shell's rst and lw_hrst mid-transfer, clk_sys started and stopped, an
#        independent model every cycle, every presented word in order, after an rst only the word in flight.
#        Q<f>_<b> at 8 ratios
#   P    the shell's fixed point (C9): firewall, answering stub and lw_gp with the bus idle (payloads random, no
#        VALID), clk_sys stopped then running; every register held at its initial value, then woken one at a
#        time in random order (or, clk_sys stopped, held X until it wakes), A5_ORDERS orders: no output ever leaves its idle value,
#        and each of our registers' reset value is its initial value.  P50, P100
#   V    verilator --lint-only -Wall on the three modules at their defaults and every lw_gp depth: silent
#   F    fault injection: each arm tb/de25/faults.txt names runs once on sys/ as its mutants run (A5_QUICK, seed 1)
#        and must PASS, else its mutants are not judged and F fails; each mutant is then built into a scratch copy
#        and is CAUGHT when it compiles and its arm fails (a FAIL line, FAILED: timeout, no result line); one that
#        does not compile is COMPILE, reported and not caught, and fails F, as does a MISSED one
# C220_100 stands where C200_100 would repeat C100_50's ratio.  A5_FAULTS names another mutant list for F.
# Groups: A = A50 A100, C = every C arm, D = D50 D100, P = P50 P100, Q = every Q arm; default: V A B C D P Q.  A5_QUICK=1 shortens the runs.
# Outside the container: LW_TB_IMAGE names the image (iverilog >= 12); A5_TB_OUT the output directory.
set -u
ARMS=${*:-${A5_TB_ARMS:-V A B C D P Q}}
O=${A5_TB_OUT:-tb/de25/out}
SRC=${A5_SRC:-sys}
JOBS=${A5_JOBS:-8}
SEEDS=${LW_TB_SEEDS:-1 2 3}

if [ -z "${A5_INNER:-}" ] && ! iverilog -V 2>/dev/null | grep -q 'version 1[2-9]'; then
  if [ -n "${LW_TB_IMAGE:-}" ]; then
    mkdir -p "$O"; OA=$(cd "$O" && pwd)
    # under the repository the directory is already in the /w mount: name it there; elsewhere mount it as itself
    case $OA in "$PWD") V=""; OI=/w;; "$PWD"/*) V=""; OI=/w/${OA#"$PWD"/};; *) V="-v $OA:$OA"; OI=$OA;; esac
    exec docker run --rm -u "$(id -u):$(id -g)" $V -e A5_TB_ARMS="$ARMS" -e A5_TB_OUT="$OI" -e A5_SRC="$SRC" \
      -e A5_JOBS="$JOBS" -e LW_TB_SEEDS="$SEEDS" -e A5_QUICK="${A5_QUICK:-}" -e A5_FAULTS="${A5_FAULTS:-}" -e A5_INNER=1 -v "$PWD:/w" -w /w \
      "$LW_TB_IMAGE" sh tb/de25/run.sh
  fi
  echo "tb/de25/run.sh: needs Icarus Verilog >= 12 on PATH, or LW_TB_IMAGE set to an image with it" >&2; exit 2
fi

mkdir -p "$O"
Q=""; [ -n "${A5_QUICK:-}" ] && Q="-DA5_TXNS=4000 -DA5_WORDS=600 -DA5_ORDERS=40 -DA5_QOPS=30000"
RTL="$SRC/lw_cdc.sv $SRC/de25/hps_lw_bridge_a5.sv $SRC/de25/axi4_answer_all.sv $SRC/de25/lw_gp.sv"
TB="tb/de25/axi4_m.sv tb/de25/lw_a5_tb.sv"

# regs FILE MODULE: "name array" for each register declared at module level
regs() {
  awk -v M="$2" '
    /^module / { n = $2; sub(/[ (#;].*/, "", n); inm = (n == M); next }
    /^endmodule/ { inm = 0 }
    inm && /^(\(\* preserve \*\) )?reg[ \t]/ {
      l = $0; sub(/^\(\* preserve \*\) /, "", l); sub(/^reg[ \t]+/, "", l); sub(/^\[[^]]*\][ \t]*/, "", l)
      match(l, /^[A-Za-z_][A-Za-z0-9_]*/); nm = substr(l, RSTART, RLENGTH); r = substr(l, RSTART + RLENGTH)
      if (nm != "word") print nm, (r ~ /^[ \t]*\[/) }' "$1"
}

# scramble ARM: a5_scramble.vh for the arm's instances. Our registers start X and must not be X after the
# resets; the lw_cdc.sv cells (no reset by design: they converge from any state) start at random.
scramble() {
  F="$O/$1/a5_scramble.vh"; mkdir -p "$O/$1"
  case $1 in
    A*) OURS="fw.fw:hps_lw_bridge_a5.sv:lw_axi4_regbus"; ARST="fw.hrst_c"; XF=""; SY="";;
    C*) OURS="fw.fw:hps_lw_bridge_a5.sv:lw_axi4_regbus gp:lw_gp.sv:lw_gp"; ARST="fw.hrst_c"
        XF="gp.gpo_x gp.gpi_c"; SY="";;
    D*) OURS="aa.fw:hps_lw_bridge_a5.sv:lw_axi4_regbus"; ARST="aa.hrst_c"; XF=""; SY="";;
    *)  OURS=""; ARST=""; XF=""; SY="";;
  esac
  {
    echo "// written by tb/de25/run.sh for arm $1"
    echo "task scramble(input dummy); integer q; begin"
    for e in $OURS; do
      p=${e%%:*}; r=${e#*:}; f=${r%%:*}; m=${r#*:}
      regs "$SRC/de25/$f" "$m" | while read -r nm ar; do
        if [ "$ar" = 1 ]; then echo "  for (q = 0; q < 16; q = q + 1) tb.$p.$nm[q] = 'bx;"
        else echo "  tb.$p.$nm = 'bx;"; fi
      done
    done
    for p in $ARST; do echo "  tb.$p.lwa0_q = \$random; tb.$p.lwa1_q = \$random;"
                       echo "  tb.$p.sync.lws0_q = \$random; tb.$p.sync.lws1_q = \$random;"; done
    for p in $SY; do echo "  tb.$p.lws0_q = \$random; tb.$p.lws1_q = \$random;"; done
    for p in $XF; do
      echo "  tb.$p.lwsrc_d = {\$random, \$random}; tb.$p.lwtg_r = \$random; tb.$p.lwtg_a = \$random;"
      echo "  tb.$p.d_v = \$random; tb.$p.cap.lwq_d = {\$random, \$random};"
      echo "  tb.$p.sync_r.lws0_q = \$random; tb.$p.sync_r.lws1_q = \$random;"
      echo "  tb.$p.sync_a.lws0_q = \$random; tb.$p.sync_a.lws1_q = \$random;"
    done
    echo "end endtask"
    echo "task xcheck(input dummy); begin"
    for e in $OURS; do
      p=${e%%:*}; r=${e#*:}; f=${r%%:*}; m=${r#*:}
      regs "$SRC/de25/$f" "$m" | while read -r nm ar; do
        [ "$ar" = 1 ] && continue
        echo "  checks = checks + 1; if (^(tb.$p.$nm) === 1'bx) begin fails = fails + 1; \$display(\"FAIL X after reset: $p.$nm\"); end"
      done
    done
    echo "end endtask"
  } > "$F"
  grep -c "= 'bx" "$F" > "$O/$1/scrambled.n"
}

# fixpt ARM: a5_fixpt.vh, the hold / wake tasks of arm P over every register of the shell, lw_cdc.sv's cells
# included; our registers (not the cells') also get the reset-equals-initial check
fixpt() {
  F="$O/$1/a5_fixpt.vh"; L1="$O/$1/fx.list"; mkdir -p "$O/$1"; : > "$L1"
  for e in fw.fw:hps_lw_bridge_a5.sv:lw_axi4_regbus aa.fw:hps_lw_bridge_a5.sv:lw_axi4_regbus gp:lw_gp.sv:lw_gp; do
    p=${e%%:*}; r=${e#*:}; f=${r%%:*}; m=${r#*:}
    regs "$SRC/de25/$f" "$m" | while read -r nm ar; do [ "$ar" = 1 ] || echo "$p.$nm 1" >> "$L1"; done
  done
  for p in fw.hrst_c aa.hrst_c; do for r in lwa0_q lwa1_q sync.lws0_q sync.lws1_q; do echo "$p.$r 0"; done; done >> "$L1"
  for p in gp.gpo_x gp.gpi_c; do
    for r in lwsrc_d lwtg_r lwtg_a d_v cap.lwq_d sync_r.lws0_q sync_r.lws1_q sync_a.lws0_q sync_a.lws1_q; do
      echo "$p.$r 0"; done; done >> "$L1"
  awk '{ n[NR - 1] = $1; o[NR - 1] = $2 }
    END {
      N = NR
      print "// written by tb/de25/run.sh for arm P: " N " registers"
      print "localparam integer FX_N = " N ";"
      m = 0; for (k = 0; k < N; k++) m += o[k]; print "localparam integer FX_OURS = " m ";"
      for (k = 0; k < N; k++) print "reg [255:0] fx_s" k " = 0;"
      print "task fx_snap(input dummy); begin"
      for (k = 0; k < N; k++) print "  fx_s" k " = tb." n[k] ";"
      print "end endtask"
      print "task fx_hold(input integer k, input xm); begin case (k)"
      for (k = 0; k < N; k++) print "  " k ": if (xm) force tb." n[k] " = \x27bx; else force tb." n[k] " = fx_s" k ";"
      print "endcase end endtask"
      print "task fx_wake(input integer k); begin case (k)"
      for (k = 0; k < N; k++) print "  " k ": begin release tb." n[k] "; tb." n[k] " = fx_s" k "; end"
      print "endcase end endtask"
      print "task fx_init(input dummy); begin"
      for (k = 0; k < N; k++)
        print "  checks = checks + 1; if (^fx_s" k " === 1\x27bx) begin fails = fails + 1; $display(\"FAIL no initial value: " n[k] "\"); end"
      print "end endtask"
      print "task fx_rst(input dummy); begin"
      for (k = 0; k < N; k++) if (o[k] == 1)
        print "  checks = checks + 1; if (tb." n[k] " !== fx_s" k ") begin fails = fails + 1; $display(\"FAIL reset value is not the initial value: " n[k] "\"); end"
      print "end endtask"
    }' "$L1" > "$F"
}

# the clk_sys half period, ps, for f MHz
sys_hp() {
  case $1 in 2) echo 250000;; 12) echo 41667;; 21) echo 23281;; 33) echo 14762;; 53) echo 9313;; 100) echo 5000;;
             150) echo 3333;; 200) echo 2500;; 220) echo 2273;; *) return 1;; esac
}

# the arm's macros
defs() {
  case $1 in
    A50) echo "-DA5_ARM_A -DA5_BR_HP_PS=10000";;
    A100) echo "-DA5_ARM_A -DA5_BR_HP_PS=5000";;
    B) echo "-DA5_ARM_B -DA5_BR_HP_PS=5000";;
    D50) echo "-DA5_ARM_D -DA5_BR_HP_PS=10000";;
    D100) echo "-DA5_ARM_D -DA5_BR_HP_PS=5000";;
    Q*_*) f=${1#Q}; b=${f#*_}; f=${f%_*}
          h=$(sys_hp "$f") || return 1
          case $b in 50) bh=10000;; 100) bh=5000;; *) return 1;; esac
          echo "-DA5_ARM_Q -DLW_TB_CDC -DA5_SYS_HP_PS=$h -DA5_BR_HP_PS=$bh";;
    P50) echo "-DA5_ARM_P -DA5_BR_HP_PS=10000";;
    P100) echo "-DA5_ARM_P -DA5_BR_HP_PS=5000";;
    C*_*) f=${1#C}; b=${f#*_}; f=${f%_*}
          h=$(sys_hp "$f") || return 1
          case $b in 50) bh=10000;; 100) bh=5000;; *) return 1;; esac
          s=""; [ "$f" = 2 ] && s="-DA5_SLOW"
          echo "-DA5_ARM_C -DLW_TB_CDC -DA5_SYS_HP_PS=$h -DA5_BR_HP_PS=$bh $s";;
    *) return 1;;
  esac
}

# run ARM: compile, then each seed (C) or seed 1; the verdict line goes to $O/ARM/verdict
run() {
  g=$1; d=$(defs "$g") || { echo "arm $g: FAILED (unknown arm)" > "$O/$g.verdict"; return; }
  scramble "$g"
  case $g in P*) fixpt "$g";; esac
  X=""; [ "$g" = B ] && X="tb/lw_stub_atom.sv sys/hps_lw_bridge.sv"
  if ! iverilog -g2012 -DMISTER_LW $d $Q -I "$O/$g" -I "$SRC/de25" -I "$SRC" -s tb -o "$O/$g/tb.vvp" \
       $TB $RTL $X > "$O/$g/compile.log" 2>&1; then
    echo "arm $g: FAILED (does not compile: $O/$g/compile.log)" > "$O/$g.verdict"; return
  fi
  ss=1; case $g in C*|Q*) ss=$SEEDS;; A100|D100) ss=2;; esac
  res=""; bad=0
  for s in $ss; do
    vvp -n "$O/$g/tb.vvp" +lw_seed=$s > "$O/$g/seed$s.log" 2>&1
    l=$(grep -E '^(PASSED|FAILED)' "$O/$g/seed$s.log" | tail -1)
    [ -n "$l" ] || l="FAILED: no result line"
    case $l in PASSED*) ;; *) bad=1;; esac
    res="$res${res:+; }seed $s $l"
  done
  if [ $bad = 0 ]; then echo "arm $g: PASSED; $res" > "$O/$g.verdict"
  else echo "arm $g: FAILED; $res" > "$O/$g.verdict"; fi
}

lint() {
  : > "$O/V.log"; st=0
  # PROCASSINIT: see tb/run.sh's VNI
  VNI=""; verilator -Wno-PROCASSINIT --version >/dev/null 2>&1 && VNI=-Wno-PROCASSINIT
  for t in hps_lw_bridge_a5 axi4_answer_all lw_gp; do
    verilator --lint-only --quiet-stats -Wall $VNI -DMISTER_LW -I"$SRC" -I"$SRC/de25" --top-module $t $RTL >> "$O/V.log" 2>&1 || st=1
  done
  for dp in 2 4 8 16; do for h in 1 2 3; do
    verilator --lint-only --quiet-stats -Wall $VNI -DMISTER_LW -I"$SRC" -I"$SRC/de25" --top-module lw_gp -GDEPTH=$dp -GMIN_HOLD=$h \
      "$SRC/lw_cdc.sv" "$SRC/de25/lw_gp.sv" >> "$O/V.log" 2>&1 || st=1
  done; done
  if [ $st = 0 ] && [ ! -s "$O/V.log" ]; then echo "arm V: PASSED (verilator -Wall silent, 15 configurations)"
  else echo "arm V: FAILED (see $O/V.log)"; fi
}

# faults: each line of tb/de25/faults.txt is "name|arm|file|perl substitution"; the mutant must make its arm FAIL
faults() {
  : > "$O/F.log"; st=0; n=0
  FL=${A5_FAULTS:-tb/de25/faults.txt}
  [ -r "$FL" ] || { echo "arm F: FAILED (no mutant list $FL)"; return; }
  # the baselines: each arm the list names, on sys/ with the mutants' settings, must PASS before its mutants count
  BA=$(grep -v '^#' "$FL" | grep -v '^$' | cut -d'|' -f2 | grep -v '^[FV]\{0,1\}$' | sort -u | tr '\n' ' ')
  rm -rf "$O/F_base"
  # shellcheck disable=SC2086
  A5_TB_ARMS="" A5_SRC=sys A5_TB_OUT="$O/F_base" A5_INNER=1 A5_QUICK=1 LW_TB_SEEDS=1 sh tb/de25/run.sh $BA \
    > "$O/F_base.out" 2>&1
  green=" "
  for arm in $BA; do
    if grep -q "^arm $arm: PASSED" "$O/F_base.out"; then green="$green$arm "
    else echo "FAIL F: baseline $arm not green; its mutants not judged ($(grep "^arm $arm:" "$O/F_base.out"))" >> "$O/F.log"; st=1; fi
  done
  nk=0 nc=0
  while IFS='|' read -r nm arm f sub; do
    case $nm in ''|\#*) continue;; esac
    n=$((n + 1))
    case $arm in F|V|"") echo "fault $nm: arm $arm cannot carry a mutant" >> "$O/F.log"; st=1; continue;; esac
    case $green in *" $arm "*) ;; *) echo "fault $nm: NOT JUDGED (baseline $arm not green)" >> "$O/F.log"; st=1; continue;; esac
    M="$O/F_$nm/sys"; rm -rf "$O/F_$nm"; mkdir -p "$M/de25"
    cp sys/lw_cdc.sv "$M/"; cp sys/de25/*.sv sys/de25/*.vh "$M/de25/"
    cp "$M/$f" "$M/$f.orig"; sed -e "$sub" "$M/$f.orig" > "$M/$f"
    if cmp -s "$M/$f" "$M/$f.orig"; then echo "fault $nm: MUTATION DID NOT APPLY" >> "$O/F.log"; st=1; continue; fi
    r=$(A5_TB_ARMS="" A5_SRC="$M" A5_TB_OUT="$O/F_$nm" A5_INNER=1 A5_QUICK=1 LW_TB_SEEDS=1 sh tb/de25/run.sh "$arm" |
        grep '^arm')
    case $r in
      *'does not compile'*|*'unknown arm'*)
        echo "fault $nm: COMPILE, not caught, by arm $arm ($r)" >> "$O/F.log"; st=1; nc=$((nc + 1));;
      *FAILED*)
        echo "fault $nm: CAUGHT by arm $arm: $(grep -h '^FAIL\|^FAILED' "$O"/F_$nm/*/seed*.log | sort | uniq -c | sort -rn | head -3 | tr -s ' ' | tr '\n' ';')" >> "$O/F.log"
        nk=$((nk + 1));;
      *) echo "fault $nm: MISSED by arm $arm ($r)" >> "$O/F.log"; st=1;;
    esac
  done < "$FL"
  [ $n -gt 0 ] || { echo "arm F: FAILED (the mutant list is empty)"; return; }
  if [ $st = 0 ]; then echo "arm F: PASSED ($n mutants, each caught; baselines green: ${BA% })"
  else echo "arm F: FAILED ($n mutants: $nk caught, $nc COMPILE, $((n - nk - nc)) missed, not applied or not judged)"; fi
}

L=""
for g in $ARMS; do
  case $g in
    A) L="$L A50 A100";;
    D) L="$L D50 D100";;
    P) L="$L P50 P100";;
    C) for c in 2_50 2_100 12_50 12_100 21_50 21_100 33_50 33_100 53_50 53_100 100_50 100_100 150_50 150_100 \
                200_50 220_100; do L="$L C$c"; done;;
    Q) for c in 2_100 12_50 33_100 53_50 100_100 150_50 200_50 220_100; do L="$L Q$c"; done;;
    *) L="$L $g";;
  esac
done

R=""; n=0
for g in $L; do
  case $g in V|F) continue;; esac
  rm -f "$O/$g.verdict"
  run "$g" &
  n=$((n + 1)); [ $n -ge "$JOBS" ] && { wait; n=0; }
done
wait
rc=0
for g in $L; do
  case $g in
    V) v=$(lint);;
    F) faults > "$O/F.out"; cat "$O/F.log"; v=$(tail -1 "$O/F.out");;
    *) v=$(cat "$O/$g.verdict" 2>/dev/null || echo "arm $g: FAILED (no verdict)");;
  esac
  case $v in *FAILED*) rc=1;; esac
  R="$R$v
"
done
echo "== results"; printf '%s' "$R"; exit $rc
