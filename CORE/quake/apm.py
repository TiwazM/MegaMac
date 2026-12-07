#!/usr/bin/env python3
"""apm.py IMAGE MB: an empty CD image with an Apple partition map and one HFS partition
(hformat/hmount partition 1), as Apple's own CDs have it: Mac OS 8.1 calls a bare HFS
volume on a CD unreadable (QEMU q800; the MegaMac's own CD: line takes both)."""
import struct, sys
fn, blocks = sys.argv[1], int(sys.argv[2]) * 2048
START = 64
def part(n, start, count, name, kind, flags):
    e = struct.pack('>2sHIII32s32sIII', b'PM', 0, n, start, count, name, kind, 0, count, flags)
    return e + bytes(512 - len(e))
with open(fn, 'wb') as f:
    f.write(struct.pack('>2sHI', b'ER', 512, blocks) + bytes(504))
    f.write(part(2, 1, START - 1, b'Apple', b'Apple_partition_map', 0x3))
    f.write(part(2, START, blocks - START, b'MacOS', b'Apple_HFS', 0x3))
    f.truncate(blocks * 512)
