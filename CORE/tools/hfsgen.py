#!/usr/bin/env python3
"""MegaMac exchange volume: the reference builder of the synthetic read-only HFS volume
(2026-12-23). A folder becomes an HFS (standard) volume whose metadata - boot blocks, master
directory block, volume bitmap, an empty extents tree, the catalog tree - is built here exactly
as the firmware will build it at mount time, and whose file data is NOT copied but laid out as
one contiguous run of allocation blocks per file behind the metadata (on the MEGA65 those runs
are served from the file's FAT32 extents through the IDE engine's maps; this script can write
the whole image for a check with hfsutils or an emulator).

    hfsgen.py FOLDER [-o image.hfs] [-n "Volume Name"] [-m map.txt] [--meta-only] [--sectors N] [-v]

The layout rules are the firmware's (keep both in step):
  - 512-byte sectors; sectors 0-1 boot blocks (zero), 2 the MDB, 3.. the volume bitmap,
    then the allocation blocks: the extents tree first (1 block), the catalog tree next,
    then one run per file in catalog order of the folder walk (root files, then each folder's
    files), each run rounded up to whole allocation blocks.
  - The allocation block size is the smallest multiple of 512 such that the whole volume fits
    in 65535 allocation blocks (an HFS limit), at least 512.
  - The B-trees use 512-byte nodes, node 0 = header node, nodes allocated upward in the
    order leaf 1..L, then the index level(s), the root last; the catalog's clump covers
    exactly the nodes used (no free nodes: the volume is read-only).
  - Catalog records: the root directory's record under parent 1, its thread, one directory
    record + thread per subfolder (one level: deeper folders are flattened out, i.e. ignored),
    one file record per file (no file threads: filFlags bit 1 clear); keys sorted by
    (parent id, name) in the HFS string order (the classic case-folding table).
  - Names: the FAT name truncated to 31 characters, ':' -> '-', 8-bit characters kept as Mac
    Roman where the FAT name is ASCII (anything above 0x7F is replaced by '_').
  - Type/creator from the extension (EXT_TABLE), '????'/'????' otherwise; the Finder flags 0.
  - CNIDs: the root 2, then folders 16.., then files behind the folders, in walk order.
  - Dates: the folder's files' modification times (seconds since 1904-01-01 local time);
    the firmware uses the RTC's "now" for the volume and the FAT timestamps for the files.
The volume is marked software-locked (drAtrb bit 15) so the Finder refuses writes.
"""
import argparse, os, struct, sys, time

SECTOR = 512
NODE = 512
MAX_ALBLKS = 65535

EXT_TABLE = {           # extension -> (type, creator)
    'sit': ('SIT!', 'SIT!'), 'sitx': ('SITD', 'SIT!'), 'sea': ('APPL', 'aust'),
    'hqx': ('TEXT', 'SITx'), 'bin': ('BINA', 'SITx'), 'cpt': ('PACT', 'CPCT'),
    'img': ('dImg', 'dCpy'), 'image': ('dImg', 'dCpy'), 'dsk': ('dImg', 'dCpy'),
    'iso': ('CDr3', 'CDr3'), 'toast': ('CDr3', 'CDr3'),
    'txt': ('TEXT', 'ttxt'), 'text': ('TEXT', 'ttxt'), 'rtf': ('TEXT', 'ttxt'),
    'pdf': ('PDF ', 'CARO'), 'gif': ('GIFf', 'JVWR'), 'jpg': ('JPEG', 'JVWR'),
    'jpeg': ('JPEG', 'JVWR'), 'pict': ('PICT', 'ttxt'), 'pct': ('PICT', 'ttxt'),
    'mov': ('MooV', 'TVOD'), 'wav': ('WAVE', 'TVOD'), 'aif': ('AIFF', 'TVOD'),
    'mp3': ('MPG3', 'TVOD'), 'zip': ('ZIP ', 'SITx'), 'gz': ('Gzip', 'SITx'),
    'tar': ('TARF', 'SITx'), 'hfs': ('dImg', 'dCpy'), 'rom': ('BINA', '????'),
}

