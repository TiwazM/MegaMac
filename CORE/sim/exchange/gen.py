#!/usr/bin/env python3
"""MegaMac exchange volume test: a FAT32 card image with /megamac/exchange holding a test
folder (deterministic files and modification times), and hfsgen.py's volume of the same
folder as the expectation.

    gen.py OUTDIR SECTORS_PER_CLUSTER [--files N]   -> OUTDIR/sd.img, OUTDIR/expected.hfs, OUTDIR/t/
"""
import os, random, shutil, struct, subprocess, sys, time

PART_LBA = 2048
NOW_MAC = 0xE74CD000                      # the volume's date, as the harness passes it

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
    run(shutil.which('mkfs.vfat') or '/opt/homebrew/sbin/mkfs.vfat', '-F', '32', '-s', str(spc), '--offset', str(PART_LBA), path)

def patch_dir_times(img, part_off, path, names, lt):
    """walk the FAT32 directories by short name and stamp the named entries' write/create times"""
    fdate = ((lt.tm_year - 1980) << 9) | (lt.tm_mon << 5) | lt.tm_mday
    ftime = (lt.tm_hour << 11) | (lt.tm_min << 5) | (lt.tm_sec // 2)
    with open(img, 'r+b') as f:
        f.seek(part_off); bpb = f.read(512)
        bps, spc, rsv, nfats = struct.unpack('<HBHB', bpb[11:17]); fatsz = struct.unpack('<I', bpb[36:40])[0]
        root = struct.unpack('<I', bpb[44:48])[0]
        data0 = part_off + (rsv + nfats * fatsz) * bps
        fat_off = part_off + rsv * bps
        def chain(cl):
            while cl < 0x0FFFFFF8:
                yield cl
                f.seek(fat_off + cl * 4); cl = struct.unpack('<I', f.read(4))[0] & 0x0FFFFFFF
        def entries(cl):
            for c in chain(cl):
                base = data0 + (c - 2) * spc * bps
                for i in range(spc * bps // 32):
                    f.seek(base + i * 32); e = f.read(32)
                    if e[0] == 0: return
                    yield base + i * 32, e
        cl = root
        for name in path:
            for off, e in entries(cl):
                if e[11] & 0x10 and e[:11].decode('latin1').rstrip() == name:
                    cl = (struct.unpack('<H', e[20:22])[0] << 16) | struct.unpack('<H', e[26:28])[0]; break
            else:
                raise SystemExit('folder %s not found' % name)
        for off, e in entries(cl):
            if e[11] & 0x10 and e[:11].decode('latin1').rstrip() in names:
                f.seek(off + 14); f.write(struct.pack('<HH', ftime, fdate))      # crtime, crdate
                f.seek(off + 22); f.write(struct.pack('<HH', ftime, fdate))      # wtime, wdate

def main():
    out, spc = sys.argv[1], int(sys.argv[2])
    nfiles = int(sys.argv[sys.argv.index('--files') + 1]) if '--files' in sys.argv else 0
    os.makedirs(out, exist_ok=True)
    t = os.path.join(out, 't')
    shutil.rmtree(t, ignore_errors=True); os.makedirs(os.path.join(t, 'Games')); os.makedirs(os.path.join(t, 'Docs'))
    random.seed(7)
    cl = spc * 512
    files = [('Readme.txt', 1234), ('Marathon.sit', 3 * cl + 100), ('System 7.img', 2 * cl), ('empty.bin', 0),
             ('A-10 Attack.sea', cl - 1), ('zebra.hqx', 5000), ('alpha.ZIP', 777), ('a long file name here.iso', cl + 1)]
    sub = [('Games/Prince of Persia.sit', 2 * cl + 3), ('Games/Lemmings.sit', 60001), ('Docs/notes.txt', 42), ('Docs/b.txt', 1)]
    for i in range(nfiles):
        files.append(('f%03d.dat' % i, random.randint(0, 3 * cl)))
    mt = time.mktime((2026, 12, 20, 12, 34, 56, 0, 0, -1))      # a FAT-exact time (even seconds)
    for name, size in files + sub:
        p = os.path.join(t, name)
        open(p, 'wb').write(random.randbytes(size))
        os.utime(p, (mt, mt))
    for d in ('Games', 'Docs'):
        os.utime(os.path.join(t, d), (mt, mt))
    img = os.path.join(out, 'sd.img')
    make_image(img, spc, 64)
    part = '%s@@%d' % (img, PART_LBA * 512)
    run('mmd', '-i', part, '::/megamac'); run('mmd', '-i', part, '::/megamac/exchange')
    # root files in name order, then each folder (name order) with its files: the FAT
    # directory order is the copy order, and hfsgen walks the folder the same way
    for name in sorted(n for n, s in files):
        run('mcopy', '-m', '-i', part, os.path.join(t, name), '::/megamac/exchange/' + name)
    for d in sorted(('Games', 'Docs')):
        run('mmd', '-i', part, '::/megamac/exchange/' + d)
        for name in sorted(os.listdir(os.path.join(t, d))):
            run('mcopy', '-m', '-i', part, os.path.join(t, d, name), '::/megamac/exchange/%s/%s' % (d, name))
    # mmd stamps the folders with the current time and mtools cannot set it: patch the two
    # directory entries on the image to the files' time (the FAT fields, local time)
    patch_dir_times(img, PART_LBA * 512, ['MEGAMAC', 'EXCHANGE'], ['GAMES', 'DOCS'], time.localtime(mt))
    here = os.path.dirname(os.path.abspath(__file__))
    hfsgen = os.path.join(here, '..', '..', 'tools', 'hfsgen.py')
    subprocess.run([sys.executable, hfsgen, t, '-o', os.path.join(out, 'expected.hfs'), '-n', 'MegaMac Exchange',
                    '--meta-only', '--alblk', str(cl), '--now', str(NOW_MAC), '-m', os.path.join(out, 'expected.map'), '-v'], check=True)

if __name__ == '__main__':
    main()
