; the exchange volume's variables (exchange.asm); the includer sets EXC_MAX (entries:
; files + 2 per folder + 2) and EXC_MAXDIRS (folders) before this file
EXC_DEV         .BLOCK  1                       ; the device handle
EXC_MAP         .BLOCK  2                       ; the engine map buffer, its words
EXC_NOW         .BLOCK  2                       ; the volume's date (Mac seconds lo/hi)
EXC_MAPN        .BLOCK  1                       ; the map's extent count: the caller's before, with the files after
EXC_N           .BLOCK  1                       ; entries
EXC_NFILES      .BLOCK  1
EXC_NDIRS       .BLOCK  1
EXC_DROPPED     .BLOCK  1                       ; files/folders left out
EXC_NEXTBLK     .BLOCK  1                       ; the next free file block (relative)
EXC_NEXTCNID    .BLOCK  1
EXC_SPC         .BLOCK  1                       ; sectors a cluster (= an allocation block)
EXC_SHIFT       .BLOCK  1                       ; log2 of it
EXC_DIRCL       .BLOCK  2                       ; the exchange folder's cluster
EXC_NLEAF       .BLOCK  1                       ; catalog leaves
EXC_LVL         .BLOCK  3                       ; index nodes per level above the leaves
EXC_DEPTH       .BLOCK  1
EXC_NN          .BLOCK  1                       ; catalog nodes with the header
EXC_CATBLKS     .BLOCK  1
EXC_TOTAL       .BLOCK  1                       ; allocation blocks
EXC_ALBLST      .BLOCK  1                       ; the first allocation block's sector
EXC_VSECTS      .BLOCK  2                       ; the volume's sectors lo/hi
EXC_BUF         .BLOCK  1                       ; the sector buffer being written
EXC_BO          .BLOCK  1                       ; the byte offset in it
EXC_EXTBUF      .BLOCK  3
EXC_DH          .BLOCK  FAT32$FDH_STRUCT_SIZE   ; the directory handle of the walk
EXC_FDH         .BLOCK  FAT32$FDH_STRUCT_SIZE   ; a scratch file handle for FILE_MAP
EXC_DE          .BLOCK  FAT32$DE_STRUCT_SIZE
EXC_MAPTMPW     .EQU    257                     ; one file's extents (64 at most)
EXC_MAPTMP      .BLOCK  EXC_MAPTMPW
EXC_SECBUF      .BLOCK  256                     ; a sector is built here (the byte writer reads back what it
                                                ; wrote: the IDE board's buffer is write-only, 2026-12-23)
EXC_ORD         .BLOCK  EXC_MAX
EXC_DIRCLS      .BLOCK  EXC_DIRCLS_W
EXC_TAB         .BLOCK  EXC_TAB_W
