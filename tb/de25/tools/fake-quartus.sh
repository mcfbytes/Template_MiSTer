#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# tb/de25/tools.sh's quartus-run.sh: a compile hands out next.syn, next.fit and next.sta as this revision's reports
# (or stops, with a file fail-compile), asm writes a new sof, pfg an image that holds $HASH (the caller's)
set -eu
o=output_files/T_DE25
case "$1 ${2:-}" in
	"quartus_sh --version") echo "Version 26.3.0 Build 114 10/14/2026 SC Pro Edition";;
	"quartus_sh --flow")
		cp next.syn $o.syn.rpt; [ ! -f fail-compile ] || exit 1
		cp next.syn $o.flow.rpt; cp next.fit $o.fit.rpt; cp next.sta $o.sta.rpt;;
	quartus_asm*) date +%s%N > $o.sof; echo "; HPS IO hash ; $HASH ;" > $o.asm.rpt;;
	"quartus_pfg -c")
		python3 -I -c 'import hashlib, struct, sys
d = bytearray(0x6B000); struct.pack_into("<I", d, 0x400, 0x97566593); d[0x40C:0x410] = b"CMF\0"
struct.pack_into("<I", d, 0x408, 0x6A000); struct.pack_into("<I", d, 0x6A000, 0x97566593); d[0x6A00C:0x6A010] = b"IO\0\0"
d[0x6A374:0x6A394] = bytes.fromhex(sys.argv[3]); d[:32] = hashlib.sha256(open(sys.argv[1], "rb").read()).digest()
open(sys.argv[2], "wb").write(d)' "$3" "$4" "$HASH"
		echo "Info (19848): HPS IO hash is $HASH";;
	"quartus_pfg -i") echo "HPS IO hash: $HASH";;
	"quartus_ipgenerate "*) [ ! -f ipgen.txt ] || sed 's/^[0-9.:]* //' ipgen.txt;;
	"sh "*) "$@";;
	*) exit 1;;
esac
