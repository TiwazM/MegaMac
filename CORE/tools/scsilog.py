#!/usr/bin/env python3
"""MegaMac: the SCSI commands the 53C96 targets decoded, out of a trace dump taken with the DMA
entries on (firmware 'e'): mac_scsi logs each command into the ring as a DMA-style record whose
address starts with $C + the target + its block size shift (scsi-log, 2026-12-04) - the opcode, the transfer length, the LBA, the
target and its block size. Prints them in order with the ms byte.
    CORE/tools/scsilog.py [--v1] dump.txt      (--v1: a dump of M6-scsilog-R6, whose length lost its two low bits)
"""
import re, sys
OPS = {0x00: 'TEST UNIT READY', 0x03: 'REQUEST SENSE', 0x08: 'READ(6)', 0x0A: 'WRITE(6)', 0x12: 'INQUIRY', 0x15: 'MODE SELECT(6)',
       0x1A: 'MODE SENSE(6)', 0x1B: 'START STOP', 0x1E: 'PREVENT/ALLOW', 0x25: 'READ CAPACITY', 0x28: 'READ(10)', 0x2A: 'WRITE(10)',
       0x43: 'READ TOC', 0x55: 'MODE SELECT(10)', 0x5A: 'MODE SENSE(10)', 0x0B: 'SEEK(6)', 0x2B: 'SEEK(10)'}
def main():
    pend = None; prev = None
    v1 = '--v1' in sys.argv
    for l in open([a for a in sys.argv[1:] if not a.startswith('--')][0], errors='replace'):
        m = re.match(r'^([0-9A-F]{4}) ([0-9A-F]{8}) (D[RW][Hl]) ([0-9A-F]{4}) ([0-9A-F]{2}) ', l)
        if not m: continue
        idx, addr, kind, data, ms = int(m.group(1), 16), int(m.group(2), 16), m.group(3), int(m.group(4), 16), int(m.group(5), 16)
        if (addr >> 28) != 0xC: continue
        tgt, bs = (addr >> 26) & 3, (addr >> 24) & 3
        if kind[2] == 'H': pend = (addr, data, kind, ms); continue
        if pend is None: continue
        a, hi, k, _ = pend; pend = None
        op = (a >> 16) & 0xFF; lba = (hi << 16) | data
        # the transfer length rides in the address's low 16 bits x 4: mac_trace stores a DMA
        # record's address without its two low bits (the half marker), so a plain length lost
        # them (READ(10) n=1 read as 0, REQUEST SENSE 18 as 16 on M6-scsilog-R6, 2026-12-04);
        # --v1 decodes a dump of that build (the length's two low bits are gone)
        n = (a & 0xFFFF) if v1 else (a & 0xFFFF) >> 2
        # the record's flags: kind[1] = R (we 0 -> 'R'), the be bits are in the entry flags, not printed by the dump:
        # the firmware shows DRH/DRl for we = 0; the target/block size ride in UDS/LDS bits of the two halves
        d = '' if prev is None else ' (+%3d ms)' % ((ms - prev) & 0xFF); prev = ms
        print('%04X ms=%02X%s %-6s bs=%-4d %-16s n=%-5d lba=%d%s' % (idx, ms, d, ('disk', 'CD', 'floppy', '?')[tgt], 512 << bs, OPS.get(op, 'op %02X' % op), n, lba,
              '' if op not in (0x08, 0x0A, 0x28, 0x2A) else '  (byte %d)' % (lba * (512 << bs))))
if __name__ == '__main__':
    main()
