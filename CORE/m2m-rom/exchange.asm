; ----------------------------------------------------------------------------
; MegaMac exchange volume (2026-12-23): the card's /megamac/exchange folder as a synthetic
; READ-ONLY HFS volume for the ROM's own Apple HD driver. The reference and the layout rules
; are CORE/tools/hfsgen.py - keep both in step; CORE/sim/exchange/run.sh compares the sectors
; this code produces in the QNICE emulator with hfsgen's for the same folder, byte for byte.
;
; The volume: 512-byte sectors; 0-1 boot blocks (zeros), 2 the MDB, 3.. the volume bitmap,
; then the allocation blocks (one allocation block = one FAT32 cluster of the card, so that
; every file is one run of allocation blocks = its own clusters, and the IDE engine's map
; for the unit is simply the files' extents one after the other, in the order of the walk):
; block 0 the extents tree (a header node only), blocks 1.. the catalog tree, then the files.
; The sectors in front of the files (the metadata) are produced on demand by EXC_SECTOR
; from the table EXC_TAB that EXC_BUILD fills: one entry per catalog record - the root
; directory's record and thread, each subfolder's record and thread, one record per file -
; sorted by (parent id, name) in the HFS order (EXC_ORD holds the sorted entry numbers).
; Catalog nodes are 512 bytes; node 0 is the header, the leaves are 1..L, the index levels
; follow upward, the root last (11 index records of 42 bytes a node).
;
; Entry (EXC_ESZ words): 0 parent cnid, 1 kind (0 file, 1 directory, 2 thread), 2 cnid,
; 3-4 size lo/hi, 5-6 modification time lo/hi (seconds since 1904-01-01), 7 the file's first
; allocation block relative to the first file block (file), the valence (directory) or the
; folder's parent cnid (thread), 8..23 the name as a Pascal string, two bytes a word, high
; byte first (a thread's KEY name is empty; its record carries the folder's name).
;
; EXC_BUILD: R8 = the FAT32 device handle with the exchange folder as its current directory,
;   R9 = the extent map buffer (the engine's: word 0 the count, then 4 words an extent; extents
;   already there - the firmware's disk and floppy - stay, the files' go behind them and
;   EXC_BASECL = their clusters = the files' first cluster),
;   R10 = its size in words, R11:R12 = "now" lo/hi (the volume's dates). Returns R8 = 0 ok,
;   else a FAT32 error; the results in EXC_N (entries), EXC_NFILES, EXC_NDIRS, EXC_SPC,
;   EXC_TOTAL (allocation blocks), EXC_ALBLST (the first allocation block's sector),
;   EXC_CATBLKS, EXC_NN (catalog nodes), EXC_VSECTS lo/hi (the volume's sectors). Files
;   beyond EXC_MAX entries or the map's capacity are left out (EXC_DROPPED counts them).
; EXC_SECTOR: R8:R9 = a sector of the volume lo/hi (0 = the first boot block),
;   R10 = a 256-word buffer; fills it (zeros where nothing is defined). The sectors of
;   the files are the engine's (EXC_SECTOR gives zeros there).
; Registers R8..R12 clobbered by both (the firmware's callers save what they need).
; ----------------------------------------------------------------------------

EXC_ESZ         .EQU    24                      ; words an entry
EXC_KFILE       .EQU    0
EXC_KDIR        .EQU    1
EXC_KTHR        .EQU    2
EXC_IDXPER      .EQU    11                      ; index records a node (14 + 2 + 11 x 44 <= 512)

; ---------------------------------------------------------------- the build
EXC_BUILD       INCRB
                MOVE    R8, R0                  ; R0: device
                MOVE    EXC_DEV, R1
                MOVE    R8, @R1
                MOVE    EXC_MAP, R1
                MOVE    R9, @R1++
                MOVE    R10, @R1
                MOVE    EXC_NOW, R1
                MOVE    R11, @R1++
                MOVE    R12, @R1
                ; the map may hold extents already (the firmware: the disk's and the floppy's
                ; in unit 0's map; the files go behind them): the caller says how many in
                ; EXC_MAPN - the map is NOT read back (the IDE board's window is write-only
                ; for QNICE: a read gave 0 on the board, 2026-12-23); the count word is written
                ; from EXC_MAPN after every file, and the files' first block is relative
                MOVE    EXC_MAPN, R1
                MOVE    @R1, @R9
                MOVE    EXC_N, R1               ; counters
                MOVE    0, @R1
                MOVE    EXC_NFILES, R1
                MOVE    0, @R1
                MOVE    EXC_NDIRS, R1
                MOVE    0, @R1
                MOVE    EXC_DROPPED, R1
                MOVE    0, @R1
                MOVE    EXC_NEXTBLK, R1
                MOVE    0, @R1
                MOVE    EXC_NEXTCNID, R1        ; files get their cnids behind the folders:
                MOVE    0, @R1                  ; assigned in the second pass (EXC_FIXCNID)
                ; the cluster size: EXC_SPC = sectors per cluster, EXC_SHIFT = log2 of it
                MOVE    R0, R1
                ADD     FAT32$DEV_SECT_PER_CLUS, R1
                MOVE    @R1, R2
                MOVE    EXC_SPC, R1
                MOVE    R2, @R1
                XOR     R3, R3
_EXB_SH         CMP     1, R2
                RBRA    _EXB_SH1, Z
                SHR     1, R2
                ADD     1, R3
                RBRA    _EXB_SH, 1
_EXB_SH1        MOVE    EXC_SHIFT, R1
                MOVE    R3, @R1
                ; remember the folder's cluster (the device's current directory)
                MOVE    R0, R1
                ADD     FAT32$DEV_AD_1STCLUS_LO, R1
                MOVE    EXC_DIRCL, R2
                MOVE    @R1++, @R2++
                MOVE    @R1, @R2
                ; entries 0 and 1: the root's record (parent 1) and thread (parent 2)
                MOVE    EXC_TAB, R1
                MOVE    1, @R1                  ; parent 1
                ADD     1, R1
                MOVE    EXC_KDIR, @R1++
                MOVE    2, @R1++                ; cnid 2
                MOVE    0, @R1++                ; size
                MOVE    0, @R1++
                MOVE    EXC_NOW, R2
                MOVE    @R2++, @R1++            ; the dates = now
                MOVE    @R2, @R1++
                MOVE    0, @R1++                ; the valence: counted below
                MOVE    EXC_VOLNAME, R2
                RSUB    _EXB_NAMECPY, 1         ; 16 words
                MOVE    EXC_TAB, R1
                ADD     EXC_ESZ, R1
                MOVE    2, @R1++                ; parent 2 (its own cnid)
                MOVE    EXC_KTHR, @R1++
                MOVE    2, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    1, @R1++                ; the thread's parent field: 1
                MOVE    EXC_VOLNAME, R2
                RSUB    _EXB_NAMECPY, 1
                MOVE    EXC_N, R1
                MOVE    2, @R1
                ; pass 1: the root folder - files and folders (folders get an entry pair
                ; now, their files in pass 2)
                MOVE    EXC_DH, R9
                MOVE    R0, R8
                RSUB    FAT32$DIR_OPEN, 1
                CMP     0, R9
                RBRA    _EXB_ERR, !Z
                MOVE    2, R4                   ; R4: the parent cnid
                MOVE    1, R5                   ; R5: pass 1 (folders taken)
                RSUB    _EXB_WALK, 1
                CMP     0, R8
                RBRA    _EXB_ERR, !Z
                ; pass 2: each folder's files; the folders' cnids are 16.., the files'
                ; come behind them (EXC_NEXTCNID = 16 + folders)
                MOVE    EXC_NDIRS, R1
                MOVE    @R1, R6
                ADD     16, R6
                MOVE    EXC_NEXTCNID, R1
                MOVE    R6, @R1
                RSUB    _EXB_FIXCNID, 1         ; the root's files, numbered now
                XOR     R6, R6                  ; R6: folder index
_EXB_P2         MOVE    EXC_NDIRS, R1
                CMP     @R1, R6
                RBRA    _EXB_P2END, !N          ; R6 >= folders: done (R6 - folders >= 0)
                RSUB    _EXB_DIRENT, 1          ; R1 = the folder's entry (kind 1, cnid 16 + R6)
                MOVE    R1, R7
                MOVE    EXC_DIRCLS, R2          ; its cluster, saved at pass 1
                MOVE    R6, R3
                SHL     1, R3
                ADD     R3, R2
                MOVE    R0, R1
                ADD     FAT32$DEV_AD_1STCLUS_LO, R1
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1
                MOVE    EXC_DH, R9
                MOVE    R0, R8
                RSUB    FAT32$DIR_OPEN, 1
                CMP     0, R9
                RBRA    _EXB_ERR, !Z
                MOVE    R7, R1
                ADD     2, R1
                MOVE    @R1, R4                 ; the parent cnid = the folder's
                XOR     R5, R5                  ; pass 2: files only
                RSUB    _EXB_WALK, 1
                CMP     0, R8
                RBRA    _EXB_ERR, !Z
                RSUB    _EXB_FIXCNID, 1
                ADD     1, R6
                RBRA    _EXB_P2, 1
_EXB_P2END      MOVE    R0, R1                  ; the device's directory as it was
                ADD     FAT32$DEV_AD_1STCLUS_LO, R1
                MOVE    EXC_DIRCL, R2
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1
                RSUB    _EXB_SORT, 1
                RSUB    _EXB_LAYOUT, 1
                XOR     R8, R8
                DECRB
                RET
_EXB_ERR        MOVE    R9, R8
                DECRB
                RET

; the 16 name words at R2 to R1 (advanced)
_EXB_NAMECPY    MOVE    16, R3
_EXN_L          MOVE    @R2++, @R1++
                SUB     1, R3
                RBRA    _EXN_L, !Z
                RET

; _EXB_DIRENT: R1 = the entry of the folder with index R6 (kind 1, cnid 16 + R6)
_EXB_DIRENT     MOVE    EXC_TAB, R1
                MOVE    R6, R2
                ADD     16, R2
_EXD_L          MOVE    R1, R3
                ADD     1, R3
                CMP     EXC_KDIR, @R3
                RBRA    _EXD_N, !Z
                ADD     1, R3
                CMP     R2, @R3
                RBRA    _EXD_N, !Z
                RET
_EXD_N          ADD     EXC_ESZ, R1
                RBRA    _EXD_L, 1

; _EXB_FIXCNID: the file entries without a cnid yet (cnid 0) get EXC_NEXTCNID..
_EXB_FIXCNID    MOVE    EXC_TAB, R1
                MOVE    EXC_N, R2
                MOVE    @R2, R2
_EXF_L          CMP     0, R2
                RBRA    _EXF_RET, Z
                MOVE    R1, R3
                ADD     1, R3
                CMP     EXC_KFILE, @R3
                RBRA    _EXF_N, !Z
                ADD     1, R3
                CMP     0, @R3
                RBRA    _EXF_N, !Z
                MOVE    EXC_NEXTCNID, R7
                MOVE    @R7, @R3
                ADD     1, @R7
_EXF_N          ADD     EXC_ESZ, R1
                SUB     1, R2
                RBRA    _EXF_L, 1
_EXF_RET        RET

; _EXB_WALK: the open directory EXC_DH -> entries with parent R4; R5 = 1 takes folders
; (an entry pair each, their cluster into EXC_DIRCLS) and counts the root's valence,
; R5 = 0 takes files only (counting the folder's valence in entry R7). R8 = 0 ok / error.
; Uses R8..R12 and the caller's R1..R3 (R0, R4..R7 kept).
_EXB_WALK       MOVE    R0, @--SP
                MOVE    R4, @--SP
                MOVE    R5, @--SP
                MOVE    R6, @--SP
                MOVE    R7, @--SP
_EXW_L          MOVE    EXC_DH, R8
                MOVE    EXC_DE, R9
                MOVE    FAT32$FA_DEFAULT, R10
                RSUB    FAT32$DIR_LIST, 1
                CMP     0, R11
                RBRA    _EXW_ERR, !Z
                CMP     0, R10
                RBRA    _EXW_END, Z
                MOVE    EXC_DE, R1
                ADD     FAT32$DE_ATTRIB, R1
                MOVE    @R1, R2
                AND     FAT32$FA_DIR, R2
                RBRA    _EXW_FILE, Z
                CMP     0, R5                   ; a folder in pass 2: skipped
                RBRA    _EXW_L, Z
                MOVE    EXC_DE, R1              ; "." and "..": skipped
                ADD     FAT32$DE_NAME, R1
                CMP     0x002E, @R1++
                RBRA    _EXW_DIR, !Z
                CMP     0, @R1
                RBRA    _EXW_L, Z
                CMP     0x002E, @R1++
                RBRA    _EXW_DIR, !Z
                CMP     0, @R1
                RBRA    _EXW_L, Z
_EXW_DIR
                MOVE    EXC_NDIRS, R1
                CMP     EXC_MAXDIRS, @R1
                RBRA    _EXW_DROP, !N           ; the folders are full (count - max >= 0)
                MOVE    EXC_N, R1               ; two entries needed: n + 2 <= EXC_MAX
                MOVE    @R1, R2
                ADD     1, R2
                CMP     EXC_MAX, R2
                RBRA    _EXW_DROP, !N           ; n + 1 - MAX >= 0: no room
                ; the folder's entry: kind 1, cnid 16 + index, parent R4, the valence
                ; counted in pass 2, the name; its thread entry behind it
                MOVE    EXC_NDIRS, R1
                MOVE    @R1, R6
                ADD     1, @R1
                MOVE    EXC_DIRCLS, R2          ; the cluster for pass 2
                MOVE    R6, R3
                SHL     1, R3
                ADD     R3, R2
                MOVE    EXC_DE, R1
                ADD     FAT32$DE_CLUS_LO, R1
                MOVE    @R1++, @R2++
                MOVE    @R1, @R2
                RSUB    _EXW_NEWENT, 1          ; R1 = a fresh entry
                MOVE    R1, R7
                MOVE    R4, @R1++               ; parent
                MOVE    EXC_KDIR, @R1++
                MOVE    R6, R2
                ADD     16, R2
                MOVE    R2, @R1++               ; cnid
                MOVE    0, @R1++
                MOVE    0, @R1++
                RSUB    _EXW_MTIME, 1           ; the DE's date and time -> R9:R8
                MOVE    R8, @R1++
                MOVE    R9, @R1++
                MOVE    0, @R1++                ; the valence: pass 2
                RSUB    _EXW_NAME, 1            ; the name words at R1
                RSUB    _EXW_NEWENT, 1          ; the thread
                MOVE    R2, @R1++               ; parent = its own cnid
                MOVE    EXC_KTHR, @R1++
                MOVE    R2, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    R4, @R1++               ; the folder's parent
                MOVE    R7, R2
                ADD     8, R2
                RSUB    _EXB_NAMECPY, 1
                MOVE    EXC_TAB, R1             ; the root's valence (entry 0, word 7)
                ADD     7, R1
                ADD     1, @R1
                RBRA    _EXW_L, 1
_EXW_FILE       MOVE    EXC_N, R1               ; one entry: n + 1 <= EXC_MAX
                MOVE    @R1, R2
                CMP     EXC_MAX, R2
                RBRA    _EXW_DROP, !N           ; n - MAX >= 0: no room
                RSUB    _EXW_NEWENT, 1
                MOVE    R1, R7
                MOVE    R4, @R1++               ; parent
                MOVE    EXC_KFILE, @R1++
                MOVE    0, @R1++                ; cnid: numbered after the pass
                MOVE    EXC_DE, R2
                ADD     FAT32$DE_SIZE_LO, R2
                MOVE    @R2++, @R1++            ; size
                MOVE    @R2, @R1++
                RSUB    _EXW_MTIME, 1
                MOVE    R8, @R1++
                MOVE    R9, @R1++
                MOVE    EXC_NEXTBLK, R2
                MOVE    @R2, @R1++              ; the first block: the next free one
                RSUB    _EXW_NAME, 1
                RSUB    _EXW_MAP, 1             ; the file's extents into the map; R8 = blocks
                CMP     0, R9                   ; (R9 = 1: no room - the entry is taken back)
                RBRA    _EXW_NOMAP, !Z
                MOVE    EXC_NEXTBLK, R2
                ADD     R8, @R2
                MOVE    EXC_NFILES, R2
                ADD     1, @R2
                CMP     2, R4                   ; the valence of its folder
                RBRA    _EXW_FV, !Z
                MOVE    EXC_TAB, R1
                ADD     7, R1
                ADD     1, @R1
                RBRA    _EXW_L, 1
_EXW_FV         MOVE    @SP, R1                 ; the folder's entry (the caller's R7)
                ADD     7, R1
                ADD     1, @R1
                RBRA    _EXW_L, 1
_EXW_NOMAP      MOVE    EXC_N, R1
                SUB     1, @R1
_EXW_DROP       MOVE    EXC_DROPPED, R1
                ADD     1, @R1
                RBRA    _EXW_L, 1
_EXW_END        XOR     R8, R8
                RBRA    _EXW_RET, 1
_EXW_ERR        MOVE    R11, R8
_EXW_RET        MOVE    @SP++, R7
                MOVE    @SP++, R6
                MOVE    @SP++, R5
                MOVE    @SP++, R4
                MOVE    @SP++, R0
                RET

; _EXW_NEWENT: R1 = the next free entry, EXC_N counted up
_EXW_NEWENT     MOVE    EXC_N, R1
                MOVE    @R1, R8
                ADD     1, @R1
                MOVE    EXC_ESZ, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_TAB, R1
                ADD     R10, R1
                RET

; _EXW_NAME: the DE's name (one character a word, zero-terminated) as the 16 name words
; at R1 (advanced by 16): at most 31 characters, ':' -> '-', above 0x7F -> '_'
_EXW_NAME       MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    R1, @--SP
                MOVE    16, R2
_EXNM_Z         MOVE    0, @R1++                ; zeros first
                SUB     1, R2
                RBRA    _EXNM_Z, !Z
                MOVE    @SP, R1
                MOVE    EXC_DE, R2
                ADD     FAT32$DE_NAME, R2
                XOR     R3, R3                  ; R3: the length
_EXNM_L         CMP     31, R3
                RBRA    _EXNM_E, Z
                MOVE    @R2++, R8
                CMP     0, R8
                RBRA    _EXNM_E, Z
                CMP     0x003A, R8              ; ':'
                RBRA    _EXNM_1, !Z
                MOVE    0x002D, R8
_EXNM_1         AND     0x00FF, R8
                CMP     R8, 0x007F
                RBRA    _EXNM_2, !N             ; 0x7F - R8 >= 0: ASCII
                MOVE    0x005F, R8
_EXNM_2         ADD     1, R3                   ; byte R3 of the Pascal string (byte 0 = length)
                MOVE    R3, R9
                SHR     1, R9
                AND     0x00FF, R9
                ADD     R1, R9                  ; R9: the word
                MOVE    R3, R10
                AND     1, R10
                RBRA    _EXNM_HI, Z             ; an even byte: the high half
                OR      R8, @R9                 ; an odd byte: the low half
                RBRA    _EXNM_L, 1
_EXNM_HI        AND     0xFFFD, SR
                SHL     8, R8
                OR      R8, @R9
                RBRA    _EXNM_L, 1
_EXNM_E         AND     0xFFFD, SR
                SHL     8, R3
                OR      R3, @R1                 ; the length in the first high byte
                MOVE    @SP++, R1
                ADD     16, R1
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                RET

; _EXW_MTIME: the DE's year/month/day/hour/minute/second -> R9:R8 = seconds since
; 1904-01-01 (local time, as the FAT keeps it)
_EXW_MTIME      MOVE    R1, @--SP
                MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    EXC_DE, R1
                ADD     FAT32$DE_YEAR, R1
                MOVE    @R1++, R2               ; R2: year
                MOVE    @R1++, R3               ; R3: month
                MOVE    @R1++, R10              ; R10: day
                MOVE    R1, @--SP               ; (the hour's address)
                ; days = (y - 1904) * 365 + leaps + mdays[m] + (leap(y) and m > 2) + d - 1
                MOVE    R2, R8
                SUB     1904, R8
                RBRA    _EXM_Y, !N
                XOR     R8, R8                  ; before 1904: day 0
_EXM_Y          MOVE    R8, R12                 ; R12: y - 1904 (R11 is the multiply's high word)
                MOVE    365, R9
                SYSCALL(mulu, 1)                ; R10 = days of the whole years (< 65536)
                MOVE    R12, R8
                ADD     3, R8                   ; (y - 1904 + 3) / 4 = leap years 1904.. before y
                SHR     2, R8
                AND     0x3FFF, R8
                ADD     R10, R8
                MOVE    R8, R12                 ; R12: days so far
                MOVE    EXC_MDAYS, R8
                ADD     R3, R8
                SUB     1, R8
                CMP     1, R3
                RBRA    _EXM_M1, !N             ; month >= 1
                MOVE    EXC_MDAYS, R8
_EXM_M1         CMP     R3, 12
                RBRA    _EXM_M2, !N             ; 12 - m >= 0: a valid month
                MOVE    EXC_MDAYS, R8
_EXM_M2         ADD     @R8, R12
                MOVE    R2, R8                  ; leap year and month > 2: one more
                AND     3, R8
                RBRA    _EXM_NL, !Z
                CMP     R3, 2
                RBRA    _EXM_NL, !N             ; 2 - m >= 0: January or February
                ADD     1, R12
_EXM_NL         MOVE    @SP++, R1
                MOVE    R10, R8                 ; (the day, from above - R10 was clobbered by mulu)
                MOVE    EXC_DE, R8
                ADD     FAT32$DE_DAY, R8
                MOVE    @R8, R8
                ADD     R8, R12
                SUB     1, R12                  ; R12: days
                ; seconds = days * 86400 + h * 3600 + min * 60 + s; 86400 = 0x15180
                MOVE    R12, R8
                MOVE    0x5180, R9
                SYSCALL(mulu, 1)                ; R11:R10 = days * 0x5180
                ADD     R12, R11                ; + days * 0x10000
                MOVE    R10, R2
                MOVE    R11, R3                 ; R3:R2: seconds so far
                MOVE    @R1++, R8               ; hour
                MOVE    3600, R9
                SYSCALL(mulu, 1)
                ADD     R10, R2
                ADDC    R11, R3
                MOVE    @R1++, R8               ; minute
                MOVE    60, R9
                SYSCALL(mulu, 1)
                ADD     R10, R2
                ADDC    R11, R3
                MOVE    @R1, R8                 ; second
                ADD     R8, R2
                ADDC    0, R3
                MOVE    R2, R8
                MOVE    R3, R9
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                MOVE    @SP++, R1
                RET

; _EXW_MAP: the DE's file (size, start cluster) mapped behind the engine map's extents;
; R8 = its clusters (= allocation blocks), R9 = 0 ok, 1 no room (the map unchanged)
_EXW_MAP        MOVE    R1, @--SP
                MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    EXC_FDH, R8             ; a scratch file handle: device, size, start
                MOVE    EXC_DEV, R1
                MOVE    @R1, @R8
                MOVE    R8, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    EXC_DE, R2
                ADD     FAT32$DE_SIZE_LO, R2
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1
                MOVE    R8, R1
                ADD     FAT32$FDH_START_CLUS_LO, R1
                MOVE    EXC_DE, R2
                ADD     FAT32$DE_CLUS_LO, R2
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1
                MOVE    EXC_MAPTMP, R9
                MOVE    EXC_MAPTMPW, R10
                RSUB    FAT32$FILE_MAP, 1
                CMP     0, R9
                RBRA    _EXMP_NO, !Z            ; too fragmented or an error: left out
                MOVE    EXC_MAP, R1             ; room behind the map's extents?
                MOVE    @R1++, R2               ; R2: the map
                MOVE    @R1, R3                 ; R3: its words
                MOVE    EXC_MAPN, R8
                MOVE    @R8, R8                 ; R8: extents so far (never read from the map)
                ADD     R10, R8
                AND     0xFFFD, SR
                SHL     2, R8
                ADD     1, R8                   ; words needed
                CMP     R8, R3
                RBRA    _EXMP_NO, N             ; R3 - R8 < 0: no room
                ; append: the temp map's extents (4 words each) behind the map's, the count up,
                ; and the clusters summed (R12:R11)
                MOVE    EXC_MAPN, R8
                MOVE    @R8, R8
                AND     0xFFFD, SR
                SHL     2, R8
                ADD     1, R8
                ADD     R8, R2                  ; R2: the first free map word
                MOVE    EXC_MAPTMP, R1
                ADD     1, R1
                XOR     R11, R11                ; R11: the clusters (16 bits suffice: <= 65535 blocks)
                MOVE    R10, R3                 ; R3: extents to copy
_EXMP_C         CMP     0, R3
                RBRA    _EXMP_D, Z
                MOVE    @R1++, @R2++
                MOVE    @R1++, @R2++
                MOVE    @R1, R8
                ADD     R8, R11
                MOVE    @R1++, @R2++
                MOVE    @R1++, @R2++
                SUB     1, R3
                RBRA    _EXMP_C, 1
_EXMP_D         MOVE    EXC_MAPN, R1
                ADD     R10, @R1                ; the count, in RAM and in the map's word 0
                MOVE    EXC_MAP, R2
                MOVE    @R2, R2
                MOVE    @R1, @R2
                MOVE    R11, R8
                XOR     R9, R9
                RBRA    _EXMP_RET, 1
_EXMP_NO        MOVE    1, R9
_EXMP_RET       MOVE    @SP++, R3
                MOVE    @SP++, R2
                MOVE    @SP++, R1
                RET

; ---------------------------------------------------------------- the sort
; EXC_ORD[0..n-1] = the entry numbers in the HFS catalog order: insertion sort with
; _EXC_CMP (R8 = entry a, R9 = entry b -> R8 = 1 when a sorts after b, else 0)
_EXB_SORT       MOVE    EXC_N, R1
                MOVE    @R1, R1                 ; R1: n
                MOVE    EXC_ORD, R2
                XOR     R3, R3
_EXS_I          CMP     R1, R3                  ; R3 < n?
                RBRA    _EXS_RET, !N            ; (R3 - n >= 0: done)
                ; insert entry R3: slide the larger ones up
                MOVE    R3, R4                  ; R4: the slot
_EXS_J          CMP     0, R4
                RBRA    _EXS_PUT, Z
                MOVE    R2, R5
                ADD     R4, R5
                SUB     1, R5
                MOVE    @R5, R9                 ; ORD[j - 1]
                MOVE    R3, R8                  ; the new entry
                MOVE    R9, @--SP
                RSUB    _EXC_CMP, 1             ; R8 = 1: new > ORD[j-1]: stays here
                MOVE    @SP++, R9
                CMP     1, R8
                RBRA    _EXS_PUT, Z
                MOVE    R2, R5
                ADD     R4, R5
                MOVE    R9, @R5                 ; ORD[j] = ORD[j - 1]
                SUB     1, R4
                RBRA    _EXS_J, 1
_EXS_PUT        MOVE    R2, R5
                ADD     R4, R5
                MOVE    R3, @R5
                ADD     1, R3
                RBRA    _EXS_I, 1
_EXS_RET        RET

; _EXC_CMP: R8 = entry number a, R9 = entry number b -> R8 = 1 if a's key sorts after
; b's (parent id first, then the key name in the HFS order, a shorter prefix first),
; else 0. Keeps R0..R7 (INCRB).
_EXC_CMP        INCRB
                MOVE    EXC_ESZ, R10
                MOVE    R9, @--SP
                MOVE    R10, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_TAB, R0
                ADD     R10, R0                 ; R0: entry a
                MOVE    @SP++, R8
                MOVE    EXC_ESZ, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_TAB, R1
                ADD     R10, R1                 ; R1: entry b
                MOVE    @R0, R2
                MOVE    @R1, R3
                CMP     R3, R2                  ; parents: a's - b's
                RBRA    _EXCC_N, Z
                RBRA    _EXCC_AFTER, !N         ; a's parent > b's (R2 - R3 > 0 ... !N and not Z)
                RBRA    _EXCC_BEFORE, 1
_EXCC_N         RSUB    _EXC_KLEN, 1            ; the key name lengths (0 for a thread)
                MOVE    R0, R8
                RSUB    _EXC_KLEN, 1
                MOVE    R8, R2                  ; R2: len a
                MOVE    R1, R8
                RSUB    _EXC_KLEN, 1
                MOVE    R8, R3                  ; R3: len b
                MOVE    1, R4                   ; R4: byte index (1 = the first character)
_EXCC_L         CMP     R4, R2                  ; a exhausted? (R2 - R4 < 0 ... R4 > len a)
                RBRA    _EXCC_AEND, N
                CMP     R4, R3
                RBRA    _EXCC_AFTER, N          ; b exhausted, a not: a after
                MOVE    R0, R8
                MOVE    R4, R9
                RSUB    _EXC_NBYTE, 1           ; R8 = byte R4 of a's name
                MOVE    EXC_ORDER, R5
                ADD     R8, R5
                MOVE    @R5, R5                 ; its weight
                MOVE    R1, R8
                MOVE    R4, R9
                RSUB    _EXC_NBYTE, 1
                MOVE    EXC_ORDER, R6
                ADD     R8, R6
                MOVE    @R6, R6
                CMP     R6, R5
                RBRA    _EXCC_EQ, Z
                RBRA    _EXCC_AFTER, !N         ; a's weight > b's
                RBRA    _EXCC_BEFORE, 1
_EXCC_EQ        ADD     1, R4
                RBRA    _EXCC_L, 1
_EXCC_AEND      CMP     R4, R3                  ; a exhausted: after only if b is not longer... a is a prefix: before (or equal)
                RBRA    _EXCC_BEFORE, 1
_EXCC_AFTER     MOVE    1, R8
                DECRB
                RET
_EXCC_BEFORE    XOR     R8, R8
                DECRB
                RET

; _EXC_KLEN: R8 = entry address -> R8 = its KEY name length (0 for a thread)
_EXC_KLEN       MOVE    R8, R9
                ADD     1, R9
                CMP     EXC_KTHR, @R9
                RBRA    _EXK_T, Z
                ADD     7, R9
                MOVE    @R9, R8
                SHR     8, R8
                AND     0x00FF, R8
                RET
_EXK_T          XOR     R8, R8
                RET

; _EXC_NBYTE: R8 = entry address, R9 = byte index into the Pascal name (0 = length)
; -> R8 = the byte
_EXC_NBYTE      ADD     8, R8
                MOVE    R9, R10
                SHR     1, R10
                AND     0x00FF, R10
                ADD     R10, R8
                MOVE    @R8, R8
                MOVE    R9, R10
                AND     1, R10
                RBRA    _EXNB_LO, !Z
                SHR     8, R8
_EXNB_LO        AND     0x00FF, R8
                RET

; ---------------------------------------------------------------- the layout
; EXC_NLEAF, EXC_LVL1..3 (nodes a level above the leaves, 0 = none), EXC_DEPTH,
; EXC_NN (nodes with the header), EXC_CATBLKS, EXC_TOTAL, EXC_ALBLST, EXC_VSECTS
_EXB_LAYOUT     RSUB    _EXC_LEAVES, 1          ; R8 = the leaf count
                MOVE    EXC_NLEAF, R1
                MOVE    R8, @R1
                MOVE    R8, R2                  ; R2: nodes on the level below
                MOVE    1, R3                   ; R3: depth
                MOVE    EXC_LVL, R4             ; R4: the level table (3 words)
                MOVE    0, @R4
                ADD     1, R4
                MOVE    0, @R4
                ADD     1, R4
                MOVE    0, @R4
                MOVE    EXC_LVL, R4
                MOVE    R8, R5                  ; R5: nodes so far (without the header)
_EXL_L          CMP     1, R2
                RBRA    _EXL_DONE, Z            ; one node on the top level: the root
                CMP     0, R2
                RBRA    _EXL_DONE, Z            ; (no records at all)
                MOVE    R2, R8                  ; ceil(R2 / 11)
                ADD     EXC_IDXPER, R8
                SUB     1, R8
                MOVE    EXC_IDXPER, R9
                SYSCALL(divu, 1)                ; R10 = quotient
                MOVE    R10, @R4++
                MOVE    R10, R2
                ADD     R10, R5
                ADD     1, R3
                RBRA    _EXL_L, 1
_EXL_DONE       MOVE    EXC_DEPTH, R1
                MOVE    R3, @R1
                CMP     0, R5
                RBRA    _EXL_D1, !Z
                MOVE    0, @R1                  ; no leaves: depth 0
_EXL_D1         MOVE    EXC_NN, R1
                ADD     1, R5
                MOVE    R5, @R1                 ; R5: nodes with the header
                ; catalog blocks = ceil(nodes * 512 / (spc * 512)) = ceil(nodes / spc)
                MOVE    EXC_SPC, R1
                MOVE    @R1, R6
                MOVE    R5, R8
                ADD     R6, R8
                SUB     1, R8
                MOVE    R6, R9
                SYSCALL(divu, 1)
                MOVE    EXC_CATBLKS, R1
                MOVE    R10, @R1
                ; total = 1 (the extents tree) + catalog + the files' blocks
                MOVE    EXC_NEXTBLK, R2
                MOVE    @R2, R2
                ADD     R10, R2
                ADD     1, R2
                MOVE    EXC_TOTAL, R1
                MOVE    R2, @R1
                ; the bitmap: ceil(total / 4096) sectors from sector 3
                MOVE    R2, R8
                ADD     4095, R8
                SHR     12, R8
                AND     0x000F, R8
                ADD     3, R8
                MOVE    EXC_ALBLST, R1
                MOVE    R8, @R1
                ; the volume's sectors = alblst + total * spc + 2
                MOVE    R2, R9
                MOVE    R6, R8
                SYSCALL(mulu, 1)                ; R11:R10
                MOVE    EXC_ALBLST, R1
                ADD     @R1, R10
                ADDC    0, R11
                ADD     2, R10
                ADDC    0, R11
                MOVE    EXC_VSECTS, R1
                MOVE    R10, @R1++
                MOVE    R11, @R1
                RET

; _EXC_RECSIZE: R8 = entry number -> R8 = its record's bytes in a leaf (key + data),
; R9 = the key's bytes (1 + keyLength, always even). Keeps R0..R7.
_EXC_RECSIZE    INCRB
                MOVE    EXC_ESZ, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_TAB, R0
                ADD     R10, R0
                MOVE    R0, R8
                RSUB    _EXC_KLEN, 1            ; R8: the key name length
                ADD     7, R8                   ; 1 + 6 + n; + 1 pad when 6 + n is even
                MOVE    R8, R1
                AND     1, R1
                RBRA    _EXR_1, Z
                ADD     1, R8
_EXR_1          MOVE    R8, R9
                MOVE    R0, R1
                ADD     1, R1
                MOVE    @R1, R1
                CMP     EXC_KFILE, R1
                RBRA    _EXR_F, Z
                CMP     EXC_KDIR, R1
                RBRA    _EXR_D, Z
                ADD     46, R8
                DECRB
                RET
_EXR_F          ADD     102, R8
                DECRB
                RET
_EXR_D          ADD     70, R8
                DECRB
                RET

; _EXC_LEAVES: R8 = the number of leaf nodes the sorted records take (the packing of
; _EXC_LEAFRANGE)
_EXC_LEAVES     INCRB
                MOVE    EXC_N, R0
                MOVE    @R0, R0                 ; R0: n
                XOR     R1, R1                  ; R1: record index
                XOR     R2, R2                  ; R2: leaves
                MOVE    16, R3                  ; R3: bytes used in the current node (14 + 2)
_EXLV_L         CMP     R0, R1
                RBRA    _EXLV_E, !N             ; R1 >= n
                MOVE    EXC_ORD, R8
                ADD     R1, R8
                MOVE    @R8, R8
                RSUB    _EXC_RECSIZE, 1
                ADD     2, R8                   ; + its offset word
                MOVE    R3, R4
                ADD     R8, R4
                CMP     R4, 512
                RBRA    _EXLV_FITS, !N          ; 512 - R4 >= 0: it fits
                ADD     1, R2                   ; the node is full: the next one
                MOVE    16, R3
_EXLV_FITS      ADD     R8, R3
                ADD     1, R1
                RBRA    _EXLV_L, 1
_EXLV_E         CMP     16, R3
                RBRA    _EXLV_R, Z              ; the last node empty (n = 0)
                ADD     1, R2
_EXLV_R         MOVE    R2, R8
                DECRB
                RET

; _EXC_LEAFRANGE: R8 = leaf number (1..L) -> R8 = its first record index, R9 = its record
; count (the same packing as _EXC_LEAVES). Keeps R0..R7.
_EXC_LEAFRANGE  INCRB
                MOVE    R8, R5                  ; R5: the wanted leaf
                MOVE    EXC_N, R0
                MOVE    @R0, R0
                XOR     R1, R1                  ; R1: record index
                MOVE    1, R2                   ; R2: the current leaf
                MOVE    16, R3
                XOR     R6, R6                  ; R6: the current leaf's first record
_EXLR_L         CMP     R0, R1
                RBRA    _EXLR_E, !N
                MOVE    EXC_ORD, R8
                ADD     R1, R8
                MOVE    @R8, R8
                RSUB    _EXC_RECSIZE, 1
                ADD     2, R8
                MOVE    R3, R4
                ADD     R8, R4
                CMP     R4, 512
                RBRA    _EXLR_FITS, !N
                CMP     R5, R2                  ; the full node is the wanted one?
                RBRA    _EXLR_FOUND, Z
                ADD     1, R2
                MOVE    16, R3
                MOVE    R1, R6
_EXLR_FITS      ADD     R8, R3
                ADD     1, R1
                RBRA    _EXLR_L, 1
_EXLR_E         CMP     R5, R2                  ; the last node
                RBRA    _EXLR_FOUND, Z
                XOR     R8, R8                  ; no such leaf
                XOR     R9, R9
                DECRB
                RET
_EXLR_FOUND     MOVE    R6, R8
                MOVE    R1, R9
                SUB     R6, R9
                DECRB
                RET

; ---------------------------------------------------------------- the sectors
; the byte writer: EXC_BUF = the buffer, EXC_BO = the next byte offset (the buffer holds
; zeros, bytes are OR-ed in)
_EXC_PB         MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    EXC_BO, R9
                MOVE    @R9, R10                ; R10: the byte offset
                ADD     1, @R9
                MOVE    R10, R9
                SHR     1, R9
                AND     0x7FFF, R9
                MOVE    EXC_BUF, R11
                ADD     @R11, R9                ; R9: the word
                AND     1, R10
                RBRA    _EXPB_LO, !Z
                AND     0xFFFD, SR
                SHL     8, R8
                OR      R8, @R9
                SHR     8, R8
                AND     0x00FF, R8
                RBRA    _EXPB_R, 1
_EXPB_LO        AND     0x00FF, R8
                OR      R8, @R9
_EXPB_R         MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                RET
_EXC_PW         MOVE    R8, @--SP               ; R8 = word, high byte first
                SHR     8, R8
                AND     0x00FF, R8
                RSUB    _EXC_PB, 1
                MOVE    @SP, R8
                AND     0x00FF, R8
                RSUB    _EXC_PB, 1
                MOVE    @SP++, R8
                RET
_EXC_PL         MOVE    R8, @--SP               ; R8 = lo, R9 = hi
                MOVE    R9, R8
                RSUB    _EXC_PW, 1
                MOVE    @SP, R8
                RSUB    _EXC_PW, 1
                MOVE    @SP++, R8
                RET
_EXC_PZ         CMP     0, R8                   ; R8 zero bytes (the buffer holds zeros: skip)
                RBRA    _EXPZ_R, Z
                MOVE    EXC_BO, R9
                ADD     R8, @R9
_EXPZ_R         RET
_EXC_SEEK       MOVE    EXC_BO, R9              ; R8 = the byte offset
                MOVE    R8, @R9
                RET

; EXC_SECTOR (see the header)
EXC_SECTOR      INCRB
                MOVE    R8, R0                  ; R1:R0: the sector
                MOVE    R9, R1
                MOVE    EXC_BUF, R2
                MOVE    R10, @R2
                MOVE    256, R3                 ; zeros first
_EXSC_Z         MOVE    0, @R10++
                SUB     1, R3
                RBRA    _EXSC_Z, !Z
                XOR     R8, R8
                RSUB    _EXC_SEEK, 1
                MOVE    EXC_VSECTS, R2          ; the alternate MDB at vsects - 2
                MOVE    @R2++, R3
                MOVE    @R2, R4
                SUB     2, R3
                SUBC    0, R4
                CMP     R4, R1
                RBRA    _EXSC_NOALT, !Z
                CMP     R3, R0
                RBRA    _EXSC_MDB, Z
_EXSC_NOALT     CMP     0, R1
                RBRA    _EXSC_RET, !Z           ; a high sector: zeros
                CMP     2, R0
                RBRA    _EXSC_MDB, Z
                CMP     3, R0
                RBRA    _EXSC_RET, N            ; 0, 1: zeros
                MOVE    EXC_ALBLST, R2
                CMP     @R2, R0
                RBRA    _EXSC_BM, N             ; 3 .. alblst - 1: the bitmap
                ; an allocation block's sector: block = (s - alblst) >> shift
                SUB     @R2, R0
                MOVE    EXC_SHIFT, R2
                MOVE    @R2, R2
                MOVE    R0, R3
                CMP     0, R2
                RBRA    _EXSC_B1, Z
_EXSC_B0        SHR     1, R3                   ; (C clear: AND 0xFFF9 below each turn)
                AND     0x7FFF, R3
                SUB     1, R2
                RBRA    _EXSC_B0, !Z
_EXSC_B1        MOVE    EXC_SPC, R2             ; R3: the block, R4: the sector within it
                MOVE    @R2, R4
                SUB     1, R4
                AND     R0, R4
                CMP     0, R3
                RBRA    _EXSC_XT, Z             ; block 0: the extents tree
                MOVE    EXC_CATBLKS, R2
                CMP     R3, @R2
                RBRA    _EXSC_RET, N            ; cat - R3 < 0: beyond the catalog, a file's (the engine's)
                SUB     1, R3                   ; catalog block R3, node = R3 * spc + R4
                MOVE    EXC_SPC, R2
                MOVE    @R2, R9
                MOVE    R3, R8
                SYSCALL(mulu, 1)
                ADD     R4, R10
                MOVE    EXC_NN, R2
                CMP     @R2, R10
                RBRA    _EXSC_RET, !N           ; node >= nn: zeros
                MOVE    R10, R8
                RSUB    _EXC_CATNODE, 1
                RBRA    _EXSC_RET, 1
_EXSC_XT        CMP     0, R4
                RBRA    _EXSC_RET, !Z
                RSUB    _EXC_XTHDR, 1
                RBRA    _EXSC_RET, 1
_EXSC_BM        SUB     3, R0                   ; bitmap sector R0: bits for blocks R0 * 4096..
                MOVE    EXC_TOTAL, R2
                MOVE    @R2, R2                 ; R2: used blocks (all of them)
                MOVE    R0, R3
                AND     0xFFFD, SR
                SHL     12, R3                  ; R3: the first block of this sector
                SUB     R3, R2                  ; R2: blocks from here on
                RBRA    _EXSC_RET, N            ; none
                CMP     R2, 4096
                RBRA    _EXSC_BMA, !N           ; 4096 - R2 >= 0: no clamp
                MOVE    4096, R2
_EXSC_BMA       MOVE    R10, R3                 ; (the buffer: R10 was advanced by the clear)
                SUB     256, R3                 ; R3: the buffer
                MOVE    R2, R4
                SHR     4, R4
                AND     0x0FFF, R4              ; R4: whole words of ones
_EXSC_BMW       CMP     0, R4
                RBRA    _EXSC_BMR, Z
                MOVE    0xFFFF, @R3++
                SUB     1, R4
                RBRA    _EXSC_BMW, 1
_EXSC_BMR       AND     15, R2                  ; the remaining bits, from the top
                RBRA    _EXSC_RET, Z
                MOVE    0xFFFF, R4
                MOVE    16, R5
                SUB     R2, R5
_EXSC_BMS       AND     0xFFFD, SR
                SHL     1, R4
                SUB     1, R5
                RBRA    _EXSC_BMS, !Z
                MOVE    R4, @R3
                RBRA    _EXSC_RET, 1
_EXSC_MDB       RSUB    _EXC_MDB, 1
_EXSC_RET       DECRB
                RET

; the master directory block into the buffer
_EXC_MDB        MOVE    0x4244, R8              ; drSigWord
                RSUB    _EXC_PW, 1
                MOVE    EXC_NOW, R2
                MOVE    @R2++, R8
                MOVE    @R2, R9
                RSUB    _EXC_PL, 1              ; drCrDate
                MOVE    EXC_NOW, R2
                MOVE    @R2++, R8
                MOVE    @R2, R9
                RSUB    _EXC_PL, 1              ; drLsMod
                MOVE    0x8100, R8              ; drAtrb: software locked, unmounted cleanly
                RSUB    _EXC_PW, 1
                MOVE    EXC_TAB, R2             ; drNmFls = the root's files = valence - folders
                ADD     7, R2
                MOVE    @R2, R8
                MOVE    EXC_NDIRS, R2
                SUB     @R2, R8
                RSUB    _EXC_PW, 1
                MOVE    3, R8                   ; drVBMSt
                RSUB    _EXC_PW, 1
                MOVE    EXC_TOTAL, R2
                MOVE    @R2, R8                 ; drAllocPtr = used (= total)
                RSUB    _EXC_PW, 1
                MOVE    @R2, R8                 ; drNmAlBlks
                RSUB    _EXC_PW, 1
                RSUB    _EXC_ALBLKSIZ, 1        ; R9:R8 = spc * 512
                RSUB    _EXC_PL, 1              ; drAlBlkSiz
                RSUB    _EXC_ALBLKSIZ, 1
                RSUB    _EXC_PL, 1              ; drClpSiz
                MOVE    EXC_ALBLST, R2
                MOVE    @R2, R8
                RSUB    _EXC_PW, 1              ; drAlBlSt
                MOVE    EXC_NEXTCNID, R2        ; drNxtCNID (the next free cnid)
                MOVE    @R2, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1
                XOR     R8, R8
                RSUB    _EXC_PW, 1              ; drFreeBks 0
                MOVE    EXC_VOLNAME, R2         ; drVN: 28 bytes
                RSUB    _EXC_PNAME28, 1
                XOR     R8, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; drVolBkUp
                RSUB    _EXC_PW, 1              ; drVSeqNum
                RSUB    _EXC_PL, 1              ; drWrCnt
                RSUB    _EXC_ALBLKSIZ, 1
                RSUB    _EXC_PL, 1              ; drXTClpSiz = one block
                RSUB    _EXC_CATBYTES, 1
                RSUB    _EXC_PL, 1              ; drCTClpSiz
                MOVE    EXC_NDIRS, R2
                MOVE    @R2, R8
                RSUB    _EXC_PW, 1              ; drNmRtDirs
                MOVE    EXC_NFILES, R2
                MOVE    @R2, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; drFilCnt
                MOVE    EXC_NDIRS, R2
                MOVE    @R2, R8
                RSUB    _EXC_PL, 1              ; drDirCnt
                MOVE    38, R8                  ; drFndrInfo (32) + drVCSize/VBMCSize/CtlCSize
                RSUB    _EXC_PZ, 1
                RSUB    _EXC_ALBLKSIZ, 1
                RSUB    _EXC_PL, 1              ; drXTFlSize
                XOR     R8, R8
                RSUB    _EXC_PW, 1              ; drXTExtRec: start 0, count 1
                MOVE    1, R8
                RSUB    _EXC_PW, 1
                MOVE    8, R8
                RSUB    _EXC_PZ, 1
                RSUB    _EXC_CATBYTES, 1
                RSUB    _EXC_PL, 1              ; drCTFlSize
                MOVE    1, R8
                RSUB    _EXC_PW, 1              ; drCTExtRec: start 1, count = catalog blocks
                MOVE    EXC_CATBLKS, R2
                MOVE    @R2, R8
                RSUB    _EXC_PW, 1
                RET
_EXC_ALBLKSIZ   MOVE    EXC_SPC, R2             ; R9:R8 = spc * 512
                MOVE    @R2, R8
                MOVE    512, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                MOVE    R11, R9
                RET
_EXC_CATBYTES   MOVE    EXC_CATBLKS, R2         ; R9:R8 = catalog blocks * spc * 512
                MOVE    @R2, R8
                MOVE    EXC_SPC, R2
                MOVE    @R2, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                MOVE    512, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                MOVE    R11, R9
                RET
; _EXC_PNAME28: the Pascal name at R2 (16 words) as 28 bytes (the length byte, the name,
; zeros); _EXC_PNAMEN: the name's bytes only (R8 = how many) from R2
_EXC_PNAME28    MOVE    R3, @--SP
                MOVE    @R2, R8
                SHR     8, R8
                AND     0x00FF, R8
                MOVE    R8, R3                  ; R3: the length
                RSUB    _EXC_PB, 1
                MOVE    R3, R8
                RSUB    _EXC_PNAMEN, 1
                MOVE    27, R8
                SUB     R3, R8
                RSUB    _EXC_PZ, 1
                MOVE    @SP++, R3
                RET
_EXC_PNAMEN     MOVE    R4, @--SP
                MOVE    R5, @--SP
                MOVE    R8, R4                  ; R4: bytes to write, from byte 1 of the string at R2
                MOVE    1, R5
_EXPN_L         CMP     0, R4
                RBRA    _EXPN_R, Z
                MOVE    R5, R9
                SHR     1, R9
                AND     0x00FF, R9
                ADD     R2, R9
                MOVE    @R9, R8
                MOVE    R5, R9
                AND     1, R9
                RBRA    _EXPN_LO, !Z
                SHR     8, R8
_EXPN_LO        AND     0x00FF, R8
                RSUB    _EXC_PB, 1
                ADD     1, R5
                SUB     1, R4
                RBRA    _EXPN_L, 1
_EXPN_R         MOVE    @SP++, R5
                MOVE    @SP++, R4
                RET

; the extents tree's header node (an empty tree)
_EXC_XTHDR      RSUB    _EXC_HDRDESC, 1         ; the node descriptor
                MOVE    10, R8
                RSUB    _EXC_PZ, 1              ; bthDepth 0, bthRoot 0, bthNRecs 0
                MOVE    8, R8
                RSUB    _EXC_PZ, 1              ; bthFNode, bthLNode
                MOVE    512, R8
                RSUB    _EXC_PW, 1              ; bthNodeSize
                MOVE    7, R8
                RSUB    _EXC_PW, 1              ; bthKeyLen
                MOVE    EXC_SPC, R2             ; bthNNodes = the nodes the FILE holds (one block =
                MOVE    @R2, R8                 ; spc nodes), bthFree = all but the header: the ROM
                XOR     R9, R9                  ; refuses a header that counts only the used nodes
                RSUB    _EXC_PL, 1              ; when the block is bigger than a node (2026-12-23)
                MOVE    @R2, R8
                SUB     1, R8
                RSUB    _EXC_PL, 1              ; bthFree
                MOVE    248, R8
                RSUB    _EXC_SEEK, 1
                MOVE    0x8000, R8              ; the map: node 0 used
                RSUB    _EXC_PW, 1
                RSUB    _EXC_HDROFFS, 1
                RET
_EXC_HDRDESC    XOR     R8, R8                  ; ndFLink, ndBLink 0
                XOR     R9, R9
                RSUB    _EXC_PL, 1
                RSUB    _EXC_PL, 1
                MOVE    1, R8                   ; ndType 1 (header)
                RSUB    _EXC_PB, 1
                XOR     R8, R8
                RSUB    _EXC_PB, 1              ; ndNHeight 0
                MOVE    3, R8
                RSUB    _EXC_PW, 1              ; ndNRecs 3
                XOR     R8, R8
                RSUB    _EXC_PW, 1
                RET
_EXC_HDROFFS    MOVE    504, R8
                RSUB    _EXC_SEEK, 1
                MOVE    504, R8
                RSUB    _EXC_PW, 1
                MOVE    248, R8
                RSUB    _EXC_PW, 1
                MOVE    120, R8
                RSUB    _EXC_PW, 1
                MOVE    14, R8
                RSUB    _EXC_PW, 1
                RET

; _EXC_CATNODE: catalog node R8 into the buffer
_EXC_CATNODE    MOVE    R8, R0
                CMP     0, R0
                RBRA    _EXCN_H, Z
                MOVE    EXC_NLEAF, R2
                CMP     R0, @R2
                RBRA    _EXCN_IDX, N            ; L - R0 < 0: an index node
                RBRA    _EXCN_LEAF, 1
                ; -- the header node
_EXCN_H         RSUB    _EXC_HDRDESC, 1
                MOVE    EXC_DEPTH, R2
                MOVE    @R2, R8
                RSUB    _EXC_PW, 1              ; bthDepth
                MOVE    EXC_NN, R2
                MOVE    @R2, R8
                SUB     1, R8                   ; bthRoot = the last node (0 when none)
                XOR     R9, R9
                RSUB    _EXC_PL, 1
                MOVE    EXC_N, R2
                MOVE    @R2, R8
                RSUB    _EXC_PL, 1              ; bthNRecs
                MOVE    EXC_NLEAF, R2
                MOVE    @R2, R8
                CMP     0, R8
                RBRA    _EXCN_H1, Z
                MOVE    1, R8
_EXCN_H1        RSUB    _EXC_PL, 1              ; bthFNode (1, or 0 without leaves)
                MOVE    EXC_NLEAF, R2
                MOVE    @R2, R8
                RSUB    _EXC_PL, 1              ; bthLNode
                MOVE    512, R8
                RSUB    _EXC_PW, 1
                MOVE    37, R8
                RSUB    _EXC_PW, 1              ; bthKeyLen
                MOVE    EXC_CATBLKS, R2         ; bthNNodes = the catalog FILE's nodes (blocks x spc),
                MOVE    @R2, R8                 ; bthFree = those not used (see the extents header)
                MOVE    EXC_SPC, R2
                MOVE    @R2, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                XOR     R9, R9
                MOVE    R10, @--SP
                RSUB    _EXC_PL, 1              ; bthNNodes
                MOVE    @SP++, R8
                MOVE    EXC_NN, R2
                SUB     @R2, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; bthFree
                MOVE    248, R8                 ; the map: bits 0..nn-1 set
                RSUB    _EXC_SEEK, 1
                MOVE    EXC_NN, R2
                MOVE    @R2, R3
                MOVE    R3, R4
                SHR     4, R4
                AND     0x0FFF, R4
_EXCN_M1        CMP     0, R4
                RBRA    _EXCN_M2, Z
                MOVE    0xFFFF, R8
                RSUB    _EXC_PW, 1
                SUB     1, R4
                RBRA    _EXCN_M1, 1
_EXCN_M2        AND     15, R3
                RBRA    _EXCN_M3, Z
                MOVE    0xFFFF, R8
                MOVE    16, R5
                SUB     R3, R5
_EXCN_MS        AND     0xFFFD, SR
                SHL     1, R8
                SUB     1, R5
                RBRA    _EXCN_MS, !Z
                RSUB    _EXC_PW, 1
_EXCN_M3        RSUB    _EXC_HDROFFS, 1
                RET
                ; -- a leaf: records first..first+count-1 of the sorted order
_EXCN_LEAF      MOVE    R0, R8
                RSUB    _EXC_LEAFRANGE, 1       ; R8 = first, R9 = count
                MOVE    R8, R3
                MOVE    R9, R4
                ; the descriptor: ndFLink (the next leaf or 0), ndBLink, type 0xFF, height 1
                MOVE    R0, R8
                ADD     1, R8
                MOVE    EXC_NLEAF, R2
                CMP     R8, @R2
                RBRA    _EXCN_L1, !N            ; L - R8 >= 0: a next leaf exists
                XOR     R8, R8
_EXCN_L1        XOR     R9, R9
                RSUB    _EXC_PL, 1
                MOVE    R0, R8
                SUB     1, R8                   ; the previous leaf (0 for the first)
                RSUB    _EXC_PL, 1
                MOVE    0xFF, R8
                RSUB    _EXC_PB, 1
                MOVE    1, R8
                RSUB    _EXC_PB, 1
                MOVE    R4, R8
                RSUB    _EXC_PW, 1              ; ndNRecs
                XOR     R8, R8
                RSUB    _EXC_PW, 1
                ; the records; their offsets collected at the node's end
                MOVE    14, R5                  ; R5: the offset of the next record
                MOVE    510, R6                 ; R6: where the next offset word goes
                XOR     R7, R7                  ; R7: records written
_EXCN_LR        CMP     R4, R7
                RBRA    _EXCN_LE, !N            ; all written (R7 >= count)
                MOVE    R6, R8
                RSUB    _EXC_SEEK, 1
                MOVE    R5, R8
                RSUB    _EXC_PW, 1
                SUB     2, R6
                MOVE    R5, R8
                RSUB    _EXC_SEEK, 1
                MOVE    EXC_ORD, R2
                ADD     R3, R2
                ADD     R7, R2
                MOVE    @R2, R8                 ; the entry number
                MOVE    R8, @--SP
                RSUB    _EXC_RECSIZE, 1
                ADD     R8, R5
                MOVE    @SP++, R8
                RSUB    _EXC_RECORD, 1          ; key + record of entry R8
                ADD     1, R7
                RBRA    _EXCN_LR, 1
_EXCN_LE        MOVE    R6, R8                  ; the free-space offset
                RSUB    _EXC_SEEK, 1
                MOVE    R5, R8
                RSUB    _EXC_PW, 1
                RET
                ; -- an index node: level R2 (1 = above the leaves), its number within the
                ; level, the nodes below it: 11 records (padded key of the first record of a
                ; node below, its node number)
_EXCN_IDX       MOVE    R0, R3                  ; R3: index of the node among the index nodes (0 based)
                MOVE    EXC_NLEAF, R2
                SUB     @R2, R3
                SUB     1, R3
                MOVE    EXC_LVL, R4             ; find the level: R5 = nodes on this level,
                MOVE    1, R6                   ; R6 = the first node of the level below,
                MOVE    EXC_NLEAF, R2           ; R7 = nodes on the level below
                MOVE    @R2, R7
_EXCN_IL        MOVE    @R4++, R5
                CMP     R5, R3
                RBRA    _EXCN_IF, N             ; R3 < R5: this level
                SUB     R5, R3
                ADD     R7, R6
                MOVE    R5, R7
                RBRA    _EXCN_IL, 1
_EXCN_IF        ; node R3 of a level with R5 nodes; the nodes below: R7 of them from R6;
                ; this node covers below-nodes R3 * 11 .. (+10), at most R7
                MOVE    R3, R8
                MOVE    EXC_IDXPER, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R1                 ; R1: the first below-node index (0 based)
                MOVE    R7, R2
                SUB     R1, R2                  ; R2: the records (at most 11)
                CMP     R2, EXC_IDXPER
                RBRA    _EXCN_IC, !N            ; 11 - R2 >= 0: no clamp
                MOVE    EXC_IDXPER, R2
_EXCN_IC        ; the descriptor: links within the level, type 0, height = level + 1
                MOVE    R3, R8
                ADD     1, R8
                CMP     R5, R8
                RBRA    _EXCN_I1, N             ; R8 < R5: a next node exists
                XOR     R8, R8
                RBRA    _EXCN_I2, 1
_EXCN_I1        ADD     R0, R8
                SUB     R3, R8                  ; = R0 + 1
_EXCN_I2        XOR     R9, R9
                RSUB    _EXC_PL, 1              ; ndFLink
                CMP     0, R3
                RBRA    _EXCN_I3, !Z
                XOR     R8, R8
                RBRA    _EXCN_I4, 1
_EXCN_I3        MOVE    R0, R8
                SUB     1, R8
_EXCN_I4        RSUB    _EXC_PL, 1              ; ndBLink
                XOR     R8, R8
                RSUB    _EXC_PB, 1              ; ndType 0 (index)
                ; the height: 2 for the level right above the leaves, up to the depth
                MOVE    EXC_LVL, R8
                MOVE    R4, R9
                SUB     R8, R9                  ; R9: levels passed (1 = the first index level)
                ADD     1, R9
                MOVE    R9, R8
                RSUB    _EXC_PB, 1
                MOVE    R2, R8
                RSUB    _EXC_PW, 1              ; ndNRecs
                XOR     R8, R8
                RSUB    _EXC_PW, 1
                MOVE    14, R5                  ; (R5 reused: the offset of the next record)
                MOVE    510, R3                 ; R3: where the next offset word goes
                XOR     R7, R7                  ; R7: records written
_EXCN_IR        CMP     R2, R7
                RBRA    _EXCN_IE, !N
                MOVE    R3, R8
                RSUB    _EXC_SEEK, 1
                MOVE    R5, R8
                RSUB    _EXC_PW, 1
                SUB     2, R3
                MOVE    R5, R8
                RSUB    _EXC_SEEK, 1
                ; the below node: number R6 + R1 + R7; its first record's key
                MOVE    R6, R8
                ADD     R1, R8
                ADD     R7, R8                  ; R8: the below node's number
                MOVE    R8, @--SP
                RSUB    _EXC_FIRSTKEY, 1        ; R8 = the entry number of its first record
                RSUB    _EXC_IDXKEY, 1          ; the padded key of entry R8 (38 bytes)
                MOVE    @SP++, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; the node number
                ADD     42, R5
                ADD     1, R7
                RBRA    _EXCN_IR, 1
_EXCN_IE        MOVE    R3, R8
                RSUB    _EXC_SEEK, 1
                MOVE    R5, R8
                RSUB    _EXC_PW, 1
                RET

; _EXC_FIRSTKEY: R8 = a node number (a leaf or an index node) -> R8 = the entry number
; whose key is the node's first (an index node's first key is its first below node's)
_EXC_FIRSTKEY   MOVE    R0, @--SP
                MOVE    R1, @--SP
                MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    R4, @--SP
                MOVE    R5, @--SP
                MOVE    R6, @--SP
                MOVE    R7, @--SP
_EXFK_L         MOVE    EXC_NLEAF, R2
                CMP     R8, @R2
                RBRA    _EXFK_IDX, N            ; L - R8 < 0: an index node
                RSUB    _EXC_LEAFRANGE, 1       ; a leaf: its first record
                MOVE    EXC_ORD, R2
                ADD     R8, R2
                MOVE    @R2, R8
                RBRA    _EXFK_R, 1
_EXFK_IDX       ; an index node: descend to its first below node
                MOVE    R8, R3
                MOVE    EXC_NLEAF, R2
                SUB     @R2, R3
                SUB     1, R3                   ; R3: index among the index nodes
                MOVE    EXC_LVL, R4
                MOVE    1, R6
                MOVE    @R2, R7
_EXFK_IL        MOVE    @R4++, R5
                CMP     R5, R3
                RBRA    _EXFK_IF, N
                SUB     R5, R3
                ADD     R7, R6
                MOVE    R5, R7
                RBRA    _EXFK_IL, 1
_EXFK_IF        MOVE    R3, R8
                MOVE    EXC_IDXPER, R9
                SYSCALL(mulu, 1)
                MOVE    R6, R8
                ADD     R10, R8                 ; the first below node
                RBRA    _EXFK_L, 1
_EXFK_R         MOVE    @SP++, R7
                MOVE    @SP++, R6
                MOVE    @SP++, R5
                MOVE    @SP++, R4
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                MOVE    @SP++, R1
                MOVE    @SP++, R0
                RET

; _EXC_ENTRY: R8 = entry number -> R2 = its address (R8..R11 clobbered)
_EXC_ENTRY      MOVE    EXC_ESZ, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_TAB, R2
                ADD     R10, R2
                RET

; _EXC_IDXKEY: the padded index key (keyLength 37) of entry R8: 38 bytes
_EXC_IDXKEY     MOVE    R2, @--SP
                MOVE    R3, @--SP
                RSUB    _EXC_ENTRY, 1
                MOVE    37, R8
                RSUB    _EXC_PB, 1
                XOR     R8, R8
                RSUB    _EXC_PB, 1
                MOVE    @R2, R8                 ; the parent
                XOR     R9, R9
                RSUB    _EXC_PL, 1
                MOVE    R2, R8
                RSUB    _EXC_KLEN, 1            ; the key name length
                MOVE    R8, R3
                RSUB    _EXC_PB, 1
                ADD     8, R2
                MOVE    R3, R8
                RSUB    _EXC_PNAMEN, 1
                MOVE    31, R8
                SUB     R3, R8
                RSUB    _EXC_PZ, 1
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                RET

; _EXC_RECORD: the leaf key and record of entry R8 at the current offset
_EXC_RECORD     MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    R4, @--SP
                RSUB    _EXC_ENTRY, 1           ; R2: the entry
                MOVE    R2, R8
                RSUB    _EXC_KLEN, 1
                MOVE    R8, R3                  ; R3: the key name length
                ADD     6, R8                   ; keyLength: 6 + n, + 1 when even
                MOVE    R8, R4
                AND     1, R4
                RBRA    _EXRC_K1, !Z
                ADD     1, R8
_EXRC_K1        MOVE    R8, R4                  ; R4: keyLength
                RSUB    _EXC_PB, 1
                XOR     R8, R8
                RSUB    _EXC_PB, 1              ; reserved
                MOVE    @R2, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; the parent
                MOVE    R3, R8
                RSUB    _EXC_PB, 1              ; the name
                MOVE    R2, @--SP
                ADD     8, R2
                MOVE    R3, R8
                RSUB    _EXC_PNAMEN, 1
                MOVE    @SP++, R2
                MOVE    R4, R8                  ; the pad: keyLength - 6 - n
                SUB     6, R8
                SUB     R3, R8
                RSUB    _EXC_PZ, 1
                ; the record by kind
                MOVE    R2, R3
                ADD     1, R3
                MOVE    @R3, R3
                CMP     EXC_KFILE, R3
                RBRA    _EXRC_F, Z
                CMP     EXC_KDIR, R3
                RBRA    _EXRC_D, Z
                ; a thread: type 3, 8 zeros, the parent (word 7), the folder's name (Str31)
                MOVE    3, R8
                RSUB    _EXC_PB, 1
                MOVE    9, R8
                RSUB    _EXC_PZ, 1
                MOVE    R2, R3
                ADD     7, R3
                MOVE    @R3, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1
                ADD     1, R2                   ; (R2 + 8 = the name; PNAME28 writes 28, 4 more zeros)
                ADD     7, R2
                MOVE    EXC_BO, R3
                MOVE    @R3, R4
                RSUB    _EXC_PNAME28, 1
                MOVE    4, R8
                RSUB    _EXC_PZ, 1
                RBRA    _EXRC_RET, 1
_EXRC_D         MOVE    1, R8                   ; a directory: type 1, flags 0, valence, cnid, dates
                RSUB    _EXC_PB, 1
                MOVE    3, R8
                RSUB    _EXC_PZ, 1              ; reserved, dirFlags
                MOVE    R2, R3
                ADD     7, R3
                MOVE    @R3, R8
                RSUB    _EXC_PW, 1              ; the valence
                MOVE    R2, R3
                ADD     2, R3
                MOVE    @R3, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; the cnid
                MOVE    R2, R3
                ADD     5, R3
                MOVE    @R3++, R8
                MOVE    @R3, R9
                RSUB    _EXC_PL, 1              ; crDat
                MOVE    R2, R3
                ADD     5, R3
                MOVE    @R3++, R8
                MOVE    @R3, R9
                RSUB    _EXC_PL, 1              ; mdDat
                MOVE    52, R8
                RSUB    _EXC_PZ, 1              ; bkDat, usrInfo, fndrInfo, reserved
                RBRA    _EXRC_RET, 1
_EXRC_F         MOVE    2, R8                   ; a file: type 2
                RSUB    _EXC_PB, 1
                MOVE    3, R8
                RSUB    _EXC_PZ, 1              ; reserved, filFlags, filTyp
                MOVE    R2, R8
                RSUB    _EXC_TYPECR, 1          ; type and creator (8 bytes) from the name
                MOVE    8, R8
                RSUB    _EXC_PZ, 1              ; flags, location, folder
                MOVE    R2, R3
                ADD     2, R3
                MOVE    @R3, R8
                XOR     R9, R9
                RSUB    _EXC_PL, 1              ; filFlNum
                MOVE    R2, R3
                ADD     7, R3
                MOVE    @R3, R8
                MOVE    EXC_CATBLKS, R4         ; the absolute first block: 1 + catalog + relative
                ADD     @R4, R8
                ADD     1, R8
                MOVE    R8, R4                  ; R4: the first block
                RSUB    _EXC_PW, 1              ; filStBlk
                MOVE    R2, R3
                ADD     3, R3
                MOVE    @R3++, R8
                MOVE    @R3, R9
                RSUB    _EXC_PL, 1              ; filLgLen
                RSUB    _EXC_FBLOCKS, 1         ; R8 = the file's blocks (ceil(size / alblk))
                MOVE    R8, @--SP
                MOVE    EXC_SPC, R3
                MOVE    @R3, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                MOVE    512, R9
                SYSCALL(mulu, 1)
                MOVE    R10, R8
                MOVE    R11, R9
                RSUB    _EXC_PL, 1              ; filPyLen = blocks * alblk
                MOVE    10, R8
                RSUB    _EXC_PZ, 1              ; the resource fork: start, lengths
                MOVE    R2, R3
                ADD     5, R3
                MOVE    @R3++, R8
                MOVE    @R3, R9
                RSUB    _EXC_PL, 1              ; crDat
                MOVE    R2, R3
                ADD     5, R3
                MOVE    @R3++, R8
                MOVE    @R3, R9
                RSUB    _EXC_PL, 1              ; mdDat
                MOVE    22, R8
                RSUB    _EXC_PZ, 1              ; bkDat, fndrInfo, clpSize
                MOVE    R4, R8
                RSUB    _EXC_PW, 1              ; the data fork's extent: start, blocks
                MOVE    @SP++, R8
                RSUB    _EXC_PW, 1
                MOVE    24, R8
                RSUB    _EXC_PZ, 1              ; two more extents, the resource fork's three, reserved
_EXRC_RET       MOVE    @SP++, R4
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                RET

; _EXC_FBLOCKS: R8 = ceil(size / alblk) of the entry at R2 (size at words 3, 4):
; size_hi << (16 - s) + size_lo >> s + (size_lo & (alblk - 1) != 0), s = 9 + shift
_EXC_FBLOCKS    MOVE    R3, @--SP
                MOVE    R4, @--SP
                MOVE    R2, R3
                ADD     3, R3
                MOVE    @R3++, R8               ; lo
                MOVE    @R3, R9                 ; hi
                MOVE    EXC_SHIFT, R3
                MOVE    @R3, R3
                ADD     9, R3                   ; R3: s (9..15)
                MOVE    16, R4
                SUB     R3, R4                  ; R4: 16 - s
                MOVE    R9, R10
                AND     0xFFFD, SR
                CMP     0, R4
                RBRA    _EXFB_1E, Z             ; (a 64 KB cluster: no shift)
_EXFB_1         SHL     1, R10
                SUB     1, R4
                RBRA    _EXFB_1, !Z
_EXFB_1E
                MOVE    R8, R9                  ; the remainder: lo & (2^s - 1)
                MOVE    1, R4
                MOVE    R3, R11
_EXFB_2         AND     0xFFFD, SR
                SHL     1, R4
                SUB     1, R11
                RBRA    _EXFB_2, !Z
                SUB     1, R4
                AND     R4, R9
                MOVE    R3, R4
_EXFB_3         AND     0xFFFB, SR              ; C clear: SHR fills with 0
                SHR     1, R8
                SUB     1, R4
                RBRA    _EXFB_3, !Z
                ADD     R10, R8
                CMP     0, R9
                RBRA    _EXFB_R, Z
                ADD     1, R8
_EXFB_R         MOVE    @SP++, R4
                MOVE    @SP++, R3
                RET

; _EXC_TYPECR: 8 bytes type + creator for the entry at R8 (its name) from the extension
; table EXC_EXTTAB: records of 4 words - the extension (up to 5 characters, upper case,
; packed) is matched case-insensitively against the characters behind the name's last '.'
_EXC_TYPECR     MOVE    R2, @--SP
                MOVE    R3, @--SP
                MOVE    R4, @--SP
                MOVE    R5, @--SP
                MOVE    R6, @--SP
                MOVE    R7, @--SP
                MOVE    R8, R2                  ; R2: the entry
                RSUB    _EXC_KLEN, 1
                MOVE    R8, R3                  ; R3: the name length
                ; the last '.': R4 = its index (0 = none)
                XOR     R4, R4
                MOVE    1, R5
_EXTC_D         CMP     R5, R3
                RBRA    _EXTC_D1, N             ; R5 > len: done
                MOVE    R2, R8
                MOVE    R5, R9
                RSUB    _EXC_NBYTE, 1
                CMP     0x002E, R8
                RBRA    _EXTC_D2, !Z
                MOVE    R5, R4
_EXTC_D2        ADD     1, R5
                RBRA    _EXTC_D, 1
_EXTC_D1        CMP     0, R4
                RBRA    _EXTC_NONE, Z
                MOVE    R3, R5
                SUB     R4, R5                  ; R5: the extension's length
                CMP     R5, 5
                RBRA    _EXTC_NONE, N           ; 5 - R5 < 0: longer than 5, none
                CMP     0, R5
                RBRA    _EXTC_NONE, Z
                ; the extension in upper case, packed into R6:R7 (up to 5 bytes: 3 words)
                MOVE    EXC_EXTBUF, R6
                MOVE    0, @R6
                ADD     1, R6
                MOVE    0, @R6
                ADD     1, R6
                MOVE    0, @R6
                XOR     R7, R7
_EXTC_U         CMP     R5, R7
                RBRA    _EXTC_U1, !N            ; R7 >= R5
                MOVE    R2, R8
                MOVE    R4, R9
                ADD     1, R9
                ADD     R7, R9
                RSUB    _EXC_NBYTE, 1
                CMP     0x0061, R8              ; 'a'..'z' -> upper
                RBRA    _EXTC_U2, N             ; R8 < 'a'
                CMP     R8, 0x007A
                RBRA    _EXTC_U2, N             ; R8 > 'z'
                SUB     0x0020, R8
_EXTC_U2        MOVE    EXC_EXTBUF, R9
                MOVE    R7, R10
                SHR     1, R10
                AND     0x00FF, R10
                ADD     R10, R9
                MOVE    R7, R10
                AND     1, R10
                RBRA    _EXTC_U3, Z             ; an even byte: the high half
                OR      R8, @R9                 ; an odd byte: the low half
                RBRA    _EXTC_U4, 1
_EXTC_U3        AND     0xFFFD, SR
                SHL     8, R8
                OR      R8, @R9
_EXTC_U4        ADD     1, R7
                RBRA    _EXTC_U, 1
_EXTC_U1        ; the table
                MOVE    EXC_EXTTAB, R6
_EXTC_T         MOVE    @R6, R8
                CMP     0, R8
                RBRA    _EXTC_NONE, Z           ; the end
                MOVE    EXC_EXTBUF, R9
                CMP     @R9++, R8
                RBRA    _EXTC_TN, !Z
                MOVE    R6, R10
                ADD     1, R10
                CMP     @R9++, @R10
                RBRA    _EXTC_TN, !Z
                ADD     1, R10
                CMP     @R9, @R10
                RBRA    _EXTC_TN, !Z
                ; found: 4 words of type/creator follow the 3 extension words
                ADD     3, R6
                MOVE    @R6++, R8
                RSUB    _EXC_PW, 1
                MOVE    @R6++, R8
                RSUB    _EXC_PW, 1
                MOVE    @R6++, R8
                RSUB    _EXC_PW, 1
                MOVE    @R6, R8
                RSUB    _EXC_PW, 1
                RBRA    _EXTC_RET, 1
_EXTC_TN        ADD     7, R6
                RBRA    _EXTC_T, 1
_EXTC_NONE      MOVE    4, R7
_EXTC_Q         MOVE    0x3F3F, R8              ; "????" twice
                RSUB    _EXC_PW, 1
                SUB     1, R7
                RBRA    _EXTC_Q, !Z
_EXTC_RET       MOVE    @SP++, R7
                MOVE    @SP++, R6
                MOVE    @SP++, R5
                MOVE    @SP++, R4
                MOVE    @SP++, R3
                MOVE    @SP++, R2
                RET

; ---------------------------------------------------------------- the tables
EXC_VOLNAME     .DW     0x0D4D, 0x6567, 0x614D, 0x6163, 0x2049, 0x6E62, 0x6F78, 0x0000  ; "MegaMac Inbox" (13; Steve 2026-12-24)
                .DW     0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000, 0x0000
EXC_MDAYS       .DW     0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334
; the extension table: 3 words the extension (upper case, packed, zero padded), 4 words
; type + creator; a zero word ends it (hfsgen.py EXT_TABLE, the same entries)
EXC_EXTTAB      .DW     0x5349, 0x5400, 0x0000, 0x5349, 0x5421, 0x5349, 0x5421     ; SIT  SIT!/SIT!
                .DW     0x5349, 0x5458, 0x0000, 0x5349, 0x5444, 0x5349, 0x5421     ; SITX SITD/SIT!
                .DW     0x5345, 0x4100, 0x0000, 0x4150, 0x504C, 0x6175, 0x7374     ; SEA  APPL/aust
                .DW     0x4851, 0x5800, 0x0000, 0x5445, 0x5854, 0x5349, 0x5478     ; HQX  TEXT/SITx
                .DW     0x4249, 0x4E00, 0x0000, 0x4249, 0x4E41, 0x5349, 0x5478     ; BIN  BINA/SITx
                .DW     0x4350, 0x5400, 0x0000, 0x5041, 0x4354, 0x4350, 0x4354     ; CPT  PACT/CPCT
                .DW     0x494D, 0x4700, 0x0000, 0x6449, 0x6D67, 0x6443, 0x7079     ; IMG  dImg/dCpy
                .DW     0x494D, 0x4147, 0x4500, 0x6449, 0x6D67, 0x6443, 0x7079     ; IMAGE
                .DW     0x4453, 0x4B00, 0x0000, 0x6449, 0x6D67, 0x6443, 0x7079     ; DSK
                .DW     0x4953, 0x4F00, 0x0000, 0x4344, 0x7233, 0x4344, 0x7233     ; ISO  CDr3/CDr3
                .DW     0x544F, 0x4153, 0x5400, 0x4344, 0x7233, 0x4344, 0x7233     ; TOAST
                .DW     0x5458, 0x5400, 0x0000, 0x5445, 0x5854, 0x7474, 0x7874     ; TXT  TEXT/ttxt
                .DW     0x5445, 0x5854, 0x0000, 0x5445, 0x5854, 0x7474, 0x7874     ; TEXT
                .DW     0x5254, 0x4600, 0x0000, 0x5445, 0x5854, 0x7474, 0x7874     ; RTF
                .DW     0x5044, 0x4600, 0x0000, 0x5044, 0x4620, 0x4341, 0x524F     ; PDF  PDF /CARO
                .DW     0x4749, 0x4600, 0x0000, 0x4749, 0x4666, 0x4A56, 0x5752     ; GIF  GIFf/JVWR
                .DW     0x4A50, 0x4700, 0x0000, 0x4A50, 0x4547, 0x4A56, 0x5752     ; JPG  JPEG/JVWR
                .DW     0x4A50, 0x4547, 0x0000, 0x4A50, 0x4547, 0x4A56, 0x5752     ; JPEG
                .DW     0x5049, 0x4354, 0x0000, 0x5049, 0x4354, 0x7474, 0x7874     ; PICT PICT/ttxt
                .DW     0x5043, 0x5400, 0x0000, 0x5049, 0x4354, 0x7474, 0x7874     ; PCT
                .DW     0x4D4F, 0x5600, 0x0000, 0x4D6F, 0x6F56, 0x5456, 0x4F44     ; MOV  MooV/TVOD
                .DW     0x5741, 0x5600, 0x0000, 0x5741, 0x5645, 0x5456, 0x4F44     ; WAV  WAVE/TVOD
                .DW     0x4149, 0x4600, 0x0000, 0x4149, 0x4646, 0x5456, 0x4F44     ; AIF  AIFF/TVOD
                .DW     0x4D50, 0x3300, 0x0000, 0x4D50, 0x4733, 0x5456, 0x4F44     ; MP3  MPG3/TVOD
                .DW     0x5A49, 0x5000, 0x0000, 0x5A49, 0x5020, 0x5349, 0x5478     ; ZIP  ZIP /SITx
                .DW     0x475A, 0x0000, 0x0000, 0x477A, 0x6970, 0x5349, 0x5478     ; GZ   Gzip/SITx
                .DW     0x5441, 0x5200, 0x0000, 0x5441, 0x5246, 0x5349, 0x5478     ; TAR  TARF/SITx
                .DW     0x4846, 0x5300, 0x0000, 0x6449, 0x6D67, 0x6443, 0x7079     ; HFS  dImg/dCpy
                .DW     0x524F, 0x4D00, 0x0000, 0x4249, 0x4E41, 0x3F3F, 0x3F3F     ; ROM  BINA/????
                .DW     0
; the HFS name order: the Mac OS case-folding table (hfsgen.py HFS_ORDER), one weight a word
EXC_ORDER       .DW     0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F
                .DW     0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1C, 0x1D, 0x1E, 0x1F
                .DW     0x20, 0x22, 0x23, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2F, 0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36
                .DW     0x37, 0x38, 0x39, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46
                .DW     0x47, 0x48, 0x57, 0x59, 0x5D, 0x5F, 0x66, 0x68, 0x6A, 0x6C, 0x72, 0x74, 0x76, 0x78, 0x7A, 0x7E
                .DW     0x8C, 0x8E, 0x90, 0x92, 0x95, 0x97, 0x9E, 0xA0, 0xA2, 0xA4, 0xA7, 0xA9, 0xAA, 0xAB, 0xAC, 0xAD
                .DW     0x4E, 0x48, 0x57, 0x59, 0x5D, 0x5F, 0x66, 0x68, 0x6A, 0x6C, 0x72, 0x74, 0x76, 0x78, 0x7A, 0x7E
                .DW     0x8C, 0x8E, 0x90, 0x92, 0x95, 0x97, 0x9E, 0xA0, 0xA2, 0xA4, 0xA7, 0xAF, 0xB0, 0xB1, 0xB2, 0xB3
                .DW     0x4A, 0x4C, 0x5A, 0x60, 0x7B, 0x7F, 0x98, 0x4F, 0x49, 0x51, 0x4A, 0x4B, 0x4C, 0x5A, 0x60, 0x63
                .DW     0x64, 0x65, 0x6E, 0x6F, 0x70, 0x71, 0x7B, 0x84, 0x85, 0x86, 0x7F, 0x80, 0x9A, 0x9B, 0x9C, 0x98
                .DW     0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0x94, 0xBB, 0xBC, 0xBD, 0xBE, 0xBF, 0xC0, 0x4D, 0x81
                .DW     0xC1, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xCB, 0x55, 0x8A, 0xCC, 0x4D, 0x81
                .DW     0xCD, 0xCE, 0xCF, 0xD0, 0xD1, 0xD2, 0xD3, 0x26, 0x27, 0xD4, 0x20, 0x49, 0x4B, 0x80, 0x82, 0x82
                .DW     0xD5, 0xD6, 0x24, 0x25, 0x2D, 0x2E, 0xD7, 0xD8, 0xA6, 0xD9, 0xDA, 0xDB, 0xDC, 0xDD, 0xDE, 0xDF
                .DW     0xE0, 0xE1, 0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xEB, 0xEC, 0xED, 0xEE, 0xEF
                .DW     0xF0, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0xFF
