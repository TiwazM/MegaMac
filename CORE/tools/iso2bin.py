#!/usr/bin/env python3
"""MegaMac: wrap an ISO (2048-byte sectors) as a raw MODE1/2352 .bin with its .cue, for a test
of the core's cue/bin CD support (2026-12-04): sync, the MSF header (mode 1), the 2048 data
bytes, then 288 zero bytes where a real disc has EDC/ECC (the core never checks them).

    CORE/tools/iso2bin.py megamac-tools.iso [out.bin]     -> out.bin + out.cue
"""
import os, struct, sys

def bcd(n): return ((n // 10) << 4) | (n % 10)

def main():
    src = sys.argv[1]
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.splitext(src)[0] + '.bin'
    data = open(src, 'rb').read()
    if len(data) % 2048: print('%s: not whole 2048-byte sectors' % src); return
    sync = b'\x00' + b'\xff' * 10 + b'\x00'
    with open(out, 'wb') as f:
        for n in range(len(data) // 2048):
            lba = n + 150                                  # the header's MSF counts from 00:02:00
            m, s, fr = lba // 4500, (lba // 75) % 60, lba % 75
            f.write(sync + bytes([bcd(m), bcd(s), bcd(fr), 1]) + data[n * 2048:(n + 1) * 2048] + b'\x00' * 288)
    cue = os.path.splitext(out)[0] + '.cue'
    open(cue, 'w').write('FILE "%s" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n' % os.path.basename(out))
    print('%s: %d sectors -> %s (%d bytes) + %s' % (src, len(data) // 2048, out, os.path.getsize(out), cue))

if __name__ == '__main__':
    main()
