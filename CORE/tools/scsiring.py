#!/usr/bin/env python3
"""MegaMac: the SCSI commands out of a trace dump taken with the 53C96's registers in the ring
(filter f50F10000FFFF0000, the pseudo-DMA window excluded): every SELECT WITH ATN (command $C2
to register 3) is followed by the FIFO bytes written before it - the IDENTIFY message and the
CDB - and the phases/commands after it; prints one line per command: the opcode, the LBA and
the length, with the 53C96 commands in between (2026-12-04).
    CORE/tools/scsiring.py dump.txt
"""
import re, sys
OPS = {0x00: 'TEST UNIT READY', 0x03: 'REQUEST SENSE', 0x08: 'READ(6)', 0x0A: 'WRITE(6)', 0x12: 'INQUIRY', 0x15: 'MODE SELECT(6)',
       0x1A: 'MODE SENSE(6)', 0x1B: 'START STOP', 0x1E: 'PREVENT/ALLOW', 0x25: 'READ CAPACITY', 0x28: 'READ(10)', 0x2A: 'WRITE(10)',
       0x43: 'READ TOC', 0x55: 'MODE SELECT(10)', 0x5A: 'MODE SENSE(10)'}
CMDS = {0x00: 'NOP', 0x01: 'FLUSH FIFO', 0x02: 'RESET CHIP', 0x03: 'RESET BUS', 0x10: 'TI', 0x90: 'TI (DMA)', 0x11: 'ICCS', 0x12: 'MSGACC',
        0x18: 'TRPAD', 0x98: 'TRPAD (DMA)', 0x1A: 'SET ATN', 0x1B: 'RESET ATN', 0x41: 'SEL', 0x42: 'SEL ATN', 0xC2: 'SEL ATN (DMA)',
        0x43: 'SEL ATN STOP', 0xC3: 'SEL ATN STOP (DMA)'}
def main():
    fifo = []
    ents = []
    for l in open(sys.argv[1], errors='replace'):
        m = re.match(r'^([0-9A-F]{4}) ([0-9A-F]{8}) (\S{3}) ([0-9A-F]{4}) ([0-9A-F]{2}) ', l)
        if m: ents.append((int(m.group(2), 16), m.group(3), int(m.group(4), 16), int(m.group(5), 16)))
    for addr, kind, data, ms in ents:
        if (addr & 0xFFFF0000) != 0x50F10000: continue
        reg = (addr >> 4) & 0xF
        if kind[0] == 'W':
            byte = (data >> 8) & 0xFF if kind[1] == 'U' else data & 0xFF
            if reg == 2: fifo.append(byte)
            elif reg == 3:
                if byte in (0x41, 0xC1, 0x42, 0xC2, 0x43, 0xC3) and len(fifo) >= 6:
                    cdb = fifo[1:] if byte in (0x42, 0xC2, 0x43, 0xC3) else fifo   # with ATN: the IDENTIFY message first
                    op = cdb[0]
                    if op in (0x08, 0x0A): lba, n = ((cdb[1] & 0x1F) << 16) | (cdb[2] << 8) | cdb[3], cdb[4] or 256
                    elif op in (0x28, 0x2A): lba, n = (cdb[2] << 24) | (cdb[3] << 16) | (cdb[4] << 8) | cdb[5], (cdb[7] << 8) | cdb[8]
                    else: lba, n = None, None
                    print('ms=%02X %-16s cdb %s%s' % (ms, OPS.get(op, 'op %02X' % op), ' '.join('%02X' % b for b in cdb),
                          '  lba %d n %d' % (lba, n) if lba is not None else ''))
                elif byte in (0x01, 0x02, 0x03): pass
                fifo = []
            elif reg in (0, 1) and byte and False: pass
if __name__ == '__main__':
    main()
