#!/usr/bin/env python3
"""MegaMac: read a trace dump (tracedump.py) of the SONIC's registers - since trace-pair the ring
holds BOTH 16-bit halves of the driver's longword accesses and the entry byte is a millisecond
count (trace-ms, 2026-11-19). Prints one line per register access in time order: the ms byte and
its distance to the previous access, the register's name, R/W, the VALUE (the low half) and the
PC, with the CR / ISR / RCR / IMR bits spelled out. Since sonic-dmatrace (2026-11-23) the ring may
also hold the SONIC's DMA accesses (firmware 'e'): shown as "DMA read/WRITE <address> = <longword>".

    CORE/tools/sonicring.py boot3.txt [--base 0x122A00]   (--base: the en51 resource's address,
                                                            then the PC is also printed as its offset)
"""
import re, sys

REGS = {0x00: 'CR', 0x01: 'DCR', 0x02: 'RCR', 0x03: 'TCR', 0x04: 'IMR', 0x05: 'ISR', 0x06: 'UTDA',
        0x07: 'CTDA', 0x08: 'TPS', 0x09: 'TFC', 0x0A: 'TSA0', 0x0B: 'TSA1', 0x0C: 'TFS', 0x0D: 'URDA',
        0x0E: 'CRDA', 0x0F: 'CRBA0', 0x10: 'CRBA1', 0x11: 'RBWC0', 0x12: 'RBWC1', 0x13: 'EOBC',
        0x14: 'URRA', 0x15: 'RSA', 0x16: 'REA', 0x17: 'RRP', 0x18: 'RWP', 0x19: 'TRBA0', 0x1A: 'TRBA1',
        0x1B: 'TBWC0', 0x1C: 'TBWC1', 0x1D: 'ADDR0', 0x1E: 'ADDR1', 0x1F: 'LLFA', 0x20: 'TTDA',
        0x21: 'CEP', 0x22: 'CAP2', 0x23: 'CAP1', 0x24: 'CAP0', 0x25: 'CE', 0x26: 'CDP', 0x27: 'CDC',
        0x28: 'SR', 0x29: 'WT0', 0x2A: 'WT1', 0x2B: 'RSC', 0x2C: 'CRCT', 0x2D: 'FAET', 0x2E: 'MPT',
        0x2F: 'MDT', 0x3F: 'DCR2'}
CR_BITS  = {0: 'HTX', 1: 'TXP', 2: 'RXDIS', 3: 'RXEN', 4: 'STP', 5: 'ST', 7: 'RST', 8: 'RRRA', 9: 'LCAM'}
ISR_BITS = {0: 'RFO', 1: 'MP', 2: 'FAE', 3: 'CRC', 4: 'RBAE', 5: 'RBE', 6: 'RDE', 7: 'TC', 8: 'TXER',
            9: 'TXDN', 10: 'PKTRX', 11: 'PINT', 12: 'LCD', 13: 'HBL', 14: 'BR'}
RCR_BITS = {0: 'PRX', 1: 'LBK', 2: 'FAER', 3: 'CRCR', 4: 'COL', 5: 'CRS', 6: 'LPKT', 7: 'BC', 8: 'MC',
            9: 'LB0', 10: 'LB1', 11: 'AMC', 12: 'PRO', 13: 'BRD', 14: 'RNT', 15: 'ERR'}

def bits(v, names):
    return '|'.join(n for b, n in sorted(names.items()) if v & (1 << b)) or '0'

def main():
    base = None
    args = [a for a in sys.argv[1:]]
    if '--base' in args:
        i = args.index('--base'); base = int(args[i + 1], 16); del args[i:i + 2]
    lines = open(args[0]).read().splitlines()
    ents = []
    for l in lines:
        m = re.match(r'^([0-9A-F]{4}) ([0-9A-F]{8}) (\S{3}) ([0-9A-F]{4}) ([0-9A-F]{2}) ([0-9A-F]{8})', l)
        if m:
            ents.append((int(m.group(1), 16), int(m.group(2), 16), m.group(3), int(m.group(4), 16),
                         int(m.group(5), 16), int(m.group(6), 16)))
    prev_ms = None
    pend = None                                             # the high half waiting for its low half
    dpend = None                                            # a DMA entry's high half (sonic-dmatrace)
    for idx, addr, kind, data, ms, pc in ents:
        if kind[0] == 'D':                                  # a SONIC DMA access: "DRH"/"DRl" (read), "DWH"/"DWl" (write)
            if kind[2] == 'H':
                dpend = (idx, addr, kind, data, ms, pc)
                continue
            d = '' if prev_ms is None else ' (+%3d)' % ((ms - prev_ms) & 0xFF)
            prev_ms = ms
            if dpend is not None and dpend[1] == (addr & ~2) and dpend[2][1] == kind[1]:
                print('%04X ms=%02X%s DMA %s %08X = %04X%04X' % (idx, ms, d, 'read ' if kind[1] == 'R' else 'WRITE', dpend[1], dpend[3], data))
            else:
                print('%04X ms=%02X%s DMA %s %08X = ....%04X (low half only)' % (idx, ms, d, 'read ' if kind[1] == 'R' else 'WRITE', addr & ~2, data))
            dpend = None
            continue
        if (addr & 0xFFFFE000) != 0x50F0A000:
            print('%04X %08X %s %04X ms=%02X pc=%08X' % (idx, addr, kind, data, ms, pc))
            continue
        reg = (addr & 0xFF) >> 2
        if addr & 0x1F00 == 0 and (addr & 0xFF) == 0xFC: reg = 0x3F
        name = REGS.get(reg, 'r%02X' % reg)
        rw = kind[0]
        half = 'lo' if addr & 2 else 'hi'
        if half == 'hi':
            if pend is not None:                            # a high half without its low half (an old dump)
                print('%04X ms=%02X %-5s %s ---- (high half only)  pc %08X' % (pend[0], pend[4], pend[6], pend[2], pend[5]))
            pend = (idx, addr, rw, data, ms, pc, name)
            continue
        d = '' if prev_ms is None else ' (+%3d)' % ((ms - prev_ms) & 0xFF)
        prev_ms = ms
        val = data
        extra = ''
        if name == 'CR': extra = ' ' + bits(val, CR_BITS)
        elif name in ('ISR', 'IMR'): extra = ' ' + bits(val, ISR_BITS)
        elif name == 'RCR': extra = ' ' + bits(val, RCR_BITS)
        pcs = '%08X' % pc
        if base is not None and 0 <= pc - base < 0x3000: pcs += ' (+%04X)' % (pc - base)
        hi = '' if pend and pend[6] == name and pend[2] == rw else ' [no high half]'
        print('%04X ms=%02X%s %-5s %s %04X%s  pc %s%s' % (idx, ms, d, name, rw, val, extra, pcs, hi))
        pend = None

if __name__ == '__main__':
    main()