# The HFS string order: the classic Mac OS case-folding table - the Linux hfs driver's
# `caseorder[256]` (fs/hfs/string.c, from ARDI's casefold + order tables). Each byte maps to
# its sort weight; bytes with equal weights compare equal (case-insensitive letters, the
# accented letters folded onto their base letter); a shorter name that is a prefix sorts first.
_HFS_ORDER_SRC = """
00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F
10 11 12 13 14 15 16 17 18 19 1A 1B 1C 1D 1E 1F
20 22 23 28 29 2A 2B 2C 2F 30 31 32 33 34 35 36
37 38 39 3A 3B 3C 3D 3E 3F 40 41 42 43 44 45 46
47 48 57 59 5D 5F 66 68 6A 6C 72 74 76 78 7A 7E
8C 8E 90 92 95 97 9E A0 A2 A4 A7 A9 AA AB AC AD
4E 48 57 59 5D 5F 66 68 6A 6C 72 74 76 78 7A 7E
8C 8E 90 92 95 97 9E A0 A2 A4 A7 AF B0 B1 B2 B3
4A 4C 5A 60 7B 7F 98 4F 49 51 4A 4B 4C 5A 60 63
64 65 6E 6F 70 71 7B 84 85 86 7F 80 9A 9B 9C 98
B4 B5 B6 B7 B8 B9 BA 94 BB BC BD BE BF C0 4D 81
C1 C2 C3 C4 C5 C6 C7 C8 C9 CA CB 55 8A CC 4D 81
CD CE CF D0 D1 D2 D3 26 27 D4 20 49 4B 80 82 82
D5 D6 24 25 2D 2E D7 D8 A6 D9 DA DB DC DD DE DF
E0 E1 E2 E3 E4 E5 E6 E7 E8 E9 EA EB EC ED EE EF
F0 F1 F2 F3 F4 F5 F6 F7 F8 F9 FA FB FC FD FE FF
"""
HFS_ORDER = [int(t, 16) for t in _HFS_ORDER_SRC.split()]
assert len(HFS_ORDER) == 256

def hfs_cmp(a, b):
    """-1/0/1 for two names as bytes in the HFS catalog order"""
    for x, y in zip(a, b):
        ox, oy = HFS_ORDER[x], HFS_ORDER[y]
        if ox != oy:
            return -1 if ox < oy else 1
    return (len(a) > len(b)) - (len(a) < len(b))

def key_cmp(ka, kb):
    """catalog keys (parent, name): by parent first, then the name"""
    if ka[0] != kb[0]:
        return -1 if ka[0] < kb[0] else 1
    return hfs_cmp(ka[1], kb[1])

def mac_time(t):
    """seconds since 1904-01-01 local time, 32-bit"""
    return (int(t) + 2082844800 + time.localtime(t).tm_gmtoff) & 0xFFFFFFFF

def hfs_name(name):
    out = bytearray()
    for ch in name:
        c = ord(ch)
        if ch == ':': c = ord('-')
        elif c > 0x7F: c = ord('_')
        out.append(c)
    return bytes(out[:31])

def type_creator(name):
    ext = name.rsplit('.', 1)[-1].lower() if '.' in name else ''
    t, c = EXT_TABLE.get(ext, ('????', '????'))
    return t.encode('mac_roman'), c.encode('mac_roman')

# ---------------------------------------------------------------------------- the walk
def walk(folder):
    """root files, then one level of subfolders with their files; returns
    (files, folders): files = [(parent_index or None, name, size, mtime, path)],
    folders = [(name, mtime)] in walk order (sorted by plain name for determinism;
    the firmware walks the FAT directory in its own order and sorts the records)"""
    files, folders = [], []
    ents = sorted(os.listdir(folder))
    for e in ents:
        p = os.path.join(folder, e)
        if e.startswith('.'): continue
        if os.path.isfile(p):
            st = os.stat(p); files.append((None, e, st.st_size, st.st_mtime, p))
    for e in ents:
        p = os.path.join(folder, e)
        if e.startswith('.') or not os.path.isdir(p): continue
        st = os.stat(p); fi = len(folders); folders.append((e, st.st_mtime))
        for f in sorted(os.listdir(p)):
            q = os.path.join(p, f)
            if f.startswith('.') or not os.path.isfile(q): continue
            st = os.stat(q); files.append((fi, f, st.st_size, st.st_mtime, q))
    return files, folders

