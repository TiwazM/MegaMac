#!/usr/bin/env python3
"""MegaMac: the SONIC's DMA accesses out of a trace dump (sonic-dmatrace, firmware 'e'): the ring's
DRH/DRl/DWH/DWl entries paired into longwords, grouped into runs of consecutive addresses (a
descriptor, the frame the chip read for a transmit, the echo it wrote into a receive buffer) and
printed as hex + ASCII with the millisecond byte. The driver's self-test frame is 14 header bytes
(our address twice, type $809B) + 83 bytes of the driver's text; a run is marked where the text
matches and the first differing byte is named.

    CORE/tools/sonicframe.py boot.txt            (a tracedump.py dump)
"""
import re, sys

TXT = b'Apple Macintosh Sonic 32 Ethernet Driver v1.2.3  ; \xa9 Apple Computer, Inc. 1990-1995'

def main():
    lines = open(sys.argv[1], errors='replace').read().splitlines()
    acc = []                                               # (idx, ms, rw, addr, data32)
    pend = None
    for l in lines:
        m = re.match(r'^([0-9A-F]{4}) ([0-9A-F]{8}) (D[RW][Hl]) ([0-9A-F]{4}) ([0-9A-F]{2}) ', l)
        if not m: continue
        idx, addr, kind, data, ms = int(m.group(1), 16), int(m.group(2), 16), m.group(3), int(m.group(4), 16), int(m.group(5), 16)
        if kind[2] == 'H':
            pend = (idx, ms, kind[1], addr, data); continue
        if pend and pend[3] == (addr & ~2) and pend[2] == kind[1]:
            acc.append((pend[0], ms, kind[1], addr & ~2, (pend[4] << 16) | data))
        else:
            acc.append((idx, ms, kind[1], addr & ~2, 0xFFFF0000 | data))
            print('%04X: low half without its high half at %08X' % (idx, addr))
        pend = None
    if not acc:
        print('no DMA entries (firmware e not on, or an older core)'); return
    print('%d DMA accesses' % len(acc))
    runs = []                                              # [rw, start, ms_first, ms_last, idx_first, bytes]
    for idx, ms, rw, addr, data in acc:
        b = data.to_bytes(4, 'big')
        if runs and runs[-1][0] == rw and runs[-1][1] + len(runs[-1][5]) == addr:
            runs[-1][3] = ms; runs[-1][5] += b
        else:
            runs.append([rw, addr, ms, ms, idx, bytearray(b)])
    for rw, start, ms0, ms1, idx, data in runs:
        kind = 'read ' if rw == 'R' else 'WRITE'
        note = ''
        i = data.find(TXT[:16])
        if i >= 0:
            seg = bytes(data[i:i + len(TXT)])
            if seg == TXT[:len(seg)]:
                note = '  <- the driver text at +%d%s' % (i, '' if len(seg) == len(TXT) else ' (%d of %d bytes in this run)' % (len(seg), len(TXT)))
            else:
                k = next(j for j in range(len(seg)) if seg[j] != TXT[j])
                note = '  <- the driver text at +%d, DIFFERS at text byte %d: %02X instead of %02X' % (i, k, seg[k], TXT[k])
        else:
            # a damaged copy: look for a long common substring
            for off in range(0, len(TXT) - 8):
                j = data.find(TXT[off:off + 8])
                if j >= 0:
                    note = '  <- text bytes %d.. found at +%d (the start differs)' % (off, j); break
        print('%04X ms=%02X..%02X %s %08X %3d bytes%s' % (idx, ms0, ms1, kind, start, len(data), note))
        for o in range(0, len(data), 16):
            chunk = data[o:o + 16]
            print('      %08X  %-48s %s' % (start + o, ' '.join('%02X' % c for c in chunk),
                  ''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)))

if __name__ == '__main__':
    main()
