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

START_FIRMWARE  RBRA    START_SHELL, 1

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
PREP_LOAD_IMAGE INCRB
                CMP     MAC_OPTM_G_DISK, R10
                RBRA    _PLI_DISK, Z
                CMP     MAC_OPTM_G_CD, R10
                RBRA    _PLI_CD, Z
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET
_PLI_DISK       XOR     R9, R9                  ; unit 0: the hard disk
                RBRA    _PLI_MOUNT, 1
_PLI_CD         MOVE    1, R9                   ; unit 1: the CD-ROM
_PLI_MOUNT      RSUB    DISK_PREP, 1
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
                MOVE    R9, R6                  ; R6: the unit

                ; the size: a whole number of 512-byte sectors, at least one
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_LO, R1
                MOVE    @R1, R2                 ; R3:R2 the size in bytes
                MOVE    R0, R1
                ADD     FAT32$FDH_SIZE_HI, R1
                MOVE    @R1, R3
                MOVE    R2, R1
                AND     0x01FF, R1
                RBRA    _DP_BADSZ, !Z
                CMP     0, R3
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

                ; 1. the unit goes away while it changes
                MOVE    R6, R8
                RSUB    SCSI_UNIT, 1            ; R8: the unit's SCSI words
                MOVE    0, @R8                  ; flags = 0 (RAMROM: the SCSI device)
                MOVE    R6, R8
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
                RSUB    FAT32$FILE_MAP, 1
                MOVE    M2M$RAMROM_4KWIN, R1
                MOVE    0, @R1
                CMP     0, R9
                RBRA    _DP_MAPOK, Z
                CMP     FAT32$ERR_MAPSIZE, R9
                RBRA    _DP_FRAG, Z
                MOVE    R9, R8                  ; another FAT32 error: its code
                MOVE    DISK_ERR_FAT, R9
                RBRA    _DP_RET, 1

                ; 3. the engine: sectors, base = DEV_CLUSTER - (2 << shift),
                ; shift = log2(sectors per cluster), then the mode
_DP_MAPOK       MOVE    @R0, R1                 ; R1: the device handle (FDH_DEVICE = 0)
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
                MOVE    R8, R1
                ADD     1, R1
                MOVE    R4, @R1++
                MOVE    R5, @R1
                MOVE    SCSI_FL_PRESENT, R1
                CMP     0, R6
                RBRA    _DP_FLG, Z
                OR      SCSI_FL_CDROM, R1
_DP_FLG         MOVE    R1, @R8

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

                ; 6. the Macintosh starts over and finds the disk
_DP_SEEKOK      RSUB    MAC_RESET, 1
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
                MOVE    IDE_TF_LBA0, R0         ; the LBA, 24 bits
                MOVE    @R0++, R1
                AND     0x00FF, R1
                MOVE    @R0++, R2
                AND     0x00FF, R2
                AND     0xFFFD, SR
                SHL     8, R2
                OR      R2, R1
                MOVE    ATA_LBA_LO, R2
                MOVE    R1, @R2
                MOVE    @R0, R1
                AND     0x00FF, R1
                MOVE    ATA_LBA_HI, R2
                MOVE    R1, @R2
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

                ; a sector for the CPU: zeros, the DDR in sector 0
_AS_RDSEC       MOVE    M2M$RAMROM_DATA, R0
                MOVE    256, R1
_AS_Z           MOVE    0, @R0++
                SUB     1, R1
                RBRA    _AS_Z, !Z
                MOVE    ATA_LBA_LO, R0
                MOVE    ATA_LBA_HI, R1
                CMP     0, @R0
                RBRA    _AS_NODDR, !Z
                CMP     0, @R1
                RBRA    _AS_NODDR, !Z
                MOVE    M2M$RAMROM_DATA, R2
                MOVE    0x4552, @R2++           ; "ER"
                MOVE    0x0200, @R2++           ; sbBlkSize 512
                MOVE    0x0000, @R2++           ; sbBlkCount 4096
                MOVE    0x1000, @R2++
                MOVE    0x0001, @R2++           ; sbDevType
                MOVE    0x0001, @R2             ; sbDevId (sbDrvrCount stays 0: no driver)
_AS_NODDR       ADD     1, @R0                  ; the next sector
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
                MOVE    SCSI_U1, R8
                DECRB
                RET
_SU_0           MOVE    SCSI_U0, R8
                DECRB
                RET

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
SCSI_FL_PRESENT .EQU    1
SCSI_FL_CDROM   .EQU    2
SCSI_FL_WPROT   .EQU    4
DISK_E_SIZE     .EQU    0x0E01
DISK_E_FRAG     .EQU    0x0E02
DISK_ERR_SIZE   .ASCII_W "The image is not a whole number of 512-byte sectors.\n"
DISK_ERR_FRAG   .ASCII_W "The image is too fragmented (more than 511 extents):\ncopy it to a freshly formatted card.\n"
DISK_ERR_FAT    .ASCII_W "Reading the image's cluster chain failed.\n"

