# SPDX-License-Identifier: GPL-3.0-or-later
# The HPS IO hash of a DE25 core image (.core.rbf), PARSED from the image's section layout and cross-checked by a
# search: de25/tools/build.sh's hash step, runnable on its own on any saved image.
#
# The layout (a fact, no code taken): the image's sections each start with the magic 0x97566593, their size at +8
# and their type at +0xC. The first section (type "CMF") has its header at 0x400, so the little-endian u32 at 0x408
# is its size, which is where the next section, the IO section (type "IO"), starts; the IO section holds the HPS IO
# hash, 32 bytes, at +0x374. Source: the de25-nano-debian project (MIT), packages/fpga-tools/de25-fpga:173-179 and
# how-it-works.md:103-108, which credit cramt/agilex5-re. Checked on compile 3's two images: [0x408] = 0x6A000, the
# magic and "IO" there, the hash at 0x6A374, as quartus_pfg -i prints it.
#
# usage: python3 -I de25/tools/hps_io_hash.py RBF HASH
#   HASH  the value the Quartus reports print (64 hex digits), the search's input: the cross-check needs it, since a
#         search for the parsed value itself would always find it where it was parsed
# Prints "HASH OFFSET COUNT" (the parsed value in upper-case hex, its offset in hex, how often HASH occurs) and exits
# 0 only when: the first section's magic (at 0x400) and type ("CMF", at 0x40C) are as above, so the u32 at 0x408 is
# read only inside a recognised header; the IO section's magic and type are as above; HASH is the parsed value; and a
# search of the image for HASH finds it exactly once, at the parsed offset. Otherwise it says why and exits 1.
import struct
import sys

SECTION_MAGIC = 0x97566593
FIRST_AT = 0x400
FIRST_SIZE_AT = 0x408
FIRST_TYPE = b'CMF\0'
IO_TYPE = b'IO\0\0'
TYPE_AT = 0xC
HASH_AT = 0x374
HASH_LEN = 32


def fail(msg):
    sys.exit('hps_io_hash.py: FAIL: %s' % msg)


if len(sys.argv) != 3:
    sys.exit('usage: python3 -I de25/tools/hps_io_hash.py RBF HASH')
rbf = sys.argv[1]
d = open(rbf, 'rb').read()
if len(d) < FIRST_SIZE_AT + 4:
    fail('%s: %d bytes, too short to hold the first section\'s size at 0x%X' % (rbf, len(d), FIRST_SIZE_AT))
first = struct.unpack_from('<I', d, FIRST_AT)[0]
if first != SECTION_MAGIC:
    fail('%s: the first section at 0x%X has magic 0x%08X, not 0x%08X' % (rbf, FIRST_AT, first, SECTION_MAGIC))
if len(d) < FIRST_AT + TYPE_AT + 4 or d[FIRST_AT + TYPE_AT:FIRST_AT + TYPE_AT + 4] != FIRST_TYPE:
    fail('%s: the first section at 0x%X has type %r, not %r' %
         (rbf, FIRST_AT, d[FIRST_AT + TYPE_AT:FIRST_AT + TYPE_AT + 4], FIRST_TYPE))
io = struct.unpack_from('<I', d, FIRST_SIZE_AT)[0]
if io + HASH_AT + HASH_LEN > len(d):
    fail('%s: [0x%X] = 0x%X puts the IO section\'s hash past the end of the image (%d bytes)' %
         (rbf, FIRST_SIZE_AT, io, len(d)))
magic = struct.unpack_from('<I', d, io)[0]
if magic != SECTION_MAGIC:
    fail('%s: the section at [0x%X] = 0x%X has magic 0x%08X, not 0x%08X' %
         (rbf, FIRST_SIZE_AT, io, magic, SECTION_MAGIC))
typ = d[io + TYPE_AT:io + TYPE_AT + 4]
if typ != IO_TYPE:
    fail('%s: the section at 0x%X has type %r, not %r' % (rbf, io, typ, IO_TYPE))
off = io + HASH_AT
parsed = d[off:off + HASH_LEN]

want = sys.argv[2]
try:
    reported = bytes.fromhex(want)
except ValueError:
    reported = b''
if len(reported) != HASH_LEN:
    fail('HASH %r is not 64 hex digits' % want)
if reported != parsed:
    fail('%s: the reports print %s, the IO section at 0x%X holds %s' %
         (rbf, reported.hex().upper(), off, parsed.hex().upper()))

found, i = [], d.find(reported)
while i >= 0:
    found.append(i)
    i = d.find(reported, i + 1)
if found != [off]:
    fail('%s: the parsed hash is at 0x%X; a search for the reported value finds it at %s' %
         (rbf, off, ', '.join('0x%X' % x for x in found) or 'no offset'))
print('%s 0x%X %d' % (parsed.hex().upper(), off, len(found)))
