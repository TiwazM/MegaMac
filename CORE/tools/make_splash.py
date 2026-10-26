#!/usr/bin/env python3
"""MegaMac: the boot picture. make_splash.py <picture.png> <splash.bin> [--swap]

The core shows /megamac/splash.bin (the home card) from the moment the firmware has
read it until the Macintosh draws its first screen: the ROM load and the disk mounts,
which used to be a black screen. The file is a 256-byte header - "MMSP", the version
1, the width and the height as big-endian 16-bit words - and width x height pixels,
16-bit 1:5:5:5 big-endian (the Mac's own 16-bit format, shown 1:1 in the middle of
the monitor's HDMI mode). The firmware (SPLASH_LOAD, m2m-rom.asm) copies it into the
VRAM a word per two bytes; --swap writes the pixel's bytes the other way round in
case a build's HyperRAM word order needs it (no core change, just a new file).

The PNG must be 8 bits per channel, RGB or RGBA, not interlaced (an alpha channel is
composited onto black); at most 1024 x 1024 (the VRAM's first 2 MB). 256 x 256 loads
in about 0.7 s. Needs nothing but Python 3 (the PNG decoder is in here).
"""
import struct, sys, zlib


def read_png(path):
    data = open(path, 'rb').read()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        sys.exit('%s: not a PNG' % path)
    pos, idat, hdr = 8, [], None
    while pos < len(data):
        ln, typ = struct.unpack('>I4s', data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b'IHDR':
            hdr = struct.unpack('>IIBBBBB', body)
        elif typ == b'IDAT':
            idat.append(body)
        elif typ == b'IEND':
            break
    w, h, depth, ctype, _, _, interlace = hdr
    if depth != 8 or ctype not in (2, 6) or interlace != 0:
        sys.exit('%s: needs 8-bit RGB or RGBA, not interlaced (depth %d, colour type %d, interlace %d)'
                 % (path, depth, ctype, interlace))
    bpp = 3 if ctype == 2 else 4
    raw = zlib.decompress(b''.join(idat))
    stride = w * bpp
    rows, prev = [], bytearray(stride)
    p = 0
    for _ in range(h):
        f = raw[p]
        cur = bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        for i in range(stride):
            a = cur[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1:
                cur[i] = (cur[i] + a) & 255
            elif f == 2:
                cur[i] = (cur[i] + b) & 255
            elif f == 3:
                cur[i] = (cur[i] + ((a + b) >> 1)) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                cur[i] = (cur[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(cur)
        prev = cur
    return w, h, bpp, rows


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    swap = '--swap' in sys.argv
    if len(args) != 2:
        sys.exit(__doc__)
    w, h, bpp, rows = read_png(args[0])
    if w > 1024 or h > 1024:
        sys.exit('%s: %dx%d is larger than 1024x1024' % (args[0], w, h))
    out = bytearray(b'MMSP' + struct.pack('>HHH', 1, w, h))
    out += bytes(256 - len(out))
    fmt = '<H' if swap else '>H'
    for row in rows:
        for x in range(w):
            r, g, b = row[x * bpp], row[x * bpp + 1], row[x * bpp + 2]
            if bpp == 4:                      # onto black
                a = row[x * bpp + 3]
                r, g, b = r * a // 255, g * a // 255, b * a // 255
            out += struct.pack(fmt, ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3))
    open(args[1], 'wb').write(out)
    print('%s: %dx%d, %d bytes%s' % (args[1], w, h, len(out), ' (bytes swapped)' if swap else ''))


if __name__ == '__main__':
    main()
