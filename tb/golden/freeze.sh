#!/bin/sh
# Freezes the mailbox pair and the two LW modules arms C and D compare against, as gold_ modules, for arm J of
# tb/run.sh and the gold twins of tb/sfeed_tb.sv and tb/fio_tb.sv: the copies are this script's output from one
# commit, never edited by hand. Run from anywhere in the tree: sh tb/golden/freeze.sh [REV] (default: the SHA in
# the copies' header lines, or HEAD when there are none). Needs git.
#   gold_hps_ocram_master.sv  sys/hps_ocram_master.sv with hps_ocram_{master,tsink,diag,evt} renamed gold_*, and
#                             without the trailing undefs of MISTER_OCRAM_MARK and MISTER_OCRAM_POLL (the copy is
#                             compiled ahead of the live file, which must still see the bench's values); with
#                             the events-offer and line-turn fixes applied (EVFIX, LINEFIX below), behaviour fixes the
#                             twin must not hide
#   gold_hps_ocram_rx.sv      sys/hps_ocram_rx.sv with hps_ocram_{rx,sfeed,fplay} renamed gold_*, its build macro
#                             GOLD_OCRAM_RX_BUILT
#   gold_lw_sector.sv         sys/lw_sector.sv, lw_sector renamed gold_lw_sector; with ENDFIX below, a behaviour fix
#   gold_lw_lane.sv           the lw_lane module of sys/lw_lane.sv alone (lw_link stays shared), as gold_lw_lane
# The crossing cells of sys/lw_cdc.sv and lw_link are shared, not frozen: no step changes them.
cd "$(dirname "$0")/../.." || exit 2
D=tb/golden
rev=$1
[ -n "$rev" ] || rev=$(sed -n '1s/^\/\/ FROZEN from \([0-9a-f]\{40\}\):.*/\1/p' $D/gold_hps_ocram_master.sv 2>/dev/null)
[ -n "$rev" ] || rev=HEAD
sha=$(git rev-parse --verify "$rev^{commit}") || { echo "freeze.sh: no commit $rev" >&2; exit 2; }
hdr() { echo "// FROZEN from $sha:$1 by tb/golden/freeze.sh: never edit, re-run the script"; }
R='s/\bhps_ocram_(master|tsink|diag|evt|rx|sfeed|fplay)\b/gold_hps_ocram_\1/g; s/gold_(hps_ocram_[a-z]+\.sv)/\1/g'
# EVFIX: an events offer does not outlive its session (Template b969a7f, a fix to the base's behaviour): the offer in
# hand is spent at a run end or hello, one in flight is voided on arrival. Each edit must apply exactly once.
EV1="reg         ev_wait = 1'b0;            // an offer is asked for and not yet in"
EV2="	if (e_v) begin ev_wait <= 1'b0; ev_have <= 1'b1; end"
EV3="	if (st_wait && ev_have && !st_wok && wr_act != W_REC && !run_ended) begin"
evfix() {
  awk -v a="$EV1" -v b="$EV2" -v c="$EV3" '
    $0 == a { print; print "reg         ev_void = 1'"'"'b0;            // the offer in flight was asked for by an ended session"; n1++; next }
    $0 == b { print "\tif (e_v) begin ev_wait <= 1'"'"'b0; ev_have <= !ev_void; ev_void <= 1'"'"'b0; end"; n2++; next }
    $0 == c { print "\tif (run_ended || hello_start) begin"; print "\t\tev_have <= 1'"'"'b0;";
              print "\t\tif ((ev_wait && !e_v) || e_ask) ev_void <= 1'"'"'b1;"; print "\tend"; print; n3++; next }
    { print }
    END { if (n1 != 1 || n2 != 1 || n3 != 1) { print "freeze.sh: EVFIX did not apply once" > "/dev/stderr"; exit 1 } }'
}
# LINEFIX: the EVT and mark lines' re-reads give a waiting record store or C_BIND store its turn, as a consumer's. The
# frozen file has no w_req: rec_want below is its arbiter's own record conditions. Each edit must apply exactly once.
LF1="reg  line_yield_q = 1'b0;                  // a step-4 re-read ran and the consumers have not had their turn"
LF2="	else if ((t_job == J_C0) || (t_job == J_C1) || !consumer_req)"
LF3="// The arbiter: the terminal store, the fault's C_STATE store, the poll's or the line's reads when due, the"
linefix() {
  awk -v a="$LF1" -v b="$LF2" -v c="$LF3" '
    $0 == a { print "reg  rec_wait_q = 1'"'"'b0;                    // a record'"'"'s store or the C_BIND store is waiting"
              print "wire turn_req = consumer_req | rec_wait_q;"; print; n1++; next }
    $0 == b { print "\telse if ((t_job != J_NONE && t_job != J_TERM && t_job != J_FAULT && t_job != J_POLL && t_job != J_HELLO &&"
              print "\t          t_job != J_STO) || !turn_req)"; n2++; next }
    /line_yield_q && consumer_req/ { sub(/consumer_req/, "turn_req"); n4++ }
    $0 == c { print "`ifdef MISTER_OCRAM_DIAG"
              print "wire rec_want = (rec_act && !(rec_k == 6'"'"'d1 && !rec_kind_q && !snap_ready)) || mark_ok || verdict_ok;"
              print "`else"; print "`ifdef MISTER_OCRAM_SECTOR_SLOT"
              print "wire rec_want = (rec_act && (!rec_word || rec_wv || rec_k == rec_len_q + 11'"'"'d1) && (!st_wait || st_wok)) ||"
              print "                brec_ok || rq_ok || mq_ok"
              print "`ifdef MISTER_OCRAM_LANE"; print "                || rep_ok"; print "`endif"
              print "`ifdef MISTER_OCRAM_EVT"; print "                || ev_ok"; print "`endif"; print "                ;"
              print "`else"; print "wire rec_want = 1'"'"'b0;"; print "`endif"; print "`endif"
              print "always @(posedge clk) rec_wait_q <= rec_want || (bind_pend && !bind_hold);"; print ""; print; n3++; next }
    { print }
    END { if (n1 != 1 || n2 != 1 || n3 != 1 || n4 != 2) { print "freeze.sh: LINEFIX did not apply once" > "/dev/stderr"; exit 1 } }'
}
# ENDFIX: the primary consumer's reset in the cycle a frame's last word ends starts no fill, and a BEGIN popped as a
# fill begins is rejected, not lost (sys/lw_sector.sv's fend). Each edit must apply exactly once.
EF1="wire [12:0] flen = (fsel == 2'd0) ? FRAME : (fsel == 2'd1) ? XFRAME0 : XFRAME1;"
EF2="	if (c_reset && fs == F_STREAM && fsel == 2'd0) begin"
endfix() {
  awk -v a="$EF1" -v b="$EF2" '
    $0 == a { print; print "wire       fend  = wend && fexp >= flen - 1'"'"'d1;"; n1++; next }
    /^wire       rj     = q_beg && / { n2 += sub(/ \|\| fs == F_STREAM\);$/, " || fs == F_STREAM || fs == F_FILL);") }
    $0 == b { print "\tif (c_reset && fs == F_STREAM && fsel == 2'"'"'d0 && !fend) begin"; n3++; next }
    { print }
    END { if (n1 != 1 || n2 != 1 || n3 != 1) { print "freeze.sh: ENDFIX did not apply once" > "/dev/stderr"; exit 1 } }'
}
{ echo "$(hdr sys/hps_ocram_master.sv), with EVFIX and LINEFIX"
  git show "$sha:sys/hps_ocram_master.sv" | sed -E "$R" | sed -E '/^`undef MISTER_OCRAM_(MARK|POLL)$/d' | evfix | linefix
} > $D/gold_hps_ocram_master.sv || exit 1
{ hdr sys/hps_ocram_rx.sv
  git show "$sha:sys/hps_ocram_rx.sv" | sed -E "$R; s/\bLW_OCRAM_RX_BUILT\b/GOLD_OCRAM_RX_BUILT/g"
} > $D/gold_hps_ocram_rx.sv || exit 1
{ echo "$(hdr sys/lw_sector.sv), with ENDFIX"
  git show "$sha:sys/lw_sector.sv" | sed -E 's/\blw_sector\b/gold_lw_sector/g; s/gold_(lw_sector\.sv)/\1/g' | endfix
} > $D/gold_lw_sector.sv || exit 1
{ hdr sys/lw_lane.sv
  printf '`ifdef MISTER_LW\n`ifdef MISTER_LW_LANE\n`default_nettype none\n\n'
  git show "$sha:sys/lw_lane.sv" | awk '/^module lw_lane\>/ { on = 1 } on { print } on && /^endmodule/ { exit }' |
    sed -E 's/^module lw_lane\b/module gold_lw_lane/'
  printf '\n`default_nettype wire\n`endif\n`endif\n'
} > $D/gold_lw_lane.sv || exit 1
for f in gold_hps_ocram_master gold_hps_ocram_rx gold_lw_sector gold_lw_lane; do
  grep -q '^module gold_' $D/$f.sv || { echo "freeze.sh: $D/$f.sv has no gold_ module" >&2; exit 1; }
done
echo "freeze.sh: tb/golden frozen from $sha"
