#!/usr/bin/env python3
"""MegaMac: wrap a raw floppy image (400K/800K/720K/1440K of sectors, as the core's Floppy: line
takes them) into a Disk Copy 4.2 image, which Disk Copy 6.3.3 mounts (several at once, for a
multi-disk installer). Disk Copy refuses a raw file with -8819 ("image damaged": the zeros it
reads as a header fail its checksum) - and with the QDAccel INIT loaded its error path then bombs
with a type 1, its own bug: it disposes a handle it never allocated (2026-12-04).

    CORE/tools/raw2dc42.py DISK01.IMG [DISK02.IMG ...]     -> DISK01.dc42.img next to each file
    CORE/tools/raw2dc42.py -o outdir DISK01.IMG ...        -> outdir/DISK01.img (DC42)

The header: the 63-byte Pascal name, the data and tag sizes, the DC42 checksums (sum of the
big-endian words, rotated right by one after each), the encoding (0 GCR 400K, 1 GCR 800K, 2 MFM
720K, 3 MFM 1440K), the format ($12 = 400K, $22 = 800K/1440K Macintosh, $24 = 720K/1440K MS-DOS)
and the magic $0100. Copy the result to the SD card with the SD Card Tool (it gets Disk Copy's
file type) and open it in Disk Copy.
"""
import os, struct, sys

def checksum(data):
    s = 0
    for i in range(0, len(data) - 1, 2):
        s = (s + ((data[i] << 8) | data[i + 1])) & 0xFFFFFFFF
        s = (s >> 1) | ((s & 1) << 31)
    return s

def wrap(path, outdir):
    data = open(path, 'rb').read()
    size = len(data)
    enc, fmt = {409600: (0, 0x12), 819200: (1, 0x22), 737280: (2, 0x24), 1474560: (3, 0x22)}.get(size, (None, None))
    if enc is None:
        print('%s: %d bytes is no floppy size (400K/800K/720K/1440K)' % (path, size)); return
    if data[1024:1026] == b'\x00\x00' and data[0x400:0x402] not in (b'BD', b'LK'):
        print('%s: no HFS/MFS signature at 1024 (not an error for an MS-DOS disk)' % path)
    name = os.path.splitext(os.path.basename(path))[0][:63].encode('mac_roman', 'replace')
    hdr = bytes([len(name)]) + name + b'\x00' * (64 - 1 - len(name))
    hdr += struct.pack('>IIII', size, 0, checksum(data), 0) + bytes([enc, fmt]) + b'\x01\x00'
    assert len(hdr) == 0x54
    base = os.path.splitext(os.path.basename(path))[0]
    out = os.path.join(outdir, base + '.img') if outdir else os.path.join(os.path.dirname(path), base + '.dc42.img')
    open(out, 'wb').write(hdr + data)
    print('%s -> %s (%d bytes, enc %d fmt %02X, checksum %08X)' % (path, out, len(hdr) + size, enc, fmt, checksum(data)))

def main():
    args = sys.argv[1:]; outdir = None
    if args[:1] == ['-o']: outdir = args[1]; args = args[2:]; os.makedirs(outdir, exist_ok=True)
    if not args: print(__doc__); return
    for p in args: wrap(p, outdir)

if __name__ == '__main__':
    main()
