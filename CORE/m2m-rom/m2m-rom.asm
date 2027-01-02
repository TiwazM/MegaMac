; ****************************************************************************
; MegaMac (a Macintosh Apple never built, for the MEGA65) QNICE ROM
; Main program that is used to build m2m-rom.rom by make_rom.sh.
; The ROM is loaded by the M2M framework (globals.vhd QNICE_FIRMWARE).
; The execution starts at the label START_FIRMWARE.
;
; Increment M1 (2026-10-21): the M2M Shell as it comes - the Macintosh ROM is
; loaded by the framework (C_CRTROMS_AUTO in globals.vhd, or the "ROM:" line of
; the menu) into the ROM loader device (mega65.vhd C_DEV_MAC_ROM); every core
; callback is the template's stub. The IDE/ATA server of Megamiga's firmware
; comes back with the disk (increment M4).
;
; Started from the MiSTer2MEGA65 template (sy2002, MJoergen) and Megamiga's
; firmware (Johan Smolinski), licensed under GPL v3.
; ****************************************************************************

; If the define RELEASE is defined, then the ROM will be a self-contained and
; self-starting ROM that includes the Monitor (QNICE "operating system") and
; jumps to START_FIRMWARE. In this case it is assumed, that the firmware is
; located in ROM and the variables are located in RAM.
#define RELEASE

; ----------------------------------------------------------------------------
; Firmware: M2M system
; ----------------------------------------------------------------------------

#include "../../M2M/rom/main.asm"
#include "../../M2M/rom/shell.asm"

; ----------------------------------------------------------------------------
; Firmware: Main Code
; ----------------------------------------------------------------------------

START_FIRMWARE  RSUB    SHARE_INIT, 1           ; M5: the shared folder (SD card)
                RBRA    START_SHELL, 1

; ----------------------------------------------------------------------------
; Core specific callback functions: Submenus
; ----------------------------------------------------------------------------

; SUBMENU_SUMMARY: R8 = 0: the standard summary of the submenu's selection
SUBMENU_SUMMARY XOR     R8, R8
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: File browsing and image loading
; ----------------------------------------------------------------------------

; FILTER_FILES: R8 = 0: show every file and directory
FILTER_FILES    XOR     R8, R8
                RET

; PREP_LOAD_IMAGE: R8 = file handle, R9 = context, R10 = the menu line's group.
; The Macintosh ROM: no parsing, image type 0 (M1: any file is accepted; the
; loader writes the first 1 MB). The "Disk:" and "CD:" lines (M4): the image is
; mounted behind the SCSI target (DISK_PREP) and the Shell streams nothing.
PREP_LOAD_IMAGE RSUB    FAR_CALL, 1             ; (bank 3, B3_PLI: the mounts and ejects, and what the
                .DW     BANK_MAC, B3_PLI        ; settings file remembers of them, 2026-12-17)

; DISK_EJECT (2026-12-04): the "<No disk>" entry of the CD: line - the disc leaves the
; drive: sectors 0 (MEDIUM NOT PRESENT: the AppleCD driver's poll sees it), the engine
; off, the image file free for the shared folder. Whether the Macintosh holds the disc
; (PREVENT MEDIUM REMOVAL) is no longer asked (2026-12-22, Steve: the menu is the hand
; that pulls the disc; A/UX's Finder never ejects the install CD and Mac OS's CD-ROM
; driver unmounts a vanished disc at its next poll): the medium just goes.
; Output as DISK_PREP: R8 = 0 or an error code with R9 = the message.
DISK_EJECT      INCRB
                MOVE    1, R8
                RSUB    SCSI_UNIT, 1            ; R8: unit 1's SCSI words (the device selected)
                ADD     1, R8
                MOVE    0, @R8++                ; sectors lo, hi = 0: no medium
                MOVE    0, @R8
                MOVE    1, R8
                RSUB    ENG_UNIT, 1
                MOVE    ENG_MODE_OFF, @R8
                MOVE    DISK_CLUS, R1           ; unit 1's image: no longer in use
                ADD     2, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                MOVE    MCK_V1, R1              ; and out of the overlap check (mntchk.asm, 2027-01-02)
                MOVE    0, @R1
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; FLOP_EJECT (2026-12-04): the "<No disk>" entry of the Floppy: line - the medium goes
; (sectors 0): the Floppy extension's poll finds no disk and unmounts the volume; the
; target stays (FLP_ON), the next mount's 0 -> n step is the insertion. R8 = 0, R9 = 0.
AS_RDSEC_B3     RSUB    FAR_CALL, 1             ; the ATA server's sector (bank 3)
                .DW     BANK_MAC, B3_AS_RDSEC
EXC_MOUNT       RSUB    FAR_CALL, 1             ; the exchange volume: build and mount (bank 5, 2026-12-23)
                .DW     BANK_EXCH, B5_EXC_MOUNT
EXC_RDSEC       RSUB    FAR_CALL, 1             ; one of its metadata sectors (AS_EXCBLK) into the IDE buffer
                .DW     BANK_EXCH, B5_EXC_RDSEC
EXC_SHOW        RSUB    FAR_CALL, 1             ; 'X': that sector as hex over the UART
                .DW     BANK_EXCH, B5_EXC_SHOW
MNT_STEP        RSUB    FAR_CALL, 1             ; the main loop's mount slice (bank 3, 2026-12-24)
                .DW     BANK_MAC, B3_MNT_STEP
MAP_CHECKED     RSUB    FAR_CALL, 1             ; an image's extent map + the card's FAT checked (mntchk.asm, bank 3, 2027-01-02)
                .DW     BANK_MAC, MCK_CHECK

FLOP_EJECT      INCRB
                MOVE    FLP_ON, R0
                CMP     0, @R0
                RBRA    _FE_RET, Z              ; no target (no disk mounted): nothing to do
                MOVE    FLP_SECTS, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                MOVE    2, R8
                RSUB    SCSI_UNIT, 1
                ADD     1, R8
                MOVE    0, @R8++
                MOVE    0, @R8
                MOVE    MCK_V2, R1              ; out of the overlap check (mntchk.asm, 2027-01-02)
                MOVE    0, @R1
_FE_RET         RSUB    EXC_MOUNT, 1            ; the exchange volume again (2026-12-23)
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; M4: the SCSI disk and CD-ROM images (mac_scsi.vhd behind the 53C96, served
; by the IDE board's sector engine: ide_board.vhd / ide_engine.vhd)
;
; DISK_PREP: mount the image file R8 (an open handle of the Shell) as unit R9
; (0 = the hard disk, SCSI ID 0; 1 = the CD-ROM, SCSI ID 3):
;   1. the unit goes away (SCSI flags 0, engine mode 0) while it changes;
;   2. the file's extent map goes into window 1 of the IDE device (unit 1 at
;      +2048 words; up to 511 extents, FAT32$FILE_MAP format);
;   3. the engine gets size, cluster base and shift, then mode = file, and the
;      board the unit as present;
;   4. the SCSI target gets the size and the flags (present, CD-ROM for unit 1);
;   5. the handle is moved to its end, so that the Shell's streaming of the
;      "ROM" into the device reads EOF at once (Megamiga's HDF_PREP trick);
;   6. the Macintosh is reset, so that its ROM scans the SCSI bus again.
; Output: R8 = 0 (OK) or an error code with R9 = the message; R10..R12 kept.
; ----------------------------------------------------------------------------

DISK_PREP       INCRB
                MOVE    R10, @--SP              ; the Shell keeps the ROM id in
                MOVE    R11, @--SP              ; R12 across PREP_LOAD_IMAGE
                MOVE    R12, @--SP
                MOVE    R8, R0                  ; R0: the handle
                CMP     0, R9                   ; unit 0's map is rewritten: the exchange's
                RBRA    _DP_X1, !Z              ; extents go (EXC_MOUNT at the end, 2026-12-23)
                MOVE    EXC_ON, R1
                MOVE    0, @R1
_DP_X1
                MOVE    R9, R6                  ; R6: the unit
                MOVE    DISK_CLUS, R1           ; M5: the image's first cluster, so
                ADD     R6, R1                  ; that the shared folder refuses to
                ADD     R6, R1                  ; write or delete it (SHR_COREUSE)
                MOVE    R0, R2
                ADD     FAT32$FDH_START_CLUS_LO, R2
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1

                ; the size: a whole number of 512-byte sectors, at least one
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R2                 ; R3:R2 the size in bytes
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R3
                MOVE    R2, R1
                AND     0x01FF, R1
                RBRA    _DP_SZ1, Z
                CMP     1, R6                   ; (cue/bin, 2026-12-04) a raw CD image has 2352-byte
                RBRA    _DP_BADSZ, !Z           ; sectors: whole 512s are not required of it (the
                MOVE    CD_RAW, R1              ; engine gets the whole ones)
                CMP     0, @R1
                RBRA    _DP_BADSZ, Z
_DP_SZ1         CMP     0, R3
                RBRA    _DP_SZOK, !Z
                CMP     0, R2
                RBRA    _DP_BADSZ, Z
_DP_SZOK        MOVE    R2, R4                  ; R5:R4 = size >> 9 (sectors)
                AND     0xFFFB, SR              ; (C = 0: shift in zeros)
                SHR     9, R4
                MOVE    R3, R5
                AND     0xFFFD, SR              ; (X = 0)
                SHL     7, R5
                OR      R5, R4
                MOVE    R3, R5
                AND     0xFFFB, SR
                SHR     9, R5

                ; 1. the unit goes away while it changes (the CD drive stays, its disc goes:
                ;    sectors 0 = no medium, M5) - unless the Mac holds the disc: a mounted
                ;    CD is locked in the drive (PREVENT MEDIUM REMOVAL, word 6 bit 1), the
                ;    way out is the Finder's eject, like a real tray
                MOVE    R6, R8
                RSUB    SCSI_UNIT, 1            ; R8: the unit's SCSI words
_DP_NOTCD       CMP     1, R6
                RBRA    _DP_CDAWAY, Z
                MOVE    0, @R8                  ; flags = 0 (RAMROM: the SCSI device)
                RBRA    _DP_AWAY, 1
_DP_CDAWAY      ADD     1, R8
                MOVE    0, @R8++                ; sectors lo, hi = 0
                MOVE    0, @R8
_DP_AWAY                MOVE    R6, R8
                RSUB    ENG_UNIT, 1             ; R8: the unit's engine registers (IDE device)
                MOVE    ENG_MODE_OFF, @R8

                ; 2. the extent map into window 1 of the IDE device
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    R0, R8
                MOVE    M2M$RAMROM_DATA, R9
                CMP     0, R6
                RBRA    _DP_MAP, Z
                ADD     ENG_MAP_WORDS, R9
_DP_MAP         MOVE    ENG_MAP_WORDS, R10
                MOVE    R6, R11                 ; the map + the card's FAT checked for the unit (mntchk.asm, 2027-01-02)
                RSUB    MAP_CHECKED, 1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                CMP     0, R9
                RBRA    _DP_MAPOK, Z
                CMP     FAT32$ERR_MAPSIZE, R9
                RBRA    _DP_FRAG, Z
                MOVE    R9, R8                  ; another FAT32 error or a check's verdict: its code
                MOVE    MCK_MSG, R9             ; and its message (DISK_ERR_FAT, or the verdict's)
                MOVE    @R9, R9
                RBRA    _DP_RET, 1

                ; 3. the engine: sectors, base = DEV_CLUSTER - (2 << shift),
                ; shift = log2(sectors per cluster), then the mode
_DP_MAPOK       CMP     0, R6                   ; the floppy (2026-11-07): unit 0 keeps a copy of
                RBRA    _DP_MAPOK2, !Z          ; its handle, its extent count and its size, so
                MOVE    DISK0_N, R1             ; that a floppy image can be appended to its map
                MOVE    R10, @R1                ; later (FLOP_PREP); a floppy mounted before
                MOVE    DISK0_SECTS, R1         ; goes away with the disk's old map
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    MAP0_N, R1              ; unit 0's map for the exchange volume (2026-12-23):
                MOVE    R10, @R1                ; its extents and the end of its clusters in sectors
                MOVE    R0, R1                  ; (the window is write-only: the firmware keeps count)
                MOVE    @R1, R1                 ; the device handle
                ADD     FAT32$DEV_SECT_PER_CLUS, R1
                MOVE    @R1, R2
                SUB     1, R2                   ; R2: the mask
                MOVE    R4, R1
                MOVE    R5, R3
                ADD     R2, R1
                ADDC    0, R3
                NOT     R2, R2
                AND     R2, R1
                MOVE    MAP0_END, R2
                MOVE    R1, @R2++
                MOVE    R3, @R2
                MOVE    R0, R1
                MOVE    DISK0_FDH, R2
                MOVE    FAT32$FDH_STRUCT_SIZE, R3
_DP_FDHC        MOVE    @R1++, @R2++
                SUB     1, R3
                RBRA    _DP_FDHC, !Z
                RSUB    FLOP_AWAY, 1
_DP_MAPOK2      MOVE    @R0, R1                 ; R1: the device handle (FDH_DEVICE = 0)
                MOVE    R1, R2
                ADD     FAT32$DEV_SECT_PER_CLUS, R2
                MOVE    @R2, R2                 ; R2: sectors per cluster
                XOR     R3, R3                  ; R3: the shift
_DP_SHL         CMP     R2, 1
                RBRA    _DP_SHD, !N             ; R2 <= 1: done
                AND     0xFFFB, SR
                SHR     1, R2
                ADD     1, R3
                RBRA    _DP_SHL, 1
_DP_SHD         MOVE    2, R7
                AND     0xFFFD, SR
                SHL     R3, R7                  ; R7: 2 << shift
                MOVE    R1, R2
                ADD     FAT32$DEV_CLUSTER_LO, R2
                MOVE    @R2++, R9               ; R10:R9 = DEV_CLUSTER
                MOVE    @R2, R10                ; (FAT32$DEV_CLUSTER_HI follows)
                SUB     R7, R9
                SUBC    0, R10
                MOVE    R6, R8
                RSUB    ENG_UNIT, 1             ; R8: the unit's registers (window 0)
                MOVE    R8, R2
                MOVE    ENG_MODE_OFF, @R2++     ; mode (off, until everything is there)
                MOVE    R4, @R2++               ; sectors lo
                MOVE    R5, @R2++               ; sectors hi
                MOVE    R9, @R2++               ; base lo
                MOVE    R10, @R2++              ; base hi
                MOVE    R3, @R2++               ; shift
                MOVE    0, @R2++                ; no multiple count
                MOVE    0, @R2                  ; no CHS geometry
                MOVE    ENG_SKIP0, R2
                ADD     R6, R2
                MOVE    0, @R2                  ; no blocks in front of the image
                MOVE    R1, R8                  ; the card the file is on
                RSUB    SDC$SLOT, 1             ; R8: the slot
                AND     0xFFFD, SR
                SHL     2, R8
                OR      ENG_MODE_FILE, R8
                MOVE    R6, R9
                MOVE    R8, R7
                MOVE    R9, R8
                RSUB    ENG_UNIT, 1
                MOVE    R7, @R8                 ; mode last
                MOVE    DISK_UNITS, R1          ; the unit present, the board enabled
                MOVE    1, R2
                AND     0xFFFD, SR
                SHL     R6, R2
                OR      R2, @R1
                MOVE    @R1, R2                 ; IDE_CTRL: bit 0 master, bit 1 board, bit 2 slave
                AND     0x0001, R2
                OR      0x0002, R2
                MOVE    @R1, R7
                AND     0x0002, R7
                AND     0xFFFD, SR
                SHL     1, R7
                OR      R7, R2
                MOVE    IDE_CTRL, R1
                MOVE    R2, @R1

                ; 4. the SCSI target: sectors, then the flags
                MOVE    R6, R8
                RSUB    SCSI_UNIT, 1            ; R8: flags, sectors lo, hi
                CMP     1, R6                   ; (cue/bin, 2026-12-04) the CD: its raw words - SCSI_RAW
                RBRA    _DP_S4, !Z              ; the sector kind, SCSI_RBASE the byte of block 0 - and,
                MOVE    CD_RAW, R2              ; raw, the SCSI sectors = 4 x the 2048-byte blocks
                MOVE    @R2, R7                 ; (the size / 2352 or 2336; the engine keeps the 512s)
                MOVE    SCSI_RAW, R2
                MOVE    R7, @R2
                MOVE    CD_RBASE, R3
                MOVE    SCSI_RBASE, R2
                MOVE    @R3++, @R2++
                MOVE    @R3, @R2
                CMP     0, R7
                RBRA    _DP_S4X, Z
                MOVE    R8, @--SP
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R8                 ; R9:R8 = the size
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R9
                MOVE    2352, R10
                XOR     R11, R11
                CMP     3, R7
                RBRA    _DP_S4D, !Z
                MOVE    2336, R10
_DP_S4D         SYSCALL(divu32, 1)              ; R9:R8 = the blocks
                ADD     R8, R8                  ; x 4
                ADDC    R9, R9
                ADD     R8, R8
                ADDC    R9, R9
                MOVE    R8, R4
                MOVE    R9, R5
                MOVE    @SP++, R8
_DP_S4X         MOVE    CD_XFRM, R1             ; + the cue's other tracks (audio, in 2352-byte frames) and its
                MOVE    @R1++, R2               ; gaps: the disc's size as a drive reports it (the lead-out), which
                MOVE    @R1, R3                 ; an Apple hybrid's partition map expects (Monkey Island: 238 MB
                ADD     R2, R2                  ; of data + 24 audio tracks; the data file alone is 45 MB)
                ADDC    R3, R3
                ADD     R2, R2
                ADDC    R3, R3
                ADD     R2, R4
                ADDC    R3, R5
_DP_S4          MOVE    R8, R1
                ADD     1, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    SCSI_FL_PRESENT, R1
                CMP     0, R6
                RBRA    _DP_FLG, Z
                OR      SCSI_FL_CDROM, R1
_DP_FLG         MOVE    R1, @R8

                ; 4b. the floppy target (2026-11-07): with the disk comes a removable drive that
                ;     has, for now, only its virtual blocks (the disk's driver loads for it at boot)
                CMP     0, R6
                RBRA    _DP_NOFLP, !Z
                RSUB    FLOP_BASE, 1
_DP_NOFLP
                ; 5. the handle to its end: the Shell reads EOF at once
                MOVE    R0, R8
                MOVE    R0, R9
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9, R9
                MOVE    R0, R10
                ADD     FAT32$FDH_SIZE_HI, R10
                MOVE    @R10, R10
                RSUB    FAT32$FILE_SEEK, 1
                CMP     0, R9
                RBRA    _DP_SEEKOK, Z
                MOVE    R9, R8
                MOVE    DISK_ERR_FAT, R9
                RBRA    _DP_RET, 1

                ; 6. the Macintosh starts over and finds the disk - not for the CD (unit 1):
                ;    its drive was there all along, the disc just arrived (UNIT ATTENTION)
_DP_SEEKOK      CMP     1, R6
                RBRA    _DP_NORST, Z
                RSUB    MAC_RESET, 1
_DP_NORST       RSUB    EXC_MOUNT, 1            ; the exchange volume again (2026-12-23)
                XOR     R8, R8
                XOR     R9, R9
                RBRA    _DP_RET, 1

_DP_BADSZ       MOVE    DISK_E_SIZE, R8
                MOVE    DISK_ERR_SIZE, R9
                RBRA    _DP_RET, 1
_DP_FRAG        MOVE    DISK_E_FRAG, R8
                MOVE    DISK_ERR_FRAG, R9

_DP_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; ----------------------------------------------------------------------------
; The floppy image (2026-11-07): a raw floppy image (800 KB, 1440 KB, any whole
; number of sectors) mounted as a small WRITABLE removable SCSI disk, SCSI ID 1
; (mac_scsi.vhd's third target, INQUIRY RMB), served from unit 0's address space
; behind the hard disk's image: unit 0 = [the disk image][the floppy image][128
; virtual blocks]. mac_scsi puts the virtual blocks FIRST on the target (blocks
; 0..127, beyond the engine's sector count: this firmware's ATA server answers
; them, with zeros) and the image behind them (128..). Needs the disk mounted
; (one engine unit), both images on one card.
; The Mac side is the Floppy driver extension (CORE/flpdrv, 2026-11-08): the
; target exists from the disk's mount on with NO medium (FLOP_BASE: 0 sectors),
; a mount gives it one (FLOP_PREP: the sectors go to 0, then to 128 + the image,
; so that mac_scsi raises "medium changed" - a 128 -> 128 + image step did not);
; the extension's driver polls the target every second, sizes the medium, posts
; the disk-inserted event, writes through, and ejects it (START STOP UNIT ->
; mac_scsi's ejected state; the next mount's pass through 0 ends that).
; History (2026-11-07, builds M6-flp/flp2): the virtual blocks carried a
; synthetic partition map with a copy of the disk's own driver, so the ROM's
; scan at boot mounted the image through the Apple HD driver - but that driver
; never looks at a target again (no icon without a restart, and an empty HFS
; entry made the Finder try to initialize it), see fantasy-mac.md 2026-11-08.
;
; FLOP_PREP: mount the open handle R8 (the Shell's) as the floppy. Output as
; DISK_PREP: R8 = 0 or an error code with R9 = the message; R10..R12 kept.
; ----------------------------------------------------------------------------

FLOP_PREP       INCRB
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R8, R0                  ; R0: the handle
                MOVE    EXC_ON, R1              ; unit 0's map is rewritten: the exchange's extents
                MOVE    0, @R1                  ; go (EXC_MOUNT at the end puts them back)
                MOVE    DISK_UNITS, R1          ; the disk must be mounted (its driver)
                MOVE    @R1, R1
                AND     0x0001, R1
                RBRA    _FP_NODISK, Z
                MOVE    DISK0_FDH, R1           ; on the same card as the disk (one engine unit)
                CMP     @R0, @R1
                RBRA    _FP_CARD, !Z
                MOVE    R0, R1                  ; the size: whole sectors, at least one
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R2                 ; R3:R2 the size in bytes
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R3
                MOVE    R2, R1
                AND     0x01FF, R1
                RBRA    _FP_FORMAT, !Z          ; not whole sectors: which format is it?
                CMP     0, R3
                RBRA    _FP_SZOK, !Z
                CMP     0, R2
                RBRA    _FP_BADSZ, Z
_FP_SZOK        MOVE    R2, R4                  ; R5:R4 = the floppy's sectors
                AND     0xFFFB, SR
                SHR     9, R4
                MOVE    R3, R5
                AND     0xFFFD, SR
                SHL     7, R5
                OR      R5, R4
                MOVE    R3, R5
                AND     0xFFFB, SR
                SHR     9, R5
                MOVE    FLP_SECTS, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1

                MOVE    FLP_ON, R1              ; the target is there since the disk's mount
                CMP     0, @R1                  ; (FLOP_BASE)
                RBRA    _FP_NODISK, Z
                MOVE    2, R8                   ; the medium GOES (sectors 0: MEDIUM NOT PRESENT)
                RSUB    SCSI_UNIT, 1            ; while the map changes; its return below raises
                ADD     1, R8                   ; mac_scsi's "medium changed" (only a 0 -> n
                MOVE    0, @R8++                ; transition does, 128 -> 128 + image did not:
                MOVE    0, @R8                  ; no icon on the first board test, 2026-11-08)

                ; unit 0's map: the floppy's extents behind the disk's (FILE_MAP's count word
                ; lands on the disk's last word - the disk's map is written again, which
                ; restores it), then the count = both
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_IDE, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    DISK0_N, R1
                MOVE    @R1, R6                 ; R6: the disk's extents
                AND     0xFFFD, SR
                SHL     2, R6                   ; R6: 4 x n = the word of the disk's last extent word
                MOVE    R0, R8
                MOVE    M2M$RAMROM_DATA, R9
                ADD     R6, R9
                MOVE    ENG_MAP_WORDS, R10
                SUB     R6, R10
                MOVE    2, R11                  ; the map + the card's FAT checked (mntchk.asm, 2027-01-02)
                RSUB    MAP_CHECKED, 1          ; R10: the floppy's extents
                MOVE    R9, R7
                MOVE    R10, R6
                CMP     0, R7
                RBRA    _FP_MAPERR, !Z
                MOVE    DISK0_FDH, R8
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    ENG_MAP_WORDS, R10
                RSUB    FAT32$FILE_MAP, 1       ; the disk's map again: R10 = its extents
                MOVE    R9, R7
                CMP     0, R7
                RBRA    _FP_MAPERR, !Z
                MOVE    DISK0_N, R1
                MOVE    R10, @R1
                ADD     R6, R10
                MOVE    M2M$RAMROM_DATA, R1
                MOVE    R10, @R1                ; word 0: all the extents
                MOVE    MAP0_N, R1              ; (kept for the exchange volume, 2026-12-23)
                MOVE    R10, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1

                ; the bases: the image at the disk's size rounded up to clusters, the virtual
                ; blocks behind the image; the engine's unit 0 ends there
                MOVE    DISK0_FDH, R1
                MOVE    @R1, R1                 ; the device handle
                ADD     FAT32$DEV_SECT_PER_CLUS, R1
                MOVE    @R1, R2                 ; R2: sectors per cluster
                SUB     1, R2                   ; R2: the mask
                MOVE    DISK0_SECTS, R1
                MOVE    @R1++, R4               ; R5:R4 = the disk's sectors + mask, masked
                MOVE    @R1, R5
                ADD     R2, R4
                ADDC    0, R5
                NOT     R2, R2
                AND     R2, R4
                MOVE    FLP_IBASE, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    FLP_SECTS, R1
                ADD     @R1++, R4
                ADDC    @R1, R5
                MOVE    FLP_VBASE, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    R4, R8                  ; MAP0_END = the floppy's end rounded up to clusters
                MOVE    R5, R9                  ; (the exchange volume's files start there)
                MOVE    R2, R3
                NOT     R3, R3                  ; R3: the mask (R2 holds its complement)
                ADD     R3, R8
                ADDC    0, R9
                AND     R2, R8
                MOVE    MAP0_END, R3
                MOVE    R8, @R3++
                MOVE    R9, @R3
                XOR     R8, R8
                RSUB    ENG_UNIT, 1             ; R8: unit 0's engine registers (window 0)
                ADD     1, R8
                MOVE    R4, @R8++               ; sectors lo, hi = the virtual blocks' start
                MOVE    R5, @R8

                ; the SCSI target: the two bases, then the sectors (128 + the image): the
                ; medium arrives, the Mac's driver mounts it (no restart)
                MOVE    2, R8
                RSUB    SCSI_UNIT, 1            ; R8: flags, sectors lo, hi (window 0)
                MOVE    R8, R1
                ADD     3, R1                   ; words 10/11 vbase, 12/13 ibase
                MOVE    R4, @R1++
                MOVE    R5, @R1++
                MOVE    FLP_IBASE, R2
                MOVE    @R2++, @R1++
                MOVE    @R2, @R1
                MOVE    FLP_SECTS, R2
                MOVE    @R2++, R3
                MOVE    @R2, R6
                ADD     128, R3
                ADDC    0, R6
                MOVE    R8, R1
                ADD     1, R1
                MOVE    R3, @R1++
                MOVE    R6, @R1

                ; the handle to its end (the Shell streams nothing)
                MOVE    R0, R8
                MOVE    R0, R9
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9, R9
                MOVE    R0, R10
                ADD     FAT32$FDH_SIZE_HI, R10
                MOVE    @R10, R10
                RSUB    FAT32$FILE_SEEK, 1
                RSUB    EXC_MOUNT, 1            ; the exchange volume behind the floppy (2026-12-23)
                XOR     R8, R8
                XOR     R9, R9
                RBRA    _FP_RET, 1

_FP_MAPERR      MOVE    M2M$RAMROM_4KWIN, R1    ; R7: the map's error
                MOVE    0, @R1
                CMP     FAT32$ERR_MAPSIZE, R7
                RBRA    _FP_FRAG, Z
                MOVE    R7, R8                  ; a FAT32 error or a check's verdict (2027-01-02)
                MOVE    MCK_MSG, R9
                MOVE    @R9, R9
                RBRA    _FP_RET, 1
_FP_FRAG        MOVE    DISK_E_FRAG, R8
                MOVE    DISK_ERR_FRAG, R9
                RBRA    _FP_RET, 1
_FP_NODISK      MOVE    FLP_E_NODISK, R8
                MOVE    FLP_ERR_NODISK, R9
                RBRA    _FP_RET, 1
_FP_CARD        MOVE    FLP_E_CARD, R8
                MOVE    FLP_ERR_CARD, R9
                RBRA    _FP_RET, 1
_FP_FORMAT      MOVE    R0, R8                  ; a Disk Copy 4.2 file: the name length at byte 0
                XOR     R9, R9                  ; (at most 63) and the magic $0100 at byte $52
                XOR     R10, R10
                RSUB    FDH_RDW, 1
                CMP     0, R11
                RBRA    _FP_BADSZ, !Z
                AND     0xFF00, R10
                CMP     R10, 0x3F00
                RBRA    _FP_NDIF, N             ; 63 < the length: not DC42
                MOVE    0x52, R9
                XOR     R10, R10
                RSUB    FDH_RDW, 1
                CMP     0, R11
                RBRA    _FP_BADSZ, !Z
                CMP     0x0100, R10
                RBRA    _FP_NDIF, !Z
                MOVE    FLP_E_DC42, R8
                MOVE    FLP_ERR_DC42, R9
                RBRA    _FP_RET, 1
_FP_NDIF        MOVE    FLP_E_NDIF, R8
                MOVE    FLP_ERR_NDIF, R9
                RBRA    _FP_RET, 1
_FP_BADSZ       MOVE    DISK_E_SIZE, R8
                MOVE    DISK_ERR_SIZE, R9
_FP_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; FLOP_AWAY: the floppy target goes away (SCSI unit 2 flags 0, FLP_ON 0, the
; unit bit). Registers preserved.
FLOP_AWAY       INCRB
                MOVE    R8, R0
                MOVE    2, R8
                RSUB    SCSI_UNIT, 1
                MOVE    0, @R8
                MOVE    R0, R8
                MOVE    FLP_ON, R0
                MOVE    0, @R0
                MOVE    MCK_V2, R0              ; out of the overlap check (mntchk.asm, 2027-01-02)
                MOVE    0, @R0
                MOVE    DISK_UNITS, R0
                AND     0xFFFB, @R0
                DECRB
                RET

; FLOP_BASE (2026-11-07/08): with the disk mounted (DISK0_*), the floppy target
; comes up as a removable drive WITHOUT a medium (0 sectors: the ROM's scan at boot
; skips it, the extension's driver polls it), ibase = vbase = the disk's sectors
; rounded up to a cluster (beyond the engine's count: the firmware serves them).
; Registers preserved.
FLOP_BASE       INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    FLP_SECTS, R1
                MOVE    0, @R1++
                MOVE    0, @R1++
                MOVE    0, @R1                  ; FLP_DRVOK: the disk's driver is looked up again
                MOVE    DISK0_FDH, R1
                MOVE    @R1, R1                 ; the device handle
                ADD     FAT32$DEV_SECT_PER_CLUS, R1
                MOVE    @R1, R2                 ; R2: sectors per cluster
                SUB     1, R2                   ; R2: the mask
                MOVE    DISK0_SECTS, R1
                MOVE    @R1++, R4               ; R5:R4 = the disk's sectors + mask, masked
                MOVE    @R1, R5
                ADD     R2, R4
                ADDC    0, R5
                NOT     R2, R2
                AND     R2, R4
                MOVE    FLP_IBASE, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    FLP_VBASE, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    2, R8
                RSUB    SCSI_UNIT, 1            ; R8: flags, sectors lo, hi, vbase lo, hi, ibase lo, hi
                MOVE    R8, R1
                ADD     1, R1
                MOVE    0, @R1++                ; no medium
                MOVE    0, @R1++
                MOVE    R4, @R1++
                MOVE    R5, @R1++
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    SCSI_FL_PRESENT, @R8
                MOVE    DISK_UNITS, R1
                OR      0x0004, @R1
                MOVE    FLP_ON, R1
                MOVE    1, @R1
_FB_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; FDH_RDW: the big-endian 16-bit word at byte position R10:R9 of the open file
; R8 -> R10; R11 = 0 or a FAT32 error (EOF counts). R8, R9 preserved.
FDH_RDW         INCRB
                MOVE    R9, R0
                RSUB    FAT32$FILE_SEEK, 1
                MOVE    R9, R11
                CMP     0, R11
                RBRA    _FRW_RET, !Z
                RSUB    FAT32$FILE_RB, 1        ; the high byte
                MOVE    R10, R11
                CMP     0, R11
                RBRA    _FRW_RET, !Z
                MOVE    R9, R2
                AND     0xFFFD, SR
                SHL     8, R2
                RSUB    FAT32$FILE_RB, 1        ; the low byte
                MOVE    R10, R11
                OR      R9, R2
                MOVE    R2, R10
_FRW_RET        MOVE    R0, R9
                DECRB
                RET

FLP_E_NODISK    .EQU    0x0E04
FLP_E_CARD      .EQU    0x0E05
FLP_ERR_NODISK  .ASCII_W "Mount the Disk: image first: the\nfloppy sits behind it.\n"
FLP_ERR_CARD    .ASCII_W "The floppy image must be on the\ncard of the Disk: image.\n"
FLP_E_DC42      .EQU    0x0E08
FLP_E_NDIF      .EQU    0x0E09
FLP_ERR_DC42    .ASCII_W "A Disk Copy 4.2 image: strip its\n84-byte header (dd bs=84 skip=1).\n"
FLP_ERR_NDIF    .ASCII_W "Not a raw floppy image: this line\ntakes raw and Disk Copy 4.2 files.\n"

; ----------------------------------------------------------------------------
; M4 bench: a minimal ATA server for the IDE board, so that a unit announced by
; the serial 'D' (no image, engine off) answers the Macintosh ROM: READ SECTORS
; delivers zero sectors - sector 0 with an Apple Driver Descriptor Record ("ER",
; 512-byte blocks, 4096 blocks, no driver) so the ROM reads on and gives up
; cleanly - WRITE SECTORS swallows the data, anything else is aborted (ERR/ABRT).
; One time slice per HANDLE_CORE_IO (the ide_board.vhd firmware interface:
; events word, task file, buffer, commit). Registers preserved.
; ----------------------------------------------------------------------------
IDE_EVENTS      .EQU    0x8100                  ; toggles: 0 command, 1 buffer done, 2 reset, 3 ack
IDE_TF_CMD      .EQU    0x8101
IDE_TF_SCNT     .EQU    0x8103
IDE_TF_LBA0     .EQU    0x8104
IDE_NSTAT       .EQU    0x8110
IDE_NERR        .EQU    0x8111
IDE_NFLAGS      .EQU    0x8112
IDE_COMMIT      .EQU    0x811F

ATA_STEP        INCRB
                MOVE    M2M$RAMROM_DEV, R0      ; the device registers as they were
                MOVE    @R0, R6
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R7
                MOVE    MAC_DEV_IDE, @R0
                MOVE    0, @R1
                MOVE    IDE_EVENTS, R0
                MOVE    @R0, R1                 ; R1: the events now
                MOVE    ATA_LAST_EV, R2
                MOVE    @R2, R3
                XOR     R1, R3                  ; R3: the toggles since the last look
                MOVE    R1, @R2
                MOVE    R3, R4
                AND     0x0004, R4              ; a reset: forget the command
                RBRA    _AS_NORST, Z
                MOVE    ATA_LEFT, R4
                MOVE    0, @R4
_AS_NORST       MOVE    R3, R4
                AND     0x0001, R4              ; a command
                RBRA    _AS_CMD, !Z
                MOVE    R3, R4
                AND     0x0002, R4              ; a buffer done
                RBRA    _AS_BUF, !Z
                RBRA    _AS_RET, 1

_AS_CMD         MOVE    IDE_TF_SCNT, R0
                MOVE    @R0, R1
                AND     0x00FF, R1
                RBRA    _AS_CNT, !Z
                MOVE    256, R1
_AS_CNT         MOVE    ATA_LEFT, R0
                MOVE    R1, @R0
                MOVE    IDE_TF_LBA0, R0         ; the LBA, 28 bits (the floppy's virtual blocks
                MOVE    @R0++, R1               ; lie behind a disk of up to 8 GB, 2026-11-07)
                AND     0x00FF, R1
                MOVE    @R0++, R2
                AND     0x00FF, R2
                AND     0xFFFD, SR
                SHL     8, R2
                OR      R2, R1
                MOVE    ATA_LBA_LO, R2
                MOVE    R1, @R2
                MOVE    @R0++, R1
                AND     0x00FF, R1
                MOVE    @R0, R2                 ; device/head: bit 4 the unit, 3..0 LBA 27..24
                MOVE    R2, R3
                AND     0x000F, R2
                AND     0xFFFD, SR
                SHL     8, R2
                OR      R2, R1
                MOVE    ATA_LBA_HI, R2
                MOVE    R1, @R2
                AND     0x0010, R3
                MOVE    ATA_UNIT, R2
                MOVE    R3, @R2
                MOVE    IDE_TF_CMD, R0
                MOVE    @R0, R1
                AND     0x00FF, R1
                MOVE    ATA_WRITE, R0
                MOVE    0, @R0
                CMP     0x0020, R1              ; READ SECTORS
                RBRA    _AS_RDSEC, Z
                CMP     0x0030, R1              ; WRITE SECTORS
                RBRA    _AS_WRSEC, Z
                MOVE    0x0051, R1              ; anything else: ERR, ABRT
                MOVE    0x0004, R2
                MOVE    0, R3
                RSUB    ATA_COMMIT, 1
                RBRA    _AS_RET, 1
_AS_WRSEC       MOVE    1, @R0                  ; the CPU fills the buffer
                MOVE    0x0058, R1
                MOVE    0, R2
                MOVE    1, R3                   ; flags: CPU -> buffer
                RSUB    ATA_COMMIT, 1
                RBRA    _AS_RET, 1

_AS_BUF         MOVE    ATA_LEFT, R0            ; a sector went through
                CMP     0, @R0
                RBRA    _AS_RET, Z              ; (the END flag ended a read already)
                MOVE    ATA_WRITE, R1
                CMP     0, @R1
                RBRA    _AS_RDSEC, Z            ; read: the next sector
                SUB     1, @R0                  ; write: one less to take
                CMP     0, @R0
                RBRA    _AS_WRMORE, !Z
                MOVE    0x0050, R1              ; all taken: ready
                MOVE    0, R2
                MOVE    0, R3
                RSUB    ATA_COMMIT, 1
                RBRA    _AS_RET, 1
_AS_WRMORE      MOVE    0x0058, R1
                MOVE    0, R2
                MOVE    1, R3
                RSUB    ATA_COMMIT, 1
                RBRA    _AS_RET, 1

                ; a sector for the CPU (bank 3, B3_AS_RDSEC, 2026-12-17): zeros, the DDR in
                ; sector 0 - or one of the floppy target's 128 virtual blocks: the synthetic
                ; partition map with the disk's driver, so that the ROM boots a floppy image
_AS_RDSEC       RSUB    AS_RDSEC_B3, 1          ; (a stub reached by RSUB: FAR_CALL's return pops the
                                                ; caller's address - inline, it returned out of ATA_STEP
                                                ; without the commit, every SCSI command then stalled)
                MOVE    AS_EXC, R0              ; the exchange volume's metadata (bank 3 found the
                CMP     0, @R0                  ; block, bank 5 builds it, 2026-12-23)
                RBRA    _AS_NODDR, Z
                MOVE    0, @R0
                RSUB    EXC_RDSEC, 1
_AS_NODDR       MOVE    ATA_LBA_LO, R0
                MOVE    ATA_LBA_HI, R1
                ADD     1, @R0                  ; the next sector
                ADDC    0, @R1
                MOVE    ATA_LEFT, R0
                SUB     1, @R0
                MOVE    0, R3
                CMP     0, @R0
                RBRA    _AS_RDC, !Z
                MOVE    8, R3                   ; the last one: END
_AS_RDC         MOVE    0x0058, R1
                MOVE    0, R2
                RSUB    ATA_COMMIT, 1

_AS_RET         MOVE    M2M$RAMROM_DEV, R0
                MOVE    R6, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R7, @R0
                DECRB
                RET

; ATA_COMMIT: status R1, error R2, flags R3 to the board (IDE device, window 0
; selected) and wait for the acknowledge toggle (bit 3). R0..R3 clobbered.
ATA_COMMIT      MOVE    IDE_NSTAT, R0
                MOVE    R1, @R0
                MOVE    IDE_NERR, R0
                MOVE    R2, @R0
                MOVE    IDE_NFLAGS, R0
                MOVE    R3, @R0
                MOVE    IDE_COMMIT, R0
                MOVE    1, @R0
                MOVE    IDE_EVENTS, R0
                MOVE    ATA_LAST_EV, R1
                MOVE    2000, R2
_AC_W           MOVE    @R0, R3
                XOR     @R1, R3
                AND     0x0008, R3
                RBRA    _AC_ACK, !Z
                SUB     1, R2
                RBRA    _AC_W, !Z
                RET                             ; (no acknowledge: cannot happen)
_AC_ACK         XOR     0x0008, @R1
                RET

; ENG_UNIT: R8 = unit -> R8 = the address of its engine registers in the IDE
; device's window 0 (selected). SCSI_UNIT: the same for the SCSI device's words
; (flags, sectors lo, sectors hi). Other registers preserved.
ENG_UNIT        INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_IDE, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                CMP     0, R8
                RBRA    _EU_0, Z
                MOVE    IDE_ENG_U1, R8
                DECRB
                RET
_EU_0           MOVE    IDE_ENG_U0, R8
                DECRB
                RET

SCSI_UNIT       INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_SCSI, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                CMP     0, R8
                RBRA    _SU_0, Z
                CMP     2, R8
                RBRA    _SU_2, Z
                CMP     3, R8
                RBRA    _SU_3, Z
                MOVE    SCSI_U1, R8
                DECRB
                RET
_SU_2           MOVE    SCSI_U2, R8             ; the floppy target (2026-11-07): word 7 flags, 8/9
                DECRB                           ; sectors, 10/11 vbase, 12/13 ibase
                RET
_SU_3           MOVE    SCSI_U3, R8             ; the exchange target (2026-12-23)
                DECRB
                RET
_SU_0           MOVE    SCSI_U0, R8
                DECRB
                RET

ROM_AUTO_NAME   .ASCII_W "/megamac/quadra800.rom" ; = globals.vhd MAC_ROM_NAME (C_CRTROMS_AUTO_NAMES)

; The "ROM:" line and the framework's status poll (2026-11-15): while the menu is open,
; OPT_MENU_GETKEY polls every manual CRT/ROM device's CSR STATUS (CRTROM_MLST_GET) and
; flips the line's "loaded" flag (CRTROM_MAN_LDF) when it differs - a line it thinks
; was loaded gets its %s replaced by the item buffer's content, which held the rendered
; default (" ROM:<Load>") and gave " ROM: ROM:<Load>" (seen 2026-11-15; since 2026-10-25,
; when MAC_RELEASE started leaving the ROM loader's STATUS at OK). So PREP_START names the
; line after the auto-loaded ROM (the flag set with the name, as DISK_AUTO_NAME does;
; without a ROM file the line flips to "loaded" with an empty name - the Mac is released
; as before either way). The three disk lines share the IDE board: it keeps the STATUS
; per line (ide_board.vhd q_lst) and DISK_AUTO writes OK.
; MAC_HOLD / MAC_RELEASE: the Macintosh held in reset / released, through the ROM
; loader's request register (the Mac is held while it says "loading": mega65.vhd
; main_rom_hold). PREP_START holds it across the start-up mounts, whose resets are
; skipped meanwhile (MAC_HELD), so the Mac starts ONCE at power-up (it used to
; start three times: after the ROM load and after each mount, 2026-10-25). Holding
; the whole core (M2M$CSR_RESET) instead stalls the firmware: the mounts' accesses
; to the IDE board wait for the core's acknowledge.
MAC_HOLD        INCRB
                MOVE    CRTROM_CSR_ST_LDNG, R1
                RBRA    _MH_SET, 1
MAC_RELEASE     INCRB
                MOVE    CRTROM_CSR_ST_OK, R1
_MH_SET         MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_ROM, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    CRTROM_CSR_4KWIN, @R0
                MOVE    CRTROM_CSR_STATUS, R0
                MOVE    R1, @R0
                MOVE    MAC_HELD, R0
                CMP     CRTROM_CSR_ST_LDNG, R1
                RBRA    _MH_1, Z
                MOVE    0, @R0
                DECRB
                RET
_MH_1           MOVE    1, @R0
                DECRB
                RET

; MAC_RESET: the core into reset for ~10 ms and out (the ROM boots again); nothing
; while the Mac is held (MAC_HOLD)
MAC_RESET       INCRB
                MOVE    MAC_HELD, R0
                CMP     0, @R0
                RBRA    _MR_RET, !Z
                MOVE    M2M$CSR, R0
                OR      M2M$CSR_RESET, @R0
                MOVE    3, R2
_MR_D           MOVE    0xFFFF, R1
_MR_D1          SUB     1, R1
                RBRA    _MR_D1, !Z
                SUB     1, R2
                RBRA    _MR_D, !Z
                AND     M2M$CSR_UN_RESET, @R0
                RSUB    TRF_RESTORE, 1          ; the reset cleared the trace filters
_MR_RET         DECRB
                RET

; the IDE board's firmware registers (ide_board.vhd, window 0 of MAC_DEV_IDE)
IDE_CTRL        .EQU    0x8118                  ; bit 0 master, 1 board enabled, 2 slave
IDE_ENG_U0      .EQU    0x8120                  ; sector engine, unit 0: mode, sectors
IDE_ENG_U1      .EQU    0x8128                  ; lo/hi, base lo/hi, shift, mult, geom
ENG_SKIP0       .EQU    0x8138                  ; unit 0/1: blocks in front of the image
ENG_MODE_OFF    .EQU    0
ENG_MODE_FILE   .EQU    1                       ; (bit 2: the SD slot)
ENG_MAP_WORDS   .EQU    2048                    ; the extent map of a unit (window 1)
; the SCSI targets' configuration (mega65.vhd, window 0 of MAC_DEV_SCSI)
SCSI_U0         .EQU    0x8000                  ; flags, sectors lo, sectors hi
SCSI_U1         .EQU    0x8003
SCSI_U2         .EQU    0x8007                  ; the floppy target (word 6 is the read-only state)
SCSI_U3         .EQU    0x8012                  ; the exchange target (2026-12-23): flags, sectors lo/hi, vbase lo/hi, vcount, ibase lo/hi
SCSI_STATE      .EQU    0x8006                  ; the read-only state word (mac_scsi state_o): bits 1..0 locked, 3..2 medium, 5..4 ejected
                                                ; of the disk / the CD; 7..6 ejected, 9..8 medium, 11..10 locked of the floppy / the inbox
SCSI_FL_PRESENT .EQU    1
SCSI_FL_CDROM   .EQU    2
SCSI_FL_WPROT   .EQU    4
SCSI_RAW        .EQU    0x800E                  ; cue/bin (2026-12-04): the CD image's sector kind (0 ISO,
SCSI_RBASE      .EQU    0x8010                  ; 1 MODE1/2352, 2 MODE2/2352, 3 MODE2/2336), block 0's byte lo/hi
DISK_E_SIZE     .EQU    0x0E01
DISK_E_FRAG     .EQU    0x0E02
ROM_E_LOAD      .EQU    0x0E04                  ; 2026-12-11: the hardware ROM loader failed
ROM_ERR_LOAD    .ASCII_W "The ROM did not load.\n"
; the error screen is 38 columns wide inside at 640x480 (2026-11-15: the CD line wrapped mid-word at 800x600): every line under 37
DISK_ERR_SIZE   .ASCII_W "The image is not a whole number of\n512-byte sectors.\n"
DISK_ERR_FRAG   .ASCII_W "The image is too fragmented (more\nthan 511 extents): copy it to a\nfreshly formatted card.\n"
DISK_ERR_FAT    .ASCII_W "Reading the image's cluster chain\nfailed.\n"
CD_E_CUE        .EQU    0x0E0A                  ; cue/bin (2026-12-04)
CD_E_FILE       .EQU    0x0E0B
CD_ERR_CUE      .ASCII_W "Not a cue this core reads: one\nBINARY FILE, a data TRACK first.\n"
CD_ERR_FILE     .ASCII_W "The cue's FILE is missing.\n"

; BROWSE_EXTRA (M2M-UPSTREAM cfg-strings): entries of the browser that are no
; files. Input: R8 index, R9 context, R10 group, R11 slot; output: R8 = 0 (no
; more entries), R9 id; R10..R12 preserved. Here (2026-12-04): one entry,
; "<No disk>", at the top of the CD: and Floppy: lines' browsers - chosen, it
; reaches PREP_LOAD_IMAGE as an empty handle with SF_VIRTUAL set, which ejects
; the line's medium (DISK_EJECT / FLOP_EJECT) instead of mounting a file.
BROWSE_EXTRA    CMP     0, R8
                RBRA    _BX_NONE, !Z
                CMP     MAC_OPTM_G_CD, R10
                RBRA    _BX_YES, Z
                CMP     MAC_OPTM_G_FLP, R10
                RBRA    _BX_YES, Z
_BX_NONE        XOR     R8, R8
                XOR     R9, R9
                RET
_BX_YES         MOVE    NODISK_NAME, R8
                XOR     R9, R9
                RET
NODISK_NAME     .ASCII_W "<No disk>"

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom tasks
; ----------------------------------------------------------------------------

; PREP_AUTOLOAD (M2M-UPSTREAM pre-autoload, M5 2026-10-26): right before the shell
; loads the ROMs; the home card is mounted and the settings file read. The boot
; picture /megamac/splash.bin goes into the VRAM and onto the screen (SPLASH_LOAD,
; code bank BANK_MAC), so the ROM load and the mounts show the logo instead of a
; black screen. No registers in or out.
PREP_AUTOLOAD   RSUB    SPLASH_LOAD, 1
                RET

; PREP_START: right before the core starts. M4: the images with the fixed names
; /megamac/disk.img and /megamac/cd.iso on the card of the settings file are
; mounted (DISK_PREP), so that a card with them boots without the menu; the
; "Disk:"/"CD:" lines replace them. A missing file is fine. R8 = R9 = 0: OK.
; (2026-12-11: the body is B3_PREP_START in bank 3, the stub is next to SPLASH_LOAD; the
; ROM file is loaded by hardware there, ROM_LOAD, before the mounts)

; OSM_HEAP_READY (M2M-UPSTREAM auto-names, from HELP_MENU right after OPTM_HEAP is set, at
; every menu open): the names of the images mounted at the start into their lines, once
; (AUTO_NAMES[id] = the path, 0 = none/done; filled by PREP_START and DISK_AUTO, which run
; before the first menu open, when OPTM_HEAP is still 0 and DISK_AUTO_NAME would do nothing
; - 2026-11-15: that is why the lines never showed their names, and why they read
; " Disk: Disk:<Load>" once the load STATUS said "loaded"). Preserves all registers.
OSM_HEAP_READY  INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                XOR     R2, R2                  ; R2: the id
_OHR_LOOP       MOVE    AUTO_NAMES, R3
                ADD     R2, R3
                MOVE    @R3, R8                 ; the path
                RBRA    _OHR_NEXT, Z
                MOVE    0, @R3                  ; once
                MOVE    R2, R9
                RSUB    DISK_AUTO_NAME, 1
_OHR_NEXT       ADD     1, R2
                CMP     4, R2
                RBRA    _OHR_LOOP, !Z
                MOVE    R0, R8
                MOVE    R1, R9
                DECRB
                RET

; DISK_DEV: R8 = the unit (0 Disk, 1 CD, 2 Floppy) -> R8 = its menu line's QNICE device
DISK_DEV        CMP     1, R8
                RBRA    _DD_CD, Z
                CMP     2, R8
                RBRA    _DD_FLP, Z
                MOVE    MAC_DEV_IDE, R8
                RET
_DD_CD          MOVE    MAC_DEV_IDE1, R8
                RET
_DD_FLP         MOVE    MAC_DEV_IDE2, R8
                RET

; DISK_AUTO_NAME: the "Disk:"/"CD:" line shows an auto-mounted image like a manual
; load (2026-10-29; before, the lines read "<Load>" after every start although the
; images were mounted): CRTROM_MAN_LDF[R9] = 1 and the file name (after the last
; '/') in the item's OPTM_HEAP buffer, the way shell.asm's HANDLE_MOUNTING does it
; (_HM_SDMOUNTED3..5: (vdrives + submenus + id) * @SCR$OSM_O_DX, at most the width
; - 2 characters, one more triggers the ellipsis, the "%s is replaced" flag in the
; buffer's last word = 0). R8 = the path, R9 = the manual load id (1 Disk, 2 CD).
; Registers preserved.
DISK_AUTO_NAME  INCRB
                MOVE    R8, R0                  ; R0: the path
                MOVE    R9, R1                  ; R1: the id
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    OPTM_HEAP, R4
                MOVE    @R4, R4                 ; R4: the heap (0: no menu yet)
                RBRA    _DAN_RET, Z
                MOVE    CRTROM_MAN_LDF, R5
                ADD     R1, R5
                MOVE    1, @R5                  ; loaded
                MOVE    R0, R5                  ; R5: the name = after the last '/'
                MOVE    R0, R6
_DAN_BN         CMP     0, @R6
                RBRA    _DAN_BN1, Z
                CMP     0x002F, @R6             ; '/'
                RBRA    _DAN_BN2, !Z
                MOVE    R6, R5
                ADD     1, R5
_DAN_BN2        ADD     1, R6
                RBRA    _DAN_BN, 1
_DAN_BN1        MOVE    VDRIVES_NUM, R8
                MOVE    @R8, R8
                MOVE    OPTM_SCOUNT, R9
                ADD     @R9, R8
                ADD     R1, R8                  ; vdrives + submenus + id
                MOVE    SCR$OSM_O_DX, R9
                MOVE    @R9, R9                 ; R9: the line's width
                SYSCALL(mulu, 1)                ; R10: the buffer's offset
                ADD     R10, R4                 ; R4: the item's buffer
                MOVE    R9, R6
                SUB     2, R6                   ; R6: the longest name
                MOVE    R5, R8
                SYSCALL(strlen, 1)              ; R9: the name's length
                MOVE    R9, R7
                CMP     R7, R6                  ; longer than the frame?
                RBRA    _DAN_LONG, N            ; yes
                MOVE    R5, R8
                MOVE    R4, R9
                SYSCALL(strcpy, 1)
                RBRA    _DAN_FLAG, 1
_DAN_LONG       MOVE    R5, R8                  ; the longest + 1: the ellipsis
                MOVE    R4, R9
                MOVE    R6, R10
                ADD     1, R10
                SYSCALL(memcpy, 1)
                ADD     R10, R9
                MOVE    0, @R9
_DAN_FLAG       MOVE    SCR$OSM_O_DX, R8        ; "%s is replaced" = 0
                MOVE    @R8, R8
                SUB     1, R8
                ADD     R4, R8
                MOVE    0, @R8
_DAN_RET        MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                DECRB
                RET

DISK_AUTO_DISK  .ASCII_W "/megamac/disk.img"
DISK_AUTO_CD    .ASCII_W "/megamac/cd.iso"
DISK_AUTO_FLP   .ASCII_W "/megamac/floppy.img"

; ----------------------------------------------------------------------------
; PRAM persistence (M4): the Macintosh's 256 PRAM bytes live in the RTC chip
; model (mac_rtc.vhd); the firmware reaches them through the window of
; MAC_DEV_PRAM (mac_pram_bridge.vhd): word 0 = the command (bits 7..0 the byte
; address, bits 10..8 the operation: 0 read, 1 write, 2 set the seconds, 3 clear
; the dirty flag, 4 seed the seconds from the MEGA65's clock), read back bit 0 =
; busy; word 1 the byte; word 2 bit 0 = dirty (the Macintosh wrote PRAM); words
; 6..9 the MEGA65 clock (hours/minutes, month/day, weekday/year, seconds; BCD)
; and word 5 bit 0 whether it is valid. The log line: "PRAM: clock valid 1
; WWYY MMDD hhmm <Macintosh seconds>".
; PRAM_LOAD (at start): /megamac/pram.bin from the home card into the chip, then
; the seed. PRAM_STEP (every main-loop slice): a dirty PRAM arms a timer; one
; second after the last write the 256 bytes go to the file (created when it is
; missing), so the Macintosh's settings survive a bitstream load.
; ----------------------------------------------------------------------------

PRAM_QUIET      .EQU    763                     ; IO$CYC_MID ticks: ~1 s
PRAM_OP_RD      .EQU    0x0000
PRAM_OP_WR      .EQU    0x0100
PRAM_OP_CLR     .EQU    0x0300
PRAM_OP_SEED    .EQU    0x0400

; PRAM_OP: one operation on the window. R8 = command word (operation | address),
; R9 = the byte to write. Returns R8 = the byte read. Selects the window.
PRAM_OP         INCRB
                MOVE    R8, R2
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_PRAM, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    R0, R1
                ADD     1, R1
                MOVE    R9, @R1                 ; the data byte first
                MOVE    R2, @R0                 ; the command starts it
_PRAM_OP_W      MOVE    @R0, R2
                AND     1, R2
                RBRA    _PRAM_OP_W, !Z          ; until not busy
                MOVE    @R1, R8
                DECRB
                RET

; PRAM_LOAD: the PRAM file into the chip, the dirty flag cleared, the seconds
; seeded from the MEGA65's clock. Registers preserved.
PRAM_LOAD       INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    R12, R4
                RSUB    SDC$HOMEDEV, 1          ; R8: device handle, R9: 0 = mounted
                CMP     0, R9
                RBRA    _PRL_SEED, !Z
                MOVE    PRAM_FDH, R9
                MOVE    PRAM_FILE, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _PRL_NOFILE, !Z
                XOR     R5, R5                  ; R5: the address
_PRL_LOOP       MOVE    PRAM_FDH, R8
                SYSCALL(f32_fread, 1)           ; R9: the byte, R10: 0 = OK
                CMP     0, R10
                RBRA    _PRL_SHORT, !Z
                MOVE    PRAM_COPY, R8           ; the copy the save compares with
                ADD     R5, R8
                MOVE    R9, @R8
                MOVE    R5, R8
                OR      PRAM_OP_WR, R8
                RSUB    PRAM_OP, 1
                ADD     1, R5
                CMP     256, R5
                RBRA    _PRL_LOOP, !Z
                MOVE    PRAM_OP_CLR, R8
                RSUB    PRAM_OP, 1
                MOVE    PRAM_STR_LOADED, R8
                SYSCALL(puts, 1)
                RBRA    _PRL_SEED, 1
_PRL_SHORT      MOVE    PRAM_STR_SHORT, R8      ; a short file: the rest stays as it is
                SYSCALL(puts, 1)
                RBRA    _PRL_SEED, 1
_PRL_NOFILE     MOVE    PRAM_STR_NOFILE, R8
                SYSCALL(puts, 1)
_PRL_SEED       MOVE    PRAM_OP_SEED, R8        ; the clock (nothing when it is not valid)
                RSUB    PRAM_OP, 1
                MOVE    M2M$RAMROM_DATA, R5     ; (PRAM_OP left the window selected)
                ADD     5, R5
                MOVE    PRAM_STR_CLOCK, R8
                SYSCALL(puts, 1)
                MOVE    @R5++, R8               ; valid
                AND     1, R8
                ADD     0x0030, R8
                SYSCALL(putc, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @R5++, R6               ; word 6: hours, minutes
                MOVE    @R5++, R7               ; word 7: month, day
                MOVE    @R5, R8                 ; word 8: weekday, year
                SYSCALL(puthex, 1)
                MOVE    R7, R8
                SYSCALL(puthex, 1)
                MOVE    R6, R8
                SYSCALL(puthex, 1)
                MOVE    M2M$RAMROM_DATA, R5
                ADD     4, R5
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @R5, R8                 ; the Macintosh seconds, high word
                SYSCALL(puthex, 1)
                SUB     1, R5
                MOVE    @R5, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    PRAM_ARMED, R5
                MOVE    0, @R5
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R4, R12
                DECRB
                RET

; PRAM_STEP: from HANDLE_CORE_IO. Registers preserved.
PRAM_STEP       INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    M2M$RAMROM_DEV, R2
                MOVE    MAC_DEV_PRAM, @R2
                MOVE    M2M$RAMROM_4KWIN, R2
                MOVE    0, @R2
                MOVE    M2M$RAMROM_DATA, R2
                ADD     2, R2
                MOVE    @R2, R2                 ; dirty?
                AND     1, R2
                RBRA    _PRS_QUIET, Z
                MOVE    PRAM_OP_CLR, R8         ; yes: clear it (the next write sets it
                RSUB    PRAM_OP, 1              ; again), arm, remember when
                MOVE    PRAM_ARMED, R2
                MOVE    1, @R2
                MOVE    IO$CYC_MID, R2
                MOVE    PRAM_MARK, R3
                MOVE    @R2, @R3
                RBRA    _PRS_RET, 1
_PRS_QUIET      MOVE    PRAM_ARMED, R2
                CMP     0, @R2
                RBRA    _PRS_RET, Z
                MOVE    IO$CYC_MID, R3
                MOVE    @R3, R3
                MOVE    PRAM_MARK, R4
                SUB     @R4, R3
                CMP     PRAM_QUIET, R3
                RBRA    _PRS_RET, N             ; (PRAM_QUIET > elapsed)
                MOVE    0, @R2
                RSUB    PRAM_SAVE, 1
_PRS_RET        MOVE    R0, R8
                MOVE    R1, R9
                DECRB
                RET

; PRAM_SAVE: the 256 bytes into /megamac/pram.bin on the home card when any of
; them differs from the copy of the last load/save (the Macintosh writes PRAM
; bytes with their old values at every boot - unprotect, write, protect - and
; those need no file write), the file created when it is missing. The changed
; bytes go to the serial log ("aa:vv"). Registers preserved; errors logged.
PRAM_SAVE       INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    R12, R4
                XOR     R5, R5                  ; R5: the address
                XOR     R6, R6                  ; R6: something changed
_PRV_CMP        MOVE    R5, R8
                RSUB    PRAM_OP, 1              ; (PRAM_OP_RD) R8: the byte
                MOVE    PRAM_COPY, R7
                ADD     R5, R7
                CMP     @R7, R8
                RBRA    _PRV_SAME, Z
                MOVE    R8, @R7
                MOVE    1, R6
                MOVE    R8, R7
                MOVE    R5, R8
                SYSCALL(puthex, 1)
                MOVE    0x003A, R8
                SYSCALL(putc, 1)
                MOVE    R7, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
_PRV_SAME       ADD     1, R5
                CMP     256, R5
                RBRA    _PRV_CMP, !Z
                CMP     0, R6
                RBRA    _PRV_RET, Z             ; nothing changed: no file write
                RSUB    SDC$HOMEDEV, 1          ; R8: device handle, R9: 0 = mounted
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                MOVE    R8, R5                  ; R5: the device
                MOVE    PRAM_FDH, R9
                MOVE    PRAM_FILE, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _PRV_WRITE, Z
                ; create it: the directory current, a parameter block, the entry,
                ; a handle, the size
                MOVE    R5, R8
                MOVE    PRAM_DIR, R9
                XOR     R10, R10
                SYSCALL(f32_cd, 1)
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                MOVE    PRAM_PB, R8
                MOVE    FAT32$PB_SIZE, R9
                XOR     R10, R10
                SYSCALL(memset, 1)
                MOVE    PRAM_PB, R6
                MOVE    R5, @R6++               ; PB_DEV
                MOVE    R5, R7
                ADD     FAT32$DEV_AD_1STCLUS_LO, R7
                MOVE    @R7++, @R6++            ; PB_DIR: the current directory
                MOVE    @R7, @R6++
                MOVE    PRAM_NAME, @R6++        ; PB_NAME
                MOVE    FAT32$FA_ARCHIVE, @R6++ ; PB_ATTR
                MOVE    0x0021, @R6             ; PB_DATE: 1980-01-01
                MOVE    PRAM_PB, R8
                RSUB    FAT32$W_CREATE, 1
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                MOVE    PRAM_PB, R8
                MOVE    PRAM_FDH, R9
                RSUB    FAT32$W_FDH, 1
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                MOVE    PRAM_FDH, R8
                MOVE    PRAM_PB, R9
                MOVE    256, R10
                XOR     R11, R11
                RSUB    FAT32$W_SETSIZE, 1      ; (position 0 afterwards)
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
_PRV_WRITE      XOR     R5, R5                  ; R5: the address
_PRV_LOOP       MOVE    PRAM_COPY, R7
                ADD     R5, R7
                MOVE    @R7, R9
                MOVE    PRAM_FDH, R8
                SYSCALL(f32_fwrite, 1)          ; R9: 0 = OK
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                ADD     1, R5
                CMP     256, R5
                RBRA    _PRV_LOOP, !Z
                MOVE    PRAM_FDH, R8
                SYSCALL(f32_fflush, 1)
                CMP     0, R9
                RBRA    _PRV_ERR, !Z
                MOVE    PRAM_STR_SAVED, R8
                SYSCALL(puts, 1)
                RBRA    _PRV_RET, 1
_PRV_ERR        MOVE    PRAM_STR_ERR, R8
                SYSCALL(puts, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
_PRV_RET        MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R4, R12
                DECRB
                RET

PRAM_FILE       .ASCII_W "/megamac/pram.bin"
PRAM_DIR        .ASCII_W "/megamac"
PRAM_NAME       .ASCII_W "pram.bin"
PRAM_STR_LOADED .ASCII_W "PRAM: loaded\n"
PRAM_STR_SHORT  .ASCII_W "PRAM: short file\n"
PRAM_STR_NOFILE .ASCII_W "PRAM: no file\n"
PRAM_STR_SAVED  .ASCII_W "PRAM: saved\n"
PRAM_STR_ERR    .ASCII_W "PRAM: save failed "
PRAM_STR_CLOCK  .ASCII_W "PRAM: clock valid "

; The VGA monitor's second timing (800x600) and PRAM (2026-11-15): the ROM's driver
; keeps the Monitors > Options choice in the built-in video's slot PRAM record ($47..$4E,
; the bytes $49/$4A/$4B/$4C and a second copy at $81 move with it; CORE/tools/pramdump.py
; reads the 256 bytes over 'M'). A "Monitor: 800x600" menu entry whose firmware wrote
; bits 3..2 of $49 and $81 existed for an afternoon: the ROM wrote the bytes back at boot
; from another place, and two switches for one choice made no sense anyway (Steve) - the
; Mac's dialog is the one switch, as on a real Quadra, and the PRAM file keeps it.

; OSM_SEL_POST: a menu selection (R8 = group, R9 = item); the "Debug: CPU trace"
; line opens the trace page. R8 = R9 = 0: OK
OSM_SEL_POST    RSUB    FAR_CALL, 1             ; (2026-12-27: in bank 3, B3_OSM_SEL_POST - the fixed ROM is full)
                .DW     BANK_MAC, B3_OSM_SEL_POST

OSM_SEL_PRE     XOR     R8, R8
                XOR     R9, R9
                RET

; HANDLE_CORE_IO (M2M-UPSTREAM core-io-hook): a time slice in the main loop
; and every wait loop; nothing to do yet. Must preserve all registers.
; The serial commands (the MEGA65's USB serial port, 115200 8N1; CORE/tools/tracedump.py):
;   t  dump the trace ring (TRACE_DUMP)      r  reset the Macintosh (the core)
;   q  the retired-PC ring (B3_RETRING, ret-ring 2026-12-23): the last 2048 instructions
;   u  the performance counters (perf, 2026-12-27; B3_RC_CMD): "PERF" + 16 x 12 hex digits
;   a  record every bus cycle (the default)  v  record only $F9xxxxxx (the video board)
;   i  record only $50xxxxxx (the I/O slice) m  record only $00xxxxxx-$03xxxxxx (RAM)
;   V  record only $F980xxxx (the DAFB registers, no VRAM)
;   f VVVVVVVVMMMMMMMM  include filter: record only (address and mask) = (value and mask)
;   x VVVVVVVVMMMMMMMM  exclude filter: never record where it matches (mask 0 = off)
;   w AAAAAAAADDDD      freeze the trace when the newest 8 entries are address A with data D (a loop)
;   H VVVVVVVVMMMMMMMM  hardware freeze trigger (frz-trig, 2026-12-23): the first bus cycle with
;                       (address and mask) = (value and mask) freezes the rings in its clock (mask 0 = off;
;                       fl bit 4 in the t dump = it fired; t and q leave such a ring frozen, 'a'/'f' unfreeze)
;   e / E  the SONIC's DMA accesses into the ring on / off (sonic-dmatrace, 2026-11-23; re-applied after 'r')
;   D  announce a SCSI disk of 4096 sectors without an image (M4 bench)  d  print the SCSI words
;   s  dump the packed 1-bit screen (VRAM + $1000, 480 rows x 80 bytes, stride 1024) as hex
;   S  dump the expander's 8-bit shadow screen (VRAM + $200000, 480 rows x 640 bytes)
;   P  dump the packed screen as 8-bit pixels (VRAM + $1000, 480 rows x 640 bytes)
HANDLE_CORE_IO  INCRB
                RSUB    PRAM_STEP, 1            ; the PRAM to the card a second after a write
                RSUB    SHARE_STEP, 1           ; M5: the shared folder (the SD card application)
                RSUB    ATA_STEP, 1             ; M4 bench: the zero-sector ATA server
                RSUB    MNT_STEP, 1             ; a Finder eject, the settings text saved outside the menu (bank 3, 2026-12-24)
                RSUB    TRACE_WATCH, 1          ; 'w': freeze the trace at an access
                MOVE    IO$UART_SRA, R0
                MOVE    @R0, R1
                AND     0x0001, R1              ; a byte from the serial port?
                RBRA    _HCIO_RET, Z
                MOVE    IO$UART_RHRA, R0
                MOVE    @R0, R1
                MOVE    TRF_STATE, R0           ; 'f'/'x' collecting hex digits?
                CMP     0, @R0
                RBRA    _HCIO_HEX, !Z
                CMP     0x0066, R1              ; 'f': include filter, 16 hex digits follow
                RBRA    _HCIO_F, Z
                CMP     0x0078, R1              ; 'x': exclude filter, 16 hex digits follow
                RBRA    _HCIO_F, Z
                CMP     0x0077, R1              ; 'w': watch, 12 hex digits (address, data)
                RBRA    _HCIO_F, Z
                CMP     0x0067, R1              ; 'g': single-shot watch, 12 hex digits, then the spin (2026-10-29)
                RBRA    _HCIO_F, Z
                CMP     0x006A, R1              ; 'j': the same watch, polled by the main loop (no spin: the
                RBRA    _HCIO_F, Z              ; menu stays usable), 12 hex digits (2026-12-04)
                CMP     0x0047, R1              ; 'G': masked single-shot watch, 16 hex digits (address, mask), any data (2026-11-04)
                RBRA    _HCIO_F, Z
                CMP     0x0048, R1              ; 'H': the hardware freeze trigger, 16 hex digits (address, mask); mask 0 = off (frz-trig, 2026-12-23)
                RBRA    _HCIO_F, Z
                CMP     0x0058, R1              ; 'X': an exchange volume sector, 8 hex digits, as hex (2026-12-23)
                RBRA    _HCIO_F, Z
                CMP     0x0079, R1              ; 'y': 1 hex digit = matches the next 'g' skips before it freezes (2026-12-13)
                RBRA    _HCIO_F, Z
                CMP     0x007A, R1              ; 'z': 4 hex digits = the PC's low word a 'g' match must have (0 = any)
                RBRA    _HCIO_F, Z
                CMP     0x0057, R1              ; 'W': reset the Macintosh and spin on the watch
                RBRA    _HCIO_WSPIN, Z
                CMP     0x0074, R1              ; 't': the trace over the UART
                RBRA    _HCIO_T, Z
                CMP     0x0065, R1              ; 'e': the SONIC's DMA accesses into the ring (sonic-dmatrace)
                RBRA    _HCIO_E1, Z
                CMP     0x0045, R1              ; 'E': ... off
                RBRA    _HCIO_E0, Z
                CMP     0x0072, R1              ; 'r': reset the core
                RBRA    _HCIO_R, Z
                CMP     0x0061, R1              ; 'a': no filter
                RBRA    _HCIO_A, Z
                CMP     0x0076, R1              ; 'v': the video board
                RBRA    _HCIO_V, Z
                CMP     0x0069, R1              ; 'i': the I/O slice
                RBRA    _HCIO_I, Z
                CMP     0x006D, R1              ; 'm': RAM
                RBRA    _HCIO_M, Z
                CMP     0x0056, R1              ; 'V': the DAFB registers only
                RBRA    _HCIO_VV, Z
                CMP     0x0073, R1              ; 's': the 1-bit screen over the UART
                RBRA    _HCIO_S, Z
                CMP     0x0053, R1              ; 'S': the shadow screen
                RBRA    _HCIO_SS, Z
                CMP     0x0050, R1              ; 'P': the packed screen, 8 bits per pixel
                RBRA    _HCIO_SP, Z
                CMP     0x0044, R1              ; 'D': a SCSI disk without an image (M4 bench)
                RBRA    _HCIO_D, Z
                CMP     0x0064, R1              ; 'd': the SCSI words and IDE_CTRL on the UART
                RBRA    _HCIO_DD, Z
                CMP     0x0070, R1              ; 'p': the PRAM window words 0..9, armed, mark, the tick
                RBRA    _HCIO_P, Z
                CMP     0x004D, R1              ; 'M': the 256 PRAM bytes, 16 per line ('P' is the screen, 'm' a filter)
                RBRA    _HCIO_PP, Z
                CMP     0x0068, R1              ; 'h': 256 samples of the PC (the profiler, 2026-10-27)
                RBRA    _HCIO_H, Z
                CMP     0x0071, R1              ; 'q': the retired-PC ring (ret-ring, 2026-12-23, bank 3 B3_RETRING)
                RBRA    _HCIO_Q, Z
                CMP     0x0052, R1              ; 'R': 8 hex digits, a Macintosh byte address: 128 words of RAM
                RBRA    _HCIO_F, Z              ;      (collected like the filters, acted on in _HCIO_HEX)
                CMP     0x006B, R1              ; the remote control (2026-12-11, bank 3 B3_RC_CMD): 'k' a key
                RBRA    _HCIO_F, Z              ; event, 'c' mouse motion, 'b' the button, 'K' the menu's keys -
                CMP     0x0063, R1              ; 4 hex digits each (collected like the filters);
                RBRA    _HCIO_F, Z
                CMP     0x0062, R1
                RBRA    _HCIO_F, Z
                CMP     0x004B, R1
                RBRA    _HCIO_F, Z
                CMP     0x004C, R1              ; 'L' hhhh: the ROM loader run by hand, h sectors (a diagnostic)
                RBRA    _HCIO_F, Z
                CMP     0x004E, R1              ; 'N' mount unit u at a path, 'n' eject unit u: the bank reads
                RBRA    _HCIO_RC, Z             ; the digits and the path from the serial port itself
                CMP     0x006E, R1
                RBRA    _HCIO_RC, Z
                RBRA    _HCIO_RC, 1             ; (perf, 2026-12-27) every other letter: bank 3's RC_CMD ('u' the
                                                ; counters; it ignores letters it does not know - the fixed ROM is full)
_HCIO_RC        MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R1, R9
                RSUB    RC_CMD, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

                ; 'h': the PC sampled 256 times, 8 hex digits and a space each, one line -
                ; each sample freezes the ring (the trace snapshots the PC at the freeze edge,
                ; status words 8/9), waits for the words to cross, prints, unfreezes; the UART
                ; paces the samples (~0.8 ms each). CORE/tools/pcprof.py sends it in a loop.
_HCIO_H         RSUB    PCPROF, 1               ; (bank 3 B3_PCPROF since 2026-12-11: the fixed ROM is full)
                RBRA    _HCIO_RET, 1
_HCIO_Q         RSUB    RETRING, 1              ; 'q': the retired-PC ring, oldest first (ret-ring)
                RBRA    _HCIO_RET, 1

_HCIO_PP        MOVE    R8, @--SP
                MOVE    R9, @--SP
                XOR     R2, R2                  ; R2: the address
_HCIO_PP1       MOVE    R2, R8
                RSUB    PRAM_OP, 1              ; (PRAM_OP_RD)
                MOVE    R8, R3
                MOVE    R2, R8
                AND     0x000F, R8
                RBRA    _HCIO_PP2, !Z
                MOVE    R2, R8                  ; a new line: the address first
                SYSCALL(puthex, 1)
                MOVE    0x003A, R8
                SYSCALL(putc, 1)
_HCIO_PP2       MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    R3, R8
                SYSCALL(puthex, 1)
                ADD     1, R2
                MOVE    R2, R8
                AND     0x000F, R8
                RBRA    _HCIO_PP3, !Z
                SYSCALL(crlf, 1)
_HCIO_PP3       CMP     256, R2
                RBRA    _HCIO_PP1, !Z
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

_HCIO_P         MOVE    R8, @--SP
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_PRAM, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    10, R1
_HCIO_P1        MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                SUB     1, R1
                RBRA    _HCIO_P1, !Z
                MOVE    PRAM_ARMED, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    PRAM_MARK, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    IO$CYC_MID, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

                ; 'W': the armed watch, but polled in a tight loop for up to ~10 s right
                ; after a reset of the Macintosh (the main loop is too slow for a loop of
                ; a few microseconds); the shell stands still meanwhile
                ; 'g' (2026-10-29): the single-shot watch - no reset, no limit: the ring is
                ; scanned (its newest 256 entries, any match) in a tight loop until it freezes
                ; or a byte arrives on the serial port; reports 'G' + WATCH_ON (0 = frozen)
_HCIO_GSPIN     MOVE    WATCH_ANY, R0
                MOVE    1, @R0
                RBRA    _HGS_S, 1
_HCIO_GMSPIN    MOVE    WATCH_ANY, R0           ; 'G' (2026-11-04): the address under a mask, any data
                MOVE    2, @R0
_HGS_S          MOVE    WATCH_N, R0
                MOVE    1, @R0
                MOVE    WATCH_ON, R0
                MOVE    1, @R0
_HGS_L          RSUB    ATA_STEP, 1
                RSUB    TRACE_WATCH, 1
                CMP     0, @R0
                RBRA    _HGS_D, Z               ; frozen
                MOVE    IO$UART_SRA, R1
                MOVE    @R1, R1
                AND     0x0001, R1
                RBRA    _HGS_L, Z
                MOVE    0, @R0                  ; a byte: give up (it stays for the main loop)
_HGS_D          MOVE    WATCH_ANY, R1
                MOVE    0, @R1
                MOVE    R8, @--SP
                MOVE    0x0047, R8
                SYSCALL(putc, 1)
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

_HCIO_WSPIN     RSUB    MAC_RESET, 1
                MOVE    M2M$RAMROM_DEV, R0      ; the ring unfrozen; it keeps its old entries,
                MOVE    MAC_DEV_TRACE, @R0      ; so only entries from now on are looked at
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    1, @R0
                MOVE    M2M$RAMROM_DATA, R0
                ADD     7, R0
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    WATCH_WP, R1
                MOVE    @R0, @R1
                MOVE    WATCH_N, R0             ; one entry is enough here
                MOVE    1, @R0
                MOVE    WATCH_ON, R0
                MOVE    1, @R0
                MOVE    0x0000, R1              ; R2:R1 iterations
                MOVE    0x0080, R2
_HWS_L          RSUB    ATA_STEP, 1             ; (the disk keeps answering meanwhile)
                RSUB    TRACE_WATCH, 1
                CMP     0, @R0
                RBRA    _HWS_D, Z               ; frozen
                SUB     1, R1
                SUBC    0, R2
                RBRA    _HWS_L, !N
                MOVE    0, @R0                  ; gave up
_HWS_D          MOVE    R8, @--SP               ; report: iterations left (hi lo)
                MOVE    0x0057, R8
                SYSCALL(putc, 1)
                MOVE    R2, R8
                SYSCALL(puthex, 1)
                MOVE    R1, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

_HCIO_DD        MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    0, R8
                RSUB    SCSI_UNIT, 1
                MOVE    R8, R0
                MOVE    6, R1
_HCIO_DD1       MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                SUB     1, R1
                RBRA    _HCIO_DD1, !Z
                MOVE    0, R8
                RSUB    ENG_UNIT, 1
                MOVE    IDE_CTRL, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                ; 2026-10-29 (fragmented images): the engine's unit 0 registers (mode, sectors
                ; lo/hi, base lo/hi, shift), ready/busy + its statistics (taken, forwarded,
                ; failed), then window 1: the extent map's word 0 (n) and its first 8 extents
                ; (first lo/hi, length lo/hi) - to compare with the card's FAT
                MOVE    IDE_ENG_U0, R0
                MOVE    6, R1
                RSUB    _HCIO_DDW, 1
                MOVE    0x8130, R0
                MOVE    4, R1
                RSUB    _HCIO_DDW, 1
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    1, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    33, R1
                RSUB    _HCIO_DDW, 1
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                ; the SD host controllers' register 6 (slot 0, then slot 1): bits 15..8
                ; the transfers retried (mode fallbacks), 4 high speed, 3 SPI only,
                ; 2 ready, 1 slow (SPI 12.5 MHz), 0 native 4-bit bus; the selected slot
                ; (CSR bit 8) is restored
                MOVE    M2M$CSR, R0
                MOVE    @R0, R1
                AND     0x0100, R1
                AND     0xFFFB, SR
                SHR     8, R1
                MOVE    M2M$SD_SLOT, R0
                MOVE    0, @R0
                MOVE    0xFF26, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    M2M$SD_SLOT, R0
                MOVE    1, @R0
                MOVE    0xFF26, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    M2M$SD_SLOT, R0
                MOVE    R1, @R0
                ; the mounted images' first clusters (DISK_CLUS: unit 0 lo/hi, unit 1 lo/hi)
                MOVE    DISK_CLUS, R0
                MOVE    4, R1
                RSUB    _HCIO_DDW, 1
                MOVE    M2M$RAMROM_DEV, R0      ; the trace: write pointer, flags, the watch
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    1, @R0
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    M2M$RAMROM_DATA, R0
                ADD     5, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    M2M$RAMROM_DATA, R0     ; the interrupt state (main.vhd dbg_o): 9..7 the
                ADD     11, R0                  ; video's INTR STATUS, 6..4 its INTR MASK, 3 VIA2
                MOVE    @R0, R8                 ; irq, 2 IER CA1, 1 the slot line, 0 level 2
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    WATCH_ON, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    TRF_BUF, R0
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

                ; R1 words from R0 as hex, a space after each (R0, R1, R8 clobbered)
_HCIO_DDW       MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                SUB     1, R1
                RBRA    _HCIO_DDW, !Z
                RET

                ; 'D': unit 0 announced present with 4096 sectors but no image behind it: the
                ; ROM's selection, INQUIRY, READ CAPACITY ... can be traced; ATA_STEP serves
                ; zero sectors. The engine is switched OFF for the unit: after a mounted image
                ; it is in file mode and a READ then waits in the command phase for ever
                ; (2026-10-24: the way to boot the CD while the disk holds a system)
_HCIO_D         MOVE    R8, @--SP
                MOVE    0, R8
                RSUB    SCSI_UNIT, 1
                MOVE    R8, R0
                MOVE    SCSI_FL_PRESENT, @R0++  ; flags
                MOVE    0x1000, @R0++           ; sectors lo
                MOVE    0, @R0                  ; sectors hi
                MOVE    0, R8
                RSUB    ENG_UNIT, 1
                MOVE    ENG_MODE_OFF, @R8       ; the engine off: the firmware answers
                MOVE    IDE_CTRL, R0
                MOVE    @R0, R1
                AND     0x0004, R1              ; the slave (the CD) stays as it is
                OR      0x0003, R1              ; master present, board enabled
                MOVE    R1, @R0
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

_HCIO_S         MOVE    0, R1
                RBRA    _HCIO_SD, 1
_HCIO_SS        MOVE    1, R1
                RBRA    _HCIO_SD, 1
_HCIO_SP        MOVE    2, R1
_HCIO_SD        MOVE    R8, @--R13              ; (contract: every register preserved)
                MOVE    R9, @--R13
                MOVE    R10, @--R13
                MOVE    R11, @--R13
                MOVE    R12, @--R13
                MOVE    R1, R8
                RSUB    SCREEN_DUMP, 1
                MOVE    @R13++, R12
                MOVE    @R13++, R11
                MOVE    @R13++, R10
                MOVE    @R13++, R9
                MOVE    @R13++, R8
                RBRA    _HCIO_RET, 1

_HCIO_T         MOVE    R8, @--R13              ; (contract: every register preserved)
                MOVE    R9, @--R13
                MOVE    R10, @--R13
                MOVE    R11, @--R13
                MOVE    R12, @--R13
                RSUB    TRACE_DUMP, 1
                MOVE    @R13++, R12
                MOVE    @R13++, R11
                MOVE    @R13++, R10
                MOVE    @R13++, R9
                MOVE    @R13++, R8
                RBRA    _HCIO_RET, 1

_HCIO_R         MOVE    M2M$CSR, R0             ; the core into reset, ~10 ms, and out
                OR      M2M$CSR_RESET, @R0
                MOVE    3, R2
_HCIO_RD        MOVE    0xFFFF, R1
_HCIO_RD1       SUB     1, R1
                RBRA    _HCIO_RD1, !Z
                SUB     1, R2
                RBRA    _HCIO_RD, !Z
                AND     M2M$CSR_UN_RESET, @R0
                RSUB    TRF_RESTORE, 1          ; the reset cleared the trace filters
                RBRA    _HCIO_RET, 1

_HCIO_A         MOVE    0x0000, R1              ; value
                MOVE    0x0000, R2              ; mask
                RBRA    _HCIO_FILT, 1
_HCIO_V         MOVE    0xF900, R1
                MOVE    0xFF00, R2
                RBRA    _HCIO_FILT, 1
_HCIO_I         MOVE    0x5000, R1
                MOVE    0xFC00, R2
                RBRA    _HCIO_FILT, 1
_HCIO_M         MOVE    0x0000, R1
                MOVE    0xFC00, R2
                RBRA    _HCIO_FILT, 1
_HCIO_VV        MOVE    0xF980, R1
                MOVE    0xFFFF, R2
_HCIO_FILT      MOVE    TRF_BUF, R6             ; the letter filters: address bits 31..16
                MOVE    R1, @R6++               ; only, no exclude filter
                MOVE    0, @R6++
                MOVE    R2, @R6++
                MOVE    0, @R6
                MOVE    11, R1
                RSUB    TRF_WRITE, 1
                MOVE    TRF_BUF, R6
                MOVE    0, @R6++
                MOVE    0, @R6++
                MOVE    0, @R6++
                MOVE    0, @R6
                MOVE    15, R1
                RSUB    TRF_WRITE, 1
                RBRA    _HCIO_RET, 1

_HCIO_E1        MOVE    1, R2                   ; 'e'/'E' (sonic-dmatrace, 2026-11-23): the trace's word 19
                RBRA    _HCIO_EW, 1
_HCIO_E0        MOVE    0, R2
_HCIO_EW        MOVE    TRC_DMA, R0             ; kept, re-applied after a reset (TRF_RESTORE)
                MOVE    R2, @R0
                RSUB    TRC_DMA_WR, 1
                MOVE    R8, @--SP
                MOVE    0x0065, R8
                SYSCALL(putc, 1)
                MOVE    R2, R8
                ADD     0x0030, R8
                SYSCALL(putc, 1)
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

                ; 'f' / 'x': 16 hex digits follow (value 31..0, mask 31..0); the filter
                ; is written when the 16th digit is in, dropped at a non-hex character
_HCIO_F         MOVE    R1, @R0                 ; TRF_STATE: the kind
                MOVE    TRF_CNT, R0
                MOVE    0, @R0
                MOVE    TRF_BUF, R0
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                RBRA    _HCIO_RET, 1
_HCIO_HEX       MOVE    R1, R2
                SUB     0x0030, R2              ; '0'..'9'
                CMP     R2, 9
                RBRA    _HX_DIG, !N             ; R2 <= 9
                MOVE    R1, R2
                AND     0xFFDF, R2              ; upper case
                SUB     0x0037, R2              ; 'A' -> 10
                CMP     R2, 9
                RBRA    _HX_BAD, !N             ; R2 <= 9: not a letter A..F
                CMP     R2, 15
                RBRA    _HX_BAD, N              ; R2 > 15
_HX_DIG         MOVE    TRF_CNT, R3
                MOVE    @R3, R5
                AND     0xFFFB, SR
                SHR     2, R5                   ; the word: digits 0..3 -> 0, ...
                MOVE    TRF_BUF, R6
                ADD     R5, R6
                MOVE    @R6, R7
                AND     0xFFFD, SR
                SHL     4, R7
                OR      R2, R7
                MOVE    R7, @R6
                ADD     1, @R3
                MOVE    TRF_STATE, R4
                CMP     0x0067, @R4             ; 'g' takes 12 digits: then the single-shot spin
                RBRA    _HX_NJ, !Z
                CMP     12, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                RBRA    _HCIO_GSPIN, 1
_HX_NJ          CMP     0x0079, @R4             ; 'y' takes 1 digit: WATCH_K = matches to skip, WATCH_LASTWP cleared
                RBRA    _HX_NJ2, !Z
                CMP     1, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                MOVE    TRF_BUF, R0
                MOVE    @R0, R1
                MOVE    WATCH_K, R0
                MOVE    R1, @R0++
                MOVE    0xFFFF, @R0
                RBRA    _HCIO_RET, 1
_HX_NJ2         CMP     0x007A, @R4             ; 'z' takes 4 digits: WATCH_PC
                RBRA    _HX_NJ3, !Z
                CMP     4, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                MOVE    TRF_BUF, R0
                MOVE    @R0, R1
                MOVE    WATCH_PC, R0
                MOVE    R1, @R0
                RBRA    _HCIO_RET, 1
_HX_NJ3         CMP     0x006A, @R4             ; 'j' takes 12 digits: the watch armed for the main loop
                RBRA    _HX_NG, !Z
                CMP     12, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                MOVE    WATCH_ANY, R0           ; any of the newest 256 entries, as 'g'
                MOVE    1, @R0
                MOVE    WATCH_N, R0
                MOVE    1, @R0
                MOVE    WATCH_ON, R0
                MOVE    1, @R0
                RBRA    _HCIO_RET, 1
_HX_NG          CMP     0x0047, @R4             ; 'G' takes 16 digits: the masked single-shot spin
                RBRA    _HX_NGM, !Z
                CMP     16, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                RBRA    _HCIO_GMSPIN, 1
_HX_NGM         CMP     0x0077, @R4             ; 'w' takes 12 digits
                RBRA    _HX_NW, !Z
                CMP     12, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4                  ; the watch is set (address hi, lo, data) and
                MOVE    WATCH_N, R0             ; armed at once (sonic-coh, 2026-10-28; before: 'W'
                MOVE    8, @R0                  ; started it): the newest 8 entries must all be
                MOVE    WATCH_ON, R0            ; the access - a loop detector, so that one poll
                MOVE    1, @R0                  ; of the value during an init does not freeze it
                RBRA    _HCIO_RET, 1
_HX_NW          CMP     0x0058, @R4             ; 'X' takes 8 digits: a volume sector of the exchange
                RBRA    _HX_NX, !Z
                CMP     8, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                MOVE    TRF_BUF, R0             ; (address hi, lo)
                MOVE    AS_EXCBLK, R1
                MOVE    @R0++, R2
                MOVE    @R0, @R1++
                MOVE    R2, @R1
                RSUB    EXC_SHOW, 1
                RBRA    _HCIO_RET, 1
_HX_NX          CMP     0x0052, @R4             ; 'R' takes 8 digits: a Macintosh byte address
                RBRA    _HX_RC, !Z
                CMP     8, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4
                RBRA    _HCIO_RDUMP, 1
_HX_RC          CMP     0x006B, @R4             ; 'k', 'c', 'b', 'K' take 4 digits: the remote control (bank 3)
                RBRA    _HX_RC4, Z
                CMP     0x0063, @R4
                RBRA    _HX_RC4, Z
                CMP     0x0062, @R4
                RBRA    _HX_RC4, Z
                CMP     0x004B, @R4
                RBRA    _HX_RC4, Z
                CMP     0x004C, @R4
                RBRA    _HX_NR, !Z
_HX_RC4         CMP     4, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    @R4, R9                 ; the letter
                MOVE    0, @R4
                MOVE    TRF_BUF, R0
                MOVE    @R0, R8                 ; the word
                RSUB    RC_CMD, 1
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1
_HX_NR          CMP     16, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    TRF_STATE, R3           ; all 16: write words 11.. ('f') / 15.. ('x') / 20.. ('H')
                MOVE    @R3, R2
                MOVE    0, @R3
                MOVE    11, R1
                CMP     0x0066, R2
                RBRA    _HX_WR, Z
                MOVE    15, R1
                CMP     0x0078, R2
                RBRA    _HX_WR, Z
                MOVE    20, R1                  ; 'H': the freeze trigger (frz-trig)
_HX_WR          RSUB    TRF_WRITE, 1
                RBRA    _HCIO_RET, 1
_HX_BAD         MOVE    TRF_STATE, R3
                MOVE    0, @R3
_HCIO_RET       DECRB
                RET

                ; 'R' + 8 hex digits (TRF_BUF: address hi, lo): 128 words of the Macintosh's
                ; memory from that byte address on, 4 hex digits and a space each, one line -
                ; read one word at a time through mac_sdram's read window (the ROM device's
                ; window 0xFFFE: SDRAM byte address = Macintosh address + 1 MB; the first MB
                ; is the ROM). CORE/tools/ramdump.py wraps it (2026-10-27).
_HCIO_RDUMP     MOVE    R8, @--SP
                MOVE    TRF_BUF, R0
                MOVE    @R0++, R5               ; address hi
                MOVE    @R0, R4                 ; address lo
                ADD     0x0010, R5              ; + 1 MB: the SDRAM byte address
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_ROM, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0xFFFE, @R0
                MOVE    M2M$RAMROM_DATA, R0     ; R0: window word 0
                MOVE    128, R6
_HCIO_RDL       MOVE    R4, @R0                 ; address lo
                MOVE    R0, R1
                ADD     1, R1
                MOVE    R5, @R1                 ; address hi
                ADD     1, R1
                MOVE    1, @R1                  ; go (R1: word 2)
_HCIO_RDW       MOVE    @R1, R2
                AND     1, R2
                RBRA    _HCIO_RDW, Z
                ADD     1, R1
                MOVE    @R1, R8                 ; the word
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                ADD     2, R4
                ADDC    0, R5
                SUB     1, R6
                RBRA    _HCIO_RDL, !Z
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                RBRA    _HCIO_RET, 1

; TRACE_WATCH: while armed ('w' + address and data, in TRF_BUF), look at the
; newest ring entry every time slice and freeze the trace when it is that
; access - the firmware catches a flooding loop within its first iterations,
; so the ring holds what led there. Registers preserved.
TRACE_WATCH     INCRB
                MOVE    WATCH_ON, R0
                CMP     0, @R0
                RBRA    _TW_RET, Z
                MOVE    M2M$RAMROM_DEV, R0      ; the device registers as they were
                MOVE    @R0, R6
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R7
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1                  ; the status: word 0 = the write pointer
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    @R2, R2
                MOVE    WATCH_WP, R3            ; nothing new since the last look?
                CMP     @R3, R2
                RBRA    _TW_NO, Z
                MOVE    R2, @R3
                MOVE    WATCH_N, R4             ; the newest WATCH_N entries must all be the
                MOVE    @R4, R4                 ; access (1: 'W', 8: 'w' - a loop)
                MOVE    R2, R5                  ; the write pointer
                MOVE    0, @R1                  ; the ring
                MOVE    WATCH_ANY, R3           ; 'g': any of the newest 256 entries
                CMP     0, @R3
                RBRA    _TW_L, Z
                MOVE    256, R4
                MOVE    WATCH_LASTWP, R0        ; 2026-12-13: after a counted match only the entries
                MOVE    R5, R2                  ; written since are looked at (R5 = the write
                SUB     @R0, R2                 ; pointer), so no match is counted twice (R1 is the
                AND     0x03FF, R2              ; window register's address: not a temporary)
                RBRA    _TW_NO, Z
                CMP     256, R2
                RBRA    _TW_A0, !N
                MOVE    R2, R4
_TW_A0          CMP     2, @R3                  ; 'G': the address under the mask, any data
                RBRA    _TW_M, Z
_TW_A           SUB     1, R5
                AND     0x03FF, R5
                MOVE    R5, R2
                AND     0xFFFD, SR
                SHL     2, R2
                ADD     M2M$RAMROM_DATA, R2
                MOVE    TRF_BUF, R3
                CMP     @R2++, @R3++
                RBRA    _TW_AN, !Z
                CMP     @R2++, @R3++
                RBRA    _TW_AN, !Z
                CMP     @R2, @R3
                RBRA    _TW_AK, Z
_TW_AN          SUB     1, R4
                RBRA    _TW_A, !Z
                RBRA    _TW_NO, 1
_TW_AK          MOVE    WATCH_PC, R2            ; 2026-12-15: 'z' = the entry's PC low word must match
                CMP     0, @R2                  ; (the PC ring, window 2, two words an entry)
                RBRA    _TW_AK2, Z
                MOVE    2, @R1
                MOVE    R5, R0
                AND     0xFFFD, SR
                SHL     1, R0
                ADD     M2M$RAMROM_DATA, R0
                ADD     1, R0
                MOVE    @R0, R0
                MOVE    0, @R1
                CMP     @R2, R0
                RBRA    _TW_AN, !Z
_TW_AK2         MOVE    WATCH_WP, R2            ; 2026-12-13: a match counts once (the next passes
                MOVE    @R2, R0                 ; look only at newer entries); 'y' sets how many
                MOVE    WATCH_LASTWP, R2        ; matches to skip (0 = freeze at the first, the old
                MOVE    R0, @R2                 ; behaviour) - the ROM's SCSI scan selects the CD
                MOVE    WATCH_K, R2             ; twice before the disk, so 'y2' + a watch on the
                CMP     0, @R2                  ; CD's selection freezes at the RE-scan = right after
                RBRA    _TW_FRZ, Z              ; the ROM gave up on the disk
                SUB     1, @R2
                RBRA    _TW_AN, 1               ; and the older new matches of this pass count too
_TW_M           SUB     1, R5                   ; 'G' (2026-11-04): TRF_BUF = value hi, value lo, mask hi, mask lo
                AND     0x03FF, R5
                MOVE    R5, R2
                AND     0xFFFD, SR
                SHL     2, R2
                ADD     M2M$RAMROM_DATA, R2
                MOVE    TRF_BUF, R3
                ADD     2, R3                   ; the masks
                MOVE    @R2++, R0               ; address hi
                AND     @R3++, R0
                SUB     3, R3                   ; value hi
                CMP     @R3++, R0
                RBRA    _TW_MN, !Z
                MOVE    @R2, R0                 ; address lo
                ADD     2, R3                   ; mask lo
                AND     @R3, R0
                SUB     2, R3                   ; value lo
                CMP     @R3, R0
                RBRA    _TW_FRZ, Z
_TW_MN          SUB     1, R4
                RBRA    _TW_M, !Z
                RBRA    _TW_NO, 1
_TW_L           SUB     1, R5                   ; the next newest entry
                AND     0x03FF, R5
                MOVE    R5, R2
                AND     0xFFFD, SR
                SHL     2, R2                   ; 4 words per entry
                ADD     M2M$RAMROM_DATA, R2
                MOVE    TRF_BUF, R3
                CMP     @R2++, @R3++            ; address hi
                RBRA    _TW_NO, !Z
                CMP     @R2++, @R3++            ; address lo
                RBRA    _TW_NO, !Z
                CMP     @R2, @R3                ; data
                RBRA    _TW_NO, !Z
                SUB     1, R4
                RBRA    _TW_L, !Z
_TW_FRZ         MOVE    1, @R1                  ; freeze
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2
                MOVE    1, @R2
                MOVE    WATCH_ON, R2
                MOVE    0, @R2
_TW_NO          MOVE    M2M$RAMROM_DEV, R0
                MOVE    R6, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    R7, @R0
_TW_RET         DECRB
                RET

; TRF_WRITE: TRF_BUF (value hi, value lo, mask hi, mask lo) into the trace's filter
; words R1.. (11 = include, 15 = exclude; layout there: value hi, mask hi, value lo,
; mask lo). Keeps the device registers; R0..R7 clobbered (the caller's INCRB frame).
TRF_WRITE       MOVE    M2M$RAMROM_DEV, R0      ; the device registers as they were
                MOVE    @R0, R3
                MOVE    M2M$RAMROM_4KWIN, R4
                MOVE    @R4, R5
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R4
                MOVE    M2M$RAMROM_DATA, R6
                ADD     R1, R6
                MOVE    TRF_BUF, R7
                MOVE    @R7++, @R6++            ; value hi -> +0
                MOVE    @R7++, R2               ; value lo -> +2
                MOVE    @R7++, @R6++            ; mask hi  -> +1
                MOVE    R2, @R6++
                MOVE    @R7, @R6                ; mask lo  -> +3
                MOVE    M2M$RAMROM_DATA, R6     ; a new filter unfreezes the ring (a watch
                ADD     7, R6                   ; that hit left it frozen, 2026-10-24)
                MOVE    0, @R6
                MOVE    R3, @R0
                MOVE    R5, @R4
                MOVE    FILT_INC, R6            ; a copy, re-applied after a Mac reset
                CMP     11, R1                  ; (the reset clears the trace's filters)
                RBRA    _TW_C, Z
                MOVE    FILT_EXC, R6
                CMP     15, R1
                RBRA    _TW_C, Z
                MOVE    FILT_TRG, R6            ; 20: the freeze trigger (frz-trig)
_TW_C           MOVE    TRF_BUF, R7
                MOVE    1, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7, @R6
                RET

; TRF_RESTORE: the include and exclude filters as last set, into the trace again
; (MAC_RESET and 'r' cleared them). R0..R7 of the caller's frame clobbered.
TRF_RESTORE     MOVE    FILT_INC, R7
                CMP     0, @R7++
                RBRA    _TR_X, Z
                MOVE    TRF_BUF, R6
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7, @R6
                MOVE    11, R1
                RSUB    TRF_WRITE, 1
_TR_X           MOVE    FILT_EXC, R7
                CMP     0, @R7++
                RBRA    _TR_RET, Z
                MOVE    TRF_BUF, R6
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7, @R6
                MOVE    15, R1
                RSUB    TRF_WRITE, 1
_TR_RET         MOVE    FILT_TRG, R7            ; (frz-trig) the freeze trigger too
                CMP     0, @R7++
                RBRA    _TR_RET2, Z
                MOVE    TRF_BUF, R6
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7++, @R6++
                MOVE    @R7, @R6
                MOVE    20, R1
                RSUB    TRF_WRITE, 1
_TR_RET2        RSUB    TRC_DMA_WR, 1           ; sonic-dmatrace: the DMA entries flag too
                RET

; TRC_DMA_WR: TRC_DMA (0/1) into the trace's status word 19 (the SONIC's DMA accesses
; recorded as ring entries). Keeps the device registers; R0, R1, R3, R4 clobbered.
TRC_DMA_WR      MOVE    M2M$RAMROM_DEV, R0
                MOVE    @R0, R3
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R4
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R0
                ADD     19, R0
                MOVE    TRC_DMA, R1
                MOVE    @R1, @R0
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    R3, @R0
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    R4, @R1
                RET

; ----------------------------------------------------------------------------
; CFG_SIGCHECK / CFG_SIGSET / CFG_SIGWARN (M2M-UPSTREAM cfg-signature, taken
; over from Megamiga's bank 2 on 2026-10-23): the settings file's text carries
; "menu=XXXX", a hash of the item count and the group words of config.vhd, i.e.
; of the menu's structure. A file without it, or with another one (a core with
; another menu), is reset when it is loaded: OPTM_SIZE bytes, byte 0 = 0xFF
; (the standard selectors), no text; PREP_START says so on the screen. A new
; file gets the line at its first save. Until M4 every file was taken as made
; for this menu: the M1 file (18 items) loaded onto the 20-item menu, no HDMI
; option was selected, and the menu's validator stopped the core when it opened.
; ----------------------------------------------------------------------------

CFG_SIG_KEY     .ASCII_W "menu"
CFG_SIG_LOG     .ASCII_W "Settings file: made for another menu - reset to the defaults\n"
; Help held while the core starts: the settings file is reset as well (the way
; out of a display mode the monitor cannot show, 2026-10-25: the menu is on that
; signal too). CFGS_RESET = 2 picks the text and waits for the key's release.
CFG_HLP_LOG     .ASCII_W "Settings file: Help held at the start - reset to the defaults\n"
CFG_HLP_TXT     .ASCII_P "\n"
                .ASCII_P " Settings reset\n"
                .ASCII_P "\n"
                .ASCII_P " The Help key was held while the core\n"
                .ASCII_P " started, so the settings file was\n"
                .ASCII_P " replaced by a new one with the defaults:\n"
                .ASCII_P " the Monitor is back at 640x480 VGA, HDMI\n"
                .ASCII_P " at 720p 60 Hz.\n"
                .ASCII_P "\n"
                .ASCII_W " Release Help, then press any key.\n"
CFG_SIG_TXT     .ASCII_P "\n"
                .ASCII_P " Settings reset\n"
                .ASCII_P "\n"
                .ASCII_P " The settings file was written by a core\n"
                .ASCII_P " with a different menu, so its settings\n"
                .ASCII_P " would end up on the wrong options. It was\n"
                .ASCII_P " replaced by a new one with the defaults.\n"
                .ASCII_P "\n"
                .ASCII_W " Press any key to continue.\n"

; CFG_SIGHEX: the signature of this menu as 4 hex digits and a zero -> the
; buffer R8 (5 words). All registers preserved.
CFG_SIGHEX      SYSCALL(enter, 1)
                MOVE    R8, R7                  ; R7: buffer
                MOVE    M2M$RAMROM_DEV, R0      ; R5/R6: the window as it was
                MOVE    @R0, R5
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R6
                MOVE    M2M$CONFIG, @R0
                MOVE    M2M$CFG_OPTM_GROUPS, @R1
                MOVE    OPTM_ICOUNT, R2
                MOVE    @R2, R2                 ; R2: items left
                MOVE    R2, R3                  ; R3: hash, from the count
                MOVE    M2M$RAMROM_DATA, R4
_CSH_1          MOVE    R3, R8                  ; rotate left, then the
                AND     0xFFFB, SR              ; group word
                SHR     15, R8
                AND     0xFFFD, SR
                SHL     1, R3
                OR      R8, R3
                XOR     @R4++, R3
                SUB     1, R2
                RBRA    _CSH_1, !Z
                MOVE    R5, @R0
                MOVE    R6, @R1
                MOVE    4, R2                   ; 4 hex digits, the high one
_CSH_2          MOVE    R3, R8                  ; first
                AND     0xFFFB, SR
                SHR     12, R8
                AND     0x000F, R8
                ADD     0x0030, R8
                CMP     R8, 0x0039              ; above "9"?
                RBRA    _CSH_3, !N
                ADD     7, R8
_CSH_3          MOVE    R8, @R7++
                AND     0xFFFD, SR
                SHL     4, R3
                SUB     1, R2
                RBRA    _CSH_2, !Z
                MOVE    0, @R7
                SYSCALL(leave, 1)
                RET

; CFG_SIGCHECK: the settings file R8 (open, its text loaded by CFGS_LOAD)
; -> C=1: it carries the signature of this menu. C=0: it did not and is reset
; (CFGS_RESET = 1); the caller then treats it as a new file. Registers preserved.
CFG_SIGCHECK    SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: file handle
                MOVE    M2M$KEYBOARD, R1        ; Help held (low active)? then
                MOVE    @R1, R1                 ; the user wants the defaults
                AND     M2M$KEY_HELP, R1
                RBRA    _CSC_HELP, Z
                SUB     10, SP                  ; SP: this menu's signature,
                MOVE    SP, R8                  ; SP + 5: the file's
                RSUB    CFG_SIGHEX, 1
                MOVE    CFG_SIG_KEY, R8
                MOVE    SP, R9
                ADD     5, R9
                MOVE    5, R10
                RSUB    CFGS_GET, 1
                MOVE    SP, R8
                SYSCALL(strcmp, 1)
                ADD     10, SP
                CMP     0, R10
                RBRA    _CSC_OK, Z
                MOVE    CFG_SIG_LOG, R8
                MOVE    1, R1                   ; R1: the reason (the text)
                RBRA    _CSC_RST, 1
_CSC_HELP       MOVE    CFG_HLP_LOG, R8
                MOVE    2, R1
_CSC_RST        SYSCALL(puts, 1)
                MOVE    CFGS_RESET, R8
                MOVE    R1, @R8
                MOVE    CFGS_LEN, R8            ; no text: CFGS_SIZE makes it
                MOVE    0, @R8                  ; OPTM_SIZE bytes long
                MOVE    CFGS_BUF, R8
                MOVE    0, @R8
                MOVE    CFGS_DIRTY, R8
                MOVE    0, @R8
                MOVE    R0, R8
                RSUB    CFGS_SIZE, 1
                MOVE    R0, R8                  ; byte 0: 0xFF (on an error the
                XOR     R9, R9                  ; defaults are used anyway and
                XOR     R10, R10                ; the next save rewrites it)
                SYSCALL(f32_fseek, 1)
                CMP     0, R9
                RBRA    _CSC_NO, !Z
                MOVE    R0, R8
                MOVE    0x00FF, R9
                SYSCALL(f32_fwrite, 1)
                CMP     0, R9
                RBRA    _CSC_NO, !Z
                MOVE    R0, R8
                SYSCALL(f32_fflush, 1)
_CSC_NO         SYSCALL(leave, 1)
                AND     0xFFFB, SR              ; C=0
                RET
_CSC_OK         SYSCALL(leave, 1)
                OR      0x0004, SR              ; C=1
                RET

; CFG_SIGSET: a new settings file: its text gets the signature of this menu
; (CFGS_DIRTY, so the next save writes it). Registers preserved.
CFG_SIGSET      SYSCALL(enter, 1)
                SUB     5, SP
                MOVE    SP, R8
                RSUB    CFG_SIGHEX, 1
                MOVE    SP, R9
                MOVE    CFG_SIG_KEY, R8
                RSUB    CFGS_SET, 1
                ADD     5, SP
                SYSCALL(leave, 1)
                RET

; CFG_SIGWARN: if CFG_SIGCHECK reset the settings file, say so on the screen
; until a key is pressed (PREP_START). Registers preserved.
CFG_SIGWARN     SYSCALL(enter, 1)
                MOVE    CFGS_RESET, R0
                CMP     0, @R0
                RBRA    _CSW_RET, Z
                MOVE    @R0, R1                 ; R1: the reason
                MOVE    0, @R0
                RSUB    SCR$OSM_M_ON, 1
                RSUB    FRAME_FULLSCR, 1
                MOVE    CFG_SIG_TXT, R8
                CMP     2, R1
                RBRA    _CSW_0, !Z
                MOVE    CFG_HLP_TXT, R8
_CSW_0          RSUB    SCR$PRINTSTR, 1
                CMP     2, R1                   ; Help: wait until every key
                RBRA    _CSW_1, !Z              ; is released, drop what the
_CSW_R          RSUB    HANDLE_IO, 1            ; scanner queued meanwhile
                MOVE    M2M$KEYBOARD, R2
                CMP     0xFFFF, @R2
                RBRA    _CSW_R, !Z
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
_CSW_1          RSUB    HANDLE_IO, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                CMP     0, R8
                RBRA    _CSW_1, Z
                RSUB    SCR$OSM_OFF, 1
_CSW_RET        SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom messages
; ----------------------------------------------------------------------------

; CUSTOM_MSG: R8 = 0: no custom message
CUSTOM_MSG      XOR     R8, R8
                RET

; ----------------------------------------------------------------------------
; Code banks (Megamiga, M2M-UPSTREAM code-banks, see FAR_CALL below): the fork's
; framework (settings-file text, M2M-UPSTREAM cfg-strings) writes files with the
; FAT32 write layer, which lives in two 4K-word code banks like in Megamiga.
; ----------------------------------------------------------------------------

BANK_F32W       .EQU    0                       ; FAT32 write layer: core
BANK_F32F       .EQU    1                       ; FAT32 write layer: files
BANK_SHARE      .EQU    2                       ; M5: the shared folder (the SD card application)
BANK_MAC        .EQU    3                       ; M5: MegaMac's own code: the boot picture (SPLASH_LOAD)
BANK_CD         .EQU    4                       ; cue/bin (2026-12-04): CD images beyond the ISO (CD_PREP)
BANK_EXCH       .EQU    5                       ; the exchange volume (2026-12-23): /megamac/exchange as a read-only HFS disk

; M5: the shared folder's entry points (Megamiga 0.6.1): code bank BANK_SHARE;
; a develop build has no banks, so the folder does nothing there
#ifdef RELEASE
SHARE_INIT      RSUB    FAR_CALL, 1
                .DW     BANK_SHARE, B0_SHARE_INIT
SHARE_STEP      RSUB    FAR_CALL, 1
                .DW     BANK_SHARE, B0_SHARE_STEP
#else
SHARE_INIT      RET
SHARE_STEP      RET
#endif

; M5: the boot picture (code bank BANK_MAC; a develop build shows none)
#ifdef RELEASE
SPLASH_LOAD     RSUB    FAR_CALL, 1
                .DW     BANK_MAC, B3_SPLASH_LOAD
CD_PREP         RSUB    FAR_CALL, 1             ; cue/bin: the CD: line's mount (code bank BANK_CD)
                .DW     BANK_CD, B4_CD_PREP
; 2026-12-11 (the fixed ROM is full): the hardware ROM loader, the remote control's serial
; commands, the 'h' PC sampler and PREP_START's body live in bank 3 too
ROM_LOAD        RSUB    FAR_CALL, 1             ; the ROM file R8 into the SDRAM by hardware
                .DW     BANK_MAC, B3_ROM_LOAD
RC_CMD          RSUB    FAR_CALL, 1             ; a remote-control command: R9 the letter, R8 its word
                .DW     BANK_MAC, B3_RC_CMD
PCPROF          RSUB    FAR_CALL, 1             ; 'h': 256 samples of the PC
                .DW     BANK_MAC, B3_PCPROF
RETRING         RSUB    FAR_CALL, 1             ; 'q': the retired-PC ring (ret-ring, 2026-12-23)
                .DW     BANK_MAC, B3_RETRING
PREP_START      RSUB    FAR_CALL, 1             ; right before the core starts
                .DW     BANK_MAC, B3_PREP_START
#else
SPLASH_LOAD     RET
ROM_LOAD        MOVE    ROM_E_LOAD, R8          ; (a develop build has no banks: no ROM, no mounts)
                MOVE    ROM_ERR_LOAD, R9
                RET
RC_CMD          RET
PCPROF          RET
RETRING         RET
PREP_START      XOR     R8, R8
                XOR     R9, R9
                RET
#endif

; ----------------------------------------------------------------------------
; The FAT32 write layer (M2M/QNICE/monitor/fat32_write.asm, fat32_wfile.asm):
; the core is code bank BANK_F32W, writing files is BANK_F32F. These stubs are
; their entry points - the names that fat32_wglue.asm gives them in a flat
; program - including the core routines that the file part calls.
; ----------------------------------------------------------------------------

FAT32$W_CREATE  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_CREATE
FAT32$W_DELETE  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_DELETE
FAT32$W_SETDE   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SETDE
FAT32$W_MKDIR   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_MKDIR
FAT32$W_RENAME  RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_RENAME
FAT32$W_FDH     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_FDH
FAT32$W_PUT     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_PUT
FAT32$W_ADV     RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_ADV
FAT32$W_SYNC    RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_SYNC
FAT32$W_SETSIZE RSUB    FAR_CALL, 1
                .DW     BANK_F32F, _F32W_SETSIZE
_F32WX_BEGIN    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_BEGIN
_F32WX_END      RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_END
_F32WX_SCAN     RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SCAN
_F32WX_FATGET   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FATGET
_F32WX_FATSET   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FATSET
_F32WX_ISDATA   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ISDATA
_F32WX_ALLOC    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ALLOC
_F32WX_FREE     RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_FREE
_F32WX_ZEROCL   RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_ZEROCL
_F32WX_CLSEC    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_CLSEC
_F32WX_SEC      RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SEC
_F32WX_SETDE    RSUB    FAR_CALL, 1
                .DW     BANK_F32W, _F32W_SETDE

; ----------------------------------------------------------------------------
; FAR_CALL: call a routine in a code bank (Megamiga, M2M-UPSTREAM code-banks).
;
; The QNICE address space is 64K words, so code that does not fit into the
; 32K-word ROM lives in code banks: 4K-word banks that M2M$CODE_BANK shows in
; the window M2M$CODE_WIN (0x9000-0x9FFF). An entry point of a bank is a stub
; in the fixed ROM:
;
;   NAME            RSUB    FAR_CALL, 1
;                   .DW     <bank>, <address in the window>
;
; FAR_CALL selects the bank, calls the routine and selects the bank of the
; caller again, then returns to the caller of the stub. R8..R12 and the Carry
; pass through both ways (the other flags do not); the stack holds one word
; more during the call. Code in a bank may call the fixed ROM directly but
; never another bank (only through a stub); the fixed ROM never calls into a
; bank except through a stub.
; ----------------------------------------------------------------------------

FAR_CALL        INCRB
                MOVE    @SP++, R0               ; R0: the two words of the stub
                MOVE    M2M$CODE_BANK, R3
                MOVE    @R3, R4                 ; R4: the bank of the caller
                MOVE    @R0++, @R3              ; select the bank
                MOVE    @R0, R0
                ASUB    R0, 1
                MOVE    R4, @R3                 ; the caller's bank again
                DECRB
                RET

; ----------------------------------------------------------------------------
; The CPU access trace page (mac_trace.vhd, device MAC_DEV_TRACE): freezes the
; ring, shows the counters and the last TRACE_ROWS bus cycles (newest last),
; waits for a key, unfreezes. Cursor Up shows the TRACE_ROWS older entries,
; Down the newer ones (the ring wraps), any other key closes the page.
; Window 0 = the ring (entry n at word 4n: address hi, address lo, data,
; flags), window 1 = status (wp, fp lo/hi, fp address lo/hi, flags, bus
; errors; word 7 written = freeze).
; ----------------------------------------------------------------------------

TRACE_ROWS      .EQU    30

TRACE_PAGE      SYSCALL(enter, 1)
                MOVE    M2M$RAMROM_DEV, R0      ; R0/R1: the device registers,
                MOVE    @R0, R5                 ; R5/R6: as they were
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R6
                RSUB    _TR_FREEZE, 1

                RSUB    SCR$OSM_M_ON, 1
                RSUB    FRAME_FULLSCR, 1
                MOVE    TRACE_HDR, R8
                MOVE    1, R9
                MOVE    1, R10
                RSUB    SCR$PRINTSTRXY, 1

                ; status line: "fp=HHHHLLLL at=HHHHLLLL wp=WWWW fl=FFFF be=BBBB"
                ; (the SCR$ routines print through the RAMROM window with their
                ; own device: _TR_STATUS and _TR_FMT select ours again)
                RSUB    _TR_STATUS, 1           ; TRACE_LINE: the status, R7 = wp
                MOVE    TRACE_LINE, R8
                MOVE    1, R9
                MOVE    3, R10
                RSUB    SCR$PRINTSTRXY, 1

                ; the entries: TRACE_ROWS of them, ending at R2 - 1 (R2: the
                ; page end, wp to start with; Up/Down move it by a page)
                MOVE    R7, R2
_TR_PAGE        MOVE    R2, R4                  ; R4: entry = end - TRACE_ROWS
                SUB     TRACE_ROWS, R4
                MOVE    5, R12                  ; R12: screen row
_TR_ROW         AND     0x03FF, R4
                RSUB    _TR_FMT, 1              ; TRACE_LINE: entry R4
                MOVE    TRACE_LINE, R8
                MOVE    1, R9
                MOVE    R12, R10
                RSUB    SCR$PRINTSTRXY, 1
                ADD     1, R12
                ADD     1, R4
                CMP     R2, R4
                RBRA    _TR_ROW, !Z

                ; wait for a key: Up = older page, Down = newer, else close
_TR_KEY         RSUB    HANDLE_IO, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                CMP     0, R8
                RBRA    _TR_KEY, Z
                CMP     M2M$KEY_UP, R8
                RBRA    _TR_OLDER, Z
                CMP     M2M$KEY_DOWN, R8
                RBRA    _TR_NEWER, Z
                RBRA    _TR_CLOSE, 1
_TR_OLDER       SUB     TRACE_ROWS, R2
                AND     0x03FF, R2
                RBRA    _TR_PAGE, 1
_TR_NEWER       ADD     TRACE_ROWS, R2
                AND     0x03FF, R2
                RBRA    _TR_PAGE, 1

_TR_CLOSE       RSUB    _TR_UNFREEZE, 1
                MOVE    R5, @R0                 ; the device registers as they were
                MOVE    R6, @R1
                RSUB    SCR$OSM_OFF, 1
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; The trace over the UART (the MEGA65's USB serial port, 115200 8N1, where the
; monitor's puts goes): a 't' received by HANDLE_CORE_IO freezes the ring and
; prints the status line and all 1024 entries, oldest first, between "TRACE"
; and "END", then unfreezes. Nobody has to be at the board for it.
; ----------------------------------------------------------------------------
TRACE_DUMP      SYSCALL(enter, 1)
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    @R0, R5
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R6
                RSUB    _TR_FREEZE, 1
                MOVE    TRACE_UHDR, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                RSUB    _TR_STATUS, 1
                MOVE    TRACE_LINE, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                RSUB    _TR_STATUS2, 1          ; the traffic counters (2026-10-26)
                MOVE    TRACE_LINE, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                RSUB    _TR_STATUS3, 1          ; the SONIC's DMA counters (sonic-dmalat, 2026-11-17)
                MOVE    TRACE_LINE, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                MOVE    R7, R4                  ; the oldest entry = wp
                MOVE    1024, R2
_TR_DROW        AND     0x03FF, R4
                RSUB    _TR_FMT, 1
                MOVE    TRACE_LINE, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                ADD     1, R4
                SUB     1, R2
                RBRA    _TR_DROW, !Z
                MOVE    TRACE_UEND, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                RSUB    _TR_UNFREEZE, 1
                MOVE    R5, @R0
                MOVE    R6, @R1
                SYSCALL(leave, 1)
                RET

; ----------------------------------------------------------------------------
; The screen over the UART (CORE/tools/screenshot.py): R8 = 0 the packed 1-bit
; screen (VRAM + $1000: HyperRAM byte $401000, 480 rows of 80 bytes at a stride of
; 1024), R8 = 1 the expander's 8-bit shadow (VRAM + $200000, 480 rows of 640
;bytes), R8 = 2 the packed screen as 8-bit pixels (VRAM + $1000, 640 bytes a row).
; The HyperRAM is QNICE device M2M$HYPERRAM in 8 KB windows (window =
; byte address / 8192, word = (byte address mod 8192) / 2; a word's low byte is
; the even Macintosh byte). "SCREEN1 640 480" / "SCREEN8 640 480", one row of
; hex words per line, "END".
; ----------------------------------------------------------------------------
SCREEN_DUMP     SYSCALL(enter, 1)
                MOVE    R8, R12                 ; R12: 0 packed 1-bit, 1 shadow, 2 packed 8-bit
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    @R0, R5
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R6
                MOVE    SCREEN_H1, R8
                CMP     0, R12
                RBRA    _SD_H, Z
                MOVE    SCREEN_H8, R8
_SD_H           SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                MOVE    0, R4                   ; R4: the row
_SD_ROW         MOVE    R4, R2                  ; the packed screen starts $1000 = 4 rows into its
                CMP     1, R12                  ; window: count from row + 4 there (not the shadow)
                RBRA    _SD_RW, Z
                ADD     4, R2
_SD_RW          MOVE    R2, R3                  ; R3: that row (for the word offset)
                AND     0xFFFB, SR              ; window: $200 (+ $100 shadow) + row / 8
                SHR     3, R2
                ADD     0x0200, R2
                CMP     1, R12
                RBRA    _SD_WIN, !Z
                ADD     0x0100, R2
_SD_WIN         MOVE    M2M$HYPERRAM, @R0
                MOVE    R2, @R1
                AND     0x0007, R3              ; word in the window: (row mod 8) * 512
                AND     0xFFFD, SR
                SHL     9, R3
                ADD     M2M$RAMROM_DATA, R3
                MOVE    2, R7                   ; R7: chunks of 20 words per row: 2 for 1 bit
                CMP     0, R12
                RBRA    _SD_CHUNK, Z
                MOVE    16, R7                  ;                                  16 for 8 bit
_SD_CHUNK       MOVE    TRACE_LINE, R9
                MOVE    20, R10
_SD_W           MOVE    @R3++, R8
                RSUB    _TR_HEX4, 1
                SUB     1, R10
                RBRA    _SD_W, !Z
                MOVE    0, @R9
                MOVE    TRACE_LINE, R8
                SYSCALL(puts, 1)
                SUB     1, R7
                RBRA    _SD_CHUNK, !Z
                SYSCALL(crlf, 1)
                ADD     1, R4
                CMP     480, R4
                RBRA    _SD_ROW, !Z
                MOVE    TRACE_UEND, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                MOVE    R5, @R0
                MOVE    R6, @R1
                SYSCALL(leave, 1)
                RET

; freeze / unfreeze the ring (status window word 7); R0/R1 = the device registers
_TR_FREEZE      MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R2     ; (frz-trig, 2026-12-23) already frozen - a trigger or
                ADD     5, R2                   ; watch hit - stays frozen after the dump (status
                MOVE    @R2, R3                 ; word 5 bit 2), as 'q' does; an unfreeze would
                AND     0x0004, R3              ; re-arm the trigger and the loop would re-fire it
                MOVE    TR_WASFRZ, R2
                MOVE    R3, @R2
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2
                MOVE    1, @R2
                RET
_TR_UNFREEZE    MOVE    TR_WASFRZ, R2
                CMP     0, @R2
                RBRA    _TRU_X, !Z
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2
                MOVE    0, @R2
_TRU_X          RET

; the status line into TRACE_LINE, R7 = wp (R0/R1 = the device registers)
; _TR_STATUS2: "fi=... wr=... wk=... or=... br=... l2=..." - the memory traffic since the
; reset, by kind, snapshotted at the freeze (status words 16..27): line fills, fast-port
; writes, table walks, other fast-port reads, RAM reads on the 16-bit bus, L2 hits
_TR_STATUS2     MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    TRACE_LINE, R9
                MOVE    TRACE_C1, R8
                RSUB    _TR_STRCPY, 1
                MOVE    M2M$RAMROM_DATA, R2
                ADD     16, R2                  ; R2: the first counter word
                MOVE    8, R6                   ; R6: counters (words 16..31)
                MOVE    TRACE_C1, R5            ; R5: the label of the next one
_TRS2_L         MOVE    R2, R3
                ADD     1, R3
                MOVE    @R3, R8                 ; hi
                RSUB    _TR_HEX4, 1
                MOVE    @R2, R8                 ; lo
                RSUB    _TR_HEX4, 1
                ADD     2, R2
                ADD     5, R5                   ; the labels: 5 words each (" xx=" + 0)
                SUB     1, R6
                RBRA    _TRS2_E, Z
                MOVE    R5, R8
                RSUB    _TR_STRCPY, 1
                RBRA    _TRS2_L, 1
_TRS2_E         MOVE    M2M$RAMROM_DATA, R2     ; the SONIC's words 12..15 (2026-10-28): frames, ISR, CR, link
                ADD     12, R2
                MOVE    4, R6
                MOVE    TRACE_C2, R5
_TRS2_L2        MOVE    R5, R8
                RSUB    _TR_STRCPY, 1
                MOVE    @R2, R8
                RSUB    _TR_HEX4, 1
                ADD     1, R2
                ADD     6, R5                   ; the labels: 6 words each (" xxx=" + 0)
                SUB     1, R6
                RBRA    _TRS2_L2, !Z
                MOVE    0, @R9
                RET

; _TR_STATUS3 (sonic-dmalat, 2026-11-17): the SONIC's DMA path since the reset, status words
; 32..36: " dmn=" accesses, " dcx=" the longest coherency wait and " dmx=" the longest SDRAM
; wait (bus clocks, saturating), " lcd=" the last load-CAM's duration (clocks / 16), " lcc="
; its CDC (the entry count in bits 4..0)
_TR_STATUS3     MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    TRACE_LINE, R9
                MOVE    M2M$RAMROM_DATA, R2
                ADD     32, R2
                MOVE    5, R6
                MOVE    TRACE_C3, R5
_TRS3_L         MOVE    R5, R8
                RSUB    _TR_STRCPY, 1
                MOVE    @R2, R8
                RSUB    _TR_HEX4, 1
                ADD     1, R2
                ADD     6, R5                   ; the labels: 6 words each (" xxx=" + 0)
                SUB     1, R6
                RBRA    _TRS3_L, !Z
                MOVE    2, R6                   ; (irq-dbg, 2026-12-22) words 37, 38 (R2 is at 37): the island's SR
                                                ; and its interrupt-entry terms at the freeze, " sr=" " iq="
_TRS3_L2        MOVE    R5, R8
                RSUB    _TR_STRCPY, 1
                MOVE    @R2, R8
                RSUB    _TR_HEX4, 1
                ADD     1, R2
                ADD     5, R5                   ; these two labels are 5 words (" sr=" + 0)
                SUB     1, R6
                RBRA    _TRS3_L2, !Z
                MOVE    R5, R8                  ; (hlt-dbg, 2026-12-26) words 40..44 (R2 is at 39) as one hex run
                RSUB    _TR_STRCPY, 1           ; " h=": why the island halted (reason, x_irq, x_step, x_vec),
                ADD     1, R2                   ; the faulting address, the frame's SP
                MOVE    19, R6                  ; (hlt-dbg2) words 40..58: + the exception's address and SSW word, URP, SRP, TC, DTT0, DTT1
_TRS3_L3        MOVE    @R2, R8
                RSUB    _TR_HEX4, 1
                ADD     1, R2
                SUB     1, R6
                RBRA    _TRS3_L3, !Z
                MOVE    0, @R9
                RET

_TR_STATUS      MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1

                MOVE    TRACE_LINE, R9
                MOVE    TRACE_S1, R8
                RSUB    _TR_STRCPY, 1
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    R2, R3
                ADD     2, R3
                MOVE    @R3, R8                 ; fp count hi
                RSUB    _TR_HEX4, 1
                MOVE    R2, R3
                ADD     1, R3
                MOVE    @R3, R8                 ; fp count lo
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S2, R8
                RSUB    _TR_STRCPY, 1
                MOVE    R2, R3
                ADD     4, R3
                MOVE    @R3, R8                 ; fp address hi
                RSUB    _TR_HEX4, 1
                MOVE    R2, R3
                ADD     3, R3
                MOVE    @R3, R8                 ; fp address lo
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S3, R8
                RSUB    _TR_STRCPY, 1
                MOVE    @R2, R8                 ; wp
                MOVE    R8, R7                  ; R7: wp
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S4, R8
                RSUB    _TR_STRCPY, 1
                MOVE    R2, R3
                ADD     5, R3
                MOVE    @R3, R8                 ; flags
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S5, R8
                RSUB    _TR_STRCPY, 1
                MOVE    R2, R3
                ADD     6, R3
                MOVE    @R3, R8                 ; bus errors
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S6, R8
                RSUB    _TR_STRCPY, 1
                MOVE    R2, R3
                ADD     8, R3
                MOVE    @R3, R8                 ; the last retired PC hi
                RSUB    _TR_HEX4, 1
                MOVE    R2, R3
                ADD     9, R3
                MOVE    @R3, R8                 ; lo
                RSUB    _TR_HEX4, 1
                MOVE    TRACE_S7, R8
                RSUB    _TR_STRCPY, 1
                MOVE    R2, R3
                ADD     10, R3
                MOVE    @R3, R8                 ; bit 0: halted
                AND     0x0001, R8
                RSUB    _TR_HEX2, 1
                MOVE    0, @R9
                RET

; entry R4 of the ring as one line into TRACE_LINE (R0/R1 = the device registers)
_TR_FMT         MOVE    MAC_DEV_TRACE, @R0
                MOVE    0, @R1
                MOVE    TRACE_LINE, R9
                MOVE    R4, R8
                RSUB    _TR_HEX4, 1             ; entry number
                MOVE    0x20, @R9++
                MOVE    R4, R3                  ; R3: word address of the entry
                AND     0xFFFD, SR
                SHL     2, R3
                ADD     M2M$RAMROM_DATA, R3
                MOVE    @R3++, R8               ; address hi
                RSUB    _TR_HEX4, 1
                MOVE    @R3++, R8               ; address lo
                RSUB    _TR_HEX4, 1
                MOVE    0x20, @R9++
                MOVE    @R3++, R8               ; data
                MOVE    R8, R10
                MOVE    @R3, R11                ; flags
                MOVE    R11, R8
                AND     0x1000, R8              ; an fp sample: "F.." (SDRAM address, count hi)
                RBRA    _TR_NOTF, Z
                MOVE    0x46, @R9++             ; 'F'
                MOVE    0x2E, @R9++
                MOVE    0x2E, @R9++
                RBRA    _TR_D, 1
_TR_NOTF        MOVE    R11, R8
                AND     0x0800, R8              ; a low-memory write: "LH." / "Ll." (data half)
                RBRA    _TR_NOTL, Z
                MOVE    0x4C, @R9++             ; 'L'
                MOVE    R11, R8
                AND     0x0400, R8
                RBRA    _TR_LH, Z
                MOVE    0x6C, @R9++             ; 'l' low half
                RBRA    _TR_LD, 1
_TR_LH          MOVE    0x48, @R9++             ; 'H' high half
_TR_LD          MOVE    0x2E, @R9++
                RBRA    _TR_D, 1
_TR_NOTL        MOVE    R11, R8
                AND     0x0200, R8              ; a SONIC DMA access (sonic-dmatrace): "DRH" / "DWl"
                RBRA    _TR_NOTD, Z
                MOVE    0x44, @R9++             ; 'D'
                MOVE    R11, R8
                AND     0x8000, R8
                RBRA    _TR_DW, Z
                MOVE    0x52, @R9++             ; 'R'
                RBRA    _TR_DH, 1
_TR_DW          MOVE    0x57, @R9++             ; 'W'
_TR_DH          MOVE    R11, R8
                AND     0x0100, R8
                RBRA    _TR_DHH, Z
                MOVE    0x6C, @R9++             ; 'l' low half
                RBRA    _TR_D, 1
_TR_DHH         MOVE    0x48, @R9++             ; 'H' high half
                RBRA    _TR_D, 1
_TR_NOTD        MOVE    R11, R8
                AND     0x8000, R8
                RBRA    _TR_WR, Z
                MOVE    0x52, @R9++             ; 'R'
                RBRA    _TR_STRB, 1
_TR_WR          MOVE    0x57, @R9++             ; 'W'
_TR_STRB        MOVE    R11, R8
                AND     0x4000, R8
                RBRA    _TR_U, !Z
                MOVE    0x55, @R9++             ; 'U' (UDS active)
                RBRA    _TR_L, 1
_TR_U           MOVE    0x2D, @R9++             ; '-'
_TR_L           MOVE    R11, R8
                AND     0x2000, R8
                RBRA    _TR_LN, !Z
                MOVE    0x4C, @R9++             ; 'L'
                RBRA    _TR_D, 1
_TR_LN          MOVE    0x2D, @R9++
_TR_D           MOVE    0x20, @R9++
                MOVE    R10, R8
                RSUB    _TR_HEX4, 1             ; data
                MOVE    0x20, @R9++
                MOVE    R11, R8
                AND     0x00FF, R8
                RSUB    _TR_HEX2, 1             ; fp count low byte
                MOVE    0x20, @R9++
                MOVE    2, @R1                  ; the PC ring: entry R4 at word 2 * R4
                MOVE    R4, R3
                AND     0xFFFD, SR
                SHL     1, R3
                ADD     M2M$RAMROM_DATA, R3
                MOVE    @R3++, R8               ; PC hi
                RSUB    _TR_HEX4, 1
                MOVE    @R3, R8                 ; PC lo
                RSUB    _TR_HEX4, 1
                MOVE    0, @R9
                RET

; R8 -> 4 hex digits at @R9 (R9 advances); R8 preserved
_TR_HEX4        INCRB
                MOVE    R8, R0
                AND     0xFFFB, SR
                SHR     12, R0
                RSUB    _TR_DIGIT, 1
                MOVE    R8, R0
                AND     0xFFFB, SR
                SHR     8, R0
                RSUB    _TR_DIGIT, 1
                MOVE    R8, R0
                AND     0xFFFB, SR
                SHR     4, R0
                RSUB    _TR_DIGIT, 1
                MOVE    R8, R0
                RSUB    _TR_DIGIT, 1
                DECRB
                RET
; R8 (low byte) -> 2 hex digits at @R9
_TR_HEX2        INCRB
                MOVE    R8, R0
                AND     0xFFFB, SR
                SHR     4, R0
                RSUB    _TR_DIGIT, 1
                MOVE    R8, R0
                RSUB    _TR_DIGIT, 1
                DECRB
                RET
; the low nibble of R0 as a digit at @R9++
_TR_DIGIT       AND     0x000F, R0
                ADD     TRACE_DIGITS, R0
                MOVE    @R0, @R9++
                RET
; copy the string at R8 (no terminator) to @R9
_TR_STRCPY      INCRB
_TR_SC_L        MOVE    @R8++, R0
                CMP     0, R0
                RBRA    _TR_SC_X, Z
                MOVE    R0, @R9++
                RBRA    _TR_SC_L, 1
_TR_SC_X        DECRB
                RET

TRACE_DIGITS    .ASCII_W "0123456789ABCDEF"
TRACE_HDR       .ASCII_W "MegaMac CPU trace - the last bus cycles (I/O side)"
TRACE_S1        .ASCII_W "fp="
TRACE_S2        .ASCII_W " at="
TRACE_S3        .ASCII_W " wp="
TRACE_S4        .ASCII_W " fl="
TRACE_S5        .ASCII_W " be="
TRACE_S6        .ASCII_W " pc="
TRACE_S7        .ASCII_W " h="
TRACE_C1        .ASCII_W " fi="                 ; the counters' labels: 5 words each, in order
                .ASCII_W " wr="
                .ASCII_W " wk="
                .ASCII_W " or="
                .ASCII_W " br="
                .ASCII_W " l2="
                .ASCII_W " vw="                 ; the VRAM fast-port writes and reads (2026-10-27)
                .ASCII_W " vr="
TRACE_C2        .ASCII_W " eth="                ; the SONIC (2026-10-28): frames sent & received, ISR, CR, the link
                .ASCII_W " isr="
                .ASCII_W " scr="
                .ASCII_W " lnk="
TRACE_C3        .ASCII_W " dmn="                ; the SONIC's DMA path (sonic-dmalat, 2026-11-17): accesses, the longest
                .ASCII_W " dcx="                ; coherency and SDRAM waits, the last load-CAM's duration and CDC
                .ASCII_W " dmx="
                .ASCII_W " lcd="
                .ASCII_W " lcc="
                .ASCII_W " sr="                 ; (irq-dbg) word 37: the island's SR at the freeze; word 38 " iq=":
                .ASCII_W " iq="                 ; {ph[3:0], irq_pend, irq_hold, irq_go, older_busy, i_rd, eac_v_use, rst_pending, irq_req, eaf_valid, exe_valid, sb_busy, held}
                .ASCII_W " h="                  ; (hlt-dbg, 2026-12-26) words 40..44 run together: RRRR AAAAAAAA SSSSSSSS - the halt record
                                                ; {reason[3:0], x_irq, x_step[2:0], x_vec[7:0]} (1 aerr_dbl, 2 wf_dbl frame store, 3 wf_dbl in
                                                ; P_EXC/RTE/RESET, 4 st_fatal, 5 odd vector), the faulting address, the frame's SP
TRACE_UHDR      .ASCII_W "TRACE"
SCREEN_H1       .ASCII_W "SCREEN1 640 480"
SCREEN_H8       .ASCII_W "SCREEN8 640 480"
TRACE_UEND      .ASCII_W "END"

; ----------------------------------------------------------------------------
; Core specific constants and strings
; ----------------------------------------------------------------------------

#include "osm_const.asm"                        ; generated by make_rom.sh

; This needs to be the last thing before the "Variables" section starts
END_OF_ROM      .DW 0

#ifdef RELEASE
                .ORG    0x9000                  ; M2M$CODE_WIN (.ORG takes no symbol)
                .DW     0x4B00                  ; bank 0: BANK_F32W
#include "../../M2M/QNICE/monitor/fat32_write.asm"

                .ORG    0x9000                  ; M2M$CODE_WIN
                .DW     0x4B01                  ; bank 1: BANK_F32F
#include "../../M2M/QNICE/monitor/fat32_wfile.asm"

                .ORG    0x9000                  ; M2M$CODE_WIN
                .DW     0x4B02                  ; bank 2: BANK_SHARE (M5: the SD card folder)
; ----------------------------------------------------------------------------
; Shared folder (Megamiga 0.6.1; MegaMac M5, 2026-10-25: taken over as code
; bank BANK_SHARE for the SD card application CORE/sdtool - the Mac program
; speaks the same protocol through the shared memory at $50F3C000; the volume
; is /megamac of the HOME card (SHR_SLOT), always mounted, no menu toggle;
; the lock and file tables are smaller; everything else is Megamiga's text)
;
; The folder /amiga of the external SD card (the back slot, M2M-UPSTREAM
; sd-host: the card one can pull to share files with a computer) as an AmigaOS
; volume. On the
; Amiga, the handler MegamigaFS (CORE/share) turns every DOS packet into a
; request in the shared memory at $DD4000 (share_buf.vhd, QNICE device
; MAC_DEV_SHARE) and waits; SHARE_STEP answers it from the SD card. The
; protocol is the one of MiSTer's MiSTerFileSystem (request layouts of MiSTer's
; miminig_fs_messages.h), so MiSTer's own handler works too:
;
;   word 0x000  request number, written last by the Amiga: (n + 77) << 8 | n
;   word 0x001  0xA55A while the request is pending; the firmware writes the
;               request number there once the response is complete
;   word 0x002  the request, then the response: 32-bit fields, big-endian,
;               field n at words 2 + 2n (n = 0 is a size), names as BSTRs
;   word 0x7FC  Megamiga status for MegamigaFS: 0x4D53 ('MS'), then bit 15 =
;               volume present and bits 14..0 = the generation, then the
;               protocol version. The generation changes whenever the volume
;               goes away or comes back: MegamigaFS shows that as a disk change.
;   word 0x7F6  event counters (diagnostics, the ShareInfo tool shows them):
;               0 (was: raw card-detect changes), card removals and
;               insertions, new card generations, 0 (was: slot switches),
;               mounts
;   word 0x800  the data buffer (4 KB) of READ
;
; Volume: /amiga is mounted on the device handle SHARE_DEV of its own (a copy
; of SDC_DEV1, the handle of the external card that the Shell and the core
; use: the volume needs its own current directory) about a second after the
; core starts and after a card is inserted. Every new generation of the
; external card (sdcards.asm: a card-detect level that held for ~100 ms, so a
; glitch of the signal does not look like a disk change to the Amiga) takes
; the volume down first.
; The main menu item " Mount SDCard" (AEXP_OSM_SHARE) ejects the volume
; while it is off, without touching the card; switching it on inserts it
; (after the same ~1 s as a card change). It is off at every start: the
; settings file may hold it on, so PREP_START clears it, and until then
; (SHR_INSW = SHR_INSW_BOOT) SHARE_STEP does not look at it.
;
; Locks and files: a lock is an object - the root (/amiga), a directory (its
; first cluster) or a file (the first cluster of its directory and its index
; in that directory) - in one of SHR_LOCKS_N slots. Its key is the generation
; (high word) and the slot + 1 (low word), so a lock from before a card change
; is refused (ERROR_DEVICE_NOT_MOUNTED) instead of meaning something else.
; Key 0 is the root. Open files are FAT32 handles in SHR_FILES_N slots, keyed
; the same way. An Amiga reset (the reset counter of share_buf.vhd) frees all.
;
; The SD sector buffer of the external card: SHARE_DEV is a second device
; handle on its controller (next to SDC_DEV1), and every device handle tracks
; the owner of the buffer itself. So a request first flushes and releases the
; buffer of SDC_DEV1 (SHR_TAKE_BUF) and finally releases its own
; (SHR_GIVE_BUF): between two time slices nobody claims the buffer, and every
; handle re-reads its sector on its next access.
; ----------------------------------------------------------------------------

SHR_W_FLAG      .EQU    0x8000                  ; the shared memory (window 0):
SHR_W_ACK       .EQU    0x8001                  ; request flag, answer flag,
SHR_W_REQ       .EQU    0x8002                  ; request/response,
SHR_W_STAT      .EQU    0x87FC                  ; status words,
SHR_W_EVC       .EQU    0x87F6                  ; event counters,
SHR_W_DATA      .EQU    0x8800                  ; data buffer
SHR_W_RSTC      .EQU    0x8000                  ; window 1: the reset counter
SHR_W_BYTES     .EQU    0x8000                  ; byte 0 of the shared memory
SHR_ST_UP       .EQU    0x8000                  ; status: volume present
SHR_LOCKS_N     .EQU    16                      ; lock slots (MegaMac: 64 on the Amiga)
SHR_LOCK_SZ     .EQU    8                       ; an object (see SHR_OT)
SHR_FILES_N     .EQU    4                       ; open files (MegaMac: 8): the FDH (15
SHR_FILE_SZ     .EQU    24                      ; words, FAT32$FDH_STRUCT_SIZE),
SHR_F_OBJ       .EQU    15                      ; its object (8 words) and
SHR_F_USED      .EQU    23                      ; "used" (1: read, 2: write)
SHR_DEBOUNCE    .EQU    768                     ; IO$CYC_MID ticks: ~1 s
SHR_EVC_N       .EQU    6                       ; event counters:
SHR_EV_RAW      .EQU    0                       ; (unused: 0)
SHR_EV_OUT      .EQU    1                       ; card removed
SHR_EV_IN       .EQU    2                       ; card inserted
SHR_EV_SDCH     .EQU    3                       ; new card generations
SHR_EV_SLOT     .EQU    4                       ; (unused: 0)
SHR_EV_MOUNT    .EQU    5                       ; mount attempts
SHR_INSW_BOOT   .EQU    0xFFFF                  ; SHR_INSW before PREP_START
SHR_PROTO       .EQU    2                       ; protocol version (2: writes)
SHR_W_TIME      .EQU    0x87F0                  ; the Amiga time of a request
SHR_MAXNAME     .EQU    106                     ; fib_FileName: 108 bytes

SHR_T_ROOT      .EQU    1                       ; object types
SHR_T_DIR       .EQU    2
SHR_T_FILE      .EQU    3

; AmigaOS DOS packet types
SHR_A_LOCATE    .EQU    8
SHR_A_FREELOCK  .EQU    15
SHR_A_DELETE    .EQU    16
SHR_A_RENAME    .EQU    17
SHR_A_COPYDIR   .EQU    19
SHR_A_SETPROT   .EQU    21
SHR_A_CREATEDIR .EQU    22
SHR_A_EXAMINE   .EQU    23
SHR_A_EXNEXT    .EQU    24
SHR_A_DISKINFO  .EQU    25
SHR_A_INFO      .EQU    26
SHR_A_SETCOMM   .EQU    28
SHR_A_PARENT    .EQU    29
SHR_A_SETDATE   .EQU    34
SHR_A_SAMELOCK  .EQU    40
SHR_A_READ      .EQU    82                      ; 'R'
SHR_A_WRITE     .EQU    87                      ; 'W'
SHR_A_FINDUPD   .EQU    1004
SHR_A_FINDIN    .EQU    1005
SHR_A_FINDOUT   .EQU    1006
SHR_A_END       .EQU    1007
SHR_A_SEEK      .EQU    1008
SHR_A_TRUNCATE  .EQU    1022
SHR_A_EXFH      .EQU    1034

; AmigaOS DOS error codes
SHR_E_NOMEM     .EQU    103                     ; ERROR_NO_FREE_STORE
SHR_E_INUSE     .EQU    202                     ; ERROR_OBJECT_IN_USE
SHR_E_EXISTS    .EQU    203                     ; ERROR_OBJECT_EXISTS
SHR_E_NAME      .EQU    210                     ; ERROR_INVALID_COMPONENT_NAME
SHR_E_DIRNE     .EQU    216                     ; ERROR_DIRECTORY_NOT_EMPTY
SHR_E_FULL      .EQU    221                     ; ERROR_DISK_FULL
SHR_E_NOTFOUND  .EQU    205                     ; ERROR_OBJECT_NOT_FOUND
SHR_E_UNKNOWN   .EQU    209                     ; ERROR_ACTION_NOT_KNOWN
SHR_E_LOCK      .EQU    211                     ; ERROR_INVALID_LOCK
SHR_E_TYPE      .EQU    212                     ; ERROR_OBJECT_WRONG_TYPE
SHR_E_WPROT     .EQU    214                     ; ERROR_DISK_WRITE_PROTECTED
SHR_E_NOTMNT    .EQU    218                     ; ERROR_DEVICE_NOT_MOUNTED
SHR_E_SEEK      .EQU    219                     ; ERROR_SEEK_ERROR
SHR_E_NODISK    .EQU    226                     ; ERROR_NO_DISK
SHR_E_NOMORE    .EQU    232                     ; ERROR_NO_MORE_ENTRIES

SHR_DIRNAME     .ASCII_W "/"                    ; MegaMac: the whole card (Steve: "cannot go to root")
SHR_VOLNAME     .ASCII_W "SDCard"

; the packet types and their handlers; each handler returns the DOS error
; code in R8 (0 = success) and may clobber R8..R12
SHR_ACTIONS     .DW     SHR_A_LOCATE,    SHR_DO_LOCATE
                .DW     SHR_A_FREELOCK,  SHR_DO_FREELOCK
                .DW     SHR_A_COPYDIR,   SHR_DO_COPYDIR
                .DW     SHR_A_PARENT,    SHR_DO_PARENT
                .DW     SHR_A_EXAMINE,   SHR_DO_EXAMINE
                .DW     SHR_A_EXNEXT,    SHR_DO_EXNEXT
                .DW     SHR_A_EXFH,      SHR_DO_EXFH
                .DW     SHR_A_FINDIN,    SHR_DO_FINDIN
                .DW     SHR_A_READ,      SHR_DO_READ
                .DW     SHR_A_SEEK,      SHR_DO_SEEK
                .DW     SHR_A_END,       SHR_DO_END
                .DW     SHR_A_SAMELOCK,  SHR_DO_SAMELOCK
                .DW     SHR_A_INFO,      SHR_DO_INFO
                .DW     SHR_A_DISKINFO,  SHR_DO_INFO
                .DW     SHR_A_FINDOUT,   SHR_DO_FINDOUT
                .DW     SHR_A_FINDUPD,   SHR_DO_FINDUPD
                .DW     SHR_A_WRITE,     SHR_DO_WRITE
                .DW     SHR_A_DELETE,    SHR_DO_DELETE
                .DW     SHR_A_RENAME,    SHR_DO_RENAME
                .DW     SHR_A_CREATEDIR, SHR_DO_MKDIR
                .DW     SHR_A_SETPROT,   SHR_DO_SETPROT
                .DW     SHR_A_SETCOMM,   SHR_DO_SETCOMM
                .DW     SHR_A_SETDATE,   SHR_DO_SETDATE
                .DW     SHR_A_TRUNCATE,  SHR_DO_SETSIZE
                .DW     0xFFFF

; days before the month (no leap day)
SHR_MDAYS       .DW     0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334

; SHARE_INIT: called once from START_FIRMWARE. No volume yet; the first mount
; follows after the debounce time. Requests already in the memory are ignored.
B0_SHARE_INIT   INCRB
                MOVE    SHARE_DEV, R0           ; nothing mounted
                MOVE    0, @R0
                MOVE    SHR_UP, R0
                MOVE    0, @R0
                MOVE    SHR_GEN, R0
                MOVE    1, @R0
                RSUB    SHR_CLOSE_ALL, 1
                RSUB    SHR_SEL, 1
                MOVE    SHR_W_FLAG, R0
                MOVE    SHR_LASTREQ, R1
                MOVE    @R0, @R1
                MOVE    M2M$RAMROM_4KWIN, R0    ; window 1: the reset counter
                MOVE    1, @R0
                MOVE    SHR_W_RSTC, R1
                MOVE    SHR_RSTSEEN, R2
                MOVE    @R1, @R2
                MOVE    0, @R0
                MOVE    SHR_SDGEN, R0           ; the first SHARE_STEP sees a
                MOVE    0, @R0                  ; new card (generations start
                                                ; at 1, sdcards.asm)
                MOVE    SHR_EVC, R0             ; no events yet
                MOVE    SHR_EVC_N, R1
_SHI_EV         MOVE    0, @R0++
                SUB     1, R1
                RBRA    _SHI_EV, !Z
                MOVE    SHR_MNT_PEND, R0
                MOVE    0, @R0
                MOVE    SHR_INSW, R0            ; the menu toggle: not read
                MOVE    SHR_INSW_BOOT, @R0      ; before PREP_START cleared it
                RSUB    SHR_STATUS, 1
                DECRB
                RET

; SHARE_STEP: called from HANDLE_CORE_IO. Follows the card, then answers a
; pending request. Leaves the device MAC_DEV_SHARE selected; all registers
; preserved.
B0_SHARE_STEP   SYSCALL(enter, 1)
                RSUB    SHR_SEL, 1
                MOVE    M2M$RAMROM_4KWIN, R0    ; window 1: the reset counter
                MOVE    1, @R0
                MOVE    SHR_W_RSTC, R1
                MOVE    @R1, R1
                MOVE    0, @R0
                MOVE    SHR_RSTSEEN, R2
                CMP     @R2, R1
                RBRA    _SHS_MEDIA, Z
                MOVE    R1, @R2                 ; the Amiga was reset: its
                RSUB    SHR_CLOSE_ALL, 1        ; locks and files are gone

_SHS_MEDIA      RSUB    SHR_MEDIA, 1

                RSUB    SHR_SEL, 1              ; a new request?
                MOVE    SHR_W_FLAG, R0
                MOVE    @R0, R1                 ; R1: request number
                MOVE    SHR_LASTREQ, R2
                CMP     @R2, R1
                RBRA    _SHS_RET, Z
                MOVE    R1, @R2
                MOVE    SHR_W_ACK, R0
                CMP     0xA55A, @R0
                RBRA    _SHS_RET, !Z
                MOVE    R1, R2                  ; high byte - 77 = low byte
                SWAP    R2, R2
                SUB     77, R2
                AND     0x00FF, R2
                MOVE    R1, R3
                AND     0x00FF, R3
                CMP     R2, R3
                RBRA    _SHS_RET, !Z
                RSUB    SHR_REQUEST, 1
                RSUB    SHR_SEL, 1
                MOVE    SHR_W_ACK, R0           ; answered
                MOVE    R1, @R0
_SHS_RET        SYSCALL(leave, 1)
                RET

; SHR_SEL: select window 0 of the shared memory. All registers preserved.
SHR_SEL         INCRB
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_SHARE, @R0
                MOVE    M2M$RAMROM_4KWIN, R0
                MOVE    0, @R0
                DECRB
                RET

; SHR_SLOT: R8 = the slot of the home card (the card the settings file and the
; disk images come from; the choice of sdcards.asm's SDC$HOMEDEV: without a
; settings file the back card if there is one, else the tray). MegaMac. Other
; registers preserved.
SHR_SLOT        MOVE    SDC_HOME, R8
                MOVE    @R8, R8
                CMP     0xFFFF, R8
                RBRA    _SHSL_RET, !Z
                MOVE    1, R8
                RSUB    SDC$PRESENT, 1
                RBRA    _SHSL_RET, C
                XOR     R8, R8
_SHSL_RET       RET

; SHR_PEND: (re)mount after the debounce time. All registers preserved.
SHR_PEND        INCRB
                MOVE    SHR_MNT_PEND, R0
                MOVE    1, @R0
                MOVE    IO$CYC_MID, R0
                MOVE    SHR_MNT_T, R1
                MOVE    @R0, @R1
                DECRB
                RET

; SHR_MEDIA: follow the external SD card (see the header): a new generation of
; it (sdcards.asm: pulled, inserted, swapped) takes the volume down, and if a
; card is there, it comes back after SHR_DEBOUNCE. All registers preserved.
SHR_MEDIA       SYSCALL(enter, 1)
                RSUB    SHR_SLOT, 1             ; MegaMac: the home card
                RSUB    SDC$GEN, 1
                MOVE    SHR_SDGEN, R0
                CMP     @R0, R8
                RBRA    _SHM_PND, Z             ; no change
                MOVE    R8, @R0
                MOVE    SHR_EVC, R3
                ADD     SHR_EV_SDCH, R3
                ADD     1, @R3
                RSUB    SHR_DOWN, 1
                MOVE    SHR_MNT_PEND, R0
                MOVE    0, @R0
                RSUB    SHR_SLOT, 1
                RSUB    SDC$PRESENT, 1
                RBRA    _SHM_INS, C
                MOVE    SHR_EVC, R3             ; removed: down until a card
                ADD     SHR_EV_OUT, R3          ; is inserted
                ADD     1, @R3
                RBRA    _SHM_PND, 1
_SHM_INS        MOVE    SHR_EVC, R3             ; inserted
                ADD     SHR_EV_IN, R3
                ADD     1, @R3
                RSUB    SHR_PEND, 1
_SHM_PND        MOVE    SHR_INSW, R0            ; still booting: off
                XOR     R9, R9
                CMP     SHR_INSW_BOOT, @R0
                RBRA    _SHM_EJ, Z
                MOVE    1, R9                   ; MegaMac: no menu toggle, the
                CMP     @R0, R9                 ; volume is always inserted;
                RBRA    _SHM_EJ, Z              ; the first time after the
                MOVE    R9, @R0                 ; boot: insert
                RSUB    SHR_PEND, 1
_SHM_EJ         CMP     0, R9                   ; ejected: down, no mount
                RBRA    _SHM_MNT, !Z
                RSUB    SHR_DOWN, 1
                MOVE    SHR_MNT_PEND, R0
                MOVE    0, @R0
                RBRA    _SHM_RET, 1
_SHM_MNT        MOVE    SHR_MNT_PEND, R0        ; mount when the time is up
                CMP     0, @R0
                RBRA    _SHM_RET, Z
                MOVE    IO$CYC_MID, R1
                MOVE    @R1, R1
                MOVE    SHR_MNT_T, R3
                SUB     @R3, R1
                CMP     SHR_DEBOUNCE, R1
                RBRA    _SHM_RET, N             ; (SHR_DEBOUNCE > R1)
                MOVE    0, @R0
                MOVE    SHR_EVC, R3
                ADD     SHR_EV_MOUNT, R3
                ADD     1, @R3
                RSUB    SHR_MOUNT, 1
_SHM_RET        RSUB    SHR_STATUS, 1
                SYSCALL(leave, 1)
                RET

; SHR_DOWN: the volume goes away (if it was there). All registers preserved.
SHR_DOWN        INCRB
                MOVE    SHR_UP, R0
                CMP     0, @R0
                RBRA    _SHD_RET, Z
                MOVE    0, @R0
                MOVE    SHARE_DEV, R0
                MOVE    0, @R0
                RSUB    SHR_CLOSE_ALL, 1
                RSUB    SHR_NEWGEN, 1
                RSUB    SHR_STATUS, 1
_SHD_RET        DECRB
                RET

; SHR_NEWGEN: next generation, 1..0x7FFF. All registers preserved.
SHR_NEWGEN      INCRB
                MOVE    SHR_GEN, R0
                MOVE    @R0, R1
                ADD     1, R1
                AND     0x7FFF, R1
                RBRA    _SHN_W, !Z
                MOVE    1, R1
_SHN_W          MOVE    R1, @R0
                DECRB
                RET

; SHR_STATUS: publish the status words. All registers preserved.
SHR_STATUS      INCRB
                RSUB    SHR_SEL, 1
                MOVE    SHR_EVC, R0
                MOVE    SHR_W_EVC, R1
                MOVE    SHR_EVC_N, R2
_SST_E          MOVE    @R0++, @R1++
                SUB     1, R2
                RBRA    _SST_E, !Z
                MOVE    SHR_W_STAT, R0
                MOVE    0x4D53, @R0++
                MOVE    SHR_GEN, R1
                MOVE    @R1, R1
                MOVE    SHR_UP, R2
                CMP     0, @R2
                RBRA    _SST_W, Z
                OR      SHR_ST_UP, R1
_SST_W          MOVE    R1, @R0++
                MOVE    SHR_PROTO, @R0
                DECRB
                RET

; SHR_CLOSE_ALL: free every lock and file, forget the directory cursor.
; All registers preserved.
SHR_CLOSE_ALL   INCRB
                MOVE    SHR_LOCKS, R0
                MOVE    SHR_LOCKS_N, R1
_SCA_L          MOVE    0, @R0
                ADD     SHR_LOCK_SZ, R0
                SUB     1, R1
                RBRA    _SCA_L, !Z
                MOVE    SHR_FILES, R0
                ADD     SHR_F_USED, R0
                MOVE    SHR_FILES_N, R1
_SCA_F          MOVE    0, @R0
                ADD     SHR_FILE_SZ, R0
                SUB     1, R1
                RBRA    _SCA_F, !Z
                MOVE    SHR_CVAL, R0
                MOVE    0, @R0
                DECRB
                RET

; SHR_TAKE_BUF: flush and release the SD sector buffer of the device handle of
; the external card that everybody else uses (see the header). All registers
; preserved.
SHR_TAKE_BUF    SYSCALL(enter, 1)
                RSUB    SHR_SLOT, 1             ; MegaMac: the home card's handle
                RSUB    SDC$DEV, 1
                RSUB    _SHR_RELDEV, 1
                SYSCALL(leave, 1)
                RET

; SHR_GIVE_BUF: release the buffer of SHARE_DEV. All registers preserved.
SHR_GIVE_BUF    SYSCALL(enter, 1)
                MOVE    SHARE_DEV, R8
                RSUB    _SHR_RELDEV, 1
                SYSCALL(leave, 1)
                RET

; _SHR_RELDEV: device handle R8, if mounted: flush the owner of the buffer,
; then nobody owns it. R8..R12 clobbered.
_SHR_RELDEV     CMP     0, @R8
                RBRA    _SRD_RET, Z
                RSUB    FAT32$FLUSH_OWNER, 1
                ADD     FAT32$DEV_BUFFERED_FDH, R8
                MOVE    0, @R8
_SRD_RET        RET

; SHR_MOUNT: mount the volume: the SD card on SHARE_DEV, /amiga as the root.
; All registers preserved.
SHR_MOUNT       SYSCALL(enter, 1)
                RSUB    SHR_TAKE_BUF, 1
                MOVE    SHARE_DEV, R8
                MOVE    0, @R8
                RSUB    SHR_SLOT, 1             ; MegaMac: the home card, mounted
                RSUB    SDC$MOUNT, 1            ; (R8: SDC_DEV1; M2M-UPSTREAM
                CMP     0, R9                   ; sd-host)
                RBRA    _SMT_ERR, !Z
                MOVE    SHARE_DEV, R9           ; a copy of its device handle:
                MOVE    FAT32$DEV_STRUCT_SIZE, R10  ; the volume needs its own
                SYSCALL(memcpy, 1)              ; current directory
                MOVE    SHARE_DEV, R8           ; (nobody owns the buffer)
                ADD     FAT32$DEV_BUFFERED_FDH, R8
                MOVE    0, @R8
                MOVE    SHARE_DEV, R8           ; the root: /amiga
                MOVE    SHR_DIRNAME, R9
                XOR     R10, R10
                RSUB    FAT32$CD, 1
                CMP     0, R9
                RBRA    _SMT_ERR, !Z
                MOVE    SHARE_DEV, R0
                ADD     FAT32$DEV_AD_1STCLUS_LO, R0
                MOVE    SHR_ROOTLOCK, R1        ; the lock of key 0
                MOVE    SHR_T_ROOT, @R1++
                MOVE    @R0++, @R1++            ; (AD_1STCLUS_HI follows LO)
                MOVE    @R0, @R1++
                MOVE    5, R2                   ; no entry address, no parent
_SMT_RL         MOVE    0, @R1++
                SUB     1, R2
                RBRA    _SMT_RL, !Z
                RSUB    SHR_CLOSE_ALL, 1
                RSUB    SHR_SPACE, 1
                MOVE    SHR_UP, R0
                MOVE    1, @R0
                RSUB    SHR_NEWGEN, 1
                RSUB    SHR_STATUS, 1
                RBRA    _SMT_RET, 1
_SMT_ERR        MOVE    SHARE_DEV, R8           ; no volume until the next
                MOVE    0, @R8                  ; card event
_SMT_RET        RSUB    SHR_GIVE_BUF, 1
                SYSCALL(leave, 1)
                RET

; SHR_SPACE: SHR_TOTAL and SHR_USED in 512-byte blocks, from the boot sector
; (total sectors) and the FSInfo sector (free clusters) of the volume. Without
; a valid free count, the volume counts as full. R8..R12 clobbered.
SHR_SPACE       INCRB
                MOVE    SHR_TOTAL, R0           ; defaults: 0 blocks
                MOVE    0, @R0++
                MOVE    0, @R0
                MOVE    SHR_USED, R0
                MOVE    0, @R0++
                MOVE    0, @R0
                MOVE    SHARE_DEV, R0
                ADD     FAT32$DEV_FS_LO, R0
                MOVE    @R0++, R4               ; R5:R4: the boot sector
                MOVE    @R0, R5
                MOVE    R4, R8
                MOVE    R5, R9
                RSUB    SHR_BLOCK, 1
                RBRA    _SSP_RET, C
                MOVE    0x0020, R8              ; total sectors (32 bit)
                RSUB    SHR_SDDW, 1
                MOVE    SHR_TOTAL, R0
                MOVE    R8, @R0++
                MOVE    R9, @R0
                MOVE    R8, R6                  ; R7:R6: total
                MOVE    R9, R7
                MOVE    SHR_USED, R0            ; full until proven otherwise
                MOVE    R8, @R0++
                MOVE    R9, @R0
                MOVE    0x0030, R8              ; the FSInfo sector
                RSUB    _SHR_SDW, 1
                ADD     R8, R4
                ADDC    0, R5
                MOVE    R4, R8
                MOVE    R5, R9
                RSUB    SHR_BLOCK, 1
                RBRA    _SSP_RET, C
                MOVE    0x01E8, R8              ; free clusters
                RSUB    SHR_SDDW, 1
                CMP     0xFFFF, R9              ; unknown (0xFFFFFFFF)
                RBRA    _SSP_RET, Z
                MOVE    SHARE_DEV, R0           ; blocks = clusters x
                ADD     FAT32$DEV_SECT_PER_CLUS, R0
                MOVE    @R0, R0                 ; sectors per cluster
_SSP_MUL        CMP     R0, 1
                RBRA    _SSP_SUB, !N            ; (R0 <= 1)
                ADD     R8, R8
                ADDC    R9, R9
                AND     0xFFFB, SR              ; (shift right: clear C)
                SHR     1, R0
                AND     0x7FFF, R0
                RBRA    _SSP_MUL, 1
_SSP_SUB        CMP     R9, R7                  ; free > total: full
                RBRA    _SSP_RET, N             ; (R9 > R7, unsigned)
                RBRA    _SSP_S1, !Z
                CMP     R8, R6
                RBRA    _SSP_RET, N             ; (R8 > R6, unsigned)
_SSP_S1         SUB     R8, R6                  ; used = total - free
                SUBC    R9, R7
                MOVE    SHR_USED, R0
                MOVE    R6, @R0++
                MOVE    R7, @R0
_SSP_RET        DECRB
                RET

; SHR_BLOCK: read the SD block R9:R8 into the sector buffer of the controller.
; C=1 on an error. R8..R12 clobbered.
SHR_BLOCK       MOVE    FAT32$DEV_BLOCK_READ, R10
                MOVE    SHARE_DEV, R11
                RSUB    FAT32$CALL_DEV, 1
                CMP     0, R8
                RBRA    _SBL_ERR, !Z
                AND     0xFFFB, SR              ; C=0
                RET
_SBL_ERR        OR      0x0004, SR              ; C=1
                RET

; _SHR_SDB: byte R8 of the sector buffer -> R8. _SHR_SDW: little-endian word
; at R8 -> R8. SHR_SDDW: little-endian double word at R8 -> R9:R8.
; R9 clobbered (SDB, SDW), R10 clobbered (SDDW).
_SHR_SDB        MOVE    IO$SD_DATA_POS, R9
                MOVE    R8, @R9
                MOVE    IO$SD_DATA, R9
                MOVE    @R9, R8
                AND     0x00FF, R8
                RET
_SHR_SDW        MOVE    R8, @--SP
                ADD     1, R8                   ; high byte
                RSUB    _SHR_SDB, 1
                SWAP    R8, R9
                MOVE    @SP++, R8               ; low byte
                MOVE    R9, @--SP
                RSUB    _SHR_SDB, 1
                OR      @SP++, R8
                RET
SHR_SDDW        MOVE    R8, R10
                ADD     2, R8
                RSUB    _SHR_SDW, 1
                MOVE    R8, @--SP               ; the high word
                MOVE    R10, R8
                RSUB    _SHR_SDW, 1
                MOVE    @SP++, R9
                RET

; ----------------------------------------------------------------------------
; Shared folder: requests
; ----------------------------------------------------------------------------

; SHR_REQUEST: answer the request in the shared memory. All registers
; preserved; the shared memory is selected on return.
SHR_REQUEST     SYSCALL(enter, 1)
                MOVE    SHR_UP, R0              ; no volume: no disk
                CMP     0, @R0
                RBRA    _SRQ_UP, !Z
                MOVE    SHR_E_NODISK, R8
                RBRA    _SRQ_ANS, 1
_SRQ_UP         RSUB    SHR_TAKE_BUF, 1
                RSUB    SHR_SEL, 1
                MOVE    1, R8                   ; the packet type
                RSUB    SHR_RL, 1
                MOVE    SHR_ACTIONS, R0
_SRQ_L          MOVE    @R0++, R1
                CMP     0xFFFF, R1
                RBRA    _SRQ_UNK, Z
                MOVE    @R0++, R2
                CMP     R1, R10
                RBRA    _SRQ_L, !Z
                CMP     0, R9
                RBRA    _SRQ_L, !Z
                ASUB    R2, 1                   ; R8: error code
                RBRA    _SRQ_GIVE, 1
_SRQ_UNK        MOVE    SHR_E_UNKNOWN, R8
_SRQ_GIVE       RSUB    SHR_GIVE_BUF, 1

_SRQ_ANS        RSUB    SHR_SEL, 1              ; success and error code
                MOVE    R8, R10
                XOR     R9, R9
                CMP     0, R10
                RBRA    _SRQ_A1, !V             ; (negative: -1 etc.)
                MOVE    0xFFFF, R9
_SRQ_A1         MOVE    2, R8
                RSUB    SHR_WL, 1
                XOR     R9, R9
                XOR     R11, R11
                CMP     0, R10
                RBRA    _SRQ_A2, !Z
                MOVE    1, R11
_SRQ_A2         MOVE    R11, R10
                MOVE    1, R8
                RSUB    SHR_WL, 1
                SYSCALL(leave, 1)
                RET

; SHR_RL: field R8 of the request -> R9 (high), R10 (low). SHR_WL: R9:R10 ->
; field R8 of the response. Expect the shared memory selected. R8 preserved.
SHR_RL          MOVE    R8, R10
                ADD     R10, R10
                ADD     SHR_W_REQ, R10
                MOVE    @R10++, R9
                MOVE    @R10, R10
                RET
SHR_WL          MOVE    R8, @--SP
                ADD     R8, R8
                ADD     SHR_W_REQ, R8
                MOVE    R9, @R8++
                MOVE    R10, @R8
                MOVE    @SP++, R8
                RET

; SHR_GETB: byte R8 of the shared memory -> R9. SHR_PUTB: R9 -> byte R8.
; Expect the shared memory selected. R8 preserved; R10 clobbered (PUTB: R9).
SHR_GETB        MOVE    R8, R10
                AND     0xFFFB, SR              ; (shift right: clear C)
                SHR     1, R10
                ADD     SHR_W_BYTES, R10
                MOVE    @R10, R9
                MOVE    R8, R10
                AND     1, R10
                RBRA    _SGB_LO, !Z
                SWAP    R9, R9
_SGB_LO         AND     0x00FF, R9
                RET
SHR_PUTB        MOVE    R11, @--SP
                MOVE    R8, R10
                AND     0xFFFB, SR
                SHR     1, R10
                ADD     SHR_W_BYTES, R10
                MOVE    @R10, R11
                AND     0x00FF, R9
                MOVE    R8, @--SP
                AND     1, R8
                RBRA    _SPB_LO, !Z
                AND     0x00FF, R11             ; even byte: bits 15:8
                SWAP    R9, R9
                RBRA    _SPB_W, 1
_SPB_LO         AND     0xFF00, R11             ; odd byte: bits 7:0
_SPB_W          OR      R9, R11
                MOVE    R11, @R10
                MOVE    @SP++, R8
                MOVE    @SP++, R11
                RET

; SHR_GETNAME: the BSTR at byte R8 of the shared memory -> SHR_PATH (one
; character per word), SHR_PATH_LEN. R8..R12 clobbered.
SHR_GETNAME     INCRB
                MOVE    R8, R0
                RSUB    SHR_GETB, 1
                MOVE    R9, R1                  ; R1: length
                MOVE    SHR_PATH_LEN, R2
                MOVE    R1, @R2
                MOVE    SHR_PATH, R2
_SGN_L          CMP     0, R1
                RBRA    _SGN_RET, Z
                ADD     1, R0
                MOVE    R0, R8
                RSUB    SHR_GETB, 1
                MOVE    R9, @R2++
                SUB     1, R1
                RBRA    _SGN_L, 1
_SGN_RET        DECRB
                RET

; SHR_PUTNAME: the zero-terminated name R8 (one character per word) as the
; BSTR at byte 44 of the shared memory (the file_name of the Examine
; responses), at most SHR_MAXNAME characters. R8..R12 clobbered.
SHR_PUTNAME     INCRB
                MOVE    R8, R0
                XOR     R1, R1                  ; R1: length
_SPN_L          CMP     0, @R0
                RBRA    _SPN_E, Z
                CMP     SHR_MAXNAME, R1
                RBRA    _SPN_E, Z
                MOVE    @R0++, R9
                MOVE    45, R8
                ADD     R1, R8
                RSUB    SHR_PUTB, 1
                ADD     1, R1
                RBRA    _SPN_L, 1
_SPN_E          MOVE    44, R8
                MOVE    R1, R9
                RSUB    SHR_PUTB, 1
                DECRB
                RET

; SHR_KEY: field R8 of the request (a key) -> R8 (high), R9 (low).
; R10 clobbered.
SHR_KEY         RSUB    SHR_RL, 1
                MOVE    R9, R8
                MOVE    R10, R9
                RET

; SHR_LOCK_GET: the lock of key R8 (high):R9 (low) -> R8 = pointer to its slot
; (key 0: SHR_ROOTLOCK), C=0; or C=1 and R8 = error code. R9, R10 clobbered.
SHR_LOCK_GET    MOVE    R8, R10
                OR      R9, R10
                RBRA    _SLG_KEY, !Z
                MOVE    SHR_ROOTLOCK, R8
                RBRA    _SLG_OK, 1
_SLG_KEY        MOVE    SHR_GEN, R10
                CMP     @R10, R8
                RBRA    _SLG_SLOT, Z
                MOVE    SHR_E_NOTMNT, R8        ; a lock of another volume
                RBRA    _SLG_ERR, 1
_SLG_SLOT       SUB     1, R9
                CMP     SHR_LOCKS_N, R9
                RBRA    _SLG_INV, !N            ; (SHR_LOCKS_N <= R9 unsigned)
                MOVE    R9, R8
                AND     0xFFFD, SR              ; (x 8: clear X)
                SHL     3, R8
                ADD     SHR_LOCKS, R8
                CMP     0, @R8
                RBRA    _SLG_OK, !Z
_SLG_INV        MOVE    SHR_E_LOCK, R8
_SLG_ERR        OR      0x0004, SR              ; C=1
                RET
_SLG_OK         AND     0xFFFB, SR              ; C=0
                RET

; SHR_LOCK_NEW: a new lock of the object SHR_OT -> R9 (high), R10 (low) = its
; key, C=0; or C=1 and R8 = error code (no free slot). R11 clobbered.
SHR_LOCK_NEW    MOVE    SHR_LOCKS, R11
                XOR     R10, R10
_SLN_L          CMP     0, @R11
                RBRA    _SLN_F, Z
                ADD     SHR_LOCK_SZ, R11
                ADD     1, R10
                CMP     SHR_LOCKS_N, R10
                RBRA    _SLN_L, !Z
                MOVE    SHR_E_NOMEM, R8
                OR      0x0004, SR              ; C=1
                RET
_SLN_F          MOVE    R8, @--SP
                MOVE    SHR_OT, R8
                MOVE    R11, R9
                RSUB    SHR_OBJ_CPY, 1
                MOVE    @SP++, R8
                ADD     1, R10
                MOVE    SHR_GEN, R9
                MOVE    @R9, R9
                AND     0xFFFB, SR              ; C=0
                RET

; SHR_OBJ_CPY: copy the object (lock slot layout, 8 words) R8 to R9.
; All registers preserved.
SHR_OBJ_CPY     INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    SHR_LOCK_SZ, R2
_SOC_L          MOVE    @R0++, @R1++
                SUB     1, R2
                RBRA    _SOC_L, !Z
                DECRB
                RET

; SHR_OBJ_LOAD: the object of the lock slot R8 -> SHR_OT. R8 preserved.
SHR_OBJ_LOAD    MOVE    R9, @--SP
                MOVE    SHR_OT, R9
                RSUB    SHR_OBJ_CPY, 1
                MOVE    @SP++, R9
                RET

; SHR_OBJ_DIR: SHR_OT := the directory with the first cluster R9:R8 (the
; root if that is /amiga), its entry address unknown. All registers kept.
SHR_OBJ_DIR     INCRB
                MOVE    SHR_OT, R0
                MOVE    SHR_T_DIR, @R0++
                MOVE    R8, @R0++
                MOVE    R9, @R0++
                MOVE    5, R1
_SOD_Z          MOVE    0, @R0++
                SUB     1, R1
                RBRA    _SOD_Z, !Z
                MOVE    SHR_ROOTLOCK, R0
                ADD     1, R0
                CMP     @R0++, R8
                RBRA    _SOD_RET, !Z
                CMP     @R0, R9
                RBRA    _SOD_RET, !Z
                MOVE    SHR_OT, R0
                MOVE    SHR_T_ROOT, @R0
_SOD_RET        DECRB
                RET

; SHR_KEY_OBJ: SHR_OT := the object of the key in field R8 of the request.
; C=1 and R8 = error code if the key is not valid. R8..R10 clobbered.
SHR_KEY_OBJ     RSUB    SHR_KEY, 1
                RSUB    SHR_LOCK_GET, 1
                RBRA    _SKO_RET, C
                RSUB    SHR_OBJ_LOAD, 1
                AND     0xFFFB, SR              ; C=0
_SKO_RET        RET

; ----------------------------------------------------------------------------
; Shared folder: directories and names
; ----------------------------------------------------------------------------

; SHR_DIR_GET: the first entry of the directory with the first cluster R9:R8
; whose slot number is R10 or higher (hidden entries, "." and ".." skipped)
; -> SHR_DE, SHR_CEA, SHR_CORD, R8 = 1; R8 = 0 if there is none. The
; directory cursor continues where it can. C=1 on a FAT32 error. R9..R12
; clobbered.
SHR_DIR_GET     INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2                 ; R2: the slot number
                MOVE    SHR_CVAL, R3
                CMP     0, @R3
                RBRA    _SDG_OPEN, Z
                MOVE    SHR_CCLO, R3            ; (SHR_CCHI follows)
                CMP     @R3++, R0
                RBRA    _SDG_OPEN, !Z
                CMP     @R3, R1
                RBRA    _SDG_OPEN, !Z
                MOVE    SHR_CIDX, R3            ; not past it yet?
                CMP     @R3, R2
                RBRA    _SDG_L, !N              ; (SHR_CIDX <= R2)
_SDG_OPEN       MOVE    SHARE_DEV, R8           ; the directory becomes the
                MOVE    R8, R3                  ; current one of SHARE_DEV
                ADD     FAT32$DEV_AD_1STCLUS_LO, R3
                MOVE    R0, @R3++               ; (AD_1STCLUS_HI follows)
                MOVE    R1, @R3
                MOVE    SHR_CFDH, R9
                RSUB    FAT32$DIR_OPEN, 1
                CMP     0, R9
                RBRA    _SDG_ERR, !Z
                MOVE    SHR_CCLO, R3
                MOVE    R0, @R3++
                MOVE    R1, @R3
                MOVE    SHR_CIDX, R3
                MOVE    0, @R3
                MOVE    SHR_CCIX, R3            ; cluster 0 of the directory
                MOVE    0, @R3++
                MOVE    R0, @R3++               ; (SHR_CLCL)
                MOVE    R1, @R3
                MOVE    SHR_CVAL, R3
                MOVE    1, @R3
_SDG_L          RSUB    SHR_DIR_NEXT, 1
                RBRA    _SDG_ERR, C
                CMP     0, R8
                RBRA    _SDG_OK, Z              ; (the end)
                MOVE    SHR_CORD, R3
                CMP     R2, @R3                 ; slot number < R2: on
                RBRA    _SDG_L, N               ; (R2 > SHR_CORD)
_SDG_OK         AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SDG_ERR        MOVE    SHR_CVAL, R3
                MOVE    0, @R3
                OR      0x0004, SR              ; C=1
                DECRB
                RET

; SHR_DIR_NEXT: the next entry of the directory cursor (hidden entries and
; "." and ".." skipped) -> SHR_DE, its entry address SHR_CEA and slot number
; SHR_CORD, R8 = 1; R8 = 0 at the end. C=1 on a FAT32 error. R9..R12
; clobbered.
SHR_DIR_NEXT    INCRB
_SDN_L          MOVE    SHR_CFDH, R8
                MOVE    SHR_DE, R9
                MOVE    FAT32$FA_DEFAULT, R10
                RSUB    FAT32$DIR_LIST, 1
                CMP     0, R11
                RBRA    _SDN_ERR, !Z
                CMP     0, R10
                RBRA    _SDN_END, Z

                ; where it is: the cursor's handle points behind its short
                ; name slot (DIR_LIST moves the index on by 32)
                MOVE    SHR_CFDH, R0
                ADD     FAT32$FDH_CLUSTER_LO, R0
                MOVE    @R0++, R1               ; R2:R1: cluster
                MOVE    @R0++, R2
                MOVE    @R0++, R3               ; R3: sector (FDH_SECTOR)
                MOVE    @R0, R4                 ; R4: slot = (index - 32) / 32
                SUB     32, R4
                SHR     5, R4
                AND     0x000F, R4
                MOVE    SHR_CLCL, R0            ; a new cluster: count it
                CMP     @R0++, R1
                RBRA    _SDN_NC, !Z
                CMP     @R0, R2
                RBRA    _SDN_C, Z
_SDN_NC         RSUB    _SHR_CLSTEP, 1          ; count the clusters on the
                MOVE    SHR_CLCL, R0            ; way (DIR_LIST skips whole
                MOVE    R1, @R0++               ; clusters of deleted
                MOVE    R2, @R0                 ; entries)
_SDN_C          MOVE    SHR_CEA, R0             ; the entry address
                MOVE    R1, @R0++
                MOVE    R2, @R0++
                MOVE    R3, R5
                AND     0xFFFD, SR
                SHL     4, R5
                OR      R4, R5
                MOVE    R5, @R0
                MOVE    SHR_CCIX, R8            ; the slot number:
                MOVE    @R8, R8                 ; ((clusters x spc) +
                MOVE    SHARE_DEV, R9           ; sector) x 16 + slot
                ADD     FAT32$DEV_SECT_PER_CLUS, R9
                MOVE    @R9, R9
                SYSCALL(mulu, 1)                ; R10 (16 bits suffice:
                ADD     R3, R10                 ; FAT allows 65536 slots)
                AND     0xFFFD, SR
                SHL     4, R10
                OR      R4, R10
                MOVE    SHR_CORD, R0
                MOVE    R10, @R0
                RSUB    SHR_ISDOT, 1
                RBRA    _SDN_L, C
                MOVE    SHR_CORD, R0            ; the next slot number to
                MOVE    @R0, R1                 ; look at
                ADD     1, R1
                MOVE    SHR_CIDX, R0
                MOVE    R1, @R0
                MOVE    1, R8
                AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SDN_END        XOR     R8, R8
                AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SDN_ERR        MOVE    SHR_CVAL, R0
                MOVE    0, @R0
                OR      0x0004, SR              ; C=1
                DECRB
                RET

; _SHR_CLSTEP: SHR_CCIX += the number of steps in the cluster chain from
; SHR_CLCL to the cluster R2:R1 of the caller (SHR_DIR_NEXT). The FAT
; sectors pass through the sector buffer: the directory handle re-reads its
; sector on its next access. R8..R12 clobbered.
_SHR_CLSTEP     MOVE    SHR_CLCL, R8
                MOVE    @R8++, R5               ; R6:R5: the chain so far
                MOVE    @R8, R6
                MOVE    SHR_CFDH, R8            ; the buffer: nobody's
                RSUB    _F32_RELEASE_BUF, 1
                MOVE    0xFFFF, @--SP           ; the FAT sector cache of
                MOVE    0xFFFF, @--SP           ; _F32_FATNEXT
_SCS_L          MOVE    SHARE_DEV, R8
                MOVE    R5, R9
                MOVE    R6, R10
                MOVE    SP, R11
                RSUB    _F32_FATNEXT, 1         ; R11:R10: the next one
                MOVE    SHR_CCIX, R8
                ADD     1, @R8
                CMP     0, R9                   ; the end, or broken: stop
                RBRA    _SCS_E, !Z
                MOVE    R10, R5
                MOVE    R11, R6
                CMP     R5, R1
                RBRA    _SCS_L, !Z
                CMP     R6, R2
                RBRA    _SCS_L, !Z
_SCS_E          ADD     2, SP
                MOVE    SHR_CFDH, R8            ; (DIR_LIST owned it)
                MOVE    SHARE_DEV, R9
                ADD     FAT32$DEV_BUFFERED_FDH, R9
                MOVE    0, @R9
                RET

; SHR_ISDOT: C=1 if SHR_DE is "." or "..". R9 clobbered.
; (Results come back in C: RET is a MOVE, which changes Z and N.)
SHR_ISDOT       MOVE    SHR_DE, R9
                CMP     0x002E, @R9++
                RBRA    _SID_NO, !Z
                CMP     0, @R9                  ; "."
                RBRA    _SID_YES, Z
                CMP     0x002E, @R9++
                RBRA    _SID_NO, !Z
                CMP     0, @R9                  ; ".."
                RBRA    _SID_YES, Z
_SID_NO         AND     0xFFFB, SR              ; C=0
                RET
_SID_YES        OR      0x0004, SR              ; C=1
                RET

; SHR_DOTDOT: the first cluster of the parent of the directory R9:R8 (its
; ".." entry) -> R9:R8. C=1 on an error. The cursor is lost. R10..R12
; clobbered.
SHR_DOTDOT      INCRB
                MOVE    SHR_CVAL, R0
                MOVE    0, @R0
                MOVE    SHARE_DEV, R0
                ADD     FAT32$DEV_AD_1STCLUS_LO, R0
                MOVE    R8, @R0++
                MOVE    R9, @R0
                MOVE    SHARE_DEV, R8
                MOVE    SHR_CFDH, R9
                RSUB    FAT32$DIR_OPEN, 1
                CMP     0, R9
                RBRA    _SDD_ERR, !Z
_SDD_L          MOVE    SHR_CFDH, R8
                MOVE    SHR_DE, R9
                MOVE    FAT32$FA_DEFAULT, R10
                RSUB    FAT32$DIR_LIST, 1
                CMP     0, R11
                RBRA    _SDD_ERR, !Z
                CMP     0, R10
                RBRA    _SDD_ERR, Z             ; no ".."
                MOVE    SHR_DE, R9
                CMP     0x002E, @R9++
                RBRA    _SDD_L, !Z
                CMP     0x002E, @R9++
                RBRA    _SDD_L, !Z
                CMP     0, @R9
                RBRA    _SDD_L, !Z
                MOVE    SHR_DE, R0
                ADD     FAT32$DE_CLUS_LO, R0
                MOVE    @R0++, R8               ; (DE_CLUS_HI follows)
                MOVE    @R0, R9
                AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SDD_ERR        OR      0x0004, SR              ; C=1
                DECRB
                RET

; SHR_UPC: R8 in upper case (ASCII and ISO 8859-1). Other registers kept.
SHR_UPC         CMP     0x0061, R8
                RBRA    _SUC_RET, N             ; (R8 < 'a')
                CMP     R8, 0x007A
                RBRA    _SUC_UP, !N             ; (R8 <= 'z')
                CMP     0x00E0, R8
                RBRA    _SUC_RET, N             ; (R8 < 0xE0)
                CMP     R8, 0x00FE
                RBRA    _SUC_RET, N             ; (R8 > 0xFE)
                CMP     0x00F7, R8              ; (division sign)
                RBRA    _SUC_RET, Z
_SUC_UP         SUB     0x0020, R8
_SUC_RET        RET

; SHR_NAMEEQ: C=1 if the name in SHR_DE equals the path component SHR_CPOS,
; SHR_CLEN of SHR_PATH, ignoring case. R8..R12 clobbered.
SHR_NAMEEQ      INCRB
                MOVE    SHR_DE, R0
                MOVE    SHR_CPOS, R1
                MOVE    @R1, R1
                ADD     SHR_PATH, R1
                MOVE    SHR_CLEN, R2
                MOVE    @R2, R2
_SNE_L          CMP     0, R2
                RBRA    _SNE_END, Z
                MOVE    @R0++, R8
                CMP     0, R8
                RBRA    _SNE_NO, Z
                RSUB    SHR_UPC, 1
                MOVE    R8, R3
                MOVE    @R1++, R8
                RSUB    SHR_UPC, 1
                CMP     R3, R8
                RBRA    _SNE_NO, !Z
                SUB     1, R2
                RBRA    _SNE_L, 1
_SNE_END        CMP     0, @R0                  ; the names end together?
                RBRA    _SNE_NO, !Z
                OR      0x0004, SR              ; C=1
                DECRB
                RET
_SNE_NO         AND     0xFFFB, SR              ; C=0
                DECRB
                RET

; SHR_FIND: look up the component SHR_CPOS, SHR_CLEN in the directory R9:R8.
; Found: C=0, SHR_DE = its entry, SHR_CEA its entry address. Else C=1, R8 =
; error code. R9..R12 clobbered.
SHR_FIND        INCRB
                XOR     R10, R10
                RSUB    SHR_DIR_GET, 1
_SFI_L          RBRA    _SFI_NF, C
                CMP     0, R8
                RBRA    _SFI_NF, Z
                RSUB    SHR_NAMEEQ, 1
                RBRA    _SFI_OK, C
                RSUB    SHR_DIR_NEXT, 1
                RBRA    _SFI_L, 1
_SFI_OK         AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SFI_NF         MOVE    SHR_E_NOTFOUND, R8
                OR      0x0004, SR              ; C=1
                DECRB
                RET

; SHR_PARENT: SHR_OT := its parent directory. C=1 and R8 = error code for the
; root. R8..R12 clobbered.
SHR_PARENT      MOVE    SHR_OT, R8
                CMP     SHR_T_ROOT, @R8
                RBRA    _SPA_ROOT, Z
                CMP     SHR_T_FILE, @R8
                RBRA    _SPA_DIR, !Z
                MOVE    SHR_OC, R9              ; a file: its directory
                MOVE    @R9++, R8
                MOVE    @R9, R9
                RBRA    _SPA_SET, 1
_SPA_DIR        MOVE    SHR_OC, R9              ; a directory: ".."
                MOVE    @R9++, R8
                MOVE    @R9, R9
                RSUB    SHR_DOTDOT, 1
                RBRA    _SPA_NF, C
_SPA_SET        RSUB    SHR_OBJ_DIR, 1
                AND     0xFFFB, SR              ; C=0
                RET
_SPA_ROOT
_SPA_NF         MOVE    SHR_E_NOTFOUND, R8
                OR      0x0004, SR              ; C=1
                RET

; SHR_RESOLVE: SHR_OT := the object of the key in field R8 of the request and
; the path in SHR_PATH. AmigaDOS paths: "x:" anywhere means the root when
; nothing stands before the colon (":c/d"), otherwise the key's directory (a
; device, volume or assign name); "/" alone is the parent; a component is
; looked up ignoring case. C=1 and R8 = error code on a failure; if only the
; last component is missing, SHR_MISS = 1, SHR_OT is its directory and
; SHR_CPOS, SHR_CLEN is the component. R8..R12 clobbered.
SHR_RESOLVE     INCRB
                MOVE    SHR_MISS, R1
                MOVE    0, @R1
                RSUB    SHR_KEY_OBJ, 1
                RBRA    _SRS_ERR, C
                MOVE    SHR_PATH_LEN, R1
                MOVE    @R1, R1                 ; R1: length
                XOR     R2, R2                  ; R2: position
                MOVE    SHR_PATH, R3            ; a colon?
_SRS_C          CMP     R2, R1
                RBRA    _SRS_NOC, Z
                CMP     0x003A, @R3++
                RBRA    _SRS_COL, Z
                ADD     1, R2
                RBRA    _SRS_C, 1
_SRS_COL        CMP     0, R2                   ; ":..." is the root
                RBRA    _SRS_C1, !Z
                MOVE    SHR_ROOTLOCK, R8
                RSUB    SHR_OBJ_LOAD, 1
_SRS_C1         ADD     1, R2                   ; the path follows the colon
                RBRA    _SRS_LOOP, 1
_SRS_NOC        XOR     R2, R2

_SRS_LOOP       CMP     R2, R1                  ; the end of the path
                RBRA    _SRS_OK, Z
                MOVE    SHR_PATH, R3
                ADD     R2, R3
                CMP     0x002F, @R3             ; "/": the parent
                RBRA    _SRS_NAME, !Z
                ADD     1, R2
                RSUB    SHR_PARENT, 1
                RBRA    _SRS_ERR, C
                RBRA    _SRS_LOOP, 1

_SRS_NAME       MOVE    R2, R4                  ; R4: start of the component
_SRS_N1         ADD     1, R2
                CMP     R2, R1
                RBRA    _SRS_N2, Z
                ADD     1, R3
                CMP     0x002F, @R3
                RBRA    _SRS_N1, !Z
                MOVE    R2, R5                  ; its end; one "/" separates
                ADD     1, R2                   ; it from the next component
                RBRA    _SRS_N3, 1
_SRS_N2         MOVE    R2, R5
_SRS_N3         MOVE    SHR_CPOS, R6
                MOVE    R4, @R6
                SUB     R4, R5
                MOVE    SHR_CLEN, R6
                MOVE    R5, @R6
                MOVE    SHR_OT, R6              ; only directories have
                CMP     SHR_T_FILE, @R6         ; components
                RBRA    _SRS_INDIR, !Z
                MOVE    SHR_E_TYPE, R8
                RBRA    _SRS_ERR, 1
_SRS_INDIR      MOVE    SHR_OC, R6
                MOVE    @R6++, R8
                MOVE    @R6, R9
                RSUB    SHR_FIND, 1
                RBRA    _SRS_MISS, C
                MOVE    SHR_OC, R0              ; the directory searched:
                MOVE    @R0++, R7               ; R7 low, R6 high word
                MOVE    @R0, R6
                MOVE    SHR_DE, R0              ; a directory or a file?
                ADD     FAT32$DE_ATTRIB, R0
                MOVE    @R0, R0
                AND     FAT32$FA_DIR, R0
                RBRA    _SRS_FILE, Z
                MOVE    SHR_DE, R0
                ADD     FAT32$DE_CLUS_LO, R0
                MOVE    @R0++, R8
                MOVE    @R0, R9
                RSUB    SHR_OBJ_DIR, 1
                RBRA    _SRS_EA, 1
_SRS_FILE       MOVE    SHR_OT, R0              ; a file in the directory
                MOVE    SHR_T_FILE, @R0         ; (SHR_OC stays)
_SRS_EA         MOVE    SHR_OEA, R0             ; its entry address and
                MOVE    SHR_CEA, R8             ; directory
                MOVE    @R8++, @R0++
                MOVE    @R8++, @R0++
                MOVE    @R8, @R0++
                MOVE    R7, @R0++               ; (SHR_OPC follows SHR_OEA)
                MOVE    R6, @R0
                RBRA    _SRS_LOOP, 1

_SRS_MISS       CMP     SHR_E_NOTFOUND, R8      ; the last component is
                RBRA    _SRS_ERR, !Z            ; missing?
                CMP     R2, R1
                RBRA    _SRS_ERR, !Z
                MOVE    SHR_MISS, R0
                MOVE    1, @R0
                RBRA    _SRS_ERR, 1

_SRS_OK         AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SRS_ERR        OR      0x0004, SR              ; C=1
                DECRB
                RET

; SHR_OBJ_DE: the directory entry of the object SHR_OT (not the root) ->
; SHR_DE; SHR_OEA and SHR_OPC are known afterwards. C=1 and R8 = error code
; if it is not there (any more). R8..R12 clobbered.
SHR_OBJ_DE      INCRB
                MOVE    SHR_OEA, R0             ; the entry address known:
                MOVE    @R0++, R1               ; find it in its directory
                OR      @R0, R1
                RBRA    _SOE_DIR, Z
                MOVE    SHR_OPC, R0
                MOVE    @R0++, R8
                MOVE    @R0, R9
                XOR     R10, R10
                RSUB    SHR_DIR_GET, 1
_SOE_FL         RBRA    _SOE_NF, C
                CMP     0, R8
                RBRA    _SOE_NF, Z
                MOVE    SHR_CEA, R0
                MOVE    SHR_OEA, R1
                CMP     @R0++, @R1++
                RBRA    _SOE_FN, !Z
                CMP     @R0++, @R1++
                RBRA    _SOE_FN, !Z
                CMP     @R0, @R1
                RBRA    _SOE_OK, Z
_SOE_FN         RSUB    SHR_DIR_NEXT, 1
                RBRA    _SOE_FL, 1

_SOE_DIR        MOVE    SHR_OT, R0              ; a directory (address not
                CMP     SHR_T_FILE, @R0         ; known): the entry of its
                RBRA    _SOE_NF, Z              ; parent that has its cluster
                MOVE    SHR_OC, R0
                MOVE    @R0++, R8
                MOVE    @R0, R9
                MOVE    R8, R4
                MOVE    R9, R5
                RSUB    SHR_DOTDOT, 1
                RBRA    _SOE_NF, C
                MOVE    R8, R6                  ; R7:R6: the parent
                MOVE    R9, R7
                XOR     R10, R10
                RSUB    SHR_DIR_GET, 1
_SOE_L          RBRA    _SOE_NF, C
                CMP     0, R8
                RBRA    _SOE_NF, Z
                MOVE    SHR_DE, R0
                ADD     FAT32$DE_ATTRIB, R0
                MOVE    @R0, R1
                AND     FAT32$FA_DIR, R1
                RBRA    _SOE_N, Z
                ADD     FAT32$DE_CLUS_LO, R0    ; (DE_CLUS_LO = DE_ATTRIB + 9)
                SUB     FAT32$DE_ATTRIB, R0
                CMP     @R0++, R4
                RBRA    _SOE_N, !Z
                CMP     @R0, R5
                RBRA    _SOE_FD, Z
_SOE_N          RSUB    SHR_DIR_NEXT, 1
                RBRA    _SOE_L, 1
_SOE_FD         MOVE    SHR_OEA, R0             ; found: remember where
                MOVE    SHR_CEA, R1
                MOVE    @R1++, @R0++
                MOVE    @R1++, @R0++
                MOVE    @R1, @R0++
                MOVE    R6, @R0++               ; (SHR_OPC)
                MOVE    R7, @R0
_SOE_OK         AND     0xFFFB, SR              ; C=0
                DECRB
                RET
_SOE_NF         MOVE    SHR_E_NOTFOUND, R8
                OR      0x0004, SR              ; C=1
                DECRB
                RET

; SHR_EXFILL: the Examine response (fields 3..9 and the name) for the object
; SHR_OT; R8 = the disk key to return. R8 = error code (0 = OK). R9..R12
; clobbered.
SHR_EXFILL      INCRB
                MOVE    R8, R7                  ; R7: disk key
                MOVE    SHR_OT, R0
                CMP     SHR_T_ROOT, @R0
                RBRA    _SEF_ENT, !Z
                RSUB    SHR_SEL, 1              ; the root: the volume name,
                MOVE    SHR_VOLNAME, R8         ; no size, no date
                RSUB    SHR_PUTNAME, 1
                MOVE    SHR_T_ROOT, R1          ; R1: type (low word)
                XOR     R2, R2                  ; R2: high word of the type
                XOR     R3, R3                  ; R3: size lo, R4: size hi
                XOR     R4, R4
                XOR     R5, R5                  ; R5: protection
                MOVE    7, R8                   ; date 0
                XOR     R9, R9
                XOR     R10, R10
                RSUB    SHR_WL, 1
                MOVE    8, R8
                RSUB    SHR_WL, 1
                MOVE    9, R8
                RSUB    SHR_WL, 1
                RBRA    _SEF_W, 1

_SEF_ENT        RSUB    SHR_OBJ_DE, 1
                RBRA    _SEF_RET, C
                RBRA    _SEF_DE, 1

; SHR_EXFILL_DE: SHR_EXFILL for the entry in SHR_DE (R8 = disk key)
SHR_EXFILL_DE   INCRB
                MOVE    R8, R7
_SEF_DE         RSUB    SHR_SEL, 1
                MOVE    SHR_DE, R8
                RSUB    SHR_PUTNAME, 1
                RSUB    SHR_DATE, 1
                MOVE    SHR_DE, R0
                ADD     FAT32$DE_ATTRIB, R0
                MOVE    @R0++, R6               ; R6: attributes
                MOVE    @R0++, R3               ; (DE_SIZE_LO, DE_SIZE_HI)
                MOVE    @R0, R4
                XOR     R5, R5
                MOVE    R6, R0
                AND     FAT32$FA_READ_ONLY, R0
                RBRA    _SEF_T, Z
                MOVE    0x0005, R5              ; read-only: no write/delete
_SEF_T          MOVE    SHR_T_DIR, R1
                XOR     R2, R2
                MOVE    R6, R0
                AND     FAT32$FA_DIR, R0
                RBRA    _SEF_DIR, !Z
                MOVE    0xFFFD, R1              ; ST_FILE = -3
                MOVE    0xFFFF, R2
                RBRA    _SEF_W, 1
_SEF_DIR        XOR     R3, R3
                XOR     R4, R4

_SEF_W          MOVE    3, R8                   ; disk_key
                XOR     R9, R9
                MOVE    R7, R10
                RSUB    SHR_WL, 1
                MOVE    4, R8                   ; entry_type
                MOVE    R2, R9
                MOVE    R1, R10
                RSUB    SHR_WL, 1
                MOVE    5, R8                   ; size
                MOVE    R4, R9
                MOVE    R3, R10
                RSUB    SHR_WL, 1
                MOVE    6, R8                   ; protection
                XOR     R9, R9
                MOVE    R5, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
_SEF_RET        DECRB
                RET

; SHR_DATE: the date of SHR_DE as an AmigaOS DateStamp (days since 1978,
; minutes, ticks) in fields 7..9 of the response. R8..R12 clobbered.
SHR_DATE        INCRB
                MOVE    SHR_DE, R0
                ADD     FAT32$DE_YEAR, R0
                MOVE    @R0++, R1               ; R1: year
                MOVE    @R0++, R2               ; R2: month
                MOVE    @R0++, R3               ; R3: day
                MOVE    R1, R4                  ; R4: years since 1980
                SUB     1980, R4
                RBRA    _SDT_Y, !N
                XOR     R4, R4
_SDT_Y          MOVE    R4, R8                  ; days = 730 + 365 x years
                MOVE    365, R9                 ; + leap days before
                SYSCALL(mulu, 1)
                MOVE    R10, R5
                ADD     730, R5
                MOVE    R4, R6
                ADD     3, R6
                AND     0xFFFB, SR
                SHR     2, R6
                AND     0x3FFF, R6
                ADD     R6, R5
                CMP     R1, 2100                ; 2100 is no leap year
                RBRA    _SDT_M, !N              ; (R1 <= 2100)
                SUB     1, R5
_SDT_M          SUB     1, R2                   ; + days before the month
                AND     0x000F, R2
                CMP     R2, 11
                RBRA    _SDT_M1, !N             ; (R2 <= 11)
                XOR     R2, R2
_SDT_M1         MOVE    SHR_MDAYS, R6
                ADD     R2, R6
                ADD     @R6, R5
                CMP     2, R2                   ; March or later in a leap
                RBRA    _SDT_D, N               ; year: + 1 (2 > R2)
                MOVE    R1, R6
                AND     3, R6
                RBRA    _SDT_D, !Z
                CMP     2100, R1
                RBRA    _SDT_D, Z
                ADD     1, R5
_SDT_D          CMP     0, R3                   ; + day - 1
                RBRA    _SDT_D1, Z
                SUB     1, R3
_SDT_D1         ADD     R3, R5
                MOVE    7, R8                   ; days
                XOR     R9, R9
                MOVE    R5, R10
                RSUB    SHR_WL, 1
                MOVE    @R0++, R8               ; minutes = hour x 60 + minute
                MOVE    60, R9
                SYSCALL(mulu, 1)
                ADD     @R0++, R10
                MOVE    8, R8
                XOR     R9, R9
                RSUB    SHR_WL, 1
                MOVE    @R0, R8                 ; ticks = second x 50
                MOVE    50, R9
                SYSCALL(mulu, 1)
                MOVE    9, R8
                XOR     R9, R9
                RSUB    SHR_WL, 1
                DECRB
                RET

; SHR_FILE_GET: the open file of the handle in field 2 of the request -> R8 =
; its slot, C=0; or C=1 and R8 = error code. R9, R10 clobbered.
SHR_FILE_GET    MOVE    2, R8
                RSUB    SHR_KEY, 1
                MOVE    SHR_GEN, R10
                CMP     @R10, R8
                RBRA    _SFG_SLOT, Z
                MOVE    SHR_E_NOTMNT, R8
                RBRA    _SFG_ERR, 1
_SFG_SLOT       SUB     1, R9
                CMP     SHR_FILES_N, R9
                RBRA    _SFG_INV, !N            ; (SHR_FILES_N <= R9)
                MOVE    R9, R8                  ; x 24 = x 16 + x 8
                AND     0xFFFD, SR
                SHL     3, R8
                MOVE    R8, R10
                AND     0xFFFD, SR
                SHL     1, R8
                ADD     R10, R8
                ADD     SHR_FILES, R8
                MOVE    R8, R10
                ADD     SHR_F_USED, R10
                CMP     0, @R10
                RBRA    _SFG_INV, Z
                AND     0xFFFB, SR              ; C=0
                RET
_SFG_INV        MOVE    SHR_E_NOTFOUND, R8
_SFG_ERR        OR      0x0004, SR              ; C=1
                RET

; ----------------------------------------------------------------------------
; Shared folder: writing (the FAT32 write layer, fat32_write.asm)
; ----------------------------------------------------------------------------

; SHR_TIMEFAT: the Amiga time of the request (a DateStamp the handler puts at
; SHR_W_TIME: days since 1978, minutes, ticks) -> SHR_FDATE as FAT date and
; time. Dates before 1980 become 1980-01-01. R8..R12 clobbered.
SHR_TIMEFAT     INCRB
                RSUB    SHR_SEL, 1
                MOVE    SHR_W_TIME, R0
                ADD     1, R0
                MOVE    @R0, R1                 ; R1: days (low word)
                ADD     2, R0
                MOVE    @R0, R2                 ; R2: minutes
                ADD     2, R0
                MOVE    @R0, R3                 ; R3: ticks
                SUB     2, R0                   ; (days >= 65536: far future,
                SUB     3, R0                   ;  treated like 2157)
                MOVE    1978, R4                ; R4: year
_STF_Y          MOVE    365, R5                 ; R5: days of the year
                MOVE    R4, R6
                AND     3, R6
                RBRA    _STF_Y1, !Z
                CMP     2100, R4
                RBRA    _STF_Y1, Z
                ADD     1, R5
_STF_Y1         CMP     R5, R1                  ; days < year: this year
                RBRA    _STF_M, N               ; (R5 > R1)
                SUB     R5, R1
                ADD     1, R4
                CMP     2107, R4                ; FAT ends with 2107
                RBRA    _STF_Y, !Z
                MOVE    364, R1
_STF_M          XOR     R6, R6                  ; R6: month 0..11
_STF_ML         MOVE    SHR_MDAYS, R7           ; days in month R6: the
                ADD     R6, R7                  ; next start - this start,
                CMP     11, R6                  ; December: 31
                RBRA    _STF_DEC, Z
                MOVE    R7, R9
                ADD     1, R9
                MOVE    @R9, R8
                SUB     @R7, R8
                RBRA    _STF_M3, 1
_STF_DEC        MOVE    31, R8
_STF_M3         CMP     1, R6                   ; February in a leap year
                RBRA    _STF_M4, !Z
                CMP     365, R5
                RBRA    _STF_M4, Z
                ADD     1, R8
_STF_M4         CMP     R8, R1                  ; day in this month?
                RBRA    _STF_DT, N              ; (R8 > R1)
                SUB     R8, R1
                ADD     1, R6
                RBRA    _STF_ML, 1
_STF_DT         CMP     1980, R4                ; before 1980: 1980-01-01
                RBRA    _STF_D2, !N             ; (1980 <= R4)
                MOVE    1980, R4
                XOR     R6, R6
                XOR     R1, R1
_STF_D2         SUB     1980, R4                ; date = year << 9 | month
                AND     0xFFFD, SR              ; << 5 | day
                SHL     9, R4
                ADD     1, R6
                AND     0xFFFD, SR
                SHL     5, R6
                ADD     1, R1
                OR      R6, R4
                OR      R1, R4
                MOVE    SHR_FDATE, R0
                MOVE    R4, @R0++
                XOR     R4, R4                  ; hours = minutes / 60
_STF_H          CMP     60, R2
                RBRA    _STF_H1, N              ; (60 > R2)
                SUB     60, R2
                ADD     1, R4
                RBRA    _STF_H, 1
_STF_H1         XOR     R5, R5                  ; seconds / 2 = ticks / 100
_STF_S          CMP     100, R3
                RBRA    _STF_S1, N
                SUB     100, R3
                ADD     1, R5
                RBRA    _STF_S, 1
_STF_S1         AND     0x001F, R4              ; time = h << 11 | m << 5 |
                AND     0xFFFD, SR              ; s / 2
                SHL     11, R4
                AND     0xFFFD, SR
                SHL     5, R2
                OR      R2, R4
                AND     0x001F, R5
                OR      R5, R4
                MOVE    R4, @R0
                DECRB
                RET

; CFGS_PBSET_TMP: CFGS_PB for the directory R9:R8: the device, the directory, the
; time of the request; everything else 0. R8..R12 clobbered.
CFGS_PBSET_TMP      INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    CFGS_PB, R8              ; all 0 first
                MOVE    FAT32$PB_WS, R9
                XOR     R10, R10
                SYSCALL(memset, 1)
                MOVE    CFGS_PB, R2
                MOVE    SHARE_DEV, @R2++        ; PB_DEV
                MOVE    R0, @R2++               ; PB_DIR
                MOVE    R1, @R2
                RSUB    SHR_TIMEFAT, 1
                MOVE    SHR_FDATE, R0
                MOVE    CFGS_PB, R2
                ADD     FAT32$PB_DATE, R2
                MOVE    @R0++, @R2++
                MOVE    @R0, @R2
                MOVE    SHR_SPDIRTY, R0         ; something will change
                MOVE    1, @R0
                DECRB
                RET

; SHR_WERR: the FAT32 error code R9 as an AmigaDOS error code -> R8.
SHR_WERR        MOVE    SHR_E_FULL, R8
                CMP     FAT32$ERR_DISKFULL, R9
                RBRA    _SWE_RET, Z
                CMP     FAT32$ERR_DIRFULL, R9
                RBRA    _SWE_RET, Z
                MOVE    SHR_E_EXISTS, R8
                CMP     FAT32$ERR_EXISTS, R9
                RBRA    _SWE_RET, Z
                MOVE    SHR_E_NAME, R8
                CMP     FAT32$ERR_NAME, R9
                RBRA    _SWE_RET, Z
                MOVE    SHR_E_DIRNE, R8
                CMP     FAT32$ERR_NOTEMPTY, R9
                RBRA    _SWE_RET, Z
                MOVE    SHR_E_INUSE, R8
                CMP     FAT32$ERR_LOOP, R9
                RBRA    _SWE_RET, Z
                MOVE    SHR_E_NOTFOUND, R8
_SWE_RET        RET

; SHR_NAMECP: the path component SHR_CPOS, SHR_CLEN -> SHR_NAME (zero-
; terminated). R8..R10 clobbered.
SHR_NAMECP      MOVE    SHR_CPOS, R8
                MOVE    @R8, R8
                ADD     SHR_PATH, R8
                MOVE    SHR_CLEN, R9
                MOVE    @R9, R9
                MOVE    SHR_NAME, R10
_SNC_L          CMP     0, R9
                RBRA    _SNC_E, Z
                MOVE    @R8++, @R10++
                SUB     1, R9
                RBRA    _SNC_L, 1
_SNC_E          MOVE    0, @R10
                RET

; SHR_INUSE: C=1 if the object SHR_OT is in use: the Amiga has a lock on it
; or it is open (files: the same entry address, directories: the same
; cluster), or the core uses the file (SHR_COREUSE, SHR_DE must hold its
; entry). R8..R12 clobbered.
SHR_INUSE       INCRB
                MOVE    SHR_LOCKS, R0           ; the locks
                MOVE    SHR_LOCKS_N, R1
_SIU_L          CMP     0, @R0
                RBRA    _SIU_N, Z
                MOVE    R0, R8
                RSUB    _SHR_SAMEOBJ, 1
                RBRA    _SIU_YES, C
_SIU_N          ADD     SHR_LOCK_SZ, R0
                SUB     1, R1
                RBRA    _SIU_L, !Z
                MOVE    SHR_FILES, R0           ; the open files
                MOVE    SHR_FILES_N, R1
_SIU_F          MOVE    R0, R8
                ADD     SHR_F_USED, R8
                CMP     0, @R8
                RBRA    _SIU_FN, Z
                MOVE    R0, R8
                ADD     SHR_F_OBJ, R8
                RSUB    _SHR_SAMEOBJ, 1
                RBRA    _SIU_YES, C
_SIU_FN         ADD     SHR_FILE_SZ, R0
                SUB     1, R1
                RBRA    _SIU_F, !Z
                MOVE    SHR_DE, R8              ; the core
                ADD     FAT32$DE_CLUS_LO, R8
                MOVE    @R8++, R9
                MOVE    @R8, R10
                RSUB    SHR_COREUSE, 1
                DECRB
                RET
_SIU_YES        DECRB
                OR      0x0004, SR              ; C=1
                RET

; _SHR_SAMEOBJ: C=1 if the object R8 (lock slot layout) is SHR_OT: a file
; with the same entry address, a directory with the same cluster.
; R8..R10 clobbered.
_SHR_SAMEOBJ    MOVE    SHR_OT, R9
                CMP     @R8, @R9                ; the same type?
                RBRA    _SSO_NO, !Z
                CMP     SHR_T_FILE, @R9
                RBRA    _SSO_DIR, !Z
                ADD     3, R8                   ; files: the entry address
                ADD     3, R9
                MOVE    3, R10
                RBRA    _SSO_L, 1
_SSO_DIR        ADD     1, R8                   ; directories: the cluster
                ADD     1, R9
                MOVE    2, R10
_SSO_L          CMP     @R8++, @R9++
                RBRA    _SSO_NO, !Z
                SUB     1, R10
                RBRA    _SSO_L, !Z
                OR      0x0004, SR              ; C=1
                RET
_SSO_NO         AND     0xFFFB, SR              ; C=0
                RET

; SHR_COREUSE: C=1 if the core uses the file with the first cluster R10:R9
; (0: never): one of the two mounted SCSI images (DISK_CLUS, recorded by
; DISK_PREP) or the settings file on the home card (MegaMac: Megamiga checked
; its floppy and hard-disk images here). R8..R12 clobbered.
SHR_COREUSE     INCRB
                MOVE    R9, R0
                MOVE    R10, R1
                MOVE    R0, R2
                OR      R1, R2
                RBRA    _SCU_NO, Z
                MOVE    DISK_CLUS, R3           ; the mounted images: unit 0, 1
                MOVE    2, R2
_SCU_IMG        CMP     @R3++, R0
                RBRA    _SCU_IN, !Z
                CMP     @R3, R1
                RBRA    _SCU_YES, Z
_SCU_IN         ADD     1, R3
                SUB     1, R2
                RBRA    _SCU_IMG, !Z
                MOVE    CONFIG_FILE, R8         ; the settings file
                RSUB    _SCU_FDH, 1
                RBRA    _SCU_YES, C
_SCU_NO         DECRB
                AND     0xFFFB, SR              ; C=0
                RET
_SCU_YES        DECRB
                OR      0x0004, SR              ; C=1
                RET
; _SCU_FDH: C=1 if the file handle R8 is on the home card and starts at
; cluster R1:R0 (caller's bank). R11 clobbered.
_SCU_FDH        MOVE    R8, R11
                MOVE    @R11, R8                ; its device (0: none)
                RBRA    _SCF_NO, Z
                RSUB    SDC$SLOT, 1
                MOVE    R8, @--SP
                RSUB    SHR_SLOT, 1
                CMP     @SP++, R8
                RBRA    _SCF_NO, !Z
                MOVE    R11, R8
                ADD     FAT32$FDH_START_CLUS_LO, R8
                CMP     @R8++, R0
                RBRA    _SCF_NO, !Z
                CMP     @R8, R1
                RBRA    _SCF_NO, !Z
                OR      0x0004, SR
                RET
_SCF_NO         AND     0xFFFB, SR
                RET

; ----------------------------------------------------------------------------
; Shared folder: the packet handlers (R8 = DOS error code on return)
; ----------------------------------------------------------------------------

; LOCATE_OBJECT: key, mode, name -> key
SHR_DO_LOCATE   MOVE    20, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDL_RET, C
_SDL_NEW        RSUB    SHR_LOCK_NEW, 1
                RBRA    _SDL_RET, C
                RSUB    SHR_SEL, 1
                MOVE    3, R8
                RSUB    SHR_WL, 1
                XOR     R8, R8
_SDL_RET        RET

; FREE_LOCK: key
SHR_DO_FREELOCK MOVE    2, R8
                RSUB    SHR_KEY, 1
                MOVE    R8, R10
                OR      R9, R10
                RBRA    _SDF_RET, Z             ; (the root lock is static)
                RSUB    SHR_LOCK_GET, 1
                RBRA    _SDF_RET, C
                MOVE    0, @R8
_SDF_RET        XOR     R8, R8
                RET

; COPY_DIR (DupLock): key -> key
SHR_DO_COPYDIR  MOVE    2, R8
                RSUB    SHR_KEY_OBJ, 1
                RBRA    _SDL_RET, C
                RBRA    _SDL_NEW, 1

; PARENT: key -> key of the parent, 0 for the root
SHR_DO_PARENT   MOVE    2, R8
                RSUB    SHR_KEY_OBJ, 1
                RBRA    _SDL_RET, C
                MOVE    SHR_OT, R8
                CMP     SHR_T_ROOT, @R8
                RBRA    _SDP_UP, !Z
                RSUB    SHR_SEL, 1
                MOVE    3, R8
                XOR     R9, R9
                XOR     R10, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
                RET
_SDP_UP         RSUB    SHR_PARENT, 1
                RBRA    _SDL_RET, C
                RBRA    _SDL_NEW, 1

; EXAMINE_OBJECT: key -> FileInfoBlock fields
SHR_DO_EXAMINE  MOVE    2, R8
                RSUB    SHR_KEY_OBJ, 1
                RBRA    _SDL_RET, C
                XOR     R8, R8                  ; the first ExNext: slot 0
                RBRA    SHR_EXFILL, 1           ; (returns from there)

; EXAMINE_NEXT: key, disk key (the slot number to go on from) -> the entry.
; Slot numbers do not change when entries are deleted or created, so a
; directory can be changed while it is examined (Delete #?).
SHR_DO_EXNEXT   MOVE    2, R8
                RSUB    SHR_KEY_OBJ, 1
                RBRA    _SDL_RET, C
                MOVE    SHR_OT, R8
                CMP     SHR_T_FILE, @R8
                RBRA    _SDX_DIR, !Z
_SDX_END        MOVE    SHR_E_NOMORE, R8
                RET
_SDX_DIR        MOVE    3, R8                   ; the slot number
                RSUB    SHR_RL, 1
                CMP     0, R9
                RBRA    _SDX_END, !Z
                MOVE    SHR_OC, R8
                MOVE    @R8++, R11
                MOVE    @R8, R9
                MOVE    R11, R8
                RSUB    SHR_DIR_GET, 1
                RBRA    _SDX_END, C
                CMP     0, R8
                RBRA    _SDX_END, Z
                MOVE    SHR_CORD, R8            ; the next ExNext: behind it
                MOVE    @R8, R8
                ADD     1, R8
                RBRA    SHR_EXFILL_DE, 1        ; (returns from there)

; EXAMINE_FH: file handle -> FileInfoBlock fields
SHR_DO_EXFH     RSUB    SHR_FILE_GET, 1
                RBRA    _SDL_RET, C
                MOVE    R8, R9                  ; write back what is buffered
                RSUB    _SHR_FSYNC, 1
                ADD     SHR_F_OBJ, R8
                RSUB    SHR_OBJ_LOAD, 1
                XOR     R8, R8
                RBRA    SHR_EXFILL, 1           ; (returns from there)

; _SHR_FSYNC: write back the file slot R9 (its buffer and, if it changed,
; its size). R8 preserved; R9..R12 clobbered.
_SHR_FSYNC      MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    SHR_FDATE, R8           ; dated with this request
                RSUB    SHR_TIMEFAT, 1
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_DATE, R8
                MOVE    SHR_FDATE, R9
                MOVE    @R9++, @R8++
                MOVE    @R9, @R8
                MOVE    @SP++, R8
                MOVE    CFGS_PB, R9
                RSUB    FAT32$W_SYNC, 1
                MOVE    @SP++, R8
                RET

; FINDINPUT (Open MODE_OLDFILE): key, name -> file handle
SHR_DO_FINDIN   XOR     R12, R12                ; R12: 0 = existing only
                RBRA    _SDI_GO, 1
; FINDUPDATE (Open MODE_READWRITE): key, name -> file handle; a new file if
; there is none
SHR_DO_FINDUPD  MOVE    1, R12
                RBRA    _SDI_GO, 1
; FINDOUTPUT (Open MODE_NEWFILE): key, name -> file handle; an existing file
; becomes empty
SHR_DO_FINDOUT  MOVE    2, R12                  ; R12: 2 = make it empty
_SDI_GO         INCRB
                MOVE    R12, R7                 ; R7: the mode
                MOVE    16, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDI_MISS, !C
                CMP     0, R7                   ; not there: create it?
                RBRA    _SDI_RET, Z
                MOVE    SHR_MISS, R0
                CMP     0, @R0
                RBRA    _SDI_RET, Z
                RSUB    SHR_NAMECP, 1
                MOVE    SHR_OC, R0              ; in the directory SHR_OT
                MOVE    @R0++, R8
                MOVE    @R0, R9
                RSUB    CFGS_PBSET_TMP, 1
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_NAME, R8
                MOVE    SHR_NAME, @R8++
                MOVE    FAT32$FA_ARCHIVE, @R8   ; (PB_ATTR)
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_CREATE, 1
                CMP     0, R9
                RBRA    _SDI_NEW, Z
                RSUB    SHR_WERR, 1
                RBRA    _SDI_RET, 1
_SDI_NEW        MOVE    SHR_OT, R0              ; the new file: its object
                MOVE    SHR_OC, R1
                MOVE    SHR_T_FILE, @R0
                MOVE    SHR_OEA, R0
                MOVE    CFGS_PB, R2
                ADD     FAT32$PB_EA, R2
                MOVE    @R2++, @R0++
                MOVE    @R2++, @R0++
                MOVE    @R2, @R0++
                MOVE    @R1++, @R0++            ; SHR_OPC := SHR_OC
                MOVE    @R1, @R0
                XOR     R7, R7                  ; (it is empty already)
                RBRA    _SDI_FILE, 1
_SDI_MISS       MOVE    SHR_OT, R8              ; it is there: a file?
                CMP     SHR_T_FILE, @R8
                RBRA    _SDI_FILE, Z
                MOVE    SHR_E_TYPE, R8
                RBRA    _SDI_RET, 1

_SDI_FILE       MOVE    SHR_FILES, R0           ; a free file slot
                XOR     R1, R1
_SDI_L          MOVE    R0, R2
                ADD     SHR_F_USED, R2
                CMP     0, @R2
                RBRA    _SDI_F, Z
                ADD     SHR_FILE_SZ, R0
                ADD     1, R1
                CMP     SHR_FILES_N, R1
                RBRA    _SDI_L, !Z
                MOVE    SHR_E_NOMEM, R8
                RBRA    _SDI_RET, 1
_SDI_F          MOVE    SHR_OPC, R2             ; open it from its address
                MOVE    @R2++, R8
                MOVE    @R2, R9
                CMP     2, R7
                RBRA    _SDI_F1, Z
                MOVE    CFGS_PB, R2              ; (no PB_SET: no time needed)
                MOVE    SHARE_DEV, @R2++
                MOVE    R8, @R2++
                MOVE    R9, @R2
                RBRA    _SDI_F2, 1
_SDI_F1         RSUB    CFGS_PBSET_TMP, 1
_SDI_F2         MOVE    SHR_OEA, R2
                MOVE    CFGS_PB, R3
                ADD     FAT32$PB_EA, R3
                MOVE    @R2++, @R3++
                MOVE    @R2++, @R3++
                MOVE    @R2, @R3
                MOVE    CFGS_PB, R8
                MOVE    R0, R9
                RSUB    FAT32$W_FDH, 1
                CMP     0, R9
                RBRA    _SDI_OPEN, Z
                RSUB    SHR_WERR, 1
                RBRA    _SDI_RET, 1
_SDI_OPEN       MOVE    1, R6                   ; R6: "used": 1, 3 = the core
                MOVE    R0, R8                  ; uses the file (read only)
                ADD     FAT32$FDH_START_CLUS_LO, R8
                MOVE    @R8++, R9
                MOVE    @R8, R10
                RSUB    SHR_COREUSE, 1
                RBRA    _SDI_O1, !C
                MOVE    3, R6
_SDI_O1         CMP     2, R7                   ; make it empty?
                RBRA    _SDI_O2, !Z
                MOVE    SHR_E_INUSE, R8
                CMP     3, R6
                RBRA    _SDI_RET, Z
                MOVE    R0, R8
                MOVE    CFGS_PB, R9
                XOR     R10, R10
                XOR     R11, R11
                RSUB    FAT32$W_SETSIZE, 1
                CMP     0, R9
                RBRA    _SDI_O2, Z
                RSUB    SHR_WERR, 1
                RBRA    _SDI_RET, 1
_SDI_O2         MOVE    SHR_OT, R8              ; the object, for EXAMINE_FH
                MOVE    R0, R9
                ADD     SHR_F_OBJ, R9
                RSUB    SHR_OBJ_CPY, 1
                MOVE    R0, R8
                ADD     SHR_F_USED, R8
                MOVE    R6, @R8
                RSUB    SHR_SEL, 1
                MOVE    3, R8
                MOVE    SHR_GEN, R9
                MOVE    @R9, R9
                MOVE    R1, R10
                ADD     1, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
_SDI_RET        DECRB
                RET

; READ: file handle, buffer address (ignored), length -> bytes read, in the
; data buffer at word 0x800. Sector by sector: FAT32$FILE_SEEK to the current
; position puts its sector into the sector buffer of the SD controller, and
; the bytes are copied straight from there (a library call per byte would cost
; ten times as much); then the position moves on in the file handle.
SHR_DO_READ     RSUB    SHR_FILE_GET, 1
                RBRA    _SDL_RET, C
                INCRB
                MOVE    R8, R0                  ; R0: the file handle
                MOVE    4, R8                   ; R1: length, at most 4 KB
                RSUB    SHR_RL, 1
                MOVE    R10, R1
                CMP     0, R9
                RBRA    _SDR_MAX, !Z
                CMP     R1, 0x1000
                RBRA    _SDR_GO, !N             ; (R1 <= 0x1000)
_SDR_MAX        MOVE    0x1000, R1
_SDR_GO         XOR     R2, R2                  ; R2: bytes read
                MOVE    SHR_W_DATA, R3          ; R3: next word
                XOR     R4, R4                  ; R4: high byte waiting

_SDR_SECT       CMP     R2, R1                  ; done?
                RBRA    _SDR_DONE, Z
                MOVE    R0, R8                  ; R7:R6 = size - position
                ADD     FAT32$FDH_SIZE_LO, R8
                MOVE    @R8++, R6               ; (SIZE_HI, ACCESS_LO,
                MOVE    @R8++, R7               ;  ACCESS_HI follow)
                MOVE    @R8++, R9
                MOVE    @R8, R10
                SUB     R9, R6
                SUBC    R10, R7
                MOVE    R6, R8
                OR      R7, R8
                RBRA    _SDR_DONE, Z            ; the end of the file
                MOVE    R0, R8                  ; the sector of the position
                RSUB    FAT32$FILE_SEEK, 1      ; (R9, R10: the position)
                CMP     0, R9
                RBRA    _SDR_ERR, !Z
                MOVE    R0, R8                  ; R5: bytes from this sector:
                ADD     FAT32$FDH_INDEX, R8     ; 512 - index, at most the
                MOVE    @R8, R12                ; rest of the request and of
                MOVE    512, R5                 ; the file
                SUB     R12, R5
                MOVE    R1, R8
                SUB     R2, R8
                CMP     R5, R8
                RBRA    _SDR_N1, !N             ; (R5 <= R8)
                MOVE    R8, R5
_SDR_N1         CMP     0, R7
                RBRA    _SDR_N2, !Z
                CMP     R5, R6
                RBRA    _SDR_N2, !N             ; (R5 <= R6)
                MOVE    R6, R5
_SDR_N2         MOVE    R5, R6                  ; R6: bytes of this sector
                MOVE    R12, R7                 ; R7: index in the sector
                MOVE    IO$SD_DATA_POS, R10
                MOVE    IO$SD_DATA, R11
_SDR_B          MOVE    R7, @R10
                MOVE    @R11, R9
                ADD     1, R7
                AND     0x00FF, R9
                MOVE    R2, R12
                AND     1, R12
                RBRA    _SDR_ODD, !Z
                SWAP    R9, R4                  ; an even byte: bits 15:8
                RBRA    _SDR_NX, 1
_SDR_ODD        OR      R4, R9                  ; an odd byte completes the
                MOVE    R9, @R3++               ; word
_SDR_NX         ADD     1, R2
                SUB     1, R5
                RBRA    _SDR_B, !Z
                MOVE    R0, R8                  ; the file handle moves on
                ADD     FAT32$FDH_INDEX, R8     ; (an index of 512 is what
                MOVE    R7, @R8                 ; FAT32$FILE_RB leaves, too)
                MOVE    R0, R8
                ADD     FAT32$FDH_ACCESS_LO, R8
                ADD     R6, @R8++
                ADDC    0, @R8
                RBRA    _SDR_SECT, 1

_SDR_DONE       MOVE    R2, R5                  ; a last even byte
                AND     1, R5
                RBRA    _SDR_RES, Z
                MOVE    R4, @R3
_SDR_RES        MOVE    3, R8
                XOR     R9, R9
                MOVE    R2, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
                DECRB
                RET
_SDR_ERR        MOVE    SHR_E_NOTFOUND, R8
                DECRB
                RET

; WRITE: file handle, buffer address (ignored), length -> bytes written, from
; the data buffer at word 0x800. Like READ the other way round: FAT32$W_PUT
; puts the sector of the position into the sector buffer of the SD
; controller (and adds a cluster at the end of the file), the bytes go
; straight in, FAT32$W_ADV moves the position on. At the end, the new size
; goes into the directory entry (FAT32$W_SYNC).
SHR_DO_WRITE    RSUB    SHR_FILE_GET, 1
                RBRA    _SDL_RET, C
                INCRB
                MOVE    R8, R0                  ; R0: the file handle
                MOVE    R8, R1
                ADD     SHR_F_USED, R1
                MOVE    SHR_E_INUSE, R8         ; the core uses it
                CMP     3, @R1
                RBRA    _SDW_RET, Z
                MOVE    SHR_SPDIRTY, R1
                MOVE    1, @R1
                MOVE    4, R8                   ; R1: length, at most 4 KB
                RSUB    SHR_RL, 1
                MOVE    R10, R1
                CMP     0, R9
                RBRA    _SDW_MAX, !Z
                CMP     R1, 0x1000
                RBRA    _SDW_GO, !N             ; (R1 <= 0x1000)
_SDW_MAX        MOVE    0x1000, R1
_SDW_GO         XOR     R2, R2                  ; R2: bytes written
                MOVE    SHR_W_DATA, R3          ; R3: next word
_SDW_SECT       CMP     R2, R1                  ; done?
                RBRA    _SDW_DONE, Z
                MOVE    R0, R8
                MOVE    CFGS_PB, R9
                RSUB    FAT32$W_PUT, 1          ; R10: index, R11: room
                CMP     0, R9
                RBRA    _SDW_ERR, !Z
                MOVE    R1, R5                  ; R5: bytes now: the room,
                SUB     R2, R5                  ; at most what is left
                CMP     R5, R11
                RBRA    _SDW_N1, !N             ; (R5 <= R11)
                MOVE    R11, R5
_SDW_N1         MOVE    R5, R6                  ; R6: bytes of this sector
                MOVE    R10, R7                 ; R7: index in the sector
                MOVE    IO$SD_DATA_POS, R10
                MOVE    IO$SD_DATA, R11
_SDW_B          MOVE    R2, R12                 ; the byte: even = bits
                AND     1, R12                  ; 15:8 of the word
                RBRA    _SDW_ODD, !Z
                MOVE    @R3, R9
                SWAP    R9, R9
                RBRA    _SDW_W, 1
_SDW_ODD        MOVE    @R3++, R9
_SDW_W          AND     0x00FF, R9
                MOVE    R7, @R10
                MOVE    R9, @R11
                ADD     1, R7
                ADD     1, R2
                SUB     1, R5
                RBRA    _SDW_B, !Z
                MOVE    R0, R8
                MOVE    R6, R9
                RSUB    FAT32$W_ADV, 1
                RBRA    _SDW_SECT, 1
_SDW_DONE       MOVE    R0, R9                  ; the size, durable
                RSUB    _SHR_FSYNC, 1
                CMP     0, R9
                RBRA    _SDW_ERR, !Z
                MOVE    3, R8
                XOR     R9, R9
                MOVE    R2, R10
                RSUB    SHR_SEL, 1
                RSUB    SHR_WL, 1
                XOR     R8, R8
                RBRA    _SDW_RET, 1
_SDW_ERR        RSUB    SHR_WERR, 1
_SDW_RET        DECRB
                RET

; SEEK: file handle, position, mode (-1 start, 0 current, 1 end) -> the old
; position
SHR_DO_SEEK     RSUB    SHR_FILE_GET, 1
                RBRA    _SDL_RET, C
                INCRB
                MOVE    R8, R0                  ; R0: the file handle
                RSUB    _SHR_NEWPOS, 1          ; R2:R1: the new position
                RBRA    _SDS_ERR, C
                CMP     R2, R5                  ; past the end?
                RBRA    _SDS_ERR, N             ; (R2 > R5)
                RBRA    _SDS_GO, !Z
                CMP     R1, R4
                RBRA    _SDS_ERR, N             ; (R1 > R4)
_SDS_GO         MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                RSUB    FAT32$FILE_SEEK, 1
                CMP     0, R9
                RBRA    _SDS_ERR, !Z
                MOVE    3, R8                   ; the old position
                MOVE    R7, R9
                MOVE    R6, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
                DECRB
                RET
_SDS_ERR        MOVE    SHR_E_SEEK, R8
                DECRB
                RET

; _SHR_NEWPOS: for the file handle R0 (caller's bank): R5:R4 := size, R7:R6
; := position, R2:R1 := the position that fields 3 (offset) and 4 (mode)
; of the request ask for; C=1 if the mode is unknown or the position is
; before the start. R3, R8..R10 clobbered.
_SHR_NEWPOS     MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1++, R4               ; R5:R4: size (SIZE_HI
                MOVE    @R1++, R5               ; follows, then ACCESS_LO/HI)
                MOVE    @R1++, R6               ; R7:R6: position
                MOVE    @R1, R7
                MOVE    4, R8                   ; mode
                RSUB    SHR_RL, 1
                MOVE    R10, R3
                MOVE    3, R8                   ; R2:R1 = offset
                RSUB    SHR_RL, 1
                MOVE    R10, R1
                MOVE    R9, R2
                CMP     0xFFFF, R3              ; OFFSET_BEGINNING
                RBRA    _SNP_ADD, Z
                CMP     0, R3                   ; OFFSET_CURRENT
                RBRA    _SNP_CUR, Z
                CMP     1, R3                   ; OFFSET_END
                RBRA    _SNP_ERR, !Z
                ADD     R4, R1
                ADDC    R5, R2
                RBRA    _SNP_ADD, 1
_SNP_CUR        ADD     R6, R1
                ADDC    R7, R2
_SNP_ADD        CMP     0, R2                   ; before the start?
                RBRA    _SNP_ERR, V             ; (signed 0 > R2)
                AND     0xFFFB, SR              ; C=0
                RET
_SNP_ERR        OR      0x0004, SR              ; C=1
                RET

; SET_FILE_SIZE: file handle, offset, mode -> the new size. The position
; stays, unless it is behind the new end (then it is the end).
SHR_DO_SETSIZE  RSUB    SHR_FILE_GET, 1
                RBRA    _SDL_RET, C
                INCRB
                MOVE    R8, R0                  ; R0: the file handle
                MOVE    R8, R1
                ADD     SHR_F_USED, R1
                MOVE    SHR_E_INUSE, R8         ; the core uses it
                CMP     3, @R1
                RBRA    _SDZ_RET, Z
                RSUB    _SHR_NEWPOS, 1          ; R2:R1: the new size
                MOVE    SHR_E_SEEK, R8
                RBRA    _SDZ_RET, C
                CMP     R2, R7                  ; the position stays, or is
                RBRA    _SDZ_P, N               ; the new end (R2 > R7)
                RBRA    _SDZ_PE, !Z
                CMP     R6, R1
                RBRA    _SDZ_P, !N              ; (position <= new size)
_SDZ_PE         MOVE    R1, R6
                MOVE    R2, R7
_SDZ_P          XOR     R8, R8                  ; (PB_SET for the time; the
                XOR     R9, R9                  ;  directory does not matter)
                RSUB    CFGS_PBSET_TMP, 1
                MOVE    R0, R8
                MOVE    CFGS_PB, R9
                MOVE    R1, R10
                MOVE    R2, R11
                RSUB    FAT32$W_SETSIZE, 1
                CMP     0, R9
                RBRA    _SDZ_SK, Z
                RSUB    SHR_WERR, 1
                RBRA    _SDZ_RET, 1
_SDZ_SK         MOVE    R0, R8                  ; back to the position
                MOVE    R6, R9
                MOVE    R7, R10
                RSUB    FAT32$FILE_SEEK, 1
                RSUB    SHR_SEL, 1
                MOVE    3, R8
                MOVE    R2, R9
                MOVE    R1, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
_SDZ_RET        DECRB
                RET

; END (Close): file handle
SHR_DO_END      RSUB    SHR_FILE_GET, 1
                RBRA    _SDE_RET, C
                MOVE    R8, R9
                RSUB    _SHR_FSYNC, 1
                ADD     SHR_F_USED, R8
                MOVE    0, @R8
_SDE_RET        XOR     R8, R8
                RET

; SAME_LOCK: key, key -> LOCK_SAME (0, success), LOCK_SAME_VOLUME (1) or
; LOCK_DIFFERENT (-1)
SHR_DO_SAMELOCK INCRB
                MOVE    2, R8
                RSUB    SHR_KEY, 1
                RSUB    SHR_LOCK_GET, 1
                RBRA    _SDM_DIFF, C
                RSUB    SHR_OBJ_LOAD, 1
                MOVE    3, R8
                RSUB    SHR_KEY, 1
                RSUB    SHR_LOCK_GET, 1
                RBRA    _SDM_DIFF, C
                RSUB    _SHR_SAMEOBJ, 1
                RBRA    _SDM_VOL, !C
                XOR     R8, R8
                DECRB
                RET
_SDM_VOL        MOVE    1, R8
                DECRB
                RET
_SDM_DIFF       MOVE    0xFFFF, R8
                DECRB
                RET

; INFO, DISK_INFO: -> total and used blocks
SHR_DO_INFO     MOVE    SHR_SPDIRTY, R8         ; changed: count again
                CMP     0, @R8
                RBRA    _SDN_S, Z
                MOVE    0, @R8
                RSUB    SHR_SPACE, 1
_SDN_S          RSUB    SHR_SEL, 1
                MOVE    SHR_TOTAL, R11
                MOVE    3, R8
                MOVE    @R11++, R10
                MOVE    @R11, R9
                RSUB    SHR_WL, 1
                MOVE    SHR_USED, R11
                MOVE    4, R8
                MOVE    @R11++, R10
                MOVE    @R11, R9
                RSUB    SHR_WL, 1
                MOVE    5, R8
                XOR     R9, R9
                XOR     R10, R10
                RSUB    SHR_WL, 1
                XOR     R8, R8
                RET

; DELETE_OBJECT: key, name. Not the root, nothing in use, no directory with
; entries; the clusters are freed.
SHR_DO_DELETE   MOVE    16, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDD_RET, C
                RSUB    _SHR_WOBJ, 1            ; its entry, not in use
                RBRA    _SDD_RET, C
                MOVE    SHR_OT, R8              ; a directory: empty?
                CMP     SHR_T_DIR, @R8
                RBRA    _SDD_GO, !Z
                MOVE    SHR_OC, R8
                MOVE    @R8++, R11
                MOVE    @R8, R9
                MOVE    R11, R8
                XOR     R10, R10
                RSUB    SHR_DIR_GET, 1
                RBRA    _SDD_GO, C
                CMP     0, R8
                RBRA    _SDD_GO, Z
                MOVE    SHR_E_DIRNE, R8
                RET
_SDD_GO         RSUB    _CFGS_PBOBJ, 1           ; PB: its directory, entry
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_FLAGS, R8
                MOVE    FAT32$WDF_FREE, @R8
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_DELETE, 1
                MOVE    SHR_CVAL, R8            ; (the cursor saw it)
                MOVE    0, @R8
                XOR     R8, R8
                CMP     0, R9
                RBRA    _SDD_RET, Z
                RSUB    SHR_WERR, 1
_SDD_RET        RET

; _SHR_WOBJ: the object SHR_OT is about to change: not the root, its entry
; (SHR_DE, SHR_OEA, SHR_OPC), not in use. C=1 and R8 = error code if not.
; R8..R12 clobbered.
_SHR_WOBJ       MOVE    SHR_OT, R8
                CMP     SHR_T_ROOT, @R8
                RBRA    _SWO_ROOT, Z
                RSUB    SHR_OBJ_DE, 1
                RBRA    _SWO_RET, C
                RSUB    SHR_INUSE, 1
                RBRA    _SWO_USE, C
                AND     0xFFFB, SR              ; C=0
_SWO_RET        RET
_SWO_USE        MOVE    SHR_E_INUSE, R8
                OR      0x0004, SR
                RET
_SWO_ROOT       MOVE    SHR_E_WPROT, R8         ; (the volume itself)
                OR      0x0004, SR
                RET

; _CFGS_PBOBJ: CFGS_PB for the entry of the object SHR_OT: its directory
; SHR_OPC, its entry address SHR_OEA. R8..R12 clobbered.
_CFGS_PBOBJ      MOVE    SHR_OPC, R8
                MOVE    @R8++, R11
                MOVE    @R8, R9
                MOVE    R11, R8
                RSUB    CFGS_PBSET_TMP, 1
                MOVE    SHR_OEA, R8
                MOVE    CFGS_PB, R9
                ADD     FAT32$PB_EA, R9
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
                RET

; CREATE_DIR: key, name -> the key of a lock on the new directory
SHR_DO_MKDIR    MOVE    16, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDK_MISS, C
                MOVE    SHR_E_EXISTS, R8
                RET
_SDK_MISS       MOVE    SHR_MISS, R9
                CMP     0, @R9
                RBRA    _SDK_RET, Z
                RSUB    SHR_NAMECP, 1
                MOVE    SHR_OC, R8
                MOVE    @R8++, R11
                MOVE    @R8, R9
                MOVE    R11, R8
                RSUB    CFGS_PBSET_TMP, 1
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_NAME, R8
                MOVE    SHR_NAME, @R8
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_MKDIR, 1
                CMP     0, R9
                RBRA    _SDK_NEW, Z
                RSUB    SHR_WERR, 1
_SDK_RET        RET
_SDK_NEW        MOVE    SHR_OC, R8              ; the object: the new
                MOVE    SHR_OPC, R9             ; directory, in SHR_OC
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
                MOVE    SHR_OT, R8
                MOVE    SHR_T_DIR, @R8++
                MOVE    CFGS_PB, R9
                ADD     FAT32$PB_CL_LO, R9
                MOVE    @R9++, @R8++            ; SHR_OC
                MOVE    @R9, @R8++
                MOVE    CFGS_PB, R9              ; SHR_OEA
                ADD     FAT32$PB_EA, R9
                MOVE    @R9++, @R8++
                MOVE    @R9++, @R8++
                MOVE    @R9, @R8
                MOVE    SHR_CVAL, R8
                MOVE    0, @R8
                RBRA    _SDL_NEW, 1

; SET_PROTECT: key, mask, name. FAT knows "read-only" only: it is set when
; the file must not be written or deleted (FIBF_WRITE or FIBF_DELETE).
SHR_DO_SETPROT  MOVE    20, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDT_RET, C
                MOVE    SHR_OT, R8              ; (the volume: nothing)
                CMP     SHR_T_ROOT, @R8
                RBRA    _SDT_OK, Z
                RSUB    SHR_OBJ_DE, 1
                RBRA    _SDT_RET, C
                RSUB    _CFGS_PBOBJ, 1
                MOVE    SHR_DE, R8              ; the attributes: read-only?
                ADD     FAT32$DE_ATTRIB, R8
                MOVE    @R8, R10
                AND     0x00FE, R10
                MOVE    3, R8                   ; the mask
                RSUB    SHR_RL, 1
                AND     0x0005, R10             ; (R10: mask low word)
                RBRA    _SDT_RW, Z
                MOVE    SHR_DE, R8
                ADD     FAT32$DE_ATTRIB, R8
                MOVE    @R8, R10
                OR      FAT32$FA_READ_ONLY, R10
                RBRA    _SDT_SET, 1
_SDT_RW         MOVE    SHR_DE, R8
                ADD     FAT32$DE_ATTRIB, R8
                MOVE    @R8, R10
                AND     0x00FE, R10
_SDT_SET        AND     0x00FF, R10             ; PB_FLAGS: the attributes in
                SWAP    R10, R10                ; the high byte
                OR      FAT32$WSF_ATTR, R10
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_FLAGS, R8
                MOVE    R10, @R8
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_SETDE, 1
                CMP     0, R9
                RBRA    _SDT_OK, Z
                RSUB    SHR_WERR, 1
                RET
_SDT_OK         XOR     R8, R8
_SDT_RET        RET

; SET_COMMENT: key, name, comment. FAT has no comments: the object has to
; exist, the comment is not kept (until the .uaem files).
SHR_DO_SETCOMM  MOVE    16, R8                  ; the name: length at byte
                RSUB    SHR_GETB, 1             ; 16, characters from 18
                MOVE    SHR_PATH_LEN, R8
                MOVE    R9, @R8
                MOVE    18, R8
                RSUB    _SHR_GETCH, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDT_RET, C
                XOR     R8, R8
                RET

; _SHR_GETCH: SHR_PATH_LEN characters from byte R8 of the shared memory ->
; SHR_PATH. R8..R12 clobbered.
_SHR_GETCH      INCRB
                MOVE    R8, R0
                MOVE    SHR_PATH_LEN, R1
                MOVE    @R1, R1
                MOVE    SHR_PATH, R2
_SGC_L          CMP     0, R1
                RBRA    _SGC_RET, Z
                MOVE    R0, R8
                RSUB    SHR_GETB, 1
                MOVE    R9, @R2++
                ADD     1, R0
                SUB     1, R1
                RBRA    _SGC_L, 1
_SGC_RET        DECRB
                RET

; SET_DATE: key, DateStamp (fields 3..5), name (BSTR at byte 28)
SHR_DO_SETDATE  MOVE    28, R8
                RSUB    SHR_GETNAME, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDT_RET, C
                MOVE    SHR_OT, R8
                CMP     SHR_T_ROOT, @R8
                RBRA    _SDT_OK, Z
                RSUB    SHR_OBJ_DE, 1
                RBRA    _SDT_RET, C
                RSUB    _CFGS_PBOBJ, 1
                RSUB    SHR_SEL, 1              ; the date of the request
                MOVE    SHR_W_REQ, R8           ; (fields 3..5) where
                ADD     6, R8                   ; SHR_TIMEFAT expects one
                MOVE    SHR_W_TIME, R9
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
                RSUB    SHR_TIMEFAT, 1
                MOVE    SHR_FDATE, R8
                MOVE    CFGS_PB, R9
                ADD     FAT32$PB_DATE, R9
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_FLAGS, R8
                MOVE    FAT32$WSF_TIME, @R8
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_SETDE, 1
                CMP     0, R9
                RBRA    _SDT_OK, Z
                RSUB    SHR_WERR, 1
                RET

; RENAME_OBJECT: key, target directory key, name length (byte 20), new name
; length (21), the names (from byte 22). The object keeps its locks and open files.
SHR_DO_RENAME   INCRB
                MOVE    20, R8                  ; the old name
                RSUB    SHR_GETB, 1
                MOVE    R9, R0                  ; R0: its length
                MOVE    SHR_PATH_LEN, R8
                MOVE    R9, @R8
                MOVE    22, R8
                RSUB    _SHR_GETCH, 1
                MOVE    2, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDO_RET, C
                MOVE    SHR_OT, R8
                CMP     SHR_T_ROOT, @R8
                RBRA    _SDO_WP, Z
                RSUB    SHR_OBJ_DE, 1
                RBRA    _SDO_RET, C
                MOVE    SHR_DE, R8              ; R7:R6: its first cluster
                ADD     FAT32$DE_CLUS_LO, R8
                MOVE    @R8++, R6
                MOVE    @R8, R7
                MOVE    SHR_OT, R8              ; keep the object
                MOVE    SHR_RNOBJ, R9
                RSUB    SHR_OBJ_CPY, 1

                MOVE    21, R8                  ; the new name
                RSUB    SHR_GETB, 1
                MOVE    SHR_PATH_LEN, R8
                MOVE    R9, @R8
                MOVE    22, R8
                ADD     R0, R8
                RSUB    _SHR_GETCH, 1
                MOVE    3, R8
                RSUB    SHR_RESOLVE, 1
                RBRA    _SDO_MISS, C
                MOVE    SHR_RNOBJ, R8          ; it exists: only allowed if
                RSUB    _SHR_SAMEOBJ, 1         ; it is the object itself
                RBRA    _SDO_EX, !C             ; (another case of letters)
                MOVE    SHR_OT, R8              ; then: its directory, its
                CMP     SHR_T_FILE, @R8         ; name from the path
                RBRA    _SDO_SD, Z
                MOVE    SHR_OPC, R8
                MOVE    SHR_OC, R9
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
_SDO_SD         RSUB    SHR_NAMECP, 1
                RBRA    _SDO_GO, 1
_SDO_EX         MOVE    SHR_E_EXISTS, R8
                RBRA    _SDO_RET, 1
_SDO_MISS       MOVE    SHR_MISS, R9
                CMP     0, @R9
                RBRA    _SDO_RET, Z
                RSUB    SHR_NAMECP, 1

                ; SHR_OC: the target directory, SHR_NAME: the new name
_SDO_GO         MOVE    SHR_OC, R1
                MOVE    @R1++, R2               ; R3:R2: the target directory
                MOVE    @R1, R3
                MOVE    SHR_RNOBJ, R8           ; back to the object; only
                RSUB    SHR_OBJ_LOAD, 1         ; the core matters (locks
                MOVE    R6, R9                  ; and open files move along)
                MOVE    R7, R10
                RSUB    SHR_COREUSE, 1
                RBRA    _SDO_CHK, !C
                MOVE    SHR_E_INUSE, R8
                RBRA    _SDO_RET, 1
_SDO_CHK        RSUB    _CFGS_PBOBJ, 1
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_NAME, R8
                MOVE    SHR_NAME, @R8
                MOVE    CFGS_PB, R8
                ADD     FAT32$PB_DIR2_LO, R8
                MOVE    R2, @R8++
                MOVE    R3, @R8
                MOVE    CFGS_PB, R8
                RSUB    FAT32$W_RENAME, 1
                CMP     0, R9
                RBRA    _SDO_UPD, Z
                RSUB    SHR_WERR, 1
                RBRA    _SDO_RET, 1

                ; locks and open files of the object follow it: new entry
                ; address and directory (files: also SHR_OC; open files:
                ; also the entry address in their FDH)
_SDO_UPD        MOVE    SHR_LOCKS, R4
                MOVE    SHR_LOCKS_N, R5
_SDO_UL         CMP     0, @R4
                RBRA    _SDO_UN, Z
                MOVE    R4, R8
                RSUB    _SHR_SAMEOBJ, 1
                RBRA    _SDO_UN, !C
                MOVE    R4, R8
                RSUB    _SHR_RNSET, 1
_SDO_UN         ADD     SHR_LOCK_SZ, R4
                SUB     1, R5
                RBRA    _SDO_UL, !Z
                MOVE    SHR_FILES, R4
                MOVE    SHR_FILES_N, R5
_SDO_FL         MOVE    R4, R8
                ADD     SHR_F_USED, R8
                CMP     0, @R8
                RBRA    _SDO_FN, Z
                MOVE    R4, R8
                ADD     SHR_F_OBJ, R8
                RSUB    _SHR_SAMEOBJ, 1
                RBRA    _SDO_FN, !C
                MOVE    R4, R8
                ADD     SHR_F_OBJ, R8
                RSUB    _SHR_RNSET, 1
                MOVE    CFGS_PB, R8              ; the FDH: FDH_EA
                ADD     FAT32$PB_EA, R8
                MOVE    R4, R9
                ADD     FAT32$FDH_EA_CL_LO, R9
                MOVE    @R8++, @R9++
                MOVE    @R8++, @R9++
                MOVE    @R8, @R9
_SDO_FN         ADD     SHR_FILE_SZ, R4
                SUB     1, R5
                RBRA    _SDO_FL, !Z
                MOVE    SHR_CVAL, R8
                MOVE    0, @R8
                XOR     R8, R8
                RBRA    _SDO_RET, 1
_SDO_WP         MOVE    SHR_E_WPROT, R8
_SDO_RET        DECRB
                RET

; _SHR_RNSET: the object R8 (a lock slot or the object of a file) is now at
; PB_EA in the directory R3:R2 of the caller (SHR_DO_RENAME). R8, R9 used.
_SHR_RNSET      CMP     SHR_T_FILE, @R8
                RBRA    _SRN_D, !Z
                ADD     1, R8                   ; a file: SHR_OC too
                MOVE    R2, @R8++
                MOVE    R3, @R8++
                RBRA    _SRN_E, 1
_SRN_D          ADD     3, R8
_SRN_E          MOVE    CFGS_PB, R9              ; the entry address
                ADD     FAT32$PB_EA, R9
                MOVE    @R9++, @R8++
                MOVE    @R9++, @R8++
                MOVE    @R9, @R8++
                MOVE    R2, @R8++               ; SHR_OPC
                MOVE    R3, @R8
                RET

; End of the shared folder bank

                .ORG    0x9000                  ; M2M$CODE_WIN
                .DW     0x4B03                  ; bank 3: BANK_MAC (M5: MegaMac's own code)
; ----------------------------------------------------------------------------
; The boot picture (M5, 2026-10-26): /megamac/splash.bin on the home card is a
; 256-byte header - "MMSP", the version 1, the width and the height, big-endian
; words at bytes 4..9 - and width x height 16-bit pixels (1:5:5:5, big-endian,
; as the Macintosh writes them; CORE/tools/make_splash.py makes the file from a
; PNG). The pixels go into the HyperRAM behind the VRAM's first 256 bytes (byte
; $400100: 4K-word window SPL_WIN of M2M$HYPERRAM, word 128) through the
; framework's HyperRAM device, a word per two bytes with the first byte low (the
; HyperRAM word order of the Mac's bus), then the register MAC_DEV_SPLASH shows
; the picture until the Macintosh draws (mac_dafb.vhd). A missing file: nothing;
; a bad one: nothing, the log says so. ~0.7 s for 256x256 (f32_fread, a byte
; per call).
; ----------------------------------------------------------------------------

SPL_WIN         .EQU    0x0200                  ; byte $400000 / 2 / 4096: the VRAM
SPL_HDR_W       .EQU    128                     ; the header: 256 bytes = 128 words
SPL_HDR_REST    .EQU    123                     ; its words behind the height

; B3_SPLASH_LOAD: registers preserved
B3_SPLASH_LOAD  INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    R12, R4
                RSUB    SDC$HOMEDEV, 1          ; R8: device handle, R9: 0 = mounted
                CMP     0, R9
                RBRA    _SPL_RET, !Z
                MOVE    DISK_FDH, R9            ; (free until DISK_AUTO in PREP_START)
                MOVE    SPL_FILE, R10
                XOR     R11, R11                ; / separates the path
                SYSCALL(f32_fopen, 1)
                CMP     0, R10                  ; R10: 0 = open
                RBRA    _SPL_RET, !Z            ; no file: silently nothing
                RSUB    _SPL_WORD, 1            ; the header: "MM"
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                CMP     0x4D4D, R9
                RBRA    _SPL_BAD, !Z
                RSUB    _SPL_WORD, 1            ; "SP"
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                CMP     0x5350, R9
                RBRA    _SPL_BAD, !Z
                RSUB    _SPL_WORD, 1            ; the version
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                CMP     1, R9
                RBRA    _SPL_BAD, !Z
                RSUB    _SPL_WORD, 1            ; the width: 1..1024
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                MOVE    R9, R5                  ; R5: the width
                SUB     1, R9
                AND     0xFC00, R9
                RBRA    _SPL_BAD, !Z
                RSUB    _SPL_WORD, 1            ; the height: 1..1024
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                MOVE    R9, R6                  ; R6: the height
                SUB     1, R9
                AND     0xFC00, R9
                RBRA    _SPL_BAD, !Z
                MOVE    SPL_HDR_REST, R7        ; the rest of the header
_SPL_SKIP       RSUB    _SPL_WORD, 1
                CMP     0, R10
                RBRA    _SPL_BAD, !Z
                SUB     1, R7
                RBRA    _SPL_SKIP, !Z

                MOVE    R5, R12                 ; R12: the width (for the inner bank)
                MOVE    R6, R8
                INCRB
                MOVE    R8, R1                  ; R1: rows left
                MOVE    SPL_WIN, R2             ; R2: the 4K-word window
                MOVE    M2M$RAMROM_DATA, R3     ; R3: the write pointer, behind the header
                ADD     SPL_HDR_W, R3
                MOVE    M2M$RAMROM_DATA, R4     ; R4: the window's end
                ADD     0x1000, R4
_SPL_ROW        MOVE    R12, R0                 ; R0: words left in the row
_SPL_PIX        RSUB    _SPL_WORD, 1            ; R11: the pixel, the first byte low
                CMP     0, R10
                RBRA    _SPL_SHORT, !Z
                MOVE    M2M$RAMROM_DEV, R8      ; (the FAT32 read may have used the window)
                MOVE    M2M$HYPERRAM, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    R2, @R8
                MOVE    R11, @R3++
                CMP     R4, R3                  ; the window full?
                RBRA    _SPL_PIX1, !Z
                MOVE    M2M$RAMROM_DATA, R3     ; the next one
                ADD     1, R2
_SPL_PIX1       SUB     1, R0
                RBRA    _SPL_PIX, !Z
                SUB     1, R1
                RBRA    _SPL_ROW, !Z
                DECRB

                MOVE    M2M$RAMROM_DEV, R8      ; the register: the width, the height, on
                MOVE    MAC_DEV_SPLASH, @R8
                MOVE    M2M$RAMROM_4KWIN, R8
                MOVE    0, @R8
                MOVE    M2M$RAMROM_DATA, R8
                ADD     1, R8
                MOVE    R5, @R8++               ; word 1: the width
                MOVE    R6, @R8                 ; word 2: the height
                MOVE    M2M$RAMROM_DATA, R8
                MOVE    1, @R8                  ; word 0: on
                MOVE    SPL_LOG_OK, R8
                SYSCALL(puts, 1)
                MOVE    R5, R8
                SYSCALL(puthex, 1)
                MOVE    SPL_LOG_X, R8
                SYSCALL(puts, 1)
                MOVE    R6, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RBRA    _SPL_RET, 1

_SPL_SHORT      DECRB                           ; (the inner bank; nothing shown)
_SPL_BAD        MOVE    SPL_LOG_BAD, R8
                SYSCALL(puts, 1)
_SPL_RET        MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R4, R12
                DECRB
                RET

; _SPL_WORD: the file's next two bytes: R9 = the big-endian word, R11 = the word
; with the first byte low; R10 = 0 when read, else the FAT32 error (FAT32$EOF at
; the end). The caller tests R10 (flags do not survive RET).
_SPL_WORD       MOVE    DISK_FDH, R8
                SYSCALL(f32_fread, 1)           ; R9: the byte, R10: 0 = OK
                CMP     0, R10
                RBRA    _SPLW_RET, !Z
                MOVE    R9, R11                 ; R11: the first byte
                MOVE    DISK_FDH, R8
                SYSCALL(f32_fread, 1)
                CMP     0, R10
                RBRA    _SPLW_RET, !Z
                MOVE    R9, R10                 ; R10: the second byte
                SWAP    R11, R9                 ; R9: the first byte << 8
                OR      R10, R9                 ; ..| the second: big-endian
                SWAP    R10, R10                ; the second byte << 8
                OR      R10, R11                ; ..| the first: the first byte low
                XOR     R10, R10                ; R10: 0 = read
_SPLW_RET       RET

SPL_FILE        .ASCII_W "/megamac/splash.bin"
SPL_LOG_OK      .ASCII_W "Splash: /megamac/splash.bin shown, "
SPL_LOG_X       .ASCII_W " x "
SPL_LOG_BAD     .ASCII_W "Splash: /megamac/splash.bin is no MegaMac picture or too short (CORE/tools/make_splash.py)\n"

; ----------------------------------------------------------------------------
; 2026-12-11: PREP_START's body (the fixed ROM is full). Right before the core
; starts: the Macintosh is held, the ROM file /megamac/quadra800.rom is loaded by
; hardware (ROM_LOAD), the images with the fixed names are mounted (DISK_AUTO),
; the Mac is released: ONE start. Without the file, or when the load fails
; (the serial log says so), the Mac starts without a ROM, as before.
; R8 = R9 = 0: OK.
; ----------------------------------------------------------------------------
B3_PREP_START   INCRB
                MOVE    ZAP_CNT, R0             ; (2026-12-27) no zap pending at the start
                MOVE    0, @R0
                MOVE    MCK_WARN, R0            ; no start-up mount refused yet (2027-01-02)
                MOVE    0, @R0
                MOVE    MCK_VAL, R0             ; nothing mounted yet: no ranges for the overlap check
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                MOVE    AUTO_NAMES, R0          ; no names for the lines yet
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0++
                MOVE    0, @R0
                MOVE    ROM_LOADED, R0
                MOVE    0, @R0
                RSUB    MAC_HOLD, 1             ; the Mac waits for the ROM and the mounts
                RSUB    SDC$HOMEDEV, 1          ; R8: the home card's device handle
                CMP     0, R9
                RBRA    _BPS_NOROM, !Z
                MOVE    DISK_FDH, R9            ; (the start-up mounts' handle: free until DISK_AUTO)
                MOVE    ROM_AUTO_NAME, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _BPS_NOROM, !Z          ; no ROM file on the card
                MOVE    DISK_FDH, R8
                RSUB    ROM_LOAD, 1             ; the ROM into the SDRAM: a third of a second
                CMP     0, R8
                RBRA    _BPS_ROMOK, Z
                MOVE    R9, R8                  ; the error on the serial log
                SYSCALL(puts, 1)
                RBRA    _BPS_NOROM, 1
_BPS_ROMOK      MOVE    ROM_LOADED, R0
                MOVE    1, @R0
_BPS_NOROM      MOVE    1, R8                   ; M5: the CD drive is always there, with or
                RSUB    SCSI_UNIT, 1            ; without a disc (sectors 0 = no medium), so
                MOVE    SCSI_FL_PRESENT, R0     ; that the Mac loads its CD-ROM driver at boot
                OR      SCSI_FL_CDROM, R0       ; and a later mount is a disc inserted, no
                MOVE    R0, @R8                 ; restart (mac_scsi.vhd, 2026-10-25)
                RSUB    CFG_SIGWARN, 1          ; a settings file was reset
                RSUB    PRAM_LOAD, 1            ; the PRAM from the card, the clock
                MOVE    EXC_ON, R0              ; the exchange volume's state (2026-12-23)
                MOVE    0, @R0
                MOVE    EXC_PRESENT, R0
                MOVE    0, @R0
                MOVE    AS_EXC, R0
                MOVE    0, @R0
                MOVE    SCSI_EJ_Q, R0           ; the mount slice's state (2026-12-24)
                MOVE    0, @R0
                MOVE    MNT_SAVE_PEND, R0
                MOVE    0, @R0
                MOVE    OPTM_ACTIVE, R0         ; (a reset inside the menu left it set)
                MOVE    0, @R0
                MOVE    DISK_AUTO_DISK, R8      ; the mounts the settings file remembers, else
                XOR     R9, R9                  ; these fixed names (MNT_START, 2026-12-17)
                RSUB    MNT_START, 1
                MOVE    DISK_AUTO_CD, R8
                MOVE    1, R9
                RSUB    MNT_START, 1
                MOVE    DISK_AUTO_FLP, R8       ; the floppy image (2026-11-07)
                MOVE    2, R9
                RSUB    MNT_START, 1
                RSUB    MCK_WARN_SHOW, 1        ; a refused start-up image: its message (2027-01-02)
                RSUB    EXC_MOUNT, 1            ; the exchange volume behind them (2026-12-23)
                MOVE    ROM_LOADED, R0
                CMP     1, @R0
                RBRA    _BPS_REL, !Z
                MOVE    AUTO_NAMES, R0          ; the ROM: line shows the ROM's name (manual
                MOVE    ROM_AUTO_NAME, @R0      ; load 0) once the menu has its buffers
_BPS_REL        RSUB    MAC_RELEASE, 1          ; and now the Macintosh starts
                MOVE    SHR_INSW, R0            ; M5: the shared folder mounts from
                MOVE    0, @R0                  ; now on (SHARE_STEP, ~1 s)
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; B3_ROM_LOAD (2026-12-11, after MegaPPC): the ROM file R8 (an open handle) into
; the SDRAM by hardware. The file is mounted as the sector engine's unit 1
; (DISK_PREP, as a CD image: the extent map, the size, the handle moved to its
; end so that the Shell streams nothing), the sector count (at most 2048 = 1 MB)
; is written to the ROM device's window 0xFFFD - mac_romload.vhd then reads the
; sectors through the IDE board straight into mac_sdram's writer - its ok/failed
; is polled (some 10 s at most), and unit 1 is freed again (DISK_EJECT) for the
; CD. The Macintosh must be held (MAC_HOLD) meanwhile. A mounted CD is gone
; after it. Output as DISK_PREP: R8 = 0 or an error code with R9 = the message;
; R10..R12 kept.
; ----------------------------------------------------------------------------
B3_ROM_LOAD     INCRB
                MOVE    R8, R0                  ; R0: the handle
                MOVE    CD_RAW, R1              ; a ROM file: plain sectors, no cue sheet
                MOVE    0, @R1
                MOVE    CD_XFRM, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                MOVE    1, R9                   ; unit 1
                RSUB    DISK_PREP, 1
                CMP     0, R8
                RBRA    _BRL_RET, !Z            ; (its error code and message)
                MOVE    R0, R1                  ; the sectors: the size >> 9, at most 2048
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R2                 ; R2: the size's high word
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R3                 ; R3: its low word
                AND     0xFFFB, SR              ; (C = 0: shift in zeros)
                SHR     9, R3
                CMP     0x0010, R2              ; a megabyte or more: 2048
                RBRA    _BRL_CAP, !N
                AND     0xFFFD, SR              ; (X = 0)
                SHL     7, R2
                OR      R3, R2                  ; R2: the sectors
                RBRA    _BRL_GO, 1
_BRL_CAP        MOVE    2048, R2
_BRL_GO         MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_ROM, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0xFFFD, @R1
                MOVE    M2M$RAMROM_DATA, R1     ; R1: the loader's word 0
                MOVE    R2, @R1                 ; the count: the load starts
                MOVE    4000, R4                ; at most about 10 s
_BRL_W1         MOVE    0x2000, R5
_BRL_W2         MOVE    @R1, R6
                AND     0x0006, R6              ; ok or failed?
                RBRA    _BRL_DONE, !Z
                SUB     1, R5
                RBRA    _BRL_W2, !Z
                SUB     1, R4
                RBRA    _BRL_W1, !Z
_BRL_DONE       RSUB    DISK_EJECT, 1           ; unit 1 is the CD's again (no medium, the engine off)
                CMP     0x0002, R6
                RBRA    _BRL_OK, Z
                MOVE    ROM_E_LOAD, R8
                MOVE    ROM_ERR_LOAD, R9
                RBRA    _BRL_RET, 1
_BRL_OK         XOR     R8, R8
                XOR     R9, R9
_BRL_RET        DECRB
                RET

; ----------------------------------------------------------------------------
; B3_RC_CMD (2026-12-11, after MegaPPC's / z486's remote control): the serial
; monitor's commands for driving the machine from outside (CORE/tools/macmon.py):
;   k hhhh   a key event: bits 6..0 the MEGA65 key number (the matrix scan's
;            numbering, mac_keyboard.vhd's table), bit 8 = down   -> MAC_DEV_RC word 0
;   c hhhh   mouse motion: bits 7..0 dx (right +), 15..8 dy (up +), signed -> word 1
;   b hhhh   bit 0 = the mouse button held                              -> word 2
;   K hhhh   the help menu's keys (KEYB_NEWKEYS's bits) as pressed
;   N uuuu path<CR>  mount the image file at path (on the settings file's card) as
;            unit u (0 Disk, 1 CD, 2 Floppy), as the start-up mounts (DISK_AUTO):
;            the line shows the name; prints "MOUNT OK" or "MOUNT ERR"
;   n uuuu   eject unit u (1 the CD, 2 the floppy): "EJECT OK" / "EJECT ERR"
;   u        (perf, 2026-12-27) the island's performance counters: a write into the
;            trace's window 4 snapshots the sixteen 48-bit counters, then "PERF " and
;            the 16 values as 12 hex digits each, space-separated, one line
;            (CORE/tools/perfstat.py reads two and prints the difference)
; Any other letter: nothing (the fixed ROM's dispatcher sends every unknown letter here).
; In: R9 = the letter, R8 = the word (k, c, b, K); N and n read their digits and
; the path from the serial port themselves (SER_HEX4, SER_CHAR: ~10 ms per
; character at most). Every register preserved (HANDLE_CORE_IO's contract).
; ----------------------------------------------------------------------------
B3_RC_CMD       INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R8, R0                  ; R0: the word
                MOVE    R9, R1                  ; R1: the letter
                CMP     0x004B, R1              ; 'K'
                RBRA    _RC_KEYS, Z
                CMP     0x004E, R1              ; 'N'
                RBRA    _RC_MOUNT, Z
                CMP     0x006E, R1              ; 'n'
                RBRA    _RC_EJECT, Z
                CMP     0x004C, R1              ; 'L'
                RBRA    _RC_LOAD, Z
                CMP     0x0075, R1              ; 'u': the performance counters (perf)
                RBRA    _RC_PERF, Z
                MOVE    M2M$RAMROM_DEV, R5      ; k, c, b: the device's word 0, 1, 2
                MOVE    MAC_DEV_RC, @R5
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    0, @R5
                MOVE    M2M$RAMROM_DATA, R5
                CMP     0x006B, R1              ; 'k'
                RBRA    _RC_PUT, Z
                ADD     1, R5
                CMP     0x0063, R1              ; 'c'
                RBRA    _RC_PUT, Z
                ADD     1, R5
                CMP     0x0062, R1              ; 'b'
                RBRA    _RC_PUT, Z
                RBRA    _RC_RET, 1              ; any other letter: nothing (perf: the dispatcher's fall-through)
_RC_PUT         MOVE    R0, @R5
                RBRA    _RC_RET, 1

                ; 'u' (perf): snapshot and print the sixteen 48-bit counters of mac_trace's window 4
_RC_PERF        MOVE    M2M$RAMROM_DEV, R5
                MOVE    MAC_DEV_TRACE, @R5
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    4, @R5
                MOVE    M2M$RAMROM_DATA, R6
                MOVE    0, @R6                  ; any write into the window: the snapshot
                MOVE    64, R7
_RC_PW          SUB     1, R7                   ; it crosses to the QNICE clock (~10 us)
                RBRA    _RC_PW, !Z
                MOVE    RC_STR_PERF, R8
                SYSCALL(puts, 1)
                MOVE    16, R7                  ; 16 counters, 3 words each, high word first
_RC_PL          MOVE    @R6++, R8
                SYSCALL(puthex, 1)
                MOVE    @R6++, R8
                SYSCALL(puthex, 1)
                MOVE    @R6++, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                SUB     1, R7
                RBRA    _RC_PL, !Z
                SYSCALL(crlf, 1)
                RBRA    _RC_RET, 1
_RC_KEYS        MOVE    KEYB_NEWKEYS, R5
                OR      R0, @R5
                RBRA    _RC_RET, 1

_RC_EJECT       RSUB    SER_HEX4, 1             ; the unit
                RBRA    _RC_EJERR, !C
                CMP     1, R8
                RBRA    _RC_EJCD, Z
                CMP     2, R8
                RBRA    _RC_EJERR, !Z
                MOVE    2, R5
                RSUB    FLOP_EJECT, 1
                RBRA    _RC_EJ2, 1
_RC_EJCD        MOVE    1, R5
                RSUB    DISK_EJECT, 1
                CMP     0, R8
                RBRA    _RC_EJERR, !Z           ; (the Mac holds the disc)
_RC_EJ2         MOVE    R5, R8                  ; the line: not loaded, no name pending
                RSUB    DISK_DEV, 1
                MOVE    CRTROM_CSR_STATUS, R9
                MOVE    CRTROM_CSR_ST_IDLE, R10
                RSUB    CRTROM_CSR_W, 1
                MOVE    AUTO_NAMES, R8
                ADD     R5, R8
                ADD     1, R8
                MOVE    0, @R8
                XOR     R8, R8                  ; the settings file: no disk (2026-12-17)
                MOVE    R5, R9
                RSUB    B3_MOUNT_NOTE, 1
                MOVE    RC_STR_EJOK, R8
                SYSCALL(puts, 1)
                RBRA    _RC_RET, 1
_RC_EJERR       MOVE    RC_STR_EJERR, R8
                SYSCALL(puts, 1)
                RBRA    _RC_RET, 1

_RC_MOUNT       RSUB    SER_HEX4, 1             ; the unit
                RBRA    _RC_MERR, !C
                CMP     R8, 2                   ; N: R8 > 2
                RBRA    _RC_MERR, N
                MOVE    R8, R5                  ; R5: the unit
                MOVE    R8, R6
                AND     0xFFFD, SR              ; (X = 0)
                SHL     6, R6
                ADD     SER_NAMES, R6           ; R6: its name buffer (SER_NAME_LEN words)
                MOVE    R6, R7
                ADD     SER_NAME_LEN, R7
                SUB     1, R7                   ; R7: the last place (the zero)
                MOVE    R6, R0                  ; R0: the write pointer
_RC_MCH         RSUB    SER_CHAR, 1
                RBRA    _RC_MERR, !C
                CMP     0x000D, R8              ; CR or LF: the end
                RBRA    _RC_MGO, Z
                CMP     0x000A, R8
                RBRA    _RC_MGO, Z
                CMP     R0, R7
                RBRA    _RC_MERR, Z             ; too long
                MOVE    R8, @R0++
                RBRA    _RC_MCH, 1
_RC_MGO         MOVE    0, @R0
                CMP     R0, R6
                RBRA    _RC_MERR, Z             ; an empty path
                MOVE    AUTO_NAMES, R0          ; DISK_AUTO leaves the line's name here when it mounts
                ADD     R5, R0
                ADD     1, R0
                MOVE    0, @R0
                MOVE    R6, R8
                MOVE    R5, R9
                RSUB    DISK_AUTO, 1            ; as at the start (its errors go to the serial log)
                CMP     0, @R0
                RBRA    _RC_MERR, Z
                MOVE    R6, R8                  ; the name into its line now, if the menu has its
                MOVE    R5, R9                  ; buffers (else at the next menu open: OSM_HEAP_READY)
                ADD     1, R9
                RSUB    DISK_AUTO_NAME, 1
                MOVE    R6, R8                  ; and into the settings file (2026-12-17)
                MOVE    R5, R9
                RSUB    MNT_NOTE_PATH, 1
                MOVE    RC_STR_MOK, R8
                SYSCALL(puts, 1)
                RBRA    _RC_RET, 1
_RC_MERR        MOVE    RC_STR_MERR, R8
                SYSCALL(puts, 1)
                RBRA    _RC_RET, 1

                ; 'L' hhhh (a diagnostic, 2026-12-11): the ROM loader by hand - the Mac held, the
                ; ROM file mounted as unit 1, h sectors asked of mac_romload, the loader's state
                ; and count polled for ~16 s, the engine's taken/forwarded/failed counters (IDE
                ; device window 0 words $31..$33) printed, unit 1 freed; the Mac STAYS HELD so
                ; that the SDRAM can be read ('R' at FFF00000 + the ROM offset)
_RC_LOAD        RSUB    MAC_HOLD, 1
                RSUB    SDC$HOMEDEV, 1
                CMP     0, R9
                RBRA    _RC_LERR, !Z
                MOVE    DISK_FDH, R9
                MOVE    ROM_AUTO_NAME, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _RC_LERR, !Z
                MOVE    CD_RAW, R1
                MOVE    0, @R1
                MOVE    CD_XFRM, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                MOVE    DISK_FDH, R8
                MOVE    1, R9
                RSUB    DISK_PREP, 1
                CMP     0, R8
                RBRA    _RC_LERR, !Z
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_ROM, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0xFFFD, @R1
                MOVE    M2M$RAMROM_DATA, R1     ; R1: the loader's word 0
                MOVE    R0, @R1                 ; the count: the load starts
                MOVE    4000, R4
_RC_LW1         MOVE    0x2000, R5
_RC_LW2         MOVE    @R1, R6
                AND     0x0006, R6
                RBRA    _RC_LDONE, !Z
                SUB     1, R5
                RBRA    _RC_LW2, !Z
                SUB     1, R4
                RBRA    _RC_LW1, !Z
_RC_LDONE       MOVE    RC_STR_LOAD, R8
                SYSCALL(puts, 1)
                MOVE    @R1++, R8               ; st
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @R1, R8                 ; cnt
                SYSCALL(puthex, 1)
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_IDE, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    M2M$RAMROM_DATA, R1
                ADD     0x0031, R1
                MOVE    3, R2
_RC_LST         MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @R1++, R8
                SYSCALL(puthex, 1)
                SUB     1, R2
                RBRA    _RC_LST, !Z
                SYSCALL(crlf, 1)
                RSUB    DISK_EJECT, 1
                RBRA    _RC_RET, 1
_RC_LERR        MOVE    RC_STR_LERR, R8
                SYSCALL(puts, 1)
_RC_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

RC_STR_MOK      .ASCII_W "MOUNT OK\n"
RC_STR_MERR     .ASCII_W "MOUNT ERR\n"
RC_STR_EJOK     .ASCII_W "EJECT OK\n"
RC_STR_EJERR    .ASCII_W "EJECT ERR\n"
RC_STR_LOAD     .ASCII_W "LOAD st cnt acc fwd err: "
RC_STR_LERR     .ASCII_W "LOAD ERR\n"
RC_STR_PERF     .ASCII_W "PERF "
MST_STR_JOY     .ASCII_W "JOYOFF "

; SER_CHAR: a character from the serial port within about 10 ms -> R8.
; C = 1: OK; C = 0: a timeout. R9..R12 kept. (MegaPPC's)
SER_CHAR        INCRB
                MOVE    0xFFFF, R1              ; R1: the timeout
_SCH_WAIT       MOVE    IO$UART_SRA, R2
                MOVE    @R2, R2
                AND     0x0001, R2
                RBRA    _SCH_GOT, !Z
                SUB     1, R1
                RBRA    _SCH_WAIT, !Z
                DECRB
                AND     0xFFFB, SR              ; C = 0
                RET
_SCH_GOT        MOVE    IO$UART_RHRA, R2
                MOVE    @R2, R8
                DECRB
                OR      0x0004, SR              ; C = 1
                RET

; SER_HEX4: four hex digits from the serial port -> R8. C = 1: OK; C = 0: a
; timeout or no digit (as _HCIO_HEX, a character below '0' passes as a digit:
; the sender is macmon.py). R9..R12 kept.
SER_HEX4        INCRB
                XOR     R3, R3                  ; R3: the value
                MOVE    4, R4
_SH4_NEXT       RSUB    SER_CHAR, 1
                RBRA    _SH4_BAD, !C
                MOVE    R8, R5
                SUB     0x0030, R5              ; '0'..'9'
                CMP     R5, 9
                RBRA    _SH4_DIG, !N            ; R5 <= 9
                MOVE    R8, R5
                AND     0xFFDF, R5              ; upper case
                SUB     0x0037, R5              ; 'A' -> 10
                CMP     R5, 9
                RBRA    _SH4_BAD, !N            ; R5 <= 9: not a letter A..F
                CMP     R5, 15
                RBRA    _SH4_BAD, N             ; R5 > 15
_SH4_DIG        AND     0xFFFD, SR
                SHL     4, R3
                OR      R5, R3
                SUB     1, R4
                RBRA    _SH4_NEXT, !Z
                MOVE    R3, R8
                DECRB
                OR      0x0004, SR              ; C = 1
                RET
_SH4_BAD        DECRB
                AND     0xFFFB, SR
                RET

; B3_PCPROF (2026-12-11: was HANDLE_CORE_IO's 'h'): the PC sampled 256 times, 8 hex
; digits and a space each, one line - each sample freezes the ring (the trace
; snapshots the PC at the freeze edge, status words 8/9), waits for the words to
; cross, prints, unfreezes; the UART paces the samples (~0.8 ms each).
; CORE/tools/pcprof.py sends it in a loop. Registers preserved.
B3_PCPROF       INCRB
                MOVE    R8, @--SP
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2                   ; R2: the freeze word
                MOVE    M2M$RAMROM_DATA, R3
                ADD     8, R3                   ; R3: pc hi, R3 + 1: pc lo
                MOVE    256, R4
_HCIO_H1        MOVE    1, @R2                  ; freeze: the snapshot
                MOVE    16, R5
_HCIO_H2        SUB     1, R5                   ; ~2.5 us for the words to cross
                RBRA    _HCIO_H2, !Z
                MOVE    @R3, R8
                SYSCALL(puthex, 1)
                MOVE    R3, R6
                ADD     1, R6
                MOVE    @R6, R8
                SYSCALL(puthex, 1)
                MOVE    0, @R2                  ; unfreeze
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                SUB     1, R4
                RBRA    _HCIO_H1, !Z
                SYSCALL(crlf, 1)
                MOVE    @SP++, R8
                DECRB
                RET

; B3_RETRING (ret-ring, 2026-12-23): 'q' - the retired-PC ring (mac_trace window 3: 2048
; entries, one per retired instruction, written at the CPU clock, stopped by the freeze):
; "RET wwww" (the write pointer at the freeze = the oldest entry), the 2048 PCs oldest
; first, 8 a line, "END". Frozen for the dump unless the ring already was (a watch's
; freeze): then it stays frozen, so `q` then `t` reads both rings of one moment.
; CORE/tools/pcring.py reads it. Registers preserved.
B3_RETRING      INCRB
                MOVE    R8, @--SP
                MOVE    M2M$RAMROM_DEV, R0
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R2
                ADD     5, R2                   ; status word 5, bit 2: frozen already?
                MOVE    @R2, R7
                AND     4, R7                   ; R7: 0 = we freeze it (and unfreeze after)
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2                   ; R2: the freeze word
                MOVE    1, @R2
                MOVE    64, R5
_RR_W           SUB     1, R5                   ; the snapshot crosses (~10 us)
                RBRA    _RR_W, !Z
                MOVE    M2M$RAMROM_DATA, R3
                ADD     39, R3                  ; status word 39: the ring's write pointer at the freeze
                MOVE    @R3, R4
                AND     0x07FF, R4              ; R4: the entry = the oldest
                MOVE    _RR_HDR, R8
                SYSCALL(puts, 1)
                MOVE    R4, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                MOVE    2048, R5                ; R5: entries left
                MOVE    3, @R1                  ; window 3: the ring, entry n at word 2n
_RR_L           MOVE    R4, R3
                AND     0xFFFD, SR
                SHL     1, R3
                ADD     M2M$RAMROM_DATA, R3
                MOVE    @R3++, R8               ; PC hi
                SYSCALL(puthex, 1)
                MOVE    @R3, R8                 ; PC lo
                SYSCALL(puthex, 1)
                ADD     1, R4
                AND     0x07FF, R4
                MOVE    R4, R6
                AND     7, R6                   ; 8 a line (lines aligned to the ring's index)
                RBRA    _RR_NL, Z
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                RBRA    _RR_N, 1
_RR_NL          SYSCALL(crlf, 1)
_RR_N           SUB     1, R5
                RBRA    _RR_L, !Z
                MOVE    R4, R6                  ; (the first board read: END shared the last line when the
                AND     7, R6                   ; oldest entry was not 8-aligned - a line break first then)
                RBRA    _RR_E, Z
                SYSCALL(crlf, 1)
_RR_E           MOVE    TRACE_UEND, R8          ; "END"
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                CMP     0, R7
                RBRA    _RR_X, !Z               ; it was frozen before: it stays frozen
                MOVE    1, @R1
                MOVE    0, @R2                  ; unfreeze
_RR_X           MOVE    @SP++, R8
                DECRB
                RET
_RR_HDR         .ASCII_W "RET "

; ----------------------------------------------------------------------------
; The mounts the settings file remembers (2026-12-17; Steve: "it should not be
; fixed file names"): a mount from the menu or the remote control writes the
; image's path into the settings file's text (M2M-UPSTREAM cfg-strings) as
; "disk=/megamac/x.img", "cd=..", "floppy=.."; an eject (<No disk>, 'n') writes
; "-". PREP_START mounts what the keys say - a path, nothing for "-", the old
; fixed name (/megamac/disk.img, cd.iso, floppy.img) without the key. The path
; of a file chosen in the browser comes from its handle (Megamiga's _PR_PATHOF:
; the file's entry in its directory, then upwards through ".."); paths are on
; the home card (no "SDx:"), at most 63 characters for the start-up (the name
; buffers SER_NAMES). The text is written when the menu closes (ROSM_SAVE).
; ----------------------------------------------------------------------------
B3_PLI          INCRB
                MOVE    R8, R1                  ; R1: the handle, for the note
                MOVE    SF_VIRTUAL, R0          ; "<No disk>" chosen (BROWSE_EXTRA, 2026-12-04):
                CMP     0, @R0                  ; the line's medium goes instead of a mount
                RBRA    _PLI_EJECT, !Z
                CMP     MAC_OPTM_G_DISK, R10
                RBRA    _PLI_DISK, Z
                CMP     MAC_OPTM_G_CD, R10
                RBRA    _PLI_CD, Z
                CMP     MAC_OPTM_G_FLP, R10
                RBRA    _PLI_FLP, Z
                CMP     MAC_OPTM_G_ROM, R10
                RBRA    _PLI_ROM, Z
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET
_PLI_ROM        RSUB    MAC_HOLD, 1             ; the "ROM:" line (2026-12-11): the Macintosh held, the file into
                RSUB    ROM_LOAD, 1             ; the SDRAM by hardware (the handle is at its end after it: the
                RSUB    MAC_RELEASE, 1          ; Shell streams nothing), released = it boots the new ROM. A
                DECRB                           ; mounted CD is gone after it (the load borrows engine unit 1)
                RET
_PLI_DISK       XOR     R9, R9                  ; unit 0: the hard disk
                MOVE    0, R2
                RSUB    DISK_PREP, 1
                RBRA    _PLI_NOTE, 1
_PLI_CD         MOVE    1, R2
                RSUB    CD_PREP, 1              ; unit 1: the CD-ROM - an ISO, a raw .bin or a .cue (cue/bin, 2026-12-04)
                RBRA    _PLI_NOTE, 1
_PLI_FLP        MOVE    2, R2
                RSUB    FLOP_PREP, 1            ; the floppy image (2026-11-07)
_PLI_NOTE       CMP     0, R8                   ; mounted: the settings file remembers the path
                RBRA    _PLI_RET, !Z
                MOVE    R1, R8
                MOVE    R2, R9
                RSUB    B3_MOUNT_NOTE, 1
                XOR     R8, R8
                XOR     R9, R9
_PLI_RET        DECRB
                RET
_PLI_EJECT      CMP     MAC_OPTM_G_CD, R10
                RBRA    _PLI_EJCD, Z
                CMP     MAC_OPTM_G_FLP, R10
                RBRA    _PLI_EJFLP, Z
                XOR     R8, R8                  ; (no other line offers the entry)
                XOR     R9, R9
                DECRB
                RET
_PLI_EJCD       MOVE    1, R2
                RSUB    DISK_EJECT, 1
                RBRA    _PLI_EJNOTE, 1
_PLI_EJFLP      MOVE    2, R2
                RSUB    FLOP_EJECT, 1
_PLI_EJNOTE     CMP     0, R8                   ; ejected: the settings file remembers "no disk"
                RBRA    _PLI_RET, !Z
                XOR     R8, R8
                MOVE    R2, R9
                RSUB    B3_MOUNT_NOTE, 1
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

MNT_K_DISK      .ASCII_W "disk"
MNT_K_CD        .ASCII_W "cd"
MNT_K_FLP       .ASCII_W "floppy"
MNT_V_NONE      .ASCII_W "-"

; MNT_KEY: the key of unit R9 -> R8
MNT_KEY         MOVE    MNT_K_DISK, R8
                CMP     0, R9
                RBRA    _MK_RET, Z
                MOVE    MNT_K_CD, R8
                CMP     1, R9
                RBRA    _MK_RET, Z
                MOVE    MNT_K_FLP, R8
_MK_RET         RET

; B3_MOUNT_NOTE: unit R9 (0 Disk, 1 CD, 2 Floppy) got the file R8 (an open
; handle, opened from the browser's current directory) or, R8 = 0, no medium:
; the settings file's key. A path that cannot be made leaves the key as it is.
; Registers preserved.
B3_MOUNT_NOTE   SYSCALL(enter, 1)
                MOVE    R9, R1                  ; R1: the unit
                CMP     0, R8
                RBRA    _MN_NONE, Z
                RSUB    MNT_PATHOF, 1           ; MNT_PATH
                RBRA    _MN_RET, !C
                MOVE    MNT_PATH, R9
                RBRA    _MN_SET, 1
_MN_NONE        MOVE    MNT_V_NONE, R9
_MN_SET         MOVE    R9, R2                  ; R2: the value
                MOVE    R1, R9
                RSUB    MNT_KEY, 1              ; R8: the unit's key
                MOVE    R2, R9
                RSUB    CFGS_SET, 1
                MOVE    MNT_SAVE_PEND, R8       ; saved by the main loop once the menu is closed
                MOVE    1, @R8                  ; (B3_MNT_STEP, 2026-12-24)
_MN_RET         SYSCALL(leave, 1)
                RET

; MNT_NOTE_PATH: unit R9 got the path R8 (the remote control's 'N'): the key.
MNT_NOTE_PATH   SYSCALL(enter, 1)
                MOVE    R8, R0
                RSUB    MNT_KEY, 1
                MOVE    R0, R9
                RSUB    CFGS_SET, 1
                MOVE    MNT_SAVE_PEND, R8       ; (B3_MNT_STEP)
                MOVE    1, @R8
                SYSCALL(leave, 1)
                RET

; MNT_START: the start-up mount of unit R9 with the default name R8: the key's
; path instead when the settings file has one ("-": nothing). As DISK_AUTO.
MNT_START       SYSCALL(enter, 1)
                MOVE    R8, R0                  ; R0: the default
                MOVE    R9, R1                  ; R1: the unit
                MOVE    R9, R2
                AND     0xFFFD, SR
                SHL     6, R2
                ADD     SER_NAMES, R2           ; R2: the unit's name buffer
                RSUB    MNT_KEY, 1
                MOVE    R2, R9
                MOVE    SER_NAME_LEN, R10
                RSUB    CFGS_GET, 1
                RBRA    _MS_DEF, !C             ; no key: the fixed name
                CMP     0, @R2
                RBRA    _MS_DEF, Z              ; (an empty value: as none)
                CMP     0x002D, @R2             ; "-": nothing mounted
                RBRA    _MS_PATH, !Z
                MOVE    R2, R3
                ADD     1, R3
                CMP     0, @R3
                RBRA    _MS_RET, Z
_MS_PATH        MOVE    R2, R8
                MOVE    R1, R9
                RSUB    DISK_AUTO, 1
                RBRA    _MS_RET, 1
_MS_DEF         MOVE    R0, R8
                MOVE    R1, R9
                RSUB    DISK_AUTO, 1
_MS_RET         SYSCALL(leave, 1)
                RET

; MNT_PATHOF (Megamiga's _PR_PATHOF, without the card): the path of the file
; handle R8 (opened through its device handle from the current directory of
; that, FDH_EA set by FAT32$FILE_OPEN) -> MNT_PATH ("/megamac/x.img"), C=1;
; C=0 if it cannot be found or is longer than 127 characters. The names come
; from directory listings (MNT_FDH as the directory handle, SHR_DE as the
; entry): the file's own entry, then upwards through ".." - each directory by
; its cluster in its parent. All registers preserved.
MNT_PATHOF      SYSCALL(enter, 1)
                MOVE    R8, R7                  ; R7: the file handle
                MOVE    MNT_DEVP, R6            ; its device handle
                MOVE    @R7, @R6                ; (FAT32$FDH_DEVICE = 0)
                MOVE    @R6, R6
                ADD     FAT32$DEV_AD_1STCLUS_LO, R6
                MOVE    @R6++, R0               ; R1:R0: the current directory
                MOVE    @R6, R1                 ; (restored at the end)
                MOVE    R0, R2                  ; R3:R2: the directory now
                MOVE    R1, R3
                MOVE    MNT_PATH, R4            ; R4: the path, built from
                ADD     127, R4                 ; the end backwards
                MOVE    0, @R4

                ; the file's own name: the entry at its address
                RSUB    _MP_OPEN, 1
                RBRA    _MP_FAIL, !C
_MP_FL          RSUB    _MP_NEXT, 1
                RBRA    _MP_FAIL, !C
                MOVE    MNT_FDH, R8             ; its address (behind its
                ADD     FAT32$FDH_CLUSTER_LO, R8 ; short name slot)
                MOVE    R7, R9
                ADD     FAT32$FDH_EA_CL_LO, R9
                CMP     @R8++, @R9++
                RBRA    _MP_FL, !Z
                CMP     @R8++, @R9++
                RBRA    _MP_FL, !Z
                MOVE    @R8++, R10              ; sector << 4 | slot
                AND     0xFFFD, SR
                SHL     4, R10
                MOVE    @R8, R11
                SUB     32, R11
                SHR     5, R11
                AND     0x000F, R11
                OR      R11, R10
                CMP     @R9, R10
                RBRA    _MP_FL, !Z
                RSUB    _MP_PUT, 1
                RBRA    _MP_FAIL, !C

                ; the directories up to the root
_MP_UP          MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_RD_1STCLUS_LO, R8
                CMP     @R8++, R2
                RBRA    _MP_PAR, !Z
                CMP     @R8, R3
                RBRA    _MP_DONE, Z
_MP_PAR         RSUB    _MP_OPEN, 1             ; its parent: ".."
                RBRA    _MP_FAIL, !C
_MP_DD          RSUB    _MP_NEXT, 1
                RBRA    _MP_FAIL, !C
                MOVE    SHR_DE, R8
                CMP     0x002E, @R8++
                RBRA    _MP_DD, !Z
                CMP     0x002E, @R8++
                RBRA    _MP_DD, !Z
                CMP     0, @R8
                RBRA    _MP_DD, !Z
                MOVE    R2, R5                  ; R6:R5: the directory
                MOVE    R3, R6
                MOVE    SHR_DE, R8
                ADD     FAT32$DE_CLUS_LO, R8
                MOVE    @R8++, R2               ; the parent (0: the root)
                MOVE    @R8, R3
                MOVE    R2, R8
                OR      R3, R8
                RBRA    _MP_P1, !Z
                MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_RD_1STCLUS_LO, R8
                MOVE    @R8++, R2
                MOVE    @R8, R3
_MP_P1          RSUB    _MP_OPEN, 1             ; the directory's name in it
                RBRA    _MP_FAIL, !C
_MP_DN          RSUB    _MP_NEXT, 1
                RBRA    _MP_FAIL, !C
                MOVE    SHR_DE, R8
                ADD     FAT32$DE_ATTRIB, R8
                MOVE    @R8, R9
                AND     FAT32$FA_DIR, R9
                RBRA    _MP_DN, Z
                MOVE    SHR_DE, R8
                ADD     FAT32$DE_CLUS_LO, R8
                CMP     @R8++, R5
                RBRA    _MP_DN, !Z
                CMP     @R8, R6
                RBRA    _MP_DN, !Z
                RSUB    _MP_PUT, 1
                RBRA    _MP_FAIL, !C
                RBRA    _MP_UP, 1

                ; done: the path to the start of MNT_PATH
_MP_DONE        MOVE    MNT_PATH, R8
_MP_MV          MOVE    @R4++, R9
                MOVE    R9, @R8++
                CMP     0, R9
                RBRA    _MP_MV, !Z
                RSUB    _MP_END, 1
                SYSCALL(leave, 1)
                OR      0x0004, SR              ; C=1
                RET
_MP_FAIL        RSUB    _MP_END, 1
                SYSCALL(leave, 1)
                AND     0xFFFB, SR              ; C=0
                RET

; _MP_OPEN: the directory R3:R2 (caller's bank) as the current directory of
; the device MNT_DEVP, open in MNT_FDH. C=1 if OK. R8..R12 used.
_MP_OPEN        MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_AD_1STCLUS_LO, R8
                MOVE    R2, @R8++
                MOVE    R3, @R8
                MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                MOVE    MNT_FDH, R9
                RSUB    FAT32$DIR_OPEN, 1
                CMP     0, R9
                RBRA    _MPO_NO, !Z
                OR      0x0004, SR
                RET
_MPO_NO         AND     0xFFFB, SR
                RET

; _MP_NEXT: the next entry (also hidden ones) -> SHR_DE. C=1 if there is one.
; R8..R12 used.
_MP_NEXT        MOVE    MNT_FDH, R8
                MOVE    SHR_DE, R9
                MOVE    FAT32$FA_ALL, R10
                RSUB    FAT32$DIR_LIST, 1
                CMP     0, R11
                RBRA    _MPN_NO, !Z
                CMP     0, R10
                RBRA    _MPN_NO, Z
                OR      0x0004, SR
                RET
_MPN_NO         AND     0xFFFB, SR
                RET

; _MP_PUT: "/" and the name in SHR_DE in front of the path at R4 (caller's
; bank). C=0 if it does not fit. R8..R10 used.
_MP_PUT         MOVE    SHR_DE, R8
                SYSCALL(strlen, 1)              ; R9: its length
                MOVE    R4, R10                 ; room: R4 - MNT_PATH - 1
                SUB     MNT_PATH, R10
                SUB     1, R10
                CMP     R9, R10
                RBRA    _MPP_NO, N              ; (R9 > R10)
                SUB     R9, R4
                MOVE    R4, R10
                MOVE    SHR_DE, R8
_MPP_C          CMP     0, @R8
                RBRA    _MPP_E, Z
                MOVE    @R8++, @R10++
                RBRA    _MPP_C, 1
_MPP_E          SUB     1, R4
                MOVE    0x002F, @R4
                OR      0x0004, SR
                RET
_MPP_NO         AND     0xFFFB, SR
                RET

; _MP_END: the current directory of MNT_DEVP back to R1:R0 (caller's bank);
; the sector buffer is nobody's if MNT_FDH has it. R8, R9 used.
_MP_END         MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_AD_1STCLUS_LO, R8
                MOVE    R0, @R8++
                MOVE    R1, @R8
                MOVE    MNT_DEVP, R8
                MOVE    @R8, R8
                ADD     FAT32$DEV_BUFFERED_FDH, R8
                CMP     MNT_FDH, @R8
                RBRA    _MPE_RET, !Z
                MOVE    0, @R8
_MPE_RET        RET

; ----------------------------------------------------------------------------
; B3_AS_RDSEC (2026-12-17): the ATA server's sector for the CPU - zeros, the driverless
; DDR in sector 0, or one of the floppy target's 128 virtual blocks (unit 0, beyond the
; engine's count: FLP_VBASE..+127) carrying a synthetic Apple partition map with the
; disk image's own driver (FLOP_VBLOCK, the 2026-11-07 design brought back for BOOTING):
; the ROM's scan at boot loads that driver for ID 1 and boots a floppy image that has a
; System - the Macintosh scans from ID 6 down, so a bootable floppy comes before the
; disk, like a real one (A/UX's Installation Boot Disk, 2026-12-16). An image mounted at
; power-up without a System comes up through that driver as a plain disk (the MegaMac
; Floppy extension leaves it alone: a drive of its size is in the queue); one mounted
; later goes through the extension as before (the HD driver never looks again). The
; disk's driver is looked up at the first virtual block after a Disk: mount (FLP_DRVOK);
; a disk without one (no map, no 68000 driver, more than 64 blocks) leaves the virtual
; blocks zeros = nothing to boot, as before. The IDE device's window 0 is selected on
; entry and exit; registers preserved.
; ----------------------------------------------------------------------------
B3_AS_RDSEC     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    M2M$RAMROM_DATA, R0
                MOVE    256, R1
_B3R_Z          MOVE    0, @R0++
                SUB     1, R1
                RBRA    _B3R_Z, !Z
                MOVE    ATA_LBA_LO, R0
                MOVE    ATA_LBA_HI, R1
                MOVE    ATA_UNIT, R2
                CMP     0, @R2
                RBRA    _B3R_DDR, !Z
                ; the exchange volume (2026-12-23), unit 0 beyond the files: its two tail sectors
                ; (the alternate MDB) right behind the engine's count, then its virtual blocks
                ; (EXC_VBASE: 128 of partition map with the disk's driver, then the HFS metadata
                ; that bank 5 builds - AS_EXC tells the fixed ROM to fetch it after this returns)
                MOVE    EXC_ON, R2
                CMP     0, @R2
                RBRA    _B3R_FLP, Z
                MOVE    @R0, R2                 ; R3:R2 = LBA - the engine's count
                MOVE    @R1, R3
                MOVE    EXC_U0SECTS, R4
                SUB     @R4++, R2
                SUBC    @R4, R3
                RBRA    _B3R_FLP, N
                CMP     0, R3
                RBRA    _B3R_EX1, !Z
                CMP     R2, 1
                RBRA    _B3R_EX1, N             ; 1 - R2 < 0: not one of the two tail sectors
                MOVE    EXC_VSECTS, R4          ; the volume's sector vsects - 2 + R2
                MOVE    @R4++, R8
                MOVE    @R4, R9
                SUB     2, R8
                SUBC    0, R9
                ADD     R2, R8
                ADDC    0, R9
                RBRA    _B3R_EXS, 1
_B3R_EX1        MOVE    @R0, R2                 ; R3:R2 = LBA - EXC_VBASE
                MOVE    @R1, R3
                MOVE    EXC_VBASE, R4
                SUB     @R4++, R2
                SUBC    @R4, R3
                RBRA    _B3R_FLP, N
                CMP     0, R3
                RBRA    _B3R_FLP, !Z
                MOVE    EXC_VCOUNT, R4
                CMP     @R4, R2
                RBRA    _B3R_FLP, !N            ; R2 - vcount >= 0: beyond the virtual blocks
                CMP     R2, 127
                RBRA    _B3R_EXM, N             ; 127 - R2 < 0: the metadata (block - 128)
                MOVE    FLP_DRVOK, R4           ; the partition map with the disk's driver
                CMP     0, @R4
                RBRA    _B3R_EXV, !Z
                RSUB    B3_FLOP_DRIVER, 1
_B3R_EXV        CMP     1, @R4
                RBRA    _B3R_RET, !Z            ; no usable driver: zeros
                MOVE    VB_SECTS, R4
                MOVE    EXC_VSECTS, @R4
                MOVE    R2, R8
                RSUB    B3_FLOP_VBLOCK, 1
                RBRA    _B3R_RET, 1
_B3R_EXM        MOVE    R2, R8
                SUB     128, R8
                XOR     R9, R9
_B3R_EXS        MOVE    AS_EXCBLK, R4           ; the volume sector for bank 5
                MOVE    R8, @R4++
                MOVE    R9, @R4
                MOVE    AS_EXC, R4
                MOVE    1, @R4
                RBRA    _B3R_RET, 1
_B3R_FLP        MOVE    FLP_ON, R2
                CMP     0, @R2
                RBRA    _B3R_DDR, Z
                MOVE    @R0, R2                 ; R3:R2 = LBA - vbase
                MOVE    @R1, R3
                MOVE    FLP_VBASE, R4
                SUB     @R4++, R2
                SUBC    @R4, R3
                RBRA    _B3R_DDR, N             ; below the virtual blocks
                CMP     0, R3
                RBRA    _B3R_RET, !Z            ; far past them: zeros
                CMP     R2, 127
                RBRA    _B3R_RET, N             ; past them: zeros
                MOVE    FLP_DRVOK, R4
                CMP     0, @R4
                RBRA    _B3R_VB, !Z
                RSUB    B3_FLOP_DRIVER, 1       ; the first virtual block since the disk's mount
_B3R_VB         CMP     1, @R4
                RBRA    _B3R_RET, !Z            ; no usable driver: zeros
                MOVE    VB_SECTS, R4            ; (the floppy's size for the map, 2026-12-23)
                MOVE    FLP_SECTS, @R4
                MOVE    R2, R8
                RSUB    B3_FLOP_VBLOCK, 1
                RBRA    _B3R_RET, 1
_B3R_DDR        CMP     0, @R0                  ; sector 0 of the unit: the driverless DDR
                RBRA    _B3R_RET, !Z
                CMP     0, @R1
                RBRA    _B3R_RET, !Z
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    0x4552, @R2++           ; "ER"
                MOVE    0x0200, @R2++           ; sbBlkSize 512
                MOVE    0x0000, @R2++           ; sbBlkCount 4096
                MOVE    0x1000, @R2++
                MOVE    0x0001, @R2++           ; sbDevType
                MOVE    0x0001, @R2             ; sbDevId (sbDrvrCount stays 0: no driver)
_B3R_RET        MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; B3_FLOP_DRIVER: the disk image's driver: block 0 must be a driver descriptor record
; ("ER") with a driver (sbDrvrCount >= 1, ddType 1 = 68000) of at most 64 blocks; the
; partition map entry that starts at the driver's block is found (the ones of blocks
; 1..pmMapBlkCnt). FLP_DDBLK/DDSIZE/DDTYPE/DRVPM, FLP_DRVOK = 1 (found) or 2 (none: a
; driverless image, no 68000 driver, too large, a read error). The words are read
; through the handle (DISK0_RDW). Registers preserved.
B3_FLOP_DRIVER  INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                XOR     R8, R8                  ; byte 0: "ER"
                XOR     R9, R9
                RSUB    DISK0_RDW, 1
                CMP     0, R11
                RBRA    _FD_NODRV, !Z
                CMP     0x4552, R10
                RBRA    _FD_NODRV, !Z
                MOVE    16, R8                  ; sbDrvrCount
                RSUB    DISK0_RDW, 1
                CMP     0, R11
                RBRA    _FD_NODRV, !Z
                CMP     0, R10
                RBRA    _FD_NODRV, Z
                MOVE    R10, R5                 ; R5: entries left (2026-12-26: every entry is tried, the
                CMP     R5, 8                   ; first 68000 driver of at most 64 blocks wins - a Drive
                RBRA    _FD_E0, !N              ; Setup disk lists several drivers; at most 8 looked at)
                MOVE    8, R5
_FD_E0          MOVE    18, R0                  ; R0: the entry's byte offset: ddBlock hi, lo, ddSize, ddType
_FD_E           MOVE    R0, R8
                ADD     6, R8                   ; ddType
                RSUB    DISK0_RDW, 1
                CMP     0, R11
                RBRA    _FD_NODRV, !Z
                CMP     1, R10
                RBRA    _FD_EN, !Z              ; not a 68000 driver
                MOVE    R0, R8
                ADD     4, R8                   ; ddSize
                RSUB    DISK0_RDW, 1
                MOVE    R10, R4
                CMP     R4, 64
                RBRA    _FD_EN, N               ; 64 < ddSize: too large for the virtual blocks
                MOVE    R0, R8                  ; ddBlock hi, lo
                RSUB    DISK0_RDW, 1
                MOVE    R10, R2
                ADD     2, R8
                RSUB    DISK0_RDW, 1
                MOVE    R10, R3
                MOVE    1, R10                  ; ddType for FLP_DDTYPE
                RBRA    _FD_FOUND, 1
_FD_EN          ADD     8, R0                   ; the next entry
                SUB     1, R5
                RBRA    _FD_E, !Z
                RBRA    _FD_NODRV, 1
_FD_FOUND       MOVE    FLP_DDBLK, R1
                MOVE    R3, @R1++
                MOVE    R2, @R1
                MOVE    FLP_DDSIZE, R1
                MOVE    R4, @R1
                MOVE    FLP_DDTYPE, R1
                MOVE    R10, @R1
                MOVE    1, R6                   ; R6: the map block to look at
                MOVE    63, R7                  ; R7: at most 63 (pmMapBlkCnt of block 1 below)
_FD_PM          MOVE    R6, R8                  ; byte 512 * block: "PM"?
                XOR     R9, R9
                AND     0xFFFD, SR
                SHL     9, R8
                RSUB    DISK0_RDW, 1
                CMP     0, R11
                RBRA    _FD_NODRV, !Z
                CMP     0x504D, R10
                RBRA    _FD_NODRV, !Z
                CMP     1, R6
                RBRA    _FD_PM2, !Z
                ADD     6, R8                   ; block 1: pmMapBlkCnt lo = the entries
                RSUB    DISK0_RDW, 1
                SUB     6, R8
                MOVE    R10, R7
                CMP     R7, 63
                RBRA    _FD_PM2, !N
                MOVE    63, R7
_FD_PM2         ADD     8, R8                   ; pmPyPartStart hi, lo = ddBlock?
                RSUB    DISK0_RDW, 1
                CMP     R2, R10
                RBRA    _FD_NEXT, !Z
                ADD     2, R8
                RSUB    DISK0_RDW, 1
                CMP     R3, R10
                RBRA    _FD_NEXT, !Z
                MOVE    FLP_DRVPM, R1
                MOVE    R6, @R1
                MOVE    FLP_DRVOK, R1
                MOVE    1, @R1
                RBRA    _FD_RET, 1
_FD_NEXT        ADD     1, R6
                CMP     R6, R7
                RBRA    _FD_PM, !N              ; R6 <= R7 (not R7 < R6): the next entry
_FD_NODRV       MOVE    FLP_DRVOK, R1
                MOVE    2, @R1
_FD_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; DISK0_RDW: the big-endian 16-bit word at byte position R9:R8 of the disk image
; (DISK0_FDH) -> R10; R11 = 0 or a FAT32 error (EOF counts). R8, R9 preserved.
DISK0_RDW       INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R8, R9
                MOVE    R1, R10
                MOVE    DISK0_FDH, R8
                RSUB    FDH_RDW, 1
                MOVE    R0, R8
                MOVE    R1, R9
                DECRB
                RET

; DISK0_RDBLK: block R9:R8 of the disk image (DISK0_FDH) into the IDE device's
; buffer (window 0, 256 words, byte 0 high), the IDE device selected on return.
; R10 = 0 or a FAT32 error. R8, R9, R11, R12 preserved.
DISK0_RDBLK     INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R11, R2
                MOVE    R8, R9                  ; R10:R9 = block << 9
                MOVE    R1, R10
                AND     0xFFFD, SR
                SHL     9, R10
                MOVE    R9, R3
                AND     0xFFFB, SR
                SHR     7, R3
                OR      R3, R10
                AND     0xFFFD, SR
                SHL     9, R9
                MOVE    DISK0_FDH, R8
                RSUB    FAT32$FILE_SEEK, 1
                CMP     0, R9
                RBRA    _D0R_ERR, Z
                MOVE    R9, R10
                RBRA    _D0R_RET, 1
_D0R_ERR        MOVE    M2M$RAMROM_DEV, R3
                MOVE    MAC_DEV_IDE, @R3
                MOVE    M2M$RAMROM_4KWIN, R3
                MOVE    0, @R3
                MOVE    M2M$RAMROM_DATA, R3     ; R3: the buffer
                MOVE    256, R4
_D0R_W          RSUB    FAT32$FILE_RB, 1        ; the high byte
                CMP     0, R10
                RBRA    _D0R_RET, !Z
                MOVE    R9, R5
                AND     0xFFFD, SR
                SHL     8, R5
                RSUB    FAT32$FILE_RB, 1        ; the low byte
                CMP     0, R10
                RBRA    _D0R_RET, !Z
                OR      R9, R5
                MOVE    R5, @R3++
                SUB     1, R4
                RBRA    _D0R_W, !Z
                XOR     R10, R10
_D0R_RET        MOVE    M2M$RAMROM_DEV, R3      ; (a read error leaves the device as the lib left it)
                MOVE    MAC_DEV_IDE, @R3
                MOVE    M2M$RAMROM_4KWIN, R3
                MOVE    0, @R3
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R11
                DECRB
                RET

; B3_FLOP_VBLOCK: virtual block R8 (0..127) of the floppy target into the IDE buffer
; (window 0 of MAC_DEV_IDE selected on entry and exit): 0 the disk's driver descriptor
; record with the floppy's numbers, 1 the map's own entry, 2 the disk's driver entry
; patched to blocks 64.., 3 the HFS partition = the image (blocks 128.., the status of a
; bootable HFS partition), 64.. the driver's code (the disk's blocks ddBlock..), the
; rest zeros. Registers preserved.
B3_FLOP_VBLOCK  INCRB
                MOVE    R8, R0                  ; R0: the block
                MOVE    R9, R1
                MOVE    R10, R2
                MOVE    M2M$RAMROM_DATA, R3     ; the buffer: zeros first
                MOVE    256, R4
_FV_Z           MOVE    0, @R3++
                SUB     1, R4
                RBRA    _FV_Z, !Z
                CMP     0, R0
                RBRA    _FV_DDR, Z
                CMP     1, R0
                RBRA    _FV_MAP, Z
                CMP     2, R0
                RBRA    _FV_DRV, Z
                CMP     3, R0
                RBRA    _FV_HFS, Z
                CMP     R0, 63
                RBRA    _FV_RET, !N             ; 4..63: zeros
                MOVE    R0, R4                  ; 64..: the driver's blocks
                SUB     64, R4
                MOVE    FLP_DDSIZE, R5
                CMP     @R5, R4
                RBRA    _FV_RET, !N             ; past the driver (not R4 < ddSize): zeros
                MOVE    FLP_DDBLK, R5
                MOVE    @R5++, R8
                MOVE    @R5, R9
                ADD     R4, R8
                ADDC    0, R9
                RSUB    DISK0_RDBLK, 1
                RBRA    _FV_RET, 1

_FV_DDR         XOR     R8, R8                  ; block 0: the disk's DDR with our numbers
                XOR     R9, R9
                RSUB    DISK0_RDBLK, 1
                MOVE    M2M$RAMROM_DATA, R3
                ADD     2, R3
                MOVE    VB_SECTS, R4            ; sbBlkCount = 128 + the image (VB_SECTS: the
                MOVE    @R4, R4                 ; floppy's or the exchange's size, 2026-12-23)
                MOVE    @R4++, R5
                MOVE    @R4, R6
                ADD     128, R5
                ADDC    0, R6
                MOVE    R6, @R3++
                MOVE    R5, @R3++
                ADD     4, R3                   ; sbDevType, sbDevId, sbData as they are
                MOVE    1, @R3++                ; sbDrvrCount
                MOVE    0, @R3++                ; ddBlock = 64
                MOVE    64, @R3++
                MOVE    FLP_DDSIZE, R4
                MOVE    @R4, @R3++
                MOVE    FLP_DDTYPE, R4
                MOVE    @R4, @R3++
                MOVE    243, R4                 ; the other driver entries: none
_FV_DZ          MOVE    0, @R3++
                SUB     1, R4
                RBRA    _FV_DZ, !Z
                RBRA    _FV_RET, 1

_FV_MAP         MOVE    M2M$RAMROM_DATA, R3     ; block 1: the map's own entry
                MOVE    0x504D, @R3++           ; "PM"
                MOVE    0, @R3++
                MOVE    0, @R3++                ; pmMapBlkCnt 3
                MOVE    3, @R3++
                MOVE    0, @R3++                ; pmPyPartStart 1
                MOVE    1, @R3++
                MOVE    0, @R3++                ; pmPartBlkCnt 63
                MOVE    63, @R3++
                MOVE    R3, R9
                MOVE    FLP_S_APPLE, R8
                RSUB    FLOP_PMSTR, 1           ; the name
                MOVE    FLP_S_MAPTYPE, R8
                RSUB    FLOP_PMSTR, 1           ; the type
                MOVE    M2M$RAMROM_DATA, R3
                ADD     42, R3                  ; pmDataCnt 63, pmPartStatus 0x37
                MOVE    0, @R3++
                MOVE    63, @R3++
                MOVE    0, @R3++
                MOVE    0x0037, @R3
                RBRA    _FV_RET, 1

_FV_DRV         MOVE    FLP_DRVPM, R8           ; block 2: the disk's driver entry, patched
                MOVE    @R8, R8
                XOR     R9, R9
                RSUB    DISK0_RDBLK, 1
                MOVE    M2M$RAMROM_DATA, R3
                ADD     2, R3
                MOVE    0, @R3++                ; pmMapBlkCnt 3
                MOVE    3, @R3++
                MOVE    0, @R3++                ; pmPyPartStart 64
                MOVE    64, @R3++
                MOVE    0, @R3++                ; pmPartBlkCnt 64
                MOVE    64, @R3
                RBRA    _FV_RET, 1

_FV_HFS         MOVE    M2M$RAMROM_DATA, R3     ; block 3: the HFS partition = the image
                MOVE    0x504D, @R3++
                MOVE    0, @R3++
                MOVE    0, @R3++                ; pmMapBlkCnt 3
                MOVE    3, @R3++
                MOVE    0, @R3++                ; pmPyPartStart 128
                MOVE    128, @R3++
                MOVE    VB_SECTS, R4            ; pmPartBlkCnt = the image
                MOVE    @R4, R4
                MOVE    @R4++, R5
                MOVE    @R4, @R3++
                MOVE    R5, @R3++
                MOVE    R3, R9
                MOVE    FLP_S_MACOS, R8
                RSUB    FLOP_PMSTR, 1
                MOVE    FLP_S_HFSTYPE, R8
                RSUB    FLOP_PMSTR, 1
                MOVE    M2M$RAMROM_DATA, R3
                ADD     42, R3                  ; pmDataCnt = the image, pmPartStatus 0x400000B7: a bootable HFS
                MOVE    VB_SECTS, R4            ; partition's 0xB7 as HD SC Setup writes it, plus bit 30 (2026-12-26):
                MOVE    @R4, R4                 ; the driver of a disk updated by Mac OS 8.1's installer queues only
                MOVE    @R4++, R5               ; partitions whose entry carries it (its own disk's say C00000B7 /
                MOVE    @R4, @R3++              ; 40000037; the SCSI log showed it read the entry and move on), the
                MOVE    R5, @R3++               ; 7.5.3 disk's driver ignores it - the inbox was gone under 8.1
                MOVE    0x4000, @R3++
                MOVE    0x00B7, @R3
_FV_RET         MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET

; FLOP_PMSTR: the 16 words at R8 (a 32-byte partition map string, zero padded)
; to the buffer at R9 (advanced by 16). R8 preserved.
FLOP_PMSTR      INCRB
                MOVE    R8, R0
                MOVE    16, R1
_FPS_L          MOVE    @R0++, @R9++
                SUB     1, R1
                RBRA    _FPS_L, !Z
                DECRB
                RET
FLP_S_APPLE     .DW     0x4170, 0x706C, 0x6500, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0          ; "Apple"
FLP_S_MAPTYPE   .DW     0x4170, 0x706C, 0x655F, 0x7061, 0x7274, 0x6974, 0x6974, 0x6F6E, 0x5F6D, 0x6170, 0, 0, 0, 0, 0, 0   ; "Apple_partition_map"
FLP_S_MACOS     .DW     0x4D61, 0x634F, 0x5300, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0          ; "MacOS"
FLP_S_HFSTYPE   .DW     0x4170, 0x706C, 0x655F, 0x4846, 0x5300, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0   ; "Apple_HFS"

; ----------------------------------------------------------------------------
; B3_OSM_SEL_POST (2026-12-27): the menu selection callback OSM_SEL_POST's body (R8 = group,
; R9 = item): "Debug: CPU trace" opens the trace page, "Reset PRAM (zap)" runs B3_ZAP.
; R8 = R9 = 0: OK.
; ----------------------------------------------------------------------------
B3_OSM_SEL_POST INCRB
                CMP     MAC_OPTM_G_TRACE, R8
                RBRA    _BOSP_T, Z
                CMP     MAC_OPTM_G_ZAP, R8
                RBRA    _BOSP_Z, Z
                RBRA    _BOSP_RET, 1
_BOSP_T         RSUB    TRACE_PAGE, 1
                RBRA    _BOSP_RET, 1
_BOSP_Z         RSUB    B3_ZAP, 1
_BOSP_RET       XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; ----------------------------------------------------------------------------
; B3_ZAP (2026-12-27): the ROM's PRAM zap from the menu - Command, Option, P and R held
; through a restart. The four keys go down in the remote-control register (mega65.vhd
; C_DEV_MAC_RC: OR-ed over the keyboard's matrix, and it survives the core's reset), the
; core is reset as the serial 'r' does, and B3_MNT_STEP releases the keys ZAP_TICKS
; later (IO$CYC_MID ticks, 763 Hz: ~20 s, past the ROM's key check and its chimes). By
; hand the MEGA65's matrix dropped one of the four. Registers preserved.
; ----------------------------------------------------------------------------
ZAP_TICKS       .EQU    15260
B3_ZAP          INCRB
                MOVE    R8, R0
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_RC, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    M2M$RAMROM_DATA, R1
                MOVE    0x013D, @R1             ; MEGA (Command) down: 0x100 | 61
                MOVE    0x0142, @R1             ; ALT (Option): 66
                MOVE    0x0129, @R1             ; P: 41
                MOVE    0x0111, @R1             ; R: 17
                MOVE    ZAP_CNT, R2
                MOVE    ZAP_TICKS, @R2
                MOVE    ZAP_T, R2
                MOVE    IO$CYC_MID, R3
                MOVE    @R3, @R2
                MOVE    M2M$CSR, R2             ; the core into reset, ~10 ms, and out (as 'r')
                OR      M2M$CSR_RESET, @R2
                MOVE    3, R4
_ZAP_D          MOVE    0xFFFF, R3
_ZAP_D1         SUB     1, R3
                RBRA    _ZAP_D1, !Z
                SUB     1, R4
                RBRA    _ZAP_D, !Z
                AND     M2M$CSR_UN_RESET, @R2
                RSUB    TRF_RESTORE, 1          ; the reset cleared the trace filters
                MOVE    R0, R8
                DECRB
                RET

; ----------------------------------------------------------------------------
; B3_MNT_STEP (2026-12-24): the main loop's slice for the mounts (HANDLE_CORE_IO).
; (1) A Finder eject of the CD or the floppy (a START STOP UNIT from the Mac:
; mac_scsi's ejected bit in the state word) takes the medium out of the
; firmware's hands too, as the menu's <No disk> does: the image goes
; (DISK_EJECT / FLOP_EJECT), the line to <Load>, the settings file to "no disk"
; - before, the line kept the name and the next start mounted the ejected image
; again (A/UX's installer floppy had to be ejected in the menu). An eject made
; by the firmware itself (the sectors to 0) raises no edge: mac_scsi clears the
; bit when the size changes. (2) A settings text changed outside the menu (a
; remote-control mount or eject, such a Finder eject) is saved as soon as the
; menu is closed (OPTM_ACTIVE, M2M-UPSTREAM optm-active): the menu's own close
; saves what changed inside it, and nothing else did - the Disk: line's mount
; of 2026-12-24 night was not in the file at the next core start.
; Registers preserved.
; ----------------------------------------------------------------------------
B3_MNT_STEP     INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    R10, R2
                ; (2026-12-27, the idle mouse hang on 0.5) the CSR's keyboard and joystick bits were
                ; found OFF after an idle spell: the Amiga-mode mouSTer dead, a 1351 one alive (its
                ; paddle lines bypass the framework's joystick gate), the pointer moved by the remote
                ; control, and a help menu opened and closed cured it (its close ORs the bits back).
                ; No firmware path clears them outside the menu - a stray write to the CSR. The watch:
                ; the bits off while no menu runs = the CSR printed once ("JOYOFF xxxx") and put back.
                ; (2026-12-27) B3_ZAP's keys: released ZAP_TICKS ticks after the zap's restart
                MOVE    ZAP_CNT, R3
                CMP     0, @R3
                RBRA    _MST_ZOK, Z
                MOVE    IO$CYC_MID, R4
                MOVE    ZAP_T, R5
                CMP     @R4, @R5
                RBRA    _MST_ZOK, Z             ; the same tick: nothing to count
                MOVE    @R4, @R5
                SUB     1, @R3
                RBRA    _MST_ZOK, !Z
                MOVE    M2M$RAMROM_DEV, R3      ; the ticks are over: the four keys up
                MOVE    @R3, R4
                MOVE    MAC_DEV_RC, @R3
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    @R5, R6
                MOVE    0, @R5
                MOVE    M2M$RAMROM_DATA, R7
                MOVE    0x0011, @R7             ; R up
                MOVE    0x0029, @R7             ; P
                MOVE    0x0042, @R7             ; ALT
                MOVE    0x003D, @R7             ; MEGA
                MOVE    R6, @R5
                MOVE    R4, @R3
_MST_ZOK        MOVE    OPTM_ACTIVE, R3
                CMP     0, @R3
                RBRA    _MST_JOK, !Z
                MOVE    M2M$CSR, R3
                MOVE    @R3, R4
                AND     0x0038, R4              ; keyboard, joystick 1, joystick 2
                CMP     0x0038, R4
                RBRA    _MST_JOK, Z
                MOVE    @R3, R4
                OR      0x0038, @R3
                MOVE    MST_STR_JOY, R8
                SYSCALL(puts, 1)
                MOVE    R4, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
_MST_JOK        MOVE    M2M$RAMROM_DEV, R3      ; the state word; the device and the window
                MOVE    @R3, R4                 ; selected are put back
                MOVE    M2M$RAMROM_4KWIN, R5
                MOVE    @R5, R6
                MOVE    MAC_DEV_SCSI, @R3
                MOVE    0, @R5
                MOVE    SCSI_STATE, R7
                MOVE    @R7, R7
                MOVE    R6, @R5
                MOVE    R4, @R3
                AND     0x0060, R7              ; bit 5: the CD ejected, bit 6: the floppy
                MOVE    SCSI_EJ_Q, R3
                MOVE    @R3, R4                 ; R4: the bits last time
                MOVE    R7, @R3
                XOR     R4, R7                  ; changed ...
                AND     @R3, R7                 ; ... and set now: a new eject
                RBRA    _MST_SAVE, Z
                MOVE    R7, R6                  ; R6: the new ejects
                AND     0x0020, R6
                RBRA    _MST_FLP, Z
                MOVE    1, R5
                RSUB    _MST_GONE, 1
_MST_FLP        AND     0x0040, R7
                RBRA    _MST_SAVE, Z
                MOVE    2, R5
                RSUB    _MST_GONE, 1
_MST_SAVE       MOVE    MNT_SAVE_PEND, R3       ; a text to save, and the menu closed?
                CMP     0, @R3
                RBRA    _MST_RET, Z
                MOVE    OPTM_ACTIVE, R4
                CMP     0, @R4
                RBRA    _MST_RET, !Z
                MOVE    0, @R3
                RSUB    ROSM_SAVE, 1
_MST_RET        MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                DECRB
                RET

; the unit R5 (1 CD, 2 floppy) is gone: as the remote control's eject (_RC_EJ2)
_MST_GONE       MOVE    R5, R8
                CMP     1, R8
                RBRA    _MSG_CD, Z
                RSUB    FLOP_EJECT, 1
                RBRA    _MSG_LINE, 1
_MSG_CD         RSUB    DISK_EJECT, 1
_MSG_LINE       MOVE    R5, R8                  ; the line: not loaded, no name pending
                RSUB    DISK_DEV, 1
                MOVE    CRTROM_CSR_STATUS, R9
                MOVE    CRTROM_CSR_ST_IDLE, R10
                RSUB    CRTROM_CSR_W, 1
                MOVE    AUTO_NAMES, R8
                ADD     R5, R8
                ADD     1, R8
                MOVE    0, @R8
                XOR     R8, R8                  ; the settings file: no disk
                MOVE    R5, R9
                RSUB    B3_MOUNT_NOTE, 1
                MOVE    MNT_LOG_FEJ, R8
                SYSCALL(puts, 1)
                MOVE    R5, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                RET
MNT_LOG_FEJ     .ASCII_W "MOUNT: unit ejected by the Macintosh: "

; B3_MNT_LOGF: DISK_AUTO could not open the remembered path R8: the serial log
B3_MNT_LOGF     INCRB
                MOVE    R8, R0
                MOVE    MNT_LOG_NOPE, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                DECRB
                RET
MNT_LOG_NOPE    .ASCII_W "MOUNT: cannot open "

; DISK_AUTO: open the file R8 (a path) on the home card and mount it as unit R9;
; silently nothing when it is not there. Registers preserved. In bank 3 since
; 2027-01-02 (every caller is here; the fixed ROM needed the room).
DISK_AUTO       INCRB
                MOVE    R8, R0                  ; R0: the name
                MOVE    R9, R1                  ; R1: the unit
                MOVE    R10, R2
                MOVE    R11, R3
                MOVE    R12, R4
                RSUB    SDC$HOMEDEV, 1          ; R8: device handle, R9: 0 = mounted
                CMP     0, R9
                RBRA    _DA_RET, !Z
                MOVE    DISK_FDH, R9            ; the handle
                MOVE    R0, R10                 ; the name
                XOR     R11, R11                ; / separates the path
                SYSCALL(f32_fopen, 1)
                CMP     0, R10                  ; R10: 0 = open
                RBRA    _DA_NOPEN, !Z
                MOVE    DISK_FDH, R8
                MOVE    R1, R9
                CMP     2, R1
                RBRA    _DA_FLP, Z
                RSUB    DISK_PREP, 1
                RBRA    _DA_DONE, 1
_DA_FLP         RSUB    FLOP_PREP, 1
_DA_DONE        CMP     0, R8
                RBRA    _DA_NAME, Z
                MOVE    R9, R6                  ; the error: on the screen once the mounts are
                MOVE    MCK_WARN, R5            ; done (MCK_WARN_SHOW, 2027-01-02), and on the
                MOVE    R6, @R5                 ; serial log with the path
                MOVE    MCK_WNAME, R5
                MOVE    R0, @R5
                MOVE    R0, R8
                SYSCALL(puts, 1)
                SYSCALL(crlf, 1)
                MOVE    R6, R8
                SYSCALL(puts, 1)
                RBRA    _DA_RET, 1
_DA_NAME        MOVE    R1, R8                  ; mounted: the line's device gets the load
                RSUB    DISK_DEV, 1             ; STATUS "OK", as a manual load leaves it
                MOVE    CRTROM_CSR_STATUS, R9   ; (the framework polls it while the menu is
                MOVE    CRTROM_CSR_ST_OK, R10   ; open and would flip the line back to
                RSUB    CRTROM_CSR_W, 1         ; "<Load>", 2026-11-15)
                MOVE    AUTO_NAMES, R8          ; and the menu line shows the name once the
                ADD     R1, R8                  ; menu has its buffers (OSM_HEAP_READY):
                ADD     1, R8                   ; manual load 1 = Disk, 2 = CD, 3 = Floppy
                MOVE    R0, @R8
                RBRA    _DA_RET, 1
_DA_NOPEN       MOVE    R0, R8                  ; the path cannot be opened: say so (2026-12-24; silent before)
                RSUB    B3_MNT_LOGF, 1
_DA_RET         MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R4, R12
                DECRB
                RET

; MCK_WARN_SHOW (2027-01-02): a start-up mount DISK_AUTO refused (MCK_WARN = its
; message, MCK_WNAME the image's path) on the screen until a key is pressed, as
; CFG_SIGWARN shows a reset settings file; nothing when MCK_WARN is 0. The
; serial log had it already. Registers preserved.
MCK_WARN_SHOW   SYSCALL(enter, 1)
                MOVE    MCK_WARN, R0
                MOVE    @R0, R1                 ; R1: the message
                RBRA    _MWS_RET, Z
                MOVE    0, @R0
                RSUB    SCR$OSM_M_ON, 1
                RSUB    FRAME_FULLSCR, 1
                MOVE    MCK_T_HDR, R8
                RSUB    SCR$PRINTSTR, 1
                MOVE    MCK_WNAME, R8
                MOVE    @R8, R8
                RSUB    SCR$PRINTSTR, 1
                MOVE    MCK_T_HDR2, R8
                RSUB    SCR$PRINTSTR, 1
                MOVE    R1, R8
                RSUB    SCR$PRINTSTR, 1
                MOVE    MCK_T_KEY, R8
                RSUB    SCR$PRINTSTR, 1
_MWS_W          RSUB    HANDLE_IO, 1
                RSUB    KEYB$SCAN, 1
                RSUB    KEYB$GETKEY, 1
                CMP     0, R8
                RBRA    _MWS_W, Z
                RSUB    SCR$OSM_OFF, 1
_MWS_RET        SYSCALL(leave, 1)
                RET
MCK_T_HDR       .ASCII_W "\n\nA start-up image was not mounted:\n\n"
MCK_T_HDR2      .ASCII_W "\n\n"
MCK_T_KEY       .ASCII_W "\nPress a key to go on.\n"

#include "mntchk.asm"

; End of MegaMac's bank

                .ORG    0x9000                  ; M2M$CODE_WIN
                .DW     0x4B04                  ; bank 4: BANK_CD (cue/bin, 2026-12-04)
; ----------------------------------------------------------------------------
; CD images beyond the ISO (cue/bin, 2026-12-04): a raw .bin (2352-byte sectors - the
; sync pattern 00 FF x 10 00 at its start, MODE2 when byte 15 is 2) and a .cue sheet
; (text under 32K) that names ONE BINARY file whose first TRACK is data (MODE1/2048,
; MODE1/2352, MODE2/2352, MODE2/2336); that track's INDEX 01 frames give the byte of
; block 0. The kind and the byte go to CD_RAW / CD_RBASE, DISK_PREP writes them into
; the SCSI words (SCSI_RAW / SCSI_RBASE), and mac_scsi reads each block's 2048 bytes
; out of the raw sectors. Audio tracks, several files, WAVE and the pregap arithmetic
; are z486's cdimage.asm; the Macintosh path has no CD audio, so this is the data
; subset: the reading stops after the data track, later tracks and files are ignored.
;
; B4_CD_PREP: R8 = the chosen file's handle (the Shell's). Output as DISK_PREP: R8 = 0,
; or an error code with R9 = the message. R10..R12 kept.
; ----------------------------------------------------------------------------

CDP_TOK         .EQU    16                      ; a word of the cue (15 characters)
CDP_NAME        .EQU    64                      ; a FILE's name (63 characters)
CDP_FRAME       .EQU    113                     ; [pushback 1][replay index 1][header 16][token 16][name 64][a FILE's handle
                                                ; for its size only, 15 - DISK_PREP's own handle takes the buffer back]

B4_CD_PREP      INCRB
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    R8, R0                  ; R0: the chosen file's handle
                MOVE    CD_RAW, R1
                MOVE    0, @R1
                MOVE    CD_RBASE, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                MOVE    CD_XFRM, R1
                MOVE    0, @R1++
                MOVE    0, @R1
                SUB     CDP_FRAME, SP
                MOVE    SP, R7                  ; R7: the pushback character, +1 the header's replay index, +2.. its 16 bytes
                MOVE    0, @R7
                MOVE    R7, R12
                ADD     18, R12                 ; R12: the token
                MOVE    R12, R4
                ADD     CDP_TOK, R4             ; R4: the FILE's name
                MOVE    CD_FDH, R6              ; R6: the FILE's handle - static, never on the stack: the FAT32
                                                ; library remembers the handle that filled its sector buffer BY
                                                ; ADDRESS (hard rule 11) and asks it to write back at the next
                                                ; open; a dead stack address there stopped the core with "file
                                                ; selected not found" on the second mount (board, 2026-12-04)
                XOR     R5, R5                  ; R5: bit 0 a FILE is open, bit 1 the data track is known, bit 2 its INDEX 01 taken

                ; the first 16 bytes (the handle stands at its start; this library's seek only
                ; goes forward, so they are read once and replayed to the cue's reader)
                MOVE    R7, R1
                ADD     2, R1
                MOVE    16, R3
_CDP_H          MOVE    R0, R8
                SYSCALL(f32_fread, 1)
                CMP     0, R10
                RBRA    _CDP_PLAIN, !Z          ; shorter than 16 bytes: DISK_PREP says what it is
                MOVE    R9, @R1++
                SUB     1, R3
                RBRA    _CDP_H, !Z

                ; the sync pattern: a raw .bin
                MOVE    R7, R1
                ADD     2, R1
                CMP     0, @R1++
                RBRA    _CDP_NSYNC, !Z
                MOVE    10, R3
_CDP_SY         CMP     0x00FF, @R1++
                RBRA    _CDP_NSYNC, !Z
                SUB     1, R3
                RBRA    _CDP_SY, !Z
                CMP     0, @R1++                ; byte 11
                RBRA    _CDP_NSYNC, !Z
                ADD     3, R1                   ; byte 15: the mode
                MOVE    @R1, R2
                MOVE    1, R3                   ; MODE1/2352
                CMP     2, R2
                RBRA    _CDP_BIN, !Z
                MOVE    2, R3                   ; MODE2/2352
_CDP_BIN        MOVE    CD_RAW, R1
                MOVE    R3, @R1
                RBRA    _CDP_PLAIN, 1           ; the file itself, raw

                ; text under 32K: a cue (an ISO 9660 image is 36K at least)
_CDP_NSYNC      MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                CMP     0, @R1
                RBRA    _CDP_PLAIN, !Z
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R1
                CMP     R1, 0x7FFF
                RBRA    _CDP_PLAIN, N           ; 32K or more
                MOVE    R7, R1
                ADD     2, R1
                MOVE    16, R3
                MOVE    R7, R2
                ADD     1, R2                   ; the replay index: the header from its start,
                MOVE    0, @R2                  ; or behind a UTF-8 byte order mark (EF BB BF)
                CMP     0x00EF, @R1
                RBRA    _CDP_TX, !Z
                MOVE    3, @R2
                ADD     3, R1
                SUB     3, R3
_CDP_TX         MOVE    @R1++, R8
                RSUB    _CDP_ISTXT, 1
                CMP     0, R8
                RBRA    _CDP_PLAIN, Z
                SUB     1, R3
                RBRA    _CDP_TX, !Z

                ; a cue: from its first line (the 16 bytes replayed, then the file)
_CDP_LINE       RSUB    _CDP_WORD, 1            ; R9: its length, R8: the character after it
                CMP     0, R9
                RBRA    _CDP_LEND, Z            ; nothing on the line, or the file's end
                MOVE    R12, R8
                MOVE    CDK_FILE, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_FILE, Z
                MOVE    R12, R8
                MOVE    CDK_TRACK, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_TRACK, Z
                MOVE    R12, R8
                MOVE    CDK_INDEX, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_INDEX, Z
                MOVE    R12, R8
                MOVE    CDK_PREGAP, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_GAP, Z
                MOVE    R12, R8
                MOVE    CDK_POSTGAP, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_GAP, Z
_CDP_SKIP       RSUB    _CDP_EOL, 1             ; anything else: the rest of the line
                RBRA    _CDP_LINE, 1
_CDP_LEND       CMP     0, R8
                RBRA    _CDP_END, Z             ; the file's end
                RSUB    _CDP_EOL, 1
                RBRA    _CDP_LINE, 1

                ; FILE "name" BINARY: the one file (another after the data track ends the reading)
_CDP_FILE       MOVE    R5, R1
                AND     2, R1
                RBRA    _CDP_XFILE, !Z          ; behind the data track: an audio file - its frames count
                MOVE    R5, R1
                AND     1, R1
                RBRA    _CDP_ECUE, !Z           ; two FILEs before a data track: not this subset
                RSUB    _CDP_NAMEP, 1           ; the name into its buffer
                CMP     0, R8
                RBRA    _CDP_ECUE, Z
                RSUB    _CDP_WORD, 1
                MOVE    R12, R8
                MOVE    CDK_BINARY, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_ECUE, !Z           ; WAVE, MOTOROLA (audio) or something else
                MOVE    @R0, R8                 ; the cue's device: the file is in its folder
                MOVE    R6, R9
                MOVE    R4, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _CDP_EFILE, !Z
                OR      1, R5
                RBRA    _CDP_SKIP, 1

                ; a FILE behind the data track (audio, 2352-byte frames): its size into the disc's
                ; frames, through a handle of its own (unknown file: ignored)
_CDP_XFILE      RSUB    _CDP_NAMEP, 1
                CMP     0, R8
                RBRA    _CDP_SKIP, Z
                MOVE    @R0, R8
                MOVE    R4, R9
                ADD     CDP_NAME, R9            ; the frame's scratch handle
                MOVE    R4, R10
                XOR     R11, R11
                SYSCALL(f32_fopen, 1)
                CMP     0, R10
                RBRA    _CDP_SKIP, !Z
                MOVE    R9, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R8
                MOVE    R9, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R9
                MOVE    2352, R10
                XOR     R11, R11
                SYSCALL(divu32, 1)              ; R9:R8 = its frames
                RSUB    _CDP_ADDX, 1
                RBRA    _CDP_SKIP, 1

                ; TRACK nn mode: the first must be data
_CDP_TRACK      MOVE    R5, R1
                AND     2, R1
                RBRA    _CDP_SKIP, !Z           ; a later track: its file counted, its mode does not matter
                MOVE    R5, R1
                AND     1, R1
                RBRA    _CDP_ECUE, Z            ; no FILE before it
                RSUB    _CDP_WORD, 1            ; the number (unused)
                RSUB    _CDP_WORD, 1            ; the mode
                MOVE    CDK_MODES, R1
_CDP_MODE       CMP     0, @R1
                RBRA    _CDP_ECUE, Z            ; AUDIO or unknown: not this subset
                MOVE    R12, R8
                MOVE    @R1, R9
                SYSCALL(strcmp, 1)
                CMP     0, R10
                RBRA    _CDP_MODEF, Z
                ADD     2, R1
                RBRA    _CDP_MODE, 1
_CDP_MODEF      ADD     1, R1
                MOVE    CD_RAW, R2
                MOVE    @R1, @R2                ; the kind
                OR      2, R5
                RBRA    _CDP_SKIP, 1

                ; INDEX nn mm:ss:ff - the data track's INDEX 01: block 0's byte = frames x sector size
_CDP_INDEX      MOVE    R5, R1
                AND     6, R1
                CMP     2, R1
                RBRA    _CDP_SKIP, !Z           ; before the data track, or its INDEX 01 taken: ignored
                RSUB    _CDP_WORD, 1
                MOVE    R12, R1
                RSUB    _CDP_DEC, 1
                CMP     1, R8
                RBRA    _CDP_SKIP, !Z           ; INDEX 00 (a pregap in the file): ignored
                RSUB    _CDP_WORD, 1
                MOVE    R12, R1
                RSUB    _CDP_MSF, 1             ; R9:R8 = the frames
                MOVE    CD_RAW, R1
                MOVE    @R1, R1
                MOVE    CDK_SSIZE, R2
                ADD     R1, R2
                MOVE    @R2, R10                ; the kind's sector size
                XOR     R11, R11
                SYSCALL(mulu32, 1)
                MOVE    CD_RBASE, R1
                MOVE    R8, @R1++
                MOVE    R9, @R1
                OR      4, R5                   ; the data track is complete; the rest of the cue sizes the disc
                RBRA    _CDP_SKIP, 1

                ; PREGAP / POSTGAP mm:ss:ff: frames in no file, part of the disc's size
_CDP_GAP        RSUB    _CDP_WORD, 1
                MOVE    R12, R1
                RSUB    _CDP_MSF, 1             ; R9:R8 = the frames
                RSUB    _CDP_ADDX, 1
                RBRA    _CDP_SKIP, 1

                ; the end: the data track of a FILE, or not a cue of this subset
_CDP_END        MOVE    R5, R1
                AND     2, R1
                RBRA    _CDP_ECUE, Z
                MOVE    R6, R8                  ; the FILE is what DISK_PREP mounts
                MOVE    1, R9
                RSUB    DISK_PREP, 1
                MOVE    R8, R2                  ; its result
                MOVE    R9, R3
                MOVE    R0, R8                  ; then the cue to its end: the Shell streams nothing of it,
                MOVE    R0, R9                  ; and the sector buffer's owner is the Shell's handle again
                ADD     FAT32$FDH_SIZE_LO, R9
                MOVE    @R9, R9
                MOVE    R0, R10
                ADD     FAT32$FDH_SIZE_HI, R10
                MOVE    @R10, R10
                RSUB    FAT32$FILE_SEEK, 1
                MOVE    R2, R8
                MOVE    R3, R9
                RBRA    _CDP_RET, 1
_CDP_PLAIN      MOVE    R0, R8
                MOVE    1, R9
                RSUB    DISK_PREP, 1
                RBRA    _CDP_RET, 1
_CDP_ECUE       MOVE    CD_E_CUE, R8
                MOVE    CD_ERR_CUE, R9
                RBRA    _CDP_RET, 1
_CDP_EFILE      MOVE    CD_E_FILE, R8
                MOVE    CD_ERR_FILE, R9
_CDP_RET        ADD     CDP_FRAME, SP
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                DECRB
                RET

; _CDP_GETC: the cue's next character in R8 (0 at its end): the pushback first, then the
; header's 16 bytes from the replay index, then the file. R9..R11 clobbered.
_CDP_GETC       CMP     0, @R7
                RBRA    _CDG_RP, Z
                MOVE    @R7, R8
                MOVE    0, @R7
                RET
_CDG_RP         MOVE    R7, R8
                ADD     1, R8
                CMP     16, @R8
                RBRA    _CDG_RD, Z
                MOVE    @R8, R9
                ADD     1, @R8
                ADD     R7, R9
                ADD     2, R9
                MOVE    @R9, R8
                RET
_CDG_RD         MOVE    R0, R8
                SYSCALL(f32_fread, 1)
                CMP     0, R10
                RBRA    _CDG_EOF, !Z
                MOVE    R9, R8
                RET
_CDG_EOF        XOR     R8, R8
                RET

; _CDP_WORD: blanks (space, tab) skipped, then a word of up to 15 characters, upper
; case, into the token buffer (zero-terminated); it ends at a blank or a line end,
; which is pushed back. R9 = its length (0: a line end or the file's end came first),
; R8 = the character that ended it (0: the end). R2, R3 clobbered (the reader takes R9).
_CDP_WORD       XOR     R3, R3
                MOVE    R12, R2
_CDW_SK         RSUB    _CDP_GETC, 1
                CMP     0x0020, R8
                RBRA    _CDW_SK, Z
                CMP     0x0009, R8
                RBRA    _CDW_SK, Z
_CDW_CH         CMP     0, R8
                RBRA    _CDW_END, Z
                CMP     0x000A, R8
                RBRA    _CDW_PB, Z
                CMP     0x000D, R8
                RBRA    _CDW_PB, Z
                CMP     0x0020, R8
                RBRA    _CDW_END, Z
                CMP     0x0009, R8
                RBRA    _CDW_END, Z
                CMP     R3, 14                  ; 15 characters at most
                RBRA    _CDW_NX, N
                CMP     0x0061, R8              ; 'a'..'z' to upper case
                RBRA    _CDW_ST, N
                CMP     R8, 0x007A
                RBRA    _CDW_ST, N
                SUB     0x0020, R8
_CDW_ST         MOVE    R8, @R2++
                ADD     1, R3
_CDW_NX         RSUB    _CDP_GETC, 1
                RBRA    _CDW_CH, 1
_CDW_PB         MOVE    R8, @R7                 ; the line end: pushed back
_CDW_END        MOVE    0, @R2
                MOVE    R3, R9
                RET

; _CDP_NAMEP: a FILE's name into the name buffer - "quoted" (blanks allowed) or a word.
; R8 = its length (0: none). R2, R3 clobbered.
_CDP_NAMEP      MOVE    R4, R2
                XOR     R3, R3
_CDN_SK         RSUB    _CDP_GETC, 1
                CMP     0x0020, R8
                RBRA    _CDN_SK, Z
                CMP     0x0009, R8
                RBRA    _CDN_SK, Z
                CMP     0x0022, R8              ; a quote
                RBRA    _CDN_Q, Z
_CDN_W          CMP     0x0021, R8              ; below '!': a blank, a line end, the file's end
                RBRA    _CDN_WE, N
                RSUB    _CDN_PUT, 1
                RSUB    _CDP_GETC, 1
                RBRA    _CDN_W, 1
_CDN_WE         MOVE    R8, @R7                 ; pushed back (a blank is harmless there)
                RBRA    _CDN_END, 1
_CDN_Q          RSUB    _CDP_GETC, 1
                CMP     0x0022, R8
                RBRA    _CDN_END, Z
                CMP     0x0020, R8
                RBRA    _CDN_END, N             ; a line end or the file's end inside the quotes
                RSUB    _CDN_PUT, 1
                RBRA    _CDN_Q, 1
_CDN_PUT        CMP     R3, 62                  ; 63 characters at most
                RBRA    _CDN_PR, N
                MOVE    R8, @R2++
                ADD     1, R3
_CDN_PR         RET
_CDN_END        MOVE    0, @R2
                MOVE    R3, R8
                RET

; _CDP_EOL: the rest of the line, through its end (LF or CR; nothing at the file's end)
_CDP_EOL        RSUB    _CDP_GETC, 1
                CMP     0, R8
                RBRA    _CDE_RET, Z
                CMP     0x000A, R8
                RBRA    _CDE_RET, Z
                CMP     0x000D, R8
                RBRA    _CDP_EOL, !Z
_CDE_RET        RET

; _CDP_MSF: the mm:ss:ff at R1 (in the token) as frames in R9:R8. R1..R3, R10, R11 clobbered.
_CDP_MSF        RSUB    _CDP_DEC, 1             ; mm
                MOVE    R8, R2
                ADD     1, R1
                RSUB    _CDP_DEC, 1             ; ss
                MOVE    R8, R3
                ADD     1, R1
                RSUB    _CDP_DEC, 1             ; ff
                MOVE    R8, R1
                MOVE    R2, R8
                XOR     R9, R9
                MOVE    60, R10
                XOR     R11, R11
                SYSCALL(mulu32, 1)
                ADD     R3, R8
                ADDC    0, R9
                MOVE    75, R10
                XOR     R11, R11
                SYSCALL(mulu32, 1)
                ADD     R1, R8
                ADDC    0, R9
                RET

; _CDP_ADDX: R9:R8 frames into CD_XFRM. R1 clobbered.
_CDP_ADDX       MOVE    CD_XFRM, R1
                ADD     R8, @R1++
                ADDC    R9, @R1
                RET

; _CDP_DEC: the decimal number at R1 (in the token): R8 = its value, R1 behind it. R2, R3 clobbered.
_CDP_DEC        XOR     R8, R8
_CDD_L          MOVE    @R1, R2
                CMP     0x0030, R2
                RBRA    _CDD_RET, N
                CMP     R2, 0x0039
                RBRA    _CDD_RET, N
                SUB     0x0030, R2
                MOVE    R8, R3                  ; x 10
                ADD     R8, R8
                ADD     R8, R8
                ADD     R3, R8
                ADD     R8, R8
                ADD     R2, R8
                ADD     1, R1
                RBRA    _CDD_L, 1
_CDD_RET        RET

; _CDP_ISTXT: R8 = a byte -> R8 = 1 when it may be in a cue (tab, LF, CR, 20h..7Eh), else 0
_CDP_ISTXT      CMP     0x0009, R8
                RBRA    _CDT_1, Z
                CMP     0x000A, R8
                RBRA    _CDT_1, Z
                CMP     0x000D, R8
                RBRA    _CDT_1, Z
                CMP     0x0020, R8
                RBRA    _CDT_0, N
                CMP     R8, 0x007E
                RBRA    _CDT_0, N
_CDT_1          MOVE    1, R8
                RET
_CDT_0          XOR     R8, R8
                RET

CDK_FILE        .ASCII_W "FILE"
CDK_TRACK       .ASCII_W "TRACK"
CDK_INDEX       .ASCII_W "INDEX"
CDK_BINARY      .ASCII_W "BINARY"
CDK_PREGAP      .ASCII_W "PREGAP"
CDK_POSTGAP     .ASCII_W "POSTGAP"
CDK_M1_2048     .ASCII_W "MODE1/2048"
CDK_M1_2352     .ASCII_W "MODE1/2352"
CDK_M2_2352     .ASCII_W "MODE2/2352"
CDK_M2_2336     .ASCII_W "MODE2/2336"
CDK_MODES       .DW     CDK_M1_2048, 0, CDK_M1_2352, 1, CDK_M2_2352, 2, CDK_M2_2336, 3, 0
CDK_SSIZE       .DW     2048, 2352, 2352, 2336  ; the sector size of each kind
; End of the CD images bank
#endif

; ----------------------------------------------------------------------------
; Variables: Need to be located in RAM
; ----------------------------------------------------------------------------

#ifdef RELEASE
                .ORG    0x9000                  ; M2M$CODE_WIN
                .DW     0x4B05                  ; bank 5: BANK_EXCH (the exchange volume, 2026-12-23)
; ----------------------------------------------------------------------------
; The exchange volume (2026-12-23): /megamac/exchange on the home card as a read-only HFS
; disk for the ROM's own driver (SCSI ID 4, mac_scsi's fourth target), in unit 0's address
; space behind the disk and the floppy: [disk][floppy][the exchange's files' clusters]
; [2 tail sectors: the HFS alternate MDB] [EXC_VCOUNT virtual blocks: 128 of partition map
; with the disk's driver, then the HFS metadata] [the floppy's 128 virtual blocks]. The
; files come through the engine's map (their extents behind the disk's and the floppy's),
; everything else through the firmware's ATA server (B3_AS_RDSEC -> AS_EXC -> EXC_RDSEC).
; B5_EXC_MOUNT runs after the start-up mounts and after every floppy mount/eject and disk
; mount (they rewrite unit 0's map; FLOP_PREP/DISK_PREP clear EXC_ON first); the target's
; medium goes (sectors 0) and comes back, so the Mac re-reads the volume. Registers kept.
; ----------------------------------------------------------------------------
B5_EXC_MOUNT    INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    3, R8                   ; the target goes while the volume changes
                RSUB    SCSI_UNIT, 1
                MOVE    R8, R7                  ; R7: its words (window 0 of the SCSI device)
                MOVE    EXC_PRESENT, R0
                CMP     0, @R0
                RBRA    _EM_OFF1, Z
                MOVE    0, @R7                  ; flags: not present
                MOVE    R7, R1
                ADD     1, R1
                MOVE    0, @R1++                ; sectors 0: the medium is gone
                MOVE    0, @R1
                MOVE    0, @R0
_EM_OFF1        MOVE    EXC_ON, R0              ; the previous extents off the map
                CMP     0, @R0
                RBRA    _EM_OFF2, Z
                MOVE    0, @R0
                MOVE    M2M$RAMROM_DEV, R1
                MOVE    MAC_DEV_IDE, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    MAP0_N, R1              ; the count as the disk's/floppy's mount left it
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    @R1, @R2
_EM_OFF2        MOVE    EXC_DBG, R8             ; "EX " + the disk's extents (a serial report of
                SYSCALL(puts, 1)                ; every mount, 2026-12-23)
                MOVE    DISK0_N, R0
                MOVE    @R0, R8
                SYSCALL(puthex, 1)
                MOVE    DISK0_N, R0             ; the disk must be mounted (its driver, unit 0)
                CMP     0, @R0
                RBRA    _EM_RET2, Z
                RSUB    SDC$HOMEDEV, 1          ; the home card, the folder
                CMP     0, R9
                RBRA    _EM_RET, !Z
                MOVE    R8, R0                  ; R0: the device
                ; the card's current directory is the file browser's (its listing
                ; stays cached between two openings and a chosen name is opened
                ; relative to it): saved here, put back at every exit below -
                ; the "back to the root" of 2026-12-23 made the second mount
                ; after a browse of a subfolder a fatal "not found" (2026-12-24)
                MOVE    R0, R1
                ADD     FAT32$DEV_AD_1STCLUS_LO, R1
                MOVE    EXC_ADSAVE, R2
                MOVE    @R1++, @R2++
                MOVE    @R1, @R2
                MOVE    EXC_PATH, R9
                XOR     R10, R10
                RSUB    FAT32$CD, 1
                CMP     0, R9
                RBRA    _EM_RET3, !Z            ; no such folder: no volume
                MOVE    M2M$RAMROM_DEV, R1      ; unit 0's map: window 1 of the IDE device
                MOVE    MAC_DEV_IDE, @R1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R9
                MOVE    MAP0_N, R1              ; the count before the files (the window is
                MOVE    EXC_MAPN, R2            ; write-only: never read back)
                MOVE    @R1, @R2
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @R1, R8                 ; the report: the count before
                SYSCALL(puthex, 1)
                MOVE    R0, R8
                MOVE    ENG_MAP_WORDS, R10
                MOVE    EXC_NOWLO, R11          ; the volume's date (a constant: no clock here)
                MOVE    EXC_NOWHI, R12
                RSUB    EXC_BUILD, 1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                MOVE    R8, R6                  ; (the result; the card's directory back to what it was)
                MOVE    R0, R8
                RSUB    _EM_ADRES, 1
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    R6, R8                  ; the report: the build's result, the files, the
                SYSCALL(puthex, 1)              ; base clusters lo, the count after
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    EXC_NFILES, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    MAP0_END, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    EXC_MAPN, R8
                MOVE    @R8, R8
                SYSCALL(puthex, 1)
                MOVE    EXC_SPC, R8             ; then spc, total, alblst, catblks, nn, vsects lo
                RSUB    _EM_PUTV, 1
                MOVE    EXC_TOTAL, R8
                RSUB    _EM_PUTV, 1
                MOVE    EXC_ALBLST, R8
                RSUB    _EM_PUTV, 1
                MOVE    EXC_CATBLKS, R8
                RSUB    _EM_PUTV, 1
                MOVE    EXC_NN, R8
                RSUB    _EM_PUTV, 1
                MOVE    EXC_VSECTS, R8
                RSUB    _EM_PUTV, 1
                SYSCALL(crlf, 1)
                CMP     0, R6
                RBRA    _EM_RET, !Z
                MOVE    EXC_ON, R1
                MOVE    1, @R1
                ; ibase = MAP0_END (the disk's and the floppy's clusters, in sectors), the files =
                ; NEXTBLK << shift, the engine's count = ibase + files, vbase = count + 2,
                ; vcount = 128 + alblst + (1 + catblks) * spc
                MOVE    EXC_SHIFT, R1
                MOVE    @R1, R6                 ; R6: the shift
                MOVE    MAP0_END, R1
                MOVE    @R1++, R2               ; R3:R2 ibase
                MOVE    @R1, R3
                MOVE    EXC_NEXTBLK, R1
                MOVE    @R1, R4                 ; R5:R4 the files' sectors
                XOR     R5, R5
                CMP     0, R6
                RBRA    _EM_SH1, Z
_EM_SH          AND     0xFFFD, SR
                SHL     1, R4                   ; a 32-bit shift: the carry of the low word into
                                                ; the high one (SHL puts the bit shifted out in C)
                RBRA    _EM_SC, !C
                AND     0xFFFD, SR
                SHL     1, R5
                OR      1, R5
                RBRA    _EM_SD, 1
_EM_SC          AND     0xFFFD, SR
                SHL     1, R5
_EM_SD          SUB     1, R6
                RBRA    _EM_SH, !Z
_EM_SH1         MOVE    EXC_IBASE, R1
                MOVE    R2, @R1++
                MOVE    R3, @R1
                ADD     R2, R4                  ; R5:R4 = the engine's count
                ADDC    R3, R5
                MOVE    EXC_U0SECTS, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                XOR     R8, R8
                RSUB    ENG_UNIT, 1             ; unit 0's engine registers: sectors lo/hi
                ADD     1, R8
                MOVE    R4, @R8++
                MOVE    R5, @R8
                ADD     2, R4                   ; vbase = count + 2 (the tail sectors)
                ADDC    0, R5
                MOVE    EXC_VBASE, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    EXC_CATBLKS, R1         ; vcount
                MOVE    @R1, R8
                ADD     1, R8
                MOVE    EXC_SPC, R1
                MOVE    @R1, R9
                SYSCALL(mulu, 1)
                MOVE    EXC_ALBLST, R1
                ADD     @R1, R10
                ADD     128, R10
                MOVE    EXC_VCOUNT, R1
                MOVE    R10, @R1
                MOVE    FLP_ON, R1              ; the floppy's virtual blocks move behind ours
                CMP     0, @R1
                RBRA    _EM_NOFLP, Z
                MOVE    R4, R2
                MOVE    R5, R3
                ADD     R10, R2
                ADDC    0, R3
                MOVE    FLP_VBASE, R1
                MOVE    R2, @R1++
                MOVE    R3, @R1
                MOVE    2, R8
                RSUB    SCSI_UNIT, 1
                ADD     3, R8                   ; words 10/11: vbase
                MOVE    R2, @R8++
                MOVE    R3, @R8
_EM_NOFLP       ; the target: sectors (vcount + the files), vbase, vcount, ibase, then present
                MOVE    3, R8
                RSUB    SCSI_UNIT, 1
                MOVE    R8, R7
                MOVE    R7, R1
                ADD     1, R1
                MOVE    EXC_NEXTBLK, R2         ; the files' sectors again (NEXTBLK << shift)
                MOVE    @R2, R2
                XOR     R3, R3
                MOVE    EXC_SHIFT, R8
                MOVE    @R8, R6
                CMP     0, R6
                RBRA    _EM_FS1, Z
_EM_FS          AND     0xFFFD, SR
                SHL     1, R2
                RBRA    _EM_FSA, !C
                AND     0xFFFD, SR
                SHL     1, R3
                OR      1, R3
                RBRA    _EM_FSB, 1
_EM_FSA         AND     0xFFFD, SR
                SHL     1, R3
_EM_FSB         SUB     1, R6
                RBRA    _EM_FS, !Z
_EM_FS1         ADD     R10, R2
                ADDC    0, R3
                ADD     2, R2                   ; + the two tail sectors (the alternate MDB): the
                ADDC    0, R3                   ; HFS partition must end inside the device
                MOVE    R2, @R1++               ; sectors lo/hi
                MOVE    R3, @R1++
                MOVE    EXC_VBASE, R2
                MOVE    @R2++, @R1++            ; vbase lo/hi
                MOVE    @R2, @R1++
                MOVE    R10, @R1++              ; vcount
                MOVE    EXC_IBASE, R2
                MOVE    @R2++, @R1++            ; ibase lo/hi
                MOVE    @R2, @R1
                MOVE    1, @R7                  ; present: the medium arrives
                MOVE    EXC_PRESENT, R1
                MOVE    1, @R1
_EM_RET         MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET
_EM_RET2        SYSCALL(crlf, 1)                ; (the report's line end on an early return)
                RBRA    _EM_RET, 1
_EM_RET3        MOVE    R0, R8                  ; the folder is missing: the directory back, then out
                RSUB    _EM_ADRES, 1
                RBRA    _EM_RET2, 1
_EM_ADRES       MOVE    R8, R9                  ; the card's directory back to the saved one (R8 = the device)
                ADD     FAT32$DEV_AD_1STCLUS_LO, R9
                MOVE    EXC_ADSAVE, R10
                MOVE    @R10++, @R9++
                MOVE    @R10, @R9
                RET
_EM_PUTV        MOVE    @R8, R8                 ; " " + the word at R8
                MOVE    R8, @--SP
                MOVE    0x0020, R8
                SYSCALL(putc, 1)
                MOVE    @SP++, R8
                SYSCALL(puthex, 1)
                RET

; B5_EXC_SHOW: volume sector AS_EXCBLK as the firmware serves it, 256 hex words on one line
; (the serial command 'X' + 8 hex digits, 2026-12-23: what the Mac reads). With bit 31 set
; (2026-12-26): block 30..0 of the Disk: image instead, read through DISK0_FDH (the driver
; descriptor and the partition map the inbox's and the floppy's maps borrow the driver from).
B5_EXC_SHOW     INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    M2M$RAMROM_DEV, R0      ; the ATA server's way: the IDE device, window 0,
                MOVE    @R0, R2                 ; B5_EXC_RDSEC into the sector buffer, read back
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    @R1, R3
                MOVE    MAC_DEV_IDE, @R0
                MOVE    0, @R1
                MOVE    AS_EXCBLK, R0           ; (the sector's words: lo, then hi)
                ADD     1, R0
                MOVE    @R0, R1
                AND     0x8000, R1
                RBRA    _ES_VOL, Z
                MOVE    @R0, R10                ; the image block: R10:R9 = block << 9 = the byte offset
                AND     0x7FFF, R10
                SUB     1, R0
                MOVE    @R0, R9
                AND     0xFFFD, SR
                SHL     9, R10
                MOVE    R9, R1
                AND     0xFFFB, SR
                SHR     7, R1
                OR      R1, R10
                AND     0xFFFD, SR
                SHL     9, R9
                MOVE    DISK0_FDH, R8
                RSUB    FAT32$FILE_SEEK, 1
                MOVE    EXC_SECBUF, R0
                MOVE    256, R1
                CMP     0, R9
                RBRA    _ES_IZ, !Z              ; no seek (no image?): zeros
_ES_IW          RSUB    FAT32$FILE_RB, 1        ; the high byte
                CMP     0, R10
                RBRA    _ES_IZ, !Z
                MOVE    R9, R12
                AND     0xFFFD, SR
                SHL     8, R12
                RSUB    FAT32$FILE_RB, 1        ; the low byte
                CMP     0, R10
                RBRA    _ES_IZ, !Z
                OR      R9, R12
                MOVE    R12, @R0++
                SUB     1, R1
                RBRA    _ES_IW, !Z
                RBRA    _ES_PRT, 1
_ES_IZ          MOVE    0, @R0++                ; the rest zeros (a read error)
                SUB     1, R1
                RBRA    _ES_IZ, !Z
                RBRA    _ES_PRT, 1
_ES_VOL         RSUB    B5_EXC_RDSEC, 1
_ES_PRT         MOVE    EXC_SECBUF, R0          ; (the IDE buffer itself reads back as zeros)
                MOVE    256, R1
_ES_L           MOVE    @R0++, R8
                SYSCALL(puthex, 1)
                SUB     1, R1
                RBRA    _ES_L, !Z
                SYSCALL(crlf, 1)
                MOVE    M2M$RAMROM_DEV, R0      ; the device registers as they were
                MOVE    R2, @R0
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    R3, @R1
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

; B5_EXC_RDSEC: the volume sector AS_EXCBLK into the IDE buffer (window 0 of the IDE device
; selected by the ATA server)
B5_EXC_RDSEC    INCRB
                MOVE    R8, @--SP
                MOVE    R9, @--SP
                MOVE    R10, @--SP
                MOVE    R11, @--SP
                MOVE    R12, @--SP
                MOVE    AS_EXCBLK, R0
                MOVE    @R0++, R8
                MOVE    @R0, R9
                MOVE    EXC_SECBUF, R10         ; built in RAM (the byte writer reads back), then
                RSUB    EXC_SECTOR, 1           ; whole words into the IDE buffer, which QNICE
                MOVE    EXC_SECBUF, R0          ; cannot read (an OR into it lost every first byte:
                MOVE    M2M$RAMROM_DATA, R1     ; the Mac saw zeros, 2026-12-23)
                MOVE    256, R2
_ERS_C          MOVE    @R0++, @R1++
                SUB     1, R2
                RBRA    _ERS_C, !Z
                MOVE    @SP++, R12
                MOVE    @SP++, R11
                MOVE    @SP++, R10
                MOVE    @SP++, R9
                MOVE    @SP++, R8
                DECRB
                RET

EXC_PATH        .ASCII_W "/megamac/inbox"
EXC_DBG         .ASCII_W "EX "
EXC_NOWLO       .EQU    0x8E00                  ; 2026-01-01 00:00:00 as Mac seconds (0xE57B8E00)
EXC_NOWHI       .EQU    0xE57B

#include "exchange.asm"

; End of the exchange bank

                .ORG    0xA000                  ; RAM starts at 0xA000: the 4k device
                                                ; window takes 0x8000-0x8FFF (M2M-UPSTREAM
                                                ; rom-32k), the code window 0x9000-0x9FFF
#endif

; the trace page's line buffer
TRACE_LINE      .BLOCK 160                     ; 8 counters x 13 + 1 (2026-10-27)

; the serial 'f'/'x' trace filter commands: the kind while digits are collected, their
; count, the four words (value hi, value lo, mask hi, mask lo)
TRF_STATE       .BLOCK 1
TRF_CNT         .BLOCK 1
TRF_BUF         .BLOCK 4
FILT_INC        .BLOCK 5                        ; set flag + the include filter words as entered
FILT_EXC        .BLOCK 5                        ; the same for the exclude filter
FILT_TRG        .BLOCK 5                        ; the same for the hardware freeze trigger (frz-trig, 2026-12-23)
TR_WASFRZ       .BLOCK 1                        ; 't': the trace was frozen already (a trigger/watch hit): left frozen
WATCH_ON        .BLOCK 1                        ; 'w': the trace freezes at the access in TRF_BUF
WATCH_WP        .BLOCK 1                        ; the write pointer at the last look
WATCH_N         .BLOCK 1                        ; entries that must match (1 for 'W', 8 for 'w')
WATCH_ANY       .BLOCK 1                        ; 'g': any of the newest 256 entries (single-shot)
WATCH_K         .BLOCK 1                        ; 'y': new matches the 'g' scan skips (then WATCH_LAST)
WATCH_LASTWP    .BLOCK 1                        ; the write pointer at the last counted match
WATCH_PC        .BLOCK 1                        ; 'z': the PC low word a 'g' match must carry (0 = any)
TRC_DMA         .BLOCK 1                        ; 'e'/'E': the SONIC's DMA accesses into the ring (sonic-dmatrace)

; M4: the mounted SCSI units (bit 0 the disk, bit 1 the CD-ROM)
DISK_UNITS      .BLOCK 1
; the bench ATA server (ATA_STEP)
ATA_LAST_EV     .BLOCK 1
ATA_LEFT        .BLOCK 1
ATA_WRITE       .BLOCK 1
ATA_LBA_LO      .BLOCK 1
ATA_LBA_HI      .BLOCK 1
DISK_FDH        .BLOCK FAT32$FDH_STRUCT_SIZE    ; the handle of an image mounted at start
DISK_CLUS       .BLOCK 4                        ; M5: the first cluster (lo, hi) of the image of unit 0, 1
; the floppy image (2026-11-07): unit 0's handle (a copy), its extents and sectors; the floppy
DISK0_FDH       .BLOCK FAT32$FDH_STRUCT_SIZE
DISK0_N         .BLOCK 1
DISK0_SECTS     .BLOCK 2
FLP_ON          .BLOCK 1                        ; mounted
FLP_SECTS       .BLOCK 2                        ; the image's sectors (lo, hi)
FLP_DRVOK       .BLOCK 1                        ; the disk's driver for the floppy's map (2026-12-17): 0 not looked up, 1 found, 2 none
FLP_DDBLK       .BLOCK 2                        ; that driver: block (lo, hi), blocks, type, its map entry's block
FLP_DDSIZE      .BLOCK 1
FLP_DDTYPE      .BLOCK 1
FLP_DRVPM       .BLOCK 1
MNT_PATH        .BLOCK 128                      ; the remembered mounts (2026-12-17): a path being made
MNT_FDH         .BLOCK FAT32$FDH_STRUCT_SIZE    ; MNT_PATHOF's directory handle
MNT_DEVP        .BLOCK 1                        ; and the device handle
CD_RAW          .BLOCK 1                        ; cue/bin (2026-12-04): the CD image's sector kind (SCSI_RAW)
CD_RBASE        .BLOCK 2                        ; and the byte of its block 0 (lo, hi): CD_PREP -> DISK_PREP
CD_FDH          .BLOCK 15                       ; a cue's FILE: its handle (FAT32$FDH_STRUCT_SIZE; static, hard rule 11)
CD_XFRM         .BLOCK 2                        ; the cue's frames beyond the data file (lo, hi): audio tracks, gaps
FLP_IBASE       .BLOCK 2                        ; unit 0 LBA of the image, of the virtual blocks
FLP_VBASE       .BLOCK 2
VB_SECTS        .BLOCK 1                        ; B3_FLOP_VBLOCK: the address of the HFS part's sectors (FLP_SECTS / EXC_VSECTS)
SCSI_EJ_Q       .BLOCK 1                        ; B3_MNT_STEP (2026-12-24): the state word's eject bits last seen
MNT_SAVE_PEND   .BLOCK 1                        ; a settings text to save once the menu is closed
ZAP_CNT         .BLOCK 1                        ; B3_ZAP (2026-12-27): ticks until the zap's keys are released, 0 = none
ZAP_T           .BLOCK 1                        ; ... the last tick counted
; the exchange volume (2026-12-23, bank 5 and exchange_vars.asm)
EXC_ON          .BLOCK 1                        ; the files' extents are in unit 0's map (behind EXC_MAPN0)
EXC_ADSAVE      .BLOCK 2                        ; the card's directory (AD first cluster lo/hi) across a mount
EXC_PRESENT     .BLOCK 1                        ; the SCSI target is present
MAP0_N          .BLOCK 1                        ; unit 0's map: its extents (DISK_PREP, FLOP_PREP keep it: the window is write-only)
MAP0_END        .BLOCK 2                        ; the end of its clusters in sectors (lo/hi) = where the exchange's files start
EXC_U0SECTS     .BLOCK 2                        ; the engine's unit 0 count with the files (lo/hi)
EXC_VBASE       .BLOCK 2                        ; unit 0 LBA of the virtual blocks
EXC_VCOUNT      .BLOCK 1                        ; the virtual blocks: 128 + the metadata
EXC_IBASE       .BLOCK 2                        ; unit 0 LBA of the files
AS_EXC          .BLOCK 1                        ; the ATA server: bank 5 fills the buffer with sector AS_EXCBLK
AS_EXCBLK       .BLOCK 2
#ifdef RELEASE
EXC_MAX         .EQU    200
EXC_MAXDIRS     .EQU    16
EXC_DIRCLS_W    .EQU    32
EXC_TAB_W       .EQU    4800
#else
EXC_MAX         .EQU    16
EXC_MAXDIRS     .EQU    4
EXC_DIRCLS_W    .EQU    8
EXC_TAB_W       .EQU    384
#endif
#include "exchange_vars.asm"
#include "mntchk_vars.asm"
ATA_UNIT        .BLOCK 1                        ; the ATA server's command: unit 0 / 1 (0x10)
PRAM_FDH        .BLOCK FAT32$FDH_STRUCT_SIZE    ; /megamac/pram.bin
PRAM_PB         .BLOCK FAT32$PB_SIZE            ; its creation
MAC_HELD        .BLOCK 1                        ; the Mac is held by MAC_HOLD: MAC_RESET does nothing
ROM_LOADED      .BLOCK 1                        ; PREP_START: the ROM file is in (ROM_LOAD, 2026-12-11)
SER_NAME_LEN    .EQU    64                      ; the remote control's mounts (2026-12-11, B3_RC_CMD 'N'):
SER_NAMES       .BLOCK  192                     ; the path per unit (DISK_AUTO keeps a pointer for the menu line)
AUTO_NAMES      .BLOCK 4                        ; the start-up mounts' paths for the lines (OSM_HEAP_READY)
PRAM_ARMED      .BLOCK 1                        ; a write happened: save after PRAM_QUIET
PRAM_MARK       .BLOCK 1                        ; IO$CYC_MID at the last write
PRAM_COPY       .BLOCK 256                      ; the bytes as last loaded/saved

; Megamiga 0.6.1 / MegaMac M5: the shared folder (see SHARE_STEP in code bank BANK_SHARE)
SHARE_DEV       .BLOCK  FAT32$DEV_STRUCT_SIZE   ; device handle of the volume
SHR_UP          .BLOCK 1                        ; 1: the volume is mounted
SHR_GEN         .BLOCK 1                        ; generation 1..0x7FFF
SHR_LASTREQ     .BLOCK 1                        ; last request number seen
SHR_RSTSEEN     .BLOCK 1                        ; last Amiga reset count seen
SHR_SDGEN       .BLOCK 1                        ; generation of the external
                                                ; card seen last (sdcards.asm)
SHR_INSW        .BLOCK 1                        ; the menu toggle seen last
SHR_EVC         .BLOCK 6                        ; event counters (SHR_EV_*)
SHR_MNT_PEND    .BLOCK 1                        ; 1: mount after SHR_MNT_T
SHR_MNT_T       .BLOCK 1                        ; IO$CYC_MID at the event
SHR_TOTAL       .BLOCK 2                        ; blocks of the volume (lo, hi)
SHR_USED        .BLOCK 2                        ; used blocks (lo, hi)
SHR_ROOTLOCK    .BLOCK 8                        ; the lock of key 0 (/amiga)
SHR_OT          .BLOCK 1                        ; the current object: type,
SHR_OC          .BLOCK 2                        ; cluster (a directory: its own,
                                                ; a file: its directory),
SHR_OEA         .BLOCK 3                        ; entry address (0: unknown),
SHR_OPC         .BLOCK 2                        ; the directory of the entry
                                                ; (the layout of a lock slot)
SHR_CVAL        .BLOCK 1                        ; directory cursor: valid,
SHR_CCLO        .BLOCK 1                        ; cluster, number of entries
SHR_CCHI        .BLOCK 1                        ; returned, slot number of the
SHR_CIDX        .BLOCK 1                        ; last one, its entry address,
SHR_CORD        .BLOCK 1                        ; the directory's cluster count
SHR_CEA         .BLOCK 3                        ; and the cluster seen last
SHR_CCIX        .BLOCK 1
SHR_CLCL        .BLOCK 2
SHR_CFDH        .BLOCK  FAT32$FDH_STRUCT_SIZE
SHR_PATH_LEN    .BLOCK 1                        ; the path of the request
SHR_CPOS        .BLOCK 1                        ; the component being looked up
SHR_CLEN        .BLOCK 1
SHR_PATH        .BLOCK 256                      ; one character per word
SHR_DE          .BLOCK  FAT32$DE_STRUCT_SIZE    ; directory entry
SHR_LOCKS       .BLOCK 128                      ; SHR_LOCKS_N x SHR_LOCK_SZ
SHR_FILES       .BLOCK 96                       ; SHR_FILES_N x SHR_FILE_SZ
SHR_NAME        .BLOCK 108                      ; a name for the write layer
SHR_FDATE       .BLOCK 2                        ; the request time as FAT date,
                                                ; time
SHR_MISS        .BLOCK 1                        ; SHR_RESOLVE: 1 = only the last
                                                ; component is missing
SHR_SPDIRTY     .BLOCK 1                        ; 1: SHR_TOTAL/USED are stale
SHR_RNOBJ       .BLOCK 8                        ; RENAME: the object

; M2M Shell variables
#include "../../M2M/rom/shell_vars.asm"

; ----------------------------------------------------------------------------
; Heap and Stack: Need to be located in RAM after the variables
; ----------------------------------------------------------------------------

; The On-Screen-Menu uses the heap for several data structures. This heap is
; located before the main system heap in memory. AGENTS.md hard rule 11:
; demand = 20 + characters of OPTM_ITEMS (361, \n = 2) + 1 + 4 x OPTM_SIZE (30)
; + 1 = 503, plus (vdrives 0 + submenus 3 (2 before the Mouse submenu) + manual ROMs 3 + 1) x (OPTM_DX + 2 =
; 25) = 150: 653, rounded up to the next 32 = 672 (M5: the Monitor submenu;
; M4: 491 -> 512 with the Disk:/CD: lines).
MENU_HEAP_SIZE  .EQU 928                        ; 44 items, 3 submenus, 4 manual loads (the Mouse submenu, 2026-12-25): demand ~899 (34 items: 756, 33: 716)

#ifndef RELEASE
HEAP_SIZE       .EQU 3584                       ; 7168 - 928 - 1152 - 32 - 192 - 1280 (the exchange volume's table at EXC_MAX 16 + its sector buffer, 2026-12-23; MENU_HEAP_SIZE +160, 2026-12-25)
HEAP            .BLOCK 1
#else
; The combined total (MENU_HEAP_SIZE + HEAP_SIZE) must leave STACK_SIZE words
; between HEAP + total and VAR$STACK_START (0xFED0, m2m-rom.lis): the Shell's
; variables end around 0xA5xx, so 0xFED0 - 0x600 (stack) - 0xA600 = 0x58D0 =
; 22736 words would fit; 20480 keeps 2000 words of margin. Recheck HEAP in
; m2m-rom.lis whenever variables are added.
HEAP_SIZE       .EQU 12288                      ; 20480 - 928 - 1152 - 32 - 192 - 5888 (2026-12-23: the exchange volume's table, EXC_MAX 200 x 24 words + its buffers; recheck HEAP in m2m-rom.lis; MENU_HEAP_SIZE +160, 2026-12-25)
HEAP            .BLOCK 1

; Megamiga: 0xFED0 since the FAT32 write layer grew the device handle
; (_SD$DEVICEHANDLE of qmon_vars.asm) to 27 words: 0xFED0 + 5 + 27 = 0xFEF0
; leaves 16 words below the IO page at 0xFF00.
                .ORG    0xFED0
#endif

; STACK_SIZE: the global stack (minimum 768 words after B_STACK_SIZE);
; B_STACK_SIZE: the local stack of the file- and directory browser.
STACK_SIZE      .EQU    1536
B_STACK_SIZE    .EQU    768

#include "../../M2M/rom/main_vars.asm"