# ---------------------------------------------------------------------------- B-tree
class BTree:
    """a B-tree file from sorted (key bytes, record bytes) leaf records; node 0 = header;
    leaves then index levels upward, the root last"""
    def __init__(self, recs, keylen_max, index_key=lambda k: k):
        self.recs = recs; self.keylen_max = keylen_max; self.index_key = index_key
        self.nodes = []             # list of (ntype, height, records[(key, data)])
        self.build()

    @staticmethod
    def rec_size(key, data):
        return len(key) + len(data)

    def pack_level(self, recs):
        """split records into nodes of at most NODE bytes (14 descriptor + 2 offset words each)"""
        nodes, cur, size = [], [], 14 + 2
        for k, d in recs:
            s = len(k) + len(d) + 2
            if cur and size + s > NODE:
                nodes.append(cur); cur, size = [], 14 + 2
            cur.append((k, d)); size += s
        if cur: nodes.append(cur)
        return nodes

    def build(self):
        self.nodes = [None]         # header node placeholder
        if not self.recs:
            self.depth = 0; self.root = 0; self.first_leaf = self.last_leaf = 0; return
        level = self.pack_level(self.recs)
        height = 1
        self.first_leaf = 1
        start = len(self.nodes)
        for n in level: self.nodes.append((0xFF, height, n))   # leaf nodes
        self.last_leaf = len(self.nodes) - 1
        self.levels = [(start, len(level))]
        while len(level) > 1:
            # one index record per node below: (first key of the node, node number)
            height += 1
            idx = []
            for i, n in enumerate(level):
                k = self.index_key(n[0][0]); idx.append((k, struct.pack('>I', start + i)))
            level = self.pack_level(idx)
            start = len(self.nodes)
            for n in level: self.nodes.append((0x00, height, n))
            self.levels.append((start, len(level)))
        self.depth = height; self.root = len(self.nodes) - 1

    def leaf_count(self):
        return len(self.recs)

    def serialize(self, file_nodes=None):
        """file_nodes: the nodes the B-tree FILE holds (its physical length / 512): the header
        counts them all (bthNNodes) with the unused ones free (bthFree) - a header that counts
        only the used nodes is refused by the ROM when the allocation block is bigger than the
        node (16 KB: "This disk is unreadable", QEMU 2026-12-23), it is right only for 512-byte
        blocks where the file is exactly the used nodes"""
        out = bytearray()
        nn = len(self.nodes)
        total = file_nodes or nn
        # header node
        hdr = struct.pack('>IIBBHH', 0, 0, 1, 0, 3, 0)
        bth = struct.pack('>HIIIIHHII', self.depth, self.root, self.leaf_count(), self.first_leaf,
                          self.last_leaf, NODE, self.keylen_max, total, total - nn) + bytes(76)
        user = bytes(128)
        mapbits = bytearray(256)
        for i in range(nn): mapbits[i >> 3] |= 0x80 >> (i & 7)
        node = bytearray(NODE)
        node[0:14] = hdr; node[14:14 + 106] = bth; node[120:248] = user; node[248:504] = mapbits
        node[504:512] = struct.pack('>HHHH', 504, 248, 120, 14)
        out += node
        # the other nodes: forward/back links within a level
        for i in range(1, nn):
            ntype, height, recs = self.nodes[i]
            lvl = [l for l in self.levels if l[0] <= i < l[0] + l[1]][0]
            fl = i + 1 if i + 1 < lvl[0] + lvl[1] else 0
            bl = i - 1 if i - 1 >= lvl[0] else 0
            node = bytearray(NODE)
            node[0:14] = struct.pack('>IIBBHH', fl, bl, ntype, height, len(recs), 0)
            off = 14; offs = []
            for k, d in recs:
                offs.append(off); node[off:off + len(k)] = k; off += len(k)
                node[off:off + len(d)] = d; off += len(d)
            offs.append(off)                       # the free space offset
            for j, o in enumerate(offs):
                p = NODE - 2 * (j + 1); node[p:p + 2] = struct.pack('>H', o)
            out += node
        return bytes(out)

