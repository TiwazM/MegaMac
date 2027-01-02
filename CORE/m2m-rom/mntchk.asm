; ****************************************************************************
; MegaMac: the card's file system checked at a mount (2027-01-02)
;
; The firmware builds an image's extent map from its FAT cluster chain once, at
; the mount, and the IDE engine then reads and writes those card sectors
; directly; a FAT the card's writer left wrong (a chain that does not end where
; the file does, two files sharing clusters) lands the Macintosh's writes in the
; wrong sectors, and the System on the image then has a damaged catalog ("Invalid
; sibling link") with nothing on our side saying why. FAT32$FILE_MAP walks the
; chain for the file's size and refuses a chain that ends early; this module adds
; the other two checks, at the mount of the disk, the CD (and the ROM file, the
; cue's FILE) and the floppy:
;
;   1. the chain's end: the FAT entry of the file's last cluster must be an
;      end-of-chain marker - a data cluster there means the chain runs on past
;      the file's end (MCK_E_LONG), 0 / 1 / the bad-cluster marker means the FAT
;      does not even own the file's last cluster (MCK_E_FREE: the next upload
;      takes it);
;   2. the overlap: a single-extent image must not share clusters with another
;      single-extent image mounted at the time (MCK_E_OVL; fragmented images are
;      not compared, the card's uploader keeps Steve's and the reporter's files
;      in one extent).
;
; The last cluster comes from a FAT32$FILE_SEEK to the file's last byte (the
; handle's current cluster), which walks the chain as FILE_MAP did; DISK_PREP's
; and FLOP_PREP's seek to the end afterwards continues from there. A refused
; image shows the message the firmware shows for any mount error (the browser,
; the serial log) and, at the start, MCK_WARN_SHOW's screen (m2m-rom.asm).
;
; Code bank BANK_MAC (the texts are read there, while the bank is mapped).
; Bench: CORE/sim/mntchk/run.sh (the QNICE emulator on generated FAT32 images).
; Needs: DISK_ERR_FAT (the generic FAT message), the variables of mntchk_vars.asm,
; the monitor's FAT32 library (its _F32_RELEASE_BUF and _F32_FATNEXT).
; ****************************************************************************

MCK_E_LONG      .EQU    0x0E11                  ; the chain runs on past the file's end
MCK_E_FREE      .EQU    0x0E12                  ; the last cluster's entry is free or bad
MCK_E_OVL       .EQU    0x0E13                  ; the image overlaps a mounted image

; ----------------------------------------------------------------------------
; MCK_CHECK: FAT32$FILE_MAP of the handle R8 into the map R9 (R10 words) for
; the unit R11 (0 Disk, 1 CD, 2 Floppy), then the checks above.
; Output as FILE_MAP: R8 the handle, R9 0 / a FAT32 error / MCK_E_*, R10 the
; extents; MCK_MSG points to the message of a non-zero R9 (DISK_ERR_FAT for a
; FAT32 error, MCK_BUF for an MCK_E_*). R11, R12 kept.
; The unit's old range is void from the start (a refused image is gone);
; a passed single-extent image's range is recorded for the other units.
; ----------------------------------------------------------------------------
MCK_CHECK       INCRB
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R11, R5                 ; R5: the unit
                MOVE    R8, R4                  ; R4: the handle
                MOVE    MCK_MSG, R0
                MOVE    DISK_ERR_FAT, @R0
                MOVE    MCK_VAL, R0
                ADD     R5, R0
                MOVE    0, @R0
                RSUB    FAT32$FILE_MAP, 1
                CMP     0, R9
                RBRA    _MCK_RET, !Z            ; FILE_MAP's error, its R10
                MOVE    R10, R6                 ; R6: the extents

                ; the file's size; an empty file has no clusters
                MOVE    R4, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1++, R2               ; R3:R2 the size
                MOVE    @R1, R3
                MOVE    R2, R1
                OR      R3, R1
                RBRA    _MCK_OK, Z

                ; the handle to the last byte: its cluster is the chain's last
                SUB     1, R2
                SUBC    0, R3
                MOVE    R4, R8
                MOVE    R2, R9
                MOVE    R3, R10
                RSUB    FAT32$FILE_SEEK, 1
                CMP     0, R9
                RBRA    _MCK_FERR, !Z
                MOVE    R4, R1
                ADD     FAT32$FDH_CLUSTER_LO, R1
                MOVE    @R1++, R2               ; R3:R2 the last cluster
                MOVE    @R1, R3

                ; its FAT entry (the sector buffer holds FAT sectors meanwhile,
                ; as in FILE_MAP)
                MOVE    R4, R8
                RSUB    _F32_RELEASE_BUF, 1
                CMP     0, R9
                RBRA    _MCK_FERR, !Z
                MOVE    MCK_CACHE, R1
                MOVE    0xFFFF, @R1++
                MOVE    0xFFFF, @R1
                MOVE    R4, R8
                ADD     FAT32$FDH_DEVICE, R8
                MOVE    @R8, R8                 ; R8: the device handle
                MOVE    R2, R9
                MOVE    R3, R10
                MOVE    MCK_CACHE, R11
                RSUB    _F32_FATNEXT, 1         ; R9 = 0: a data cluster follows (the
                CMP     0, R9                   ; library counts the bad-cluster marker
                RBRA    _MCK_DATA, Z            ; 0x0FFFFFF7 as one)
                CMP     FAT32$ERR_CHAIN, R9
                RBRA    _MCK_FERR, !Z           ; a read error
                CMP     0x0FFF, R11             ; R11:R10 the entry: 0x0FFFFFF8 and
                RBRA    _MCK_FREE, !Z           ; above are the end markers, 0/1 free
                CMP     0xFFF8, R10
                RBRA    _MCK_FREE, N
                RBRA    _MCK_END, 1
_MCK_DATA       CMP     0x0FFF, R11             ; the bad-cluster marker: "free or bad"
                RBRA    _MCK_LONG, !Z
                CMP     0xFFF7, R10
                RBRA    _MCK_LONG, !Z
                RBRA    _MCK_FREE, 1
_MCK_END

                ; the chain ends where the file does. The overlap: this image's
                ; clusters [R1:R0 .. R3:R2] against every other unit's recorded
                ; range, then recorded itself - single-extent images only
                CMP     1, R6
                RBRA    _MCK_OK, !Z
                MOVE    R4, R1
                ADD     FAT32$FDH_START_CLUS_LO, R1
                MOVE    @R1++, R0               ; R1:R0 the first cluster
                MOVE    @R1, R1
                XOR     R7, R7                  ; R7: the other unit
_MCK_OLP        CMP     R7, R5
                RBRA    _MCK_ONX, Z             ; not against itself
                MOVE    MCK_VAL, R8
                ADD     R7, R8
                CMP     0, @R8
                RBRA    _MCK_ONX, Z             ; nothing recorded there
                MOVE    R7, R8
                AND     0xFFFD, SR
                SHL     2, R8
                ADD     MCK_RANGE, R8           ; R8: its first lo/hi, last lo/hi
                MOVE    R2, R9                  ; last - other.first: a borrow =
                MOVE    R3, R10                 ; this image ends before the other
                SUB     @R8++, R9
                SUBC    @R8++, R10
                RBRA    _MCK_ONX, C
                MOVE    @R8++, R9               ; other.last - first: a borrow =
                MOVE    @R8, R10                ; the other ends before this image
                SUB     R0, R9
                SUBC    R1, R10
                RBRA    _MCK_ONX, C
                RBRA    _MCK_OVL, 1
_MCK_ONX        ADD     1, R7
                CMP     3, R7
                RBRA    _MCK_OLP, !Z
                MOVE    R5, R8                  ; passed: the range recorded
                AND     0xFFFD, SR
                SHL     2, R8
                ADD     MCK_RANGE, R8
                MOVE    R0, @R8++
                MOVE    R1, @R8++
                MOVE    R2, @R8++
                MOVE    R3, @R8
                MOVE    MCK_VAL, R8
                ADD     R5, R8
                MOVE    1, @R8
_MCK_OK         XOR     R9, R9
                RBRA    _MCK_RET1, 1

                ; the verdicts: the message into MCK_BUF, MCK_MSG on it
_MCK_OVL        MOVE    MCK_T_OVL1, R8
                MOVE    MCK_BUF, R9
                RSUB    MCK_COPY, 1
                MOVE    MCK_NAMES, R8
                ADD     R7, R8
                MOVE    @R8, R8
                RSUB    MCK_COPY, 1
                MOVE    MCK_T_OVL2, R8
                RSUB    MCK_COPY, 1
                MOVE    MCK_E_OVL, R9
                RBRA    _MCK_MSGB, 1
_MCK_LONG       MOVE    MCK_T_LONG, R8
                MOVE    MCK_BUF, R9
                RSUB    MCK_COPY, 1
                MOVE    MCK_E_LONG, R9
                RBRA    _MCK_MSGB, 1
_MCK_FREE       MOVE    MCK_T_FREE, R8
                MOVE    MCK_BUF, R9
                RSUB    MCK_COPY, 1
                MOVE    MCK_E_FREE, R9
_MCK_MSGB       MOVE    MCK_MSG, R8
                MOVE    MCK_BUF, @R8
_MCK_FERR                                       ; R9: the FAT32 error (MCK_MSG = DISK_ERR_FAT)
_MCK_RET1       MOVE    R6, R10
_MCK_RET        MOVE    R4, R8
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                DECRB
                RET

; MCK_COPY: the string R8 (zero-terminated) to R9; R9 ends ON the copied zero,
; so that the next copy appends. R8 past the zero.
MCK_COPY        MOVE    @R8++, @R9
                CMP     0, @R9
                RBRA    _MCKC_RET, Z
                ADD     1, R9
                RBRA    MCK_COPY, 1
_MCKC_RET       RET

; the texts: every line under 37 characters (the error screen's width at 640x480)
MCK_T_LONG      .ASCII_P "The card's file system is damaged:\n"
                .ASCII_P "the image's cluster chain runs on\n"
                .ASCII_P "past the file's end. Check the card\n"
                .ASCII_P "on a computer (chkdsk, fsck) and\n"
                .ASCII_W "copy the image to it again.\n"
MCK_T_FREE      .ASCII_P "The card's file system is damaged:\n"
                .ASCII_P "the image's last cluster is marked\n"
                .ASCII_P "free or bad. Check the card on a\n"
                .ASCII_P "computer (chkdsk, fsck) and copy\n"
                .ASCII_W "the image to it again.\n"
MCK_T_OVL1      .ASCII_P "The image shares card clusters with\n"
                .ASCII_W "the mounted "
MCK_T_OVL2      .ASCII_P " image: the card's\n"
                .ASCII_P "file system is damaged. Check it\n"
                .ASCII_W "on a computer (chkdsk, fsck).\n"
MCK_NAMES       .DW     MCK_N0, MCK_N1, MCK_N2
MCK_N0          .ASCII_W "Disk"
MCK_N1          .ASCII_W "CD"
MCK_N2          .ASCII_W "Floppy"
