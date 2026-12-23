#!/usr/bin/env python3
"""MegaMac: 128 words of the Macintosh's memory over the serial port - the firmware's 'R'
command (mac_sdram's read window, 2026-10-27) - as a hex dump, or disassembled (-d, capstone,
68040) for a look at code the profiler (pcprof.py) pointed at.
    CORE/tools/ramdump.py ADDR [-n N] [-d] [-p /dev/cu.usbserial-101] [-o file.bin]
ADDR = a Macintosh byte address in hex (e.g. 9E00); N = how many 256-byte blocks (default 1).
"""
import argparse, os, sys, termios, time, select
ap = argparse.ArgumentParser()
ap.add_argument('addr')
ap.add_argument('-n', '--blocks', type=int, default=1)
ap.add_argument('-d', '--disasm', action='store_true')
ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
ap.add_argument('-o', '--out', default=None)
a = ap.parse_args()
base = int(a.addr, 16) & ~1
fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
attr = termios.tcgetattr(fd)
attr[0] = 0; attr[1] = 0; attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL; attr[3] = 0
attr[4] = termios.B115200; attr[5] = termios.B115200
attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
termios.tcsetattr(fd, termios.TCSANOW, attr)
data = b''
def read_block(addr):
    """one 'R' request; the reply line must carry 128 words - a short or missing line is
    retried (a dropped reply used to shift every later block's bytes by 256, unmarked)"""
    for attempt in range(4):
        termios.tcflush(fd, termios.TCIFLUSH)
        os.write(fd, ('R%08X' % addr).encode())
        buf = b''; line = None; t0 = time.time()
        while time.time() - t0 < 6.0:
            r, _, _ = select.select([fd], [], [], 0.2)
            if r:
                try: buf += os.read(fd, 4096)
                except BlockingIOError: pass
            if b'\n' in buf:
                line, buf = buf.split(b'\n', 1); break
        if line is None: continue
        words = [int(t, 16) for t in line.decode('latin1').split() if len(t) == 4]
        if len(words) == 128:
            return b''.join(w.to_bytes(2, 'big') for w in words)
        print('block %08X: %d words, retry' % (addr, len(words)), file=sys.stderr)
    return None
for b in range(a.blocks):
    addr = base + 256 * b
    blk = read_block(addr)
    if blk is None:
        print('no answer for block %08X' % addr, file=sys.stderr); break
    data += blk
os.close(fd)
if a.out:
    open(a.out, 'wb').write(data)
for off in range(0, len(data), 16):
    chunk = data[off:off + 16]
    print('%08X  %s  %s' % (base + off, ' '.join('%02X' % c for c in chunk),
                            ''.join(chr(c) if 32 <= c < 127 else '.' for c in chunk)))
if a.disasm:
    import capstone
    md = capstone.Cs(capstone.CS_ARCH_M68K, capstone.CS_MODE_M68K_040)
    print('== disassembly')
    for i in md.disasm(data, base):
        print('  %08X  %-8s %s' % (i.address, i.mnemonic, i.op_str))
