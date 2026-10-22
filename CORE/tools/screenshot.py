#!/usr/bin/env python3
"""MegaMac: a screenshot over the MEGA65's USB serial port.

The firmware's serial command 's' dumps the packed 1-bit screen (640x480, VRAM + $1000)
and 'S' the expander's 8-bit shadow screen (VRAM + $200000) as hex words, one row per
line, between "SCREEN1 640 480" / "SCREEN8 640 480" and "END" (SCREEN_DUMP in
m2m-rom.asm). A word's low byte is the even Macintosh byte. This writes a PNG (no
PIL: zlib and a hand-made IHDR/IDAT). The 8-bit shadow is shown as gray levels of the
palette index (0 = white .. 255 = black is the Mac's 1-bit convention; the real palette
is not read).

    CORE/tools/screenshot.py [-p /dev/cu.usbserial-101] [-S] [-o screen.png]
"""
import argparse, os, sys, termios, time, select, zlib, struct

def png(path, w, h, rows, gray=True):
    raw = b''.join(b'\x00' + bytes(r) for r in rows)
    def chunk(t, d):
        c = struct.pack('>I', len(d)) + t + d
        return c + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    hdr = struct.pack('>IIBBBBB', w, h, 8, 0, 0, 0, 0)       # 8-bit grayscale
    data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', hdr) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b'')
    open(path, 'wb').write(data)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('-p', '--port', default='/dev/cu.usbserial-101')
    ap.add_argument('-S', '--shadow', action='store_true', help='the 8-bit shadow screen instead of the packed 1-bit one')
    ap.add_argument('-P', '--packed8', action='store_true', help='the packed screen read as 8-bit pixels (the DAFB in 8-bit mode)')
    ap.add_argument('-o', '--out', default='screen.png')
    ap.add_argument('-t', '--timeout', type=float, default=60.0)
    a = ap.parse_args()

    fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attr = termios.tcgetattr(fd)
    attr[0] = 0; attr[1] = 0
    attr[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    attr[3] = 0
    attr[4] = termios.B115200; attr[5] = termios.B115200
    attr[6][termios.VMIN] = 0; attr[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attr)
    termios.tcflush(fd, termios.TCIOFLUSH)
    os.write(fd, b'S' if a.shadow else (b'P' if a.packed8 else b's'))
    buf = b''
    deadline = time.time() + a.timeout
    while time.time() < deadline:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except BlockingIOError:
                chunk = b''
            if chunk:
                buf += chunk
                if buf.endswith(b'END\r\n') or buf.endswith(b'END\n'):
                    break
    os.close(fd)
    text = buf.decode('ascii', 'replace').replace('\r\n', '\n').replace('\r', '\n')
    open(a.out + '.hex', 'w').write(text)
    lines = [l for l in text.split('\n') if l.strip()]
    hdr = [i for i, l in enumerate(lines) if l.startswith('SCREEN')]
    if not hdr:
        open(a.out + '.raw', 'wb').write(buf)
        sys.stderr.write('no SCREEN header (%d bytes, raw saved next to the output)\n' % len(buf)); sys.exit(1)
    kind, w, h = lines[hdr[0]].split()
    w, h = int(w), int(h)
    rows_hex = [l for l in lines[hdr[0] + 1:] if l != 'END'][:h]
    if len(rows_hex) < h:
        sys.stderr.write('only %d of %d rows\n' % (len(rows_hex), h))
    rows = []
    for l in rows_hex:
        words = [int(l[i:i + 4], 16) for i in range(0, len(l) - len(l) % 4, 4)]
        bts = []
        for wd in words:
            bts.append(wd & 0xff); bts.append(wd >> 8)       # low byte = the even Macintosh byte
        if kind == 'SCREEN1':
            px = []
            for b in bts[:w // 8]:
                for bit in range(7, -1, -1):
                    px.append(0 if (b >> bit) & 1 else 255)   # 1 = black
            rows.append(px[:w])
        else:
            rows.append([255 - v for v in bts[:w]])           # index 0 = white
    while len(rows) < h:
        rows.append([128] * w)
    png(a.out, w, h, rows)
    print('%s %dx%d -> %s (%d rows received)' % (kind, w, h, a.out, len(rows_hex)))

if __name__ == '__main__':
    main()