def cat_key(parent, name):
    """catalog key: keyLength, reserved, parentID, Pascal name - the record behind it must start on
    an even boundary, and the ROM finds it at 1 + keyLength, so the pad byte of a key whose body
    is even in length COUNTS in keyLength (key lengths are always odd: 7 + an even name length);
    hfsutils tolerates an uncounted pad, the Mac's File Manager does not ("unreadable disk")"""
    body = struct.pack('>BI', 0, parent) + bytes([len(name)]) + name
    if len(body) & 1 == 0: body += b'\0'
    return bytes([len(body)]) + body

def idx_key(parent, name):
    """index node keys are padded to the maximum key length (keyLength 37 for the catalog)"""
    body = struct.pack('>BI', 0, parent) + bytes([len(name)]) + name
    body = body + bytes(37 - len(body))
    return bytes([37]) + body

# ---------------------------------------------------------------------------- the volume
def build(folder, volname, verbose=False, min_sectors=0, alblk_fixed=0, now_mac=None):
    files, folders = walk(folder)
    now = time.time()
    vol_t = mac_time(now) if now_mac is None else now_mac
    # the data size decides the allocation block size
    nfiles = len(files)
    # provisional: the metadata size depends on the block size only through rounding; iterate
    alblk = alblk_fixed or SECTOR
    while True:
        def rb(n): return (n + alblk - 1) // alblk
        cat = build_catalog(files, folders, volname, vol_t, alblk, 0)   # geometry pass
        cat_blocks = rb(len(cat.serialize()))
        ext_blocks = 1
        data_blocks = sum(rb(f[2]) for f in files)
        total = ext_blocks + cat_blocks + data_blocks
        if total <= MAX_ALBLKS or alblk_fixed: break
        alblk += SECTOR
    # layout; a requested minimum size (a floppy's 2880 sectors for a test in an emulator)
    # is met with FREE allocation blocks behind the files
    bitmap_sectors = (total + 4095) // 4096
    albl_st = 3 + bitmap_sectors
    used = total
    if min_sectors:
        while albl_st + total * (alblk // SECTOR) + 2 < min_sectors and total < MAX_ALBLKS:
            total += 1
            bitmap_sectors = (total + 4095) // 4096
            albl_st = 3 + bitmap_sectors
    free = total - used
    # file start blocks: extents tree at block 0, catalog at 1.., files behind
    starts = {}
    b = ext_blocks + cat_blocks
    for i, f in enumerate(files):
        starts[i] = b; b += rb(f[2])
    cat = build_catalog(files, folders, volname, vol_t, alblk, ext_blocks, starts, cat_blocks)
    cat_bytes = cat.serialize(file_nodes=cat_blocks * alblk // SECTOR)
    assert len(cat_bytes) <= cat_blocks * alblk
    ext_tree = BTree([], 7).serialize(file_nodes=ext_blocks * alblk // SECTOR)
    # MDB
    nxt_cnid = 16 + len(folders) + nfiles
    drAtrb = 0x8100                     # software locked + unmounted cleanly
    drFreeBks = free
    vn = hfs_name(volname)
    mdb = struct.pack('>HIIHHHHHIIHIH', 0x4244, vol_t, vol_t, drAtrb,
                      sum(1 for f in files if f[0] is None), 3, used, total, alblk, alblk, albl_st,
                      nxt_cnid, drFreeBks)
    mdb += bytes([len(vn)]) + vn + bytes(27 - len(vn))
    mdb += struct.pack('>IHIII', 0, 0, 0, ext_blocks * alblk, cat_blocks * alblk)   # drVolBkUp, drVSeqNum, drWrCnt, drXTClpSiz, drCTClpSiz
    mdb += struct.pack('>HII', len(folders), nfiles, len(folders))                  # drNmRtDirs, drFilCnt, drDirCnt
    mdb += bytes(32)                                                                # drFndrInfo
    mdb += struct.pack('>HHH', 0, 0, 0)                                             # drVCSize, drVBMCSize, drCtlCSize
    mdb += struct.pack('>I', ext_blocks * alblk) + struct.pack('>HHHHHH', 0, ext_blocks, 0, 0, 0, 0)
    mdb += struct.pack('>I', cat_blocks * alblk) + struct.pack('>HHHHHH', ext_blocks, cat_blocks, 0, 0, 0, 0)
    assert len(mdb) == 162, len(mdb)
    mdb += bytes(SECTOR - len(mdb))
    # bitmap: the used allocation blocks (all of them unless the volume was padded)
    bitmap = bytearray(bitmap_sectors * SECTOR)
    for i in range(used): bitmap[i >> 3] |= 0x80 >> (i & 7)
    meta = bytes(2 * SECTOR) + mdb + bytes(bitmap)
    meta += ext_tree + bytes(ext_blocks * alblk - len(ext_tree))
    meta += cat_bytes + bytes(cat_blocks * alblk - len(cat_bytes))
    # the alternate MDB sits in the second-to-last sector of the volume: the volume's sector
    # count is albl_st + total * (alblk / 512) + 2 (the alternate MDB and a spare sector)
    sectors = albl_st + total * (alblk // SECTOR) + 2
    layout = {'alblk': alblk, 'total': total, 'used': used, 'albl_st': albl_st, 'sectors': sectors,
              'cat_blocks': cat_blocks, 'starts': starts, 'files': files, 'folders': folders,
              'meta': meta, 'mdb': mdb}
    if verbose:
        print('volume "%s": %d files, %d folders, alloc block %d, %d blocks, %d sectors (%.1f MB), catalog %d blocks (%d nodes)'
              % (volname, nfiles, len(folders), alblk, total, sectors, sectors / 2048, cat_blocks, len(cat.nodes)))
    return layout

def build_catalog(files, folders, volname, vol_t, alblk, ext_blocks, starts=None, cat_blocks=0):
    """the sorted leaf records -> a BTree; starts = file index -> first allocation block"""
    recs = []
    root_valence = sum(1 for f in files if f[0] is None) + len(folders)
    vn = hfs_name(volname)
    # the root directory record (parent 1) and its thread (parent 2, empty name)
    recs.append((cat_key(1, vn), dir_rec(root_valence, 2, vol_t)))
    recs.append((cat_key(2, b''), thread_rec(3, 1, vn)))
    for i, (name, mt) in enumerate(folders):
        cnid = 16 + i; fn = hfs_name(name)
        val = sum(1 for f in files if f[0] == i)
        recs.append((cat_key(2, fn), dir_rec(val, cnid, mac_time(mt))))
        recs.append((cat_key(cnid, b''), thread_rec(3, 2, fn)))
    for j, (parent, name, size, mt, path) in enumerate(files):
        cnid = 16 + len(folders) + j
        pid = 2 if parent is None else 16 + parent
        fn = hfs_name(name)
        st = starts[j] if starts else 0
        nb = (size + alblk - 1) // alblk
        recs.append((cat_key(pid, fn), file_rec(cnid, fn, size, nb, st, alblk, mac_time(mt))))
    import functools
    recs.sort(key=functools.cmp_to_key(lambda a, b: key_cmp(key_of(a[0]), key_of(b[0]))))
    # leaf keys are variable-length, index keys padded to the maximum (37 + the length byte)
    return BTree(recs, 37, index_key=pad_key)

def key_of(k):
    """(parent, name) from a packed catalog key"""
    parent = struct.unpack('>I', k[2:6])[0]
    n = k[6]
    return (parent, k[7:7 + n])

def pad_key(k):
    body = k[1:1 + k[0]]
    return bytes([37]) + body + bytes(37 - len(body))

def dir_rec(valence, cnid, t):
    return struct.pack('>BBHHIIII', 1, 0, 0, valence, cnid, t, t, 0) + bytes(16) + bytes(16) + bytes(16)

def thread_rec(kind, parent, name):
    return struct.pack('>BB', kind, 0) + bytes(8) + struct.pack('>I', parent) + bytes([len(name)]) + name + bytes(31 - len(name))

def file_rec(cnid, name, size, nblocks, start, alblk, t):
    ty, cr = type_creator(name.decode('mac_roman'))
    usr = ty + cr + struct.pack('>HhhH', 0, 0, 0, 0)          # type, creator, flags, location, folder
    r = struct.pack('>BBBB', 2, 0, 0, 0) + usr                 # ckrType, resrv, filFlags, filTyp, filUsrWds
    r += struct.pack('>IHII', cnid, start, size, nblocks * alblk)  # filFlNum, filStBlk, filLgLen, filPyLen
    r += struct.pack('>HII', 0, 0, 0)                          # resource fork: none
    r += struct.pack('>III', t, t, 0)                          # crDat, mdDat, bkDat
    r += bytes(16)                                             # filFndrInfo
    r += struct.pack('>H', 0)                                  # filClpSize
    r += struct.pack('>HHHHHH', start, nblocks, 0, 0, 0, 0)    # data fork extents
    r += struct.pack('>HHHHHH', 0, 0, 0, 0, 0, 0)              # resource fork extents
    r += struct.pack('>I', 0)                                  # filResrv
    assert len(r) == 102, len(r)
    return r

def write_image(layout, out, meta_only=False):
    alblk = layout['alblk']; meta = layout['meta']
    with open(out, 'wb') as f:
        f.write(meta)
        if not meta_only:
            for i, (parent, name, size, mt, path) in enumerate(layout['files']):
                nb = (size + alblk - 1) // alblk
                with open(path, 'rb') as g:
                    f.write(g.read())
                f.write(bytes(nb * alblk - size))
            # free blocks (a padded volume), then the alternate MDB + one spare sector
            f.write(bytes((layout['total'] - layout['used']) * alblk))
            f.write(layout['mdb']); f.write(bytes(SECTOR))
        else:
            # the alternate MDB too, so the metadata sectors can be compared on their own
            f.truncate(layout['sectors'] * SECTOR)
            f.seek((layout['sectors'] - 2) * SECTOR); f.write(layout['mdb'])
    return out

def write_map(layout, out):
    alblk = layout['alblk']
    with open(out, 'w') as f:
        f.write('# volume block -> file: start_sector count_sectors path (sector = 512 bytes)\n')
        f.write('alblk %d albl_st %d total %d sectors %d\n' % (alblk, layout['albl_st'], layout['total'], layout['sectors']))
        for i, (parent, name, size, mt, path) in enumerate(layout['files']):
            st = layout['albl_st'] + layout['starts'][i] * (alblk // SECTOR)
            nb = (size + alblk - 1) // alblk
            f.write('%d %d %s\n' % (st, nb * (alblk // SECTOR), path))

if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('folder')
    ap.add_argument('-o', '--out', default=None)
    ap.add_argument('-n', '--name', default='MegaMac Inbox')
    ap.add_argument('-m', '--map', default=None)
    ap.add_argument('--meta-only', action='store_true')
    ap.add_argument('-v', '--verbose', action='store_true')
    ap.add_argument('--sectors', type=int, default=0, help='pad the volume to at least this many sectors (2880 = a 1.4 MB floppy)')
    ap.add_argument('--alblk', type=int, default=0, help='a fixed allocation block size (the firmware: the card\'s cluster)')
    ap.add_argument('--now', type=int, default=None, help='the volume\'s date as Mac seconds (the firmware test)')
    a = ap.parse_args()
    lay = build(a.folder, a.name, a.verbose, a.sectors, a.alblk, a.now)
    if a.out: write_image(lay, a.out, a.meta_only); print('wrote', a.out)
    if a.map: write_map(lay, a.map); print('wrote', a.map)
