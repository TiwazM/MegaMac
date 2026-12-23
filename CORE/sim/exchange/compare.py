#!/usr/bin/env python3
"""compare.py EMU.LOG EXPECTED.HFS: the sectors the harness printed against hfsgen's volume"""
import re, struct, sys

log = open(sys.argv[1], 'rb').read().decode('latin1')
exp = open(sys.argv[2], 'rb').read()
m = re.search(r'LAYOUT ((?:[0-9A-F]{4} )+)', log)
if not m:
    print('FAIL: no LAYOUT line'); sys.exit(1)
lay = [int(x, 16) for x in m.group(1).split()]
names = ['entries', 'files', 'dirs', 'spc', 'total', 'alblst', 'catblks', 'nn', 'vsects_lo', 'vsects_hi', 'dropped', 'leaves', 'depth']
L = dict(zip(names, lay))
print('layout:', ' '.join('%s=%d' % (k, v) for k, v in L.items()))
# the expectation's numbers from its MDB
mdb = exp[1024:1024 + 162]
f = struct.unpack('>HIIHHHHHIIHIH', mdb[:36])
e_total, e_alblk, e_alblst = f[7], f[8], f[10]
ctext = struct.unpack('>HH', mdb[150:154])
print('expected: total=%d alblk=%d alblst=%d catblks=%d sectors=%d' % (e_total, e_alblk, e_alblst, ctext[1], len(exp) // 512))
bad = 0; n = 0
for m in re.finditer(r'S ([0-9A-F]{8}) ((?:[0-9A-F]{4}){256})', log):
    s = int(m.group(1), 16); got = bytes.fromhex(m.group(2)); n += 1
    want = exp[s * 512:s * 512 + 512]
    if len(want) < 512: want = want + bytes(512 - len(want))
    if got != want:
        bad += 1
        if bad <= 8:
            diffs = [i for i in range(512) if got[i] != want[i]]
            i = diffs[0]
            print('sector %d differs at byte %d (%d bytes differ): got %s want %s' % (s, i, len(diffs), got[i:i + 16].hex(), want[i:i + 16].hex()))
print('%d sectors compared, %d differ' % (n, bad))
if 'RESULT: DONE' not in log:
    print('FAIL: the harness did not finish'); sys.exit(1)
if bad or n == 0:
    print('FAIL'); sys.exit(1)
print('PASS')
