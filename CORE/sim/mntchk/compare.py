#!/usr/bin/env python3
"""mntchk harness output against the expectations: compare.py emu.log"""
import re, sys

LONG = "The card's file system is damaged:\nthe image's cluster chain runs on\npast the file's end."
FREE = "The card's file system is damaged:\nthe image's last cluster is marked\nfree or bad."
def OVL(u): return "The image shares card clusters with\nthe mounted %s image: the card's\nfile system is damaged." % u

# (name, unit, code, extents or None = "more than one", message start or 'fat')
EXPECT = [
    ('GOOD.IMG', 0, 0x0000, 1, ''),
    ('FRAG.IMG', 1, 0x0000, None, ''),
    ('LONG.IMG', 1, 0x0E11, 1, LONG),
    ('FREE.IMG', 1, 0x0E12, 1, FREE),
    ('BADC.IMG', 1, 0x0E12, 1, FREE),
    ('SHORT.IMG', 1, 0xEE22, -1, 'fat'),         # FAT32$ERR_CHAIN: FILE_MAP's own refusal (its count undefined)
    ('CROSS.IMG', 1, 0x0E13, 1, OVL('Disk')),
    ('CROSS.IMG', 2, 0x0E13, 1, OVL('Disk')),
    ('GOOD2.IMG', 1, 0x0000, 1, ''),
    ('CROSS2.IMG', 2, 0x0E13, 1, OVL('CD')),
    ('E', 1, None, None, ''),
    ('CROSS2.IMG', 2, 0x0000, 1, ''),            # the CD ejected: nothing to overlap
    ('GOOD.IMG', 0, 0x0000, 1, ''),              # the disk again (never against itself)
    ('EMPTY.IMG', 1, 0x0000, 0, ''),
    ('ONE.IMG', 1, 0x0000, 1, ''),
    ('CROSS.IMG', 1, 0x0E13, 1, OVL('Disk')),
    ('GOOD2.IMG', 0, 0x0E13, 1, OVL('Floppy')),  # CROSS2 sits at the floppy
    ('E', 2, None, None, ''),
    ('GOOD2.IMG', 0, 0x0000, 1, ''),
]

log = open(sys.argv[1], errors='replace').read().replace('\r', '')
recs = re.findall(r'^(T .*?\||E [12])$', log, re.S | re.M)
fail = 0
if len(recs) != len(EXPECT):
    print('FAIL: %d records, %d expected' % (len(recs), len(EXPECT)))
    print(log[-2000:])
    sys.exit(1)
for rec, (name, unit, code, n, msg) in zip(recs, EXPECT):
    if name == 'E':
        ok = rec == 'E %d' % unit
    else:
        m = re.match(r'T (\S+) u=([0-9A-F]{4}) r9=([0-9A-F]{4}) n=([0-9A-F]{4}) msg=(.*)\|$', rec, re.S)
        ok = bool(m)
        if m:
            got_msg = m.group(5)
            ok = (m.group(1) == name and int(m.group(2), 16) == unit and int(m.group(3), 16) == code
                  and (True if n == -1 else int(m.group(4), 16) == n if n is not None else int(m.group(4), 16) > 1))
            if msg == '' or msg == 'fat':
                ok = ok and got_msg == 'fat'
            else:
                ok = ok and got_msg.startswith(msg)
                ok = ok and all(len(l) <= 36 for l in got_msg.split('\n'))   # the error screen's width
    print(('ok   ' if ok else 'FAIL ') + rec.split('\n')[0].rstrip('|'))
    if not ok:
        fail = 1
        print('     expected %s u=%d code=%s n=%s msg=%r' % (name, unit, code and '%04X' % code, n, msg[:40]))
        print('     got      %r' % rec)
if 'DONE' not in log:
    print('FAIL: the harness did not finish'); fail = 1
print('PASS' if not fail else 'FAILED')
sys.exit(fail)
