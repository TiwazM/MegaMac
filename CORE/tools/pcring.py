#!/usr/bin/env python3
"""MegaMac (ret-ring, 2026-12-23): the retired-PC ring - the firmware's 'q' command freezes the
trace (unless a watch already did), prints "RET wwww" (the write pointer = the oldest entry),
the last 2048 retired PCs oldest first, 8 a line, and "END". This fetches it and prints the
PCs newest LAST, one per line, with runs of one PC compressed ("x N") and the entry's index
counted back from the newest (0 = the last retired instruction).
    CORE/tools/pcring.py [-p /dev/cu.usbserial-101] [-n LAST] [-o raw.txt] [-r]
-n prints only the newest LAST entries; -r prints the raw lines as they came.
"""
import argparse, os, sys, termios, time, select
ap = argparse.ArgumentParser()
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('-n', '--last', type=int, default=0)
ap.add_argument('-o', '--out', default=None)
ap.add_argument('-r', '--raw', action='store_true')
ap.add_argument('-t', '--timeout', type=float, default=20.0)
a = ap.parse_args()
fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
attr = termios.tcgetattr(fd)
attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
attr[4] = termios.B115200; attr[5] = termios.B115200
attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
termios.tcsetattr(fd, termios.TCSANOW, attr)
# drain whatever the firmware still had to say
t0 = time.time(); buf = b''
while time.time() - t0 < 0.5:
    r, _, _ = select.select([fd], [], [], 0.1)
    if r:
        try: os.read(fd, 65536)
        except BlockingIOError: pass
os.write(fd, b'q')
t0 = time.time(); lines = []; done = False
while time.time() - t0 < a.timeout and not done:
    r, _, _ = select.select([fd], [], [], 0.2)
    if r:
        try: buf += os.read(fd, 65536)
        except BlockingIOError: pass
    while b'\n' in buf:
        line, buf = buf.split(b'\n', 1)
        line = line.decode('latin1').strip()
        lines.append(line)
        if line == 'END' or line.endswith(' END'): done = True; break   # (the firmware's END shares the last line unless the ring's index was 8-aligned)
os.close(fd)
if a.out:
    with open(a.out, 'w') as f: f.write('\n'.join(lines) + '\n')
if not done:
    print('no END within %.0f s (%d lines)' % (a.timeout, len(lines)), file=sys.stderr); sys.exit(1)
if a.raw:
    print('\n'.join(lines)); sys.exit(0)
hdr = [l for l in lines if l.startswith('RET ')]
pcs = []
for l in lines:
    if l.startswith('RET '): continue
    for tok in l.split():
        if len(tok) == 8:
            try: pcs.append(int(tok, 16))
            except ValueError: pass
print('%s - %d entries, newest last (index = entries back from the newest)' % (hdr[0] if hdr else 'RET ?', len(pcs)))
if a.last: pcs = pcs[-a.last:]
n = len(pcs); i = 0
while i < n:
    j = i
    while j + 1 < n and pcs[j + 1] == pcs[i]: j += 1
    back = n - 1 - j
    if j > i: print('  %08X  x %d   [%d..%d]' % (pcs[i], j - i + 1, n - 1 - i, back))
    else: print('  %08X         [%d]' % (pcs[i], back))
    i = j + 1
