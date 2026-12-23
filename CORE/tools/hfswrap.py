#!/usr/bin/env python3
"""MegaMac exchange volume: wrap a bare HFS volume image into a SCSI disk image with an Apple
partition map and a driver borrowed from a real System disk image - the floppy line's trick
(B3_FLOP_VBLOCK): block 0 the donor's driver descriptor record with our block count and
ddBlock 64, block 1 the map's own entry, block 2 the donor's Apple_Driver43 entry moved to
blocks 64.., block 3 an Apple_HFS entry at block 128 (the volume), blocks 64..95 the driver's
code copied from the donor, block 128.. the HFS volume. The ROM's SCSI scan then loads the
driver from this disk and mounts the volume (a disk with no driver partition is never mounted).

    hfswrap.py VOLUME.hfs DONOR.img -o disk.img
"""
import argparse, struct, sys

ap = argparse.ArgumentParser()
ap.add_argument('volume'); ap.add_argument('donor'); ap.add_argument('-o', '--out', required=True)
a = ap.parse_args()
vol = open(a.volume, 'rb').read()
assert len(vol) % 512 == 0
with open(a.donor, 'rb') as f:
    head = f.read(65536)
sig, bs, bc = struct.unpack('>HHI', head[:8])
assert sig == 0x4552 and bs == 512, 'the donor has no driver descriptor record'
drvcnt, = struct.unpack('>H', head[16:18]); ddblk, ddsize, ddtype = struct.unpack('>IHH', head[18:26])
# the donor's partition entries: the driver's
drv = None
n = 1
while head[512 * n:512 * n + 2] == b'PM':
    e = head[512 * n:512 * n + 512]
    if e[48:80].split(b'\0')[0] == b'Apple_Driver43': drv = e
    n += 1
assert drv is not None, 'the donor has no Apple_Driver43 partition'
with open(a.donor, 'rb') as f:
    f.seek(ddblk * 512); drvcode = f.read(ddsize * 512)
vol_sectors = len(vol) // 512
total = 128 + vol_sectors
out = bytearray(128 * 512)
# block 0: the DDR with our numbers
ddr = bytearray(head[:512])
ddr[4:8] = struct.pack('>I', total)
ddr[16:18] = struct.pack('>H', 1)
ddr[18:26] = struct.pack('>IHH', 64, ddsize, ddtype)
ddr[26:512] = bytes(512 - 26)
out[0:512] = ddr
def entry(name, typ, start, size, flags, boot_sz=0, template=None):
    e = bytearray(template) if template else bytearray(512)
    e[0:4] = b'PM\0\0'; e[4:8] = struct.pack('>I', 3)
    e[8:16] = struct.pack('>II', start, size)
    e[16:48] = name.ljust(32, b'\0'); e[48:80] = typ.ljust(32, b'\0')
    e[80:88] = struct.pack('>II', 0, size); e[88:92] = struct.pack('>I', flags)
    if template is None: e[92:100] = struct.pack('>II', 0, boot_sz)
    return bytes(e)
out[512:1024]  = entry(b'Apple', b'Apple_partition_map', 1, 63, 0x37)
out[1024:1536] = entry(b'Macintosh', b'Apple_Driver43', 64, ddsize, 0x37F, template=drv)
out[1536:2048] = entry(b'MacOS', b'Apple_HFS', 128, vol_sectors, 0x400000B7)
out[64 * 512:64 * 512 + len(drvcode)] = drvcode
with open(a.out, 'wb') as f:
    f.write(out); f.write(vol)
print('%s: %d blocks (driver %d blocks from %s at %d, volume %d sectors at 128)' % (a.out, total, ddsize, a.donor, ddblk, vol_sectors))
