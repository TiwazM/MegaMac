#!/usr/bin/env python3
"""MegaMac mount check (mntchk.asm) test: a FAT32 card image whose files' cluster
chains are damaged the ways an uploader can leave them.
    gen.py OUTDIR [SECTORS_PER_CLUSTER]   -> OUTDIR/sd.img, OUTDIR/layout.txt

Files in the root (8.3 names), then the FAT edited (both copies):
  GOOD.IMG    5 clusters, contiguous, sound
  FRAG.IMG    6 clusters in the gaps of deleted files: fragmented, sound
  LONG.IMG    3 clusters; its last cluster's entry points at one more (a free one,
              ended there): the chain runs on past the file's end
  FREE.IMG    3 clusters; its last cluster's entry is 0 (free)
  BADC.IMG    3 clusters; its last cluster's entry is 0x0FFFFFF7 (bad cluster)
  SHORT.IMG   4 clusters; the chain ends after 2 (FILE_MAP's own refusal)
  CROSS.IMG   2 clusters; its directory entry starts at GOOD.IMG's fourth cluster:
              the tail of GOOD.IMG, a single extent sharing GOOD's clusters
  GOOD2.IMG   4 clusters, contiguous, sound
  CROSS2.IMG  2 clusters: the tail of GOOD2.IMG
  EMPTY.IMG   0 bytes
  ONE.IMG     100 bytes (one cluster)
"""
import os, shutil, struct, subprocess, sys

PART_LBA = 2048


def run(*cmd):
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def make_image(path, spc, mb):
    size = mb * 1024 * 1024
    with open(path, 'wb') as f:
        f.truncate(size)
        mbr = bytearray(512)
        sectors = size // 512 - PART_LBA
        mbr[446:462] = struct.pack('<B3sB3sII', 0x00, b'\0\0\0', 0x0C, b'\0\0\0', PART_LBA, sectors)
        mbr[510:512] = b'\x55\xaa'
        f.write(mbr)
    run(shutil.which('mkfs.vfat') or '/opt/homebrew/sbin/mkfs.vfat', '-F', '32', '-s', str(spc),
        '--offset', str(PART_LBA), path)


