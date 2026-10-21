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

; OSM_SEL_POST / OSM_SEL_PRE: a menu selection; R8 = R9 = 0: OK
OSM_SEL_POST    XOR     R8, R8
                XOR     R9, R9
                RET

OSM_SEL_PRE     XOR     R8, R8
                XOR     R9, R9
                RET

; HANDLE_CORE_IO (M2M-UPSTREAM core-io-hook): a time slice in the main loop
; and every wait loop; nothing to do yet. Must preserve all registers.
HANDLE_CORE_IO  RET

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

; M2M Shell variables
#include "../../M2M/rom/shell_vars.asm"

; ----------------------------------------------------------------------------
; Heap and Stack: Need to be located in RAM after the variables
; ----------------------------------------------------------------------------

; The On-Screen-Menu uses the heap for several data structures. This heap is
; located before the main system heap in memory. AGENTS.md hard rule 11:
; demand = 20 + characters of OPTM_ITEMS (207, \n = 2) + 1 + 4 x OPTM_SIZE (17)
; + 1 = 297, plus (vdrives 0 + submenus 1 + manual ROMs 1 + 1) x (OPTM_DX + 2 =
; 25) = 75: 372, rounded up to the next 32 = 384.
MENU_HEAP_SIZE  .EQU 384

#ifndef RELEASE
HEAP_SIZE       .EQU 6784                       ; 7168 - 384
HEAP            .BLOCK 1
#else
; The combined total (MENU_HEAP_SIZE + HEAP_SIZE) must leave STACK_SIZE words
; between HEAP + total and VAR$STACK_START (0xFED0, m2m-rom.lis): the Shell's
; variables end around 0xA5xx, so 0xFED0 - 0x600 (stack) - 0xA600 = 0x58D0 =
; 22736 words would fit; 20480 keeps 2000 words of margin. Recheck HEAP in
; m2m-rom.lis whenever variables are added.
HEAP_SIZE       .EQU 20096                      ; 20480 - 384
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