; BROWSE_EXTRA (M2M-UPSTREAM cfg-strings): entries of the browser that are no
; files. None here. Input: R8 index, R9 context, R10 group, R11 slot;
; output: R8 = 0 (no more entries), R9 id; R10..R12 preserved
BROWSE_EXTRA    XOR     R8, R8
                XOR     R9, R9
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom tasks
; ----------------------------------------------------------------------------

; PREP_START: right before the core starts. M4: the images with the fixed names
; /megamac/disk.img and /megamac/cd.iso on the card of the settings file are
; mounted (DISK_PREP), so that a card with them boots without the menu; the
; "Disk:"/"CD:" lines replace them. A missing file is fine. R8 = R9 = 0: OK.
PREP_START      INCRB
                RSUB    MAC_HOLD, 1             ; the Mac waits for the mounts: one start
                RSUB    CFG_SIGWARN, 1          ; a settings file was reset
                RSUB    PRAM_LOAD, 1            ; the PRAM from the card, the clock
                MOVE    DISK_AUTO_DISK, R8
                XOR     R9, R9
                RSUB    DISK_AUTO, 1
                MOVE    DISK_AUTO_CD, R8
                MOVE    1, R9
                RSUB    DISK_AUTO, 1
                RSUB    MAC_RELEASE, 1          ; and now the Macintosh starts
                XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

; DISK_AUTO: open the file R8 (a path) on the home card and mount it as unit R9;
; silently nothing when it is not there. Registers preserved.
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
                RBRA    _DA_RET, !Z
                MOVE    DISK_FDH, R8
                MOVE    R1, R9
                RSUB    DISK_PREP, 1
                CMP     0, R8
                RBRA    _DA_RET, Z
                MOVE    R9, R8                  ; the error on the serial log
                SYSCALL(puts, 1)
_DA_RET         MOVE    R0, R8
                MOVE    R1, R9
                MOVE    R2, R10
                MOVE    R3, R11
                MOVE    R4, R12
                DECRB
                RET

DISK_AUTO_DISK  .ASCII_W "/megamac/disk.img"
DISK_AUTO_CD    .ASCII_W "/megamac/cd.iso"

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

; OSM_SEL_POST: a menu selection (R8 = group, R9 = item); the "Debug: CPU trace"
; line opens the trace page. R8 = R9 = 0: OK
OSM_SEL_POST    INCRB
                CMP     MAC_OPTM_G_TRACE, R8
                RBRA    _OSP_RET, !Z
                RSUB    TRACE_PAGE, 1
_OSP_RET        XOR     R8, R8
                XOR     R9, R9
                DECRB
                RET

OSM_SEL_PRE     XOR     R8, R8
                XOR     R9, R9
                RET