class Fat:
    """the FAT32 of the image's first partition: chains read and written (both copies)"""

    def __init__(self, img):
        self.f = open(img, 'r+b')
        self.po = PART_LBA * 512
        self.f.seek(self.po); bpb = self.f.read(512)
        self.bps, self.spc, rsv, self.nfats = struct.unpack('<HBHB', bpb[11:17])
        self.fatsz = struct.unpack('<I', bpb[36:40])[0]
        self.root = struct.unpack('<I', bpb[44:48])[0]
        self.fat_off = self.po + rsv * self.bps
        self.data0 = self.po + (rsv + self.nfats * self.fatsz) * self.bps

    def get(self, cl):
        self.f.seek(self.fat_off + cl * 4)
        return struct.unpack('<I', self.f.read(4))[0] & 0x0FFFFFFF

    def set(self, cl, v):
        for n in range(self.nfats):
            self.f.seek(self.fat_off + n * self.fatsz * self.bps + cl * 4)
            self.f.write(struct.pack('<I', v & 0x0FFFFFFF))

    def chain(self, cl):
        out = []
        while 2 <= cl < 0x0FFFFFF7:
            out.append(cl)
            cl = self.get(cl)
        return out

    def entries(self, cl):
        for c in self.chain(cl):
            base = self.data0 + (c - 2) * self.spc * self.bps
            for i in range(self.spc * self.bps // 32):
                self.f.seek(base + i * 32); e = self.f.read(32)
                if e[0] == 0:
                    return
                yield base + i * 32, e

    def entry(self, name):
        """the root entry of the 8.3 name: (offset, start cluster, size)"""
        base, ext = (name.split('.') + [''])[:2]
        key = (base.ljust(8) + ext.ljust(3)).encode('latin1')
        for off, e in self.entries(self.root):
            if e[11] & 0x08 == 0 and e[0] != 0xE5 and e[:11] == key:
                cl = (struct.unpack('<H', e[20:22])[0] << 16) | struct.unpack('<H', e[26:28])[0]
                return off, cl, struct.unpack('<I', e[28:32])[0]
        raise SystemExit('%s not found' % name)

    def set_start(self, name, cl):
        off = self.entry(name)[0]
        self.f.seek(off + 20); self.f.write(struct.pack('<H', cl >> 16))
        self.f.seek(off + 26); self.f.write(struct.pack('<H', cl & 0xFFFF))

    def first_free_above(self, cl):
        while self.get(cl) != 0:
            cl += 1
        return cl


def main():
    out = sys.argv[1]
    spc = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    os.makedirs(out, exist_ok=True)
    img = os.path.join(out, 'sd.img')
    make_image(img, spc, 64)
    clb = spc * 512
    t = os.path.join(out, 't'); shutil.rmtree(t, ignore_errors=True); os.makedirs(t)

    def content(size, tag):
        return (tag.encode() * (size // len(tag) + 1))[:size]

    def put(name, size):
        p = os.path.join(t, name)
        open(p, 'wb').write(content(size, name + ' '))
        run('mcopy', '-i', '%s@@%d' % (img, PART_LBA * 512), p, '::' + name)

    put('GOOD.IMG', 5 * clb)
    for i in range(12):
        put('T%d.TMP' % i, clb)
    fat = Fat(img)
    gaps = [fat.entry('T%d.TMP' % i)[1] for i in range(1, 12, 2)]
    fat.f.close()
    for i in range(1, 12, 2):
        run('mdel', '-i', '%s@@%d' % (img, PART_LBA * 512), '::T%d.TMP' % i)
    put('FRAG.IMG', 6 * clb)
    put('LONG.IMG', 3 * clb)
    put('FREE.IMG', 3 * clb)
    put('BADC.IMG', 3 * clb)
    put('SHORT.IMG', 4 * clb)
    put('CROSS.IMG', 2 * clb)
    put('GOOD2.IMG', 4 * clb)
    put('CROSS2.IMG', 2 * clb)
    put('EMPTY.IMG', 0)
    put('ONE.IMG', 100)

    fat = Fat(img)
    lay = []
    names = ['GOOD.IMG', 'FRAG.IMG', 'LONG.IMG', 'FREE.IMG', 'BADC.IMG', 'SHORT.IMG', 'CROSS.IMG',
             'GOOD2.IMG', 'CROSS2.IMG', 'EMPTY.IMG', 'ONE.IMG']
    for name in names:
        pass
    # FRAG: mtools allocated it contiguously behind everything; rewired through the gaps of
    # the deleted files (the check never reads the data): c0 g0 c1 g1 c2 g2, the rest freed
    frag = fat.chain(fat.entry('FRAG.IMG')[1])
    chain = [frag[0], gaps[0], frag[1], gaps[1], frag[2], gaps[2]]
    for a, b in zip(chain, chain[1:]):
        fat.set(a, b)
    fat.set(chain[-1], 0x0FFFFFFF)
    for c in frag[3:]:
        fat.set(c, 0)
    assert fat.chain(frag[0]) == chain
    # LONG: one more cluster behind the last, itself ended
    ch = fat.chain(fat.entry('LONG.IMG')[1])
    extra = fat.first_free_above(ch[-1] + 1)
    fat.set(ch[-1], extra); fat.set(extra, 0x0FFFFFFF)
    # FREE / BADC: the last cluster's entry
    ch = fat.chain(fat.entry('FREE.IMG')[1]); fat.set(ch[-1], 0)
    ch = fat.chain(fat.entry('BADC.IMG')[1]); fat.set(ch[-1], 0x0FFFFFF7)
    # SHORT: the chain ends after two of four clusters
    ch = fat.chain(fat.entry('SHORT.IMG')[1]); fat.set(ch[1], 0x0FFFFFFF)
    # CROSS / CROSS2: the tail of GOOD / GOOD2
    g = fat.chain(fat.entry('GOOD.IMG')[1]); fat.set_start('CROSS.IMG', g[3])
    g = fat.chain(fat.entry('GOOD2.IMG')[1]); fat.set_start('CROSS2.IMG', g[2])
    for name in names:
        off, cl, size = fat.entry(name)
        ch = fat.chain(cl) if cl else []
        lay.append('%-10s start %d size %d chain %s' % (name, cl, size, ch))
    fat.f.close()
    open(os.path.join(out, 'layout.txt'), 'w').write('\n'.join(lay) + '\n')
    print('\n'.join(lay))


if __name__ == '__main__':
    main()
