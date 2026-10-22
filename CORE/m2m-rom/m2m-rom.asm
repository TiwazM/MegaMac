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

; PREP_LOAD_IMAGE: the Macintosh ROM: no parsing, image type 0
; (M1: any file is accepted; the loader writes the first 1 MB)
PREP_LOAD_IMAGE XOR     R8, R8
                XOR     R9, R9
                RET

; BROWSE_EXTRA (M2M-UPSTREAM cfg-strings): entries of the browser that are no
; files. None here. Input: R8 index, R9 context, R10 group, R11 slot;
; output: R8 = 0 (no more entries), R9 id; R10..R12 preserved
BROWSE_EXTRA    XOR     R8, R8
                XOR     R9, R9
                RET

; ----------------------------------------------------------------------------
; Core specific callback functions: Custom tasks
; ----------------------------------------------------------------------------

; PREP_START: right before the core starts; R8 = R9 = 0: OK
PREP_START      XOR     R8, R8
                XOR     R9, R9
                RET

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
;   s  dump the packed 1-bit screen (VRAM + $1000, 480 rows x 80 bytes, stride 1024) as hex
;   S  dump the expander's 8-bit shadow screen (VRAM + $200000, 480 rows x 640 bytes)
;   P  dump the packed screen as 8-bit pixels (VRAM + $1000, 480 rows x 640 bytes)
HANDLE_CORE_IO  INCRB
                MOVE    IO$UART_SRA, R0
                MOVE    @R0, R1
                AND     0x0001, R1              ; a byte from the serial port?
                RBRA    _HCIO_RET, Z
                MOVE    IO$UART_RHRA, R0
                MOVE    @R0, R1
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
_HCIO_FILT      MOVE    M2M$RAMROM_DEV, R0      ; the device registers as they were
                MOVE    @R0, R3
                MOVE    M2M$RAMROM_4KWIN, R4
                MOVE    @R4, R5
                MOVE    MAC_DEV_TRACE, @R0
                MOVE    1, @R4
                MOVE    M2M$RAMROM_DATA, R6
                ADD     11, R6
                MOVE    R1, @R6                 ; word 11: the value
                ADD     1, R6
                MOVE    R2, @R6                 ; word 12: the mask
                MOVE    R3, @R0
                MOVE    R5, @R4
_HCIO_RET       DECRB
                RET

; CFG_SIGCHECK / CFG_SIGSET (M2M-UPSTREAM cfg-strings): the signature of the
; settings file. M1 keeps no signature: every file is taken as made for this
; menu (C = 1), nothing is written.
CFG_SIGCHECK    OR      0x0004, SR              ; C = 1: signature matches
                RET
CFG_SIGSET      RET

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

; M2M Shell variables
#include "../../M2M/rom/shell_vars.asm"

; ----------------------------------------------------------------------------
; Heap and Stack: Need to be located in RAM after the variables
; ----------------------------------------------------------------------------

; The On-Screen-Menu uses the heap for several data structures. This heap is
; located before the main system heap in memory. AGENTS.md hard rule 11:
; demand = 20 + characters of OPTM_ITEMS (226, \n = 2) + 1 + 4 x OPTM_SIZE (18)
; + 1 = 320, plus (vdrives 0 + submenus 1 + manual ROMs 1 + 1) x (OPTM_DX + 2 =
; 25) = 75: 395, rounded up to the next 32 = 416.
MENU_HEAP_SIZE  .EQU 416

#ifndef RELEASE
HEAP_SIZE       .EQU 6752                       ; 7168 - 416
HEAP            .BLOCK 1
#else
; The combined total (MENU_HEAP_SIZE + HEAP_SIZE) must leave STACK_SIZE words
; between HEAP + total and VAR$STACK_START (0xFED0, m2m-rom.lis): the Shell's
; variables end around 0xA5xx, so 0xFED0 - 0x600 (stack) - 0xA600 = 0x58D0 =
; 22736 words would fit; 20480 keeps 2000 words of margin. Recheck HEAP in
; m2m-rom.lis whenever variables are added.
HEAP_SIZE       .EQU 20064                      ; 20480 - 416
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
