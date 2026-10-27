#!/usr/bin/env python3
"""MegaMac: a statistical profile of the Macintosh's CPU - the firmware's 'h' command returns
256 samples of the 68040's PC (the trace device snapshots the PC at every freeze); this
sends it in a loop for a while and prints where the samples fell (2026-10-27).
    CORE/tools/pcprof.py [-p /dev/cu.usbserial-101] [-t seconds] [-n top] [-b bucket] [-o raw.txt]
Run it while the Mac does the work in question (a benchmark). ROM = $40800000.., RAM below
the ROM, the rest is I/O. The buckets group neighbouring PCs (the loop, not the instruction).
"""
import argparse, os, sys, termios, time, select, collections
ap = argparse.ArgumentParser()
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('-t', '--seconds', type=float, default=15.0)
ap.add_argument('-n', '--top', type=int, default=24)
ap.add_argument('-b', '--bucket', type=int, default=64, help='bucket size in bytes')
ap.add_argument('-o', '--out', default=None, help='file for the raw samples')
a = ap.parse_args()
fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
attr = termios.tcgetattr(fd)
attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
attr[4] = termios.B115200; attr[5] = termios.B115200
attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
termios.tcsetattr(fd, termios.TCSANOW, attr)
samples = []
t_end = time.time() + a.seconds
buf = b''
while time.time() < t_end:
    os.write(fd, b'h')
    line = None
    t0 = time.time()
    while time.time() - t0 < 3.0:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: buf += os.read(fd, 4096)
            except BlockingIOError: pass
        if b'\n' in buf:
            line, buf = buf.split(b'\n', 1)
            break
    if line is None:
        print('no answer (is the core up? ~45 s after a load)', file=sys.stderr); break
    for tok in line.decode('latin1').split():
        if len(tok) == 8:
            try: samples.append(int(tok, 16))
            except ValueError: pass
os.close(fd)
if a.out:
    with open(a.out, 'w') as f: f.write('\n'.join('%08X' % s for s in samples) + '\n')
n = len(samples)
print('%d samples in %.1f s' % (n, a.seconds))
if not n: sys.exit(1)
def region(pc):
    if 0x40800000 <= pc < 0x40900000: return 'ROM'
    if pc < 0x04000000: return 'RAM'
    return 'other'
reg = collections.Counter(region(s) for s in samples)
print('  ' + '  '.join('%s %5.1f%%' % (k, 100.0 * v / n) for k, v in reg.most_common()))
print('== top PCs')
for pc, c in collections.Counter(samples).most_common(a.top):
    print('  %08X  %5.1f%%  %d' % (pc, 100.0 * c / n, c))
print('== top %d-byte buckets' % a.bucket)
bk = collections.Counter((s // a.bucket) * a.bucket for s in samples)
for b, c in bk.most_common(a.top):
    print('  %08X..%08X  %5.1f%%  %d' % (b, b + a.bucket - 1, 100.0 * c / n, c))