; HANDLE_CORE_IO (M2M-UPSTREAM core-io-hook): a time slice in the main loop
; and every wait loop; nothing to do yet. Must preserve all registers.
; The serial commands (the MEGA65's USB serial port, 115200 8N1; CORE/tools/tracedump.py):
;   t  dump the trace ring (TRACE_DUMP)      r  reset the Macintosh (the core)
;   a  record every bus cycle (the default)  v  record only $F9xxxxxx (the video board)
;   i  record only $50xxxxxx (the I/O slice) m  record only $00xxxxxx-$03xxxxxx (RAM)
;   V  record only $F980xxxx (the DAFB registers, no VRAM)
;   f VVVVVVVVMMMMMMMM  include filter: record only (address and mask) = (value and mask)
;   x VVVVVVVVMMMMMMMM  exclude filter: never record where it matches (mask 0 = off)
;   w AAAAAAAADDDD      freeze the trace when the newest entry is address A with data D
;   D  announce a SCSI disk of 4096 sectors without an image (M4 bench)  d  print the SCSI words
;   s  dump the packed 1-bit screen (VRAM + $1000, 480 rows x 80 bytes, stride 1024) as hex
;   S  dump the expander's 8-bit shadow screen (VRAM + $200000, 480 rows x 640 bytes)
;   P  dump the packed screen as 8-bit pixels (VRAM + $1000, 480 rows x 640 bytes)
HANDLE_CORE_IO  INCRB
                RSUB    PRAM_STEP, 1            ; the PRAM to the card a second after a write
                RSUB    ATA_STEP, 1             ; M4 bench: the zero-sector ATA server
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
                CMP     0x0057, R1              ; 'W': reset the Macintosh and spin on the watch
                RBRA    _HCIO_WSPIN, Z
                CMP     0x0074, R1              ; 't': the trace over the UART
                RBRA    _HCIO_T, Z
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
                CMP     0x0077, @R4             ; 'w' takes 12 digits
                RBRA    _HX_NW, !Z
                CMP     12, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    0, @R4                  ; the watch is set (address hi, lo, data);
                RBRA    _HCIO_RET, 1            ; 'W' starts it
_HX_NW          CMP     16, @R3
                RBRA    _HCIO_RET, !Z
                MOVE    TRF_STATE, R3           ; all 16: write words 11.. ('f') / 15.. ('x')
                MOVE    @R3, R2
                MOVE    0, @R3
                MOVE    11, R1
                CMP     0x0066, R2
                RBRA    _HX_WR, Z
                MOVE    15, R1
_HX_WR          RSUB    TRF_WRITE, 1
                RBRA    _HCIO_RET, 1
_HX_BAD         MOVE    TRF_STATE, R3
                MOVE    0, @R3
_HCIO_RET       DECRB
                RET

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
                SUB     1, R2                   ; the newest entry
                AND     0x03FF, R2
                AND     0xFFFD, SR
                SHL     2, R2                   ; 4 words per entry
                ADD     M2M$RAMROM_DATA, R2
                MOVE    0, @R1                  ; the ring
                MOVE    TRF_BUF, R3
                CMP     @R2++, @R3++            ; address hi
                RBRA    _TW_NO, !Z
                CMP     @R2++, @R3++            ; address lo
                RBRA    _TW_NO, !Z
                CMP     @R2, @R3                ; data
                RBRA    _TW_NO, !Z
                MOVE    1, @R1                  ; freeze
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
_TR_RET         RET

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
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2
                MOVE    1, @R2
                RET
_TR_UNFREEZE    MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R1
                MOVE    M2M$RAMROM_DATA, R2
                ADD     7, R2
                MOVE    0, @R2
                RET

; the status line into TRACE_LINE, R7 = wp (R0/R1 = the device registers)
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
#endif

; ----------------------------------------------------------------------------
; Variables: Need to be located in RAM
; ----------------------------------------------------------------------------

#ifdef RELEASE
                .ORG    0xA000                  ; RAM starts at 0xA000: the 4k device
                                                ; window takes 0x8000-0x8FFF (M2M-UPSTREAM
                                                ; rom-32k), the code window 0x9000-0x9FFF
#endif

; the trace page's line buffer
TRACE_LINE      .BLOCK 96

; the serial 'f'/'x' trace filter commands: the kind while digits are collected, their
; count, the four words (value hi, value lo, mask hi, mask lo)
TRF_STATE       .BLOCK 1
TRF_CNT         .BLOCK 1
TRF_BUF         .BLOCK 4
FILT_INC        .BLOCK 5                        ; set flag + the include filter words as entered
FILT_EXC        .BLOCK 5                        ; the same for the exclude filter
WATCH_ON        .BLOCK 1                        ; 'w': the trace freezes at the access in TRF_BUF
WATCH_WP        .BLOCK 1                        ; the write pointer at the last look

; M4: the mounted SCSI units (bit 0 the disk, bit 1 the CD-ROM)
DISK_UNITS      .BLOCK 1
; the bench ATA server (ATA_STEP)
ATA_LAST_EV     .BLOCK 1
ATA_LEFT        .BLOCK 1
ATA_WRITE       .BLOCK 1
ATA_LBA_LO      .BLOCK 1
ATA_LBA_HI      .BLOCK 1
DISK_FDH        .BLOCK FAT32$FDH_STRUCT_SIZE    ; the handle of an image mounted at start
PRAM_FDH        .BLOCK FAT32$FDH_STRUCT_SIZE    ; /megamac/pram.bin
PRAM_PB         .BLOCK FAT32$PB_SIZE            ; its creation
MAC_HELD        .BLOCK 1                        ; the Mac is held by MAC_HOLD: MAC_RESET does nothing
PRAM_ARMED      .BLOCK 1                        ; a write happened: save after PRAM_QUIET
PRAM_MARK       .BLOCK 1                        ; IO$CYC_MID at the last write
PRAM_COPY       .BLOCK 256                      ; the bytes as last loaded/saved

; M2M Shell variables
#include "../../M2M/rom/shell_vars.asm"

; ----------------------------------------------------------------------------
; Heap and Stack: Need to be located in RAM after the variables
; ----------------------------------------------------------------------------

; The On-Screen-Menu uses the heap for several data structures. This heap is
; located before the main system heap in memory. AGENTS.md hard rule 11:
; demand = 20 + characters of OPTM_ITEMS (361, \n = 2) + 1 + 4 x OPTM_SIZE (30)
; + 1 = 503, plus (vdrives 0 + submenus 2 + manual ROMs 3 + 1) x (OPTM_DX + 2 =
; 25) = 150: 653, rounded up to the next 32 = 672 (M5: the Monitor submenu;
; M4: 491 -> 512 with the Disk:/CD: lines).
MENU_HEAP_SIZE  .EQU 704

#ifndef RELEASE
HEAP_SIZE       .EQU 6464                       ; 7168 - 704
HEAP            .BLOCK 1
#else
; The combined total (MENU_HEAP_SIZE + HEAP_SIZE) must leave STACK_SIZE words
; between HEAP + total and VAR$STACK_START (0xFED0, m2m-rom.lis): the Shell's
; variables end around 0xA5xx, so 0xFED0 - 0x600 (stack) - 0xA600 = 0x58D0 =
; 22736 words would fit; 20480 keeps 2000 words of margin. Recheck HEAP in
; m2m-rom.lis whenever variables are added.
HEAP_SIZE       .EQU 19776                      ; 20480 - 704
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
