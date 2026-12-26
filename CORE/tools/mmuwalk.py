#!/usr/bin/env python3
"""MegaMac (hlt-dbg2, 2026-12-26): decode the trace's halt record and walk the 68040's page
tables of a halted Mac over the serial port (ramdump.py's 'R' blocks), to translate the
logical addresses the record names and to dump logical memory (the stack at the halt).
    mmuwalk.py --rec HEX76                 decode the ' h=' run of the firmware's t dump (words 40..58)
    mmuwalk.py --rec HEX76 LA [LA ...]     ... and translate logical addresses with its SRP/TC/DTTs
    mmuwalk.py --rec HEX76 --dump LA N     dump N bytes of logical memory from LA (hex)
    mmuwalk.py --srp HEX --tc HEX [--urp HEX --dtt0 HEX --dtt1 HEX] [--user] LA ...
Table reads go through ramdump.py (one 256-byte block per table/page, cached); physical RAM
is 60 MB, the ROM at FFF00000 + offset (ramdump's view), I/O is not readable.
"""
import argparse, subprocess, sys, os, struct
ap = argparse.ArgumentParser()
ap.add_argument('--rec'); ap.add_argument('--urp'); ap.add_argument('--srp'); ap.add_argument('--tc')
ap.add_argument('--dtt0'); ap.add_argument('--dtt1'); ap.add_argument('--user', action='store_true')
ap.add_argument('--dump', nargs=2, metavar=('LA', 'N'))
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('la', nargs='*')
a = ap.parse_args()
H = lambda s: int(s, 16)
R = {}
if a.rec:
    h = a.rec.strip()
    if len(h) != 76: sys.exit('the h= run is 19 words = 76 hex digits, got %d' % len(h))
    why = H(h[0:4]); R = dict(why=why, a=H(h[4:12]), sp=H(h[12:20]), fa=H(h[20:28]), ss=H(h[28:36]),
                              urp=H(h[36:44]), srp=H(h[44:52]), tc=H(h[52:60]), dtt0=H(h[60:68]), dtt1=H(h[68:76]))
    reasons = {0: 'not halted', 1: 'aerr_dbl: an access error in P_EXC/P_RTE/P_RESET', 2: 'wf_dbl: an exception-frame store faulted',
               3: 'wf_dbl: a store fault in P_EXC (step != 5)/P_RTE/P_RESET', 4: 'st_fatal: a posted store bus-errored', 5: 'odd vector-2/3 handler address'}
    print('halt: reason %d = %s' % (why >> 12, reasons.get(why >> 12, '?')))
    print('  exception in progress: vector %d ($%02X), x_step %d, x_irq %d' % (why & 0xFF, why & 0xFF, (why >> 8) & 7, (why >> 11) & 1))
    print('  faulting store/address %08X, frame SP %08X' % (R['a'], R['sp']))
    print('  its address (x_addr) %08X, SSW/WB3S word %08X' % (R['fa'], R['ss']))
    print('  URP %08X SRP %08X TC %08X DTT0 %08X DTT1 %08X' % (R['urp'], R['srp'], R['tc'], R['dtt0'], R['dtt1']))
for k in ('urp', 'srp', 'tc', 'dtt0', 'dtt1'):
    v = getattr(a, k)
    if v: R[k] = H(v)
blocks = {}
def phys(addr, n=4):
    """n bytes of physical memory (cached 256-byte blocks through ramdump.py)"""
    out = b''
    while n > 0:
        b = addr & ~0xFF
        if b not in blocks:
            f = '/tmp/mmuwalk_%08X.bin' % b
            r = subprocess.run([sys.executable, os.path.join(os.path.dirname(__file__), 'ramdump.py'), '-p', a.port, '-n', '1', '-o', f, '%X' % b],
                               capture_output=True, text=True)
            if not os.path.exists(f): sys.exit('ramdump failed at %08X: %s' % (b, r.stdout[-200:] + r.stderr[-200:]))
            blocks[b] = open(f, 'rb').read(); os.unlink(f)
        o = addr - b; take = min(n, 256 - o)
        out += blocks[b][o:o + take]; addr += take; n -= take
    return out
L = lambda addr: struct.unpack('>I', phys(addr, 4))[0]
def tt_hit(tt, la, super_):
    if not (tt & 0x8000): return False
    fc = (tt >> 13) & 3
    if fc == 0 and super_: return False
    if fc == 1 and not super_: return False
    base = tt >> 24; mask = (tt >> 16) & 0xFF
    return ((la >> 24) & ~mask & 0xFF) == (base & ~mask & 0xFF)
def walk(la, verbose=True):
    """-> (physical address or None, text)"""
    super_ = not a.user
    tc = R.get('tc', 0)
    if not (tc & 0x8000): return la, 'MMU off (TC.E = 0): identity'
    for k in ('dtt0', 'dtt1'):
        if k in R and tt_hit(R[k], la, super_):
            return la, '%s transparent (W=%d)' % (k.upper(), (R[k] >> 2) & 1)
    p8k = (tc >> 14) & 1
    root = R['srp' if super_ else 'urp'] & ~0x1FF
    ri = la >> 25; pi = (la >> 18) & 0x7F
    pg = ((la >> 13) & 0x1F) if p8k else ((la >> 12) & 0x3F)
    off = la & (0x1FFF if p8k else 0xFFF)
    rd = L(root + ri * 4)
    s = 'root %08X[%02X]=%08X' % (root, ri, rd)
    if (rd & 3) < 2: return None, s + ' INVALID'
    pt = rd & ~0x1FF
    pd = L(pt + pi * 4); s += ' ptr %08X[%02X]=%08X' % (pt, pi, pd)
    if (pd & 3) < 2: return None, s + ' INVALID'
    pgt = pd & (~0x7F if p8k else ~0xFF)
    e = L(pgt + pg * 4); s += ' page %08X[%02X]=%08X' % (pgt, pg, e)
    if (e & 3) == 2:
        e2 = L(e & ~3); s += ' indirect -> %08X' % e2; e = e2
    if (e & 3) == 0: return None, s + ' INVALID (not resident)'
    pa = (e & (~0x1FFF if p8k else ~0xFFF)) | off
    s += ' -> %08X  W=%d U=%d M=%d CM=%d S=%d G=%d' % (pa, (e >> 2) & 1, (e >> 3) & 1, (e >> 4) & 1, (e >> 5) & 3, (e >> 7) & 1, (e >> 10) & 1)
    return pa, s
for la in a.la:
    pa, s = walk(H(la)); print('%08X: %s' % (H(la), s))
if a.dump:
    la = H(a.dump[0]); n = H(a.dump[1]) if a.dump[1].lower().startswith('0x') else int(a.dump[1])
    while n > 0:
        pa, s = walk(la, False)
        psz = 0x2000 if (R.get('tc', 0) >> 14) & 1 else 0x1000
        take = min(n, psz - (la & (psz - 1)))
        if pa is None:
            print('%08X: %s' % (la, s))
        else:
            d = phys(pa, take)
            for o in range(0, take, 16):
                row = d[o:o + 16]
                print('%08X (%08X)  %s  %s' % (la + o, pa + o, ' '.join('%02X' % c for c in row), ''.join(chr(c) if 32 <= c < 127 else '.' for c in row)))
        la += take; n -= take
