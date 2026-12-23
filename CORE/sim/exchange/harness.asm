; MegaMac exchange volume: the QNICE emulator harness (run.sh). Mounts the card image,
; makes /megamac/exchange the current directory, builds the volume (exchange.asm) and
; prints the layout, every metadata sector, the alternate MDB and the engine map over the
; UART; compare.py holds them against hfsgen.py's volume of the same folder.
#undef RAM_MONITOR
#define EAE_NO_WAIT
                .ORG    0x0000
#include "sysdef.asm"
                ABRA    TEST_MAIN, 1
#include "io_library.asm"
#include "string_library.asm"
#include "mem_library.asm"
#include "debug_library.asm"
#include "misc_library.asm"
#include "uart_library.asm"
#include "usb_keyboard_library.asm"
#include "vga_library.asm"
#include "math_library.asm"
#include "sd_library.asm"
#include "fat32_library.asm"
QMON$LAST_ADDR  HALT
QMON$WARMSTART  HALT
mulu            RBRA    MTH$MULU, 1             ; the monitor's syscalls the module uses
divu            RBRA    MTH$DIVU, 1

EXC_MAX         .EQU    64
EXC_MAXDIRS     .EQU    8
EXC_DIRCLS_W    .EQU    16                      ; 2 x EXC_MAXDIRS
EXC_TAB_W       .EQU    1536                    ; EXC_MAX x 24
T_NOW_LO        .EQU    0xD000                  ; the volume's date: Mac time 0xE74CD000
T_NOW_HI        .EQU    0xE74C

TEST_MAIN       AND     0x00FF, SR
                MOVE    VAR$STACK_START, SP
                MOVE    T_S_HELLO, R8
                RSUB    IO$PUTS, 1
                MOVE    _SD$DEVICEHANDLE, R8
                MOVE    1, R9
                RSUB    FAT32$MOUNT_SD, 1
                CMP     0, R9
                RBRA    T_MOUNTED, Z
                MOVE    T_S_ERR, R8
                RSUB    IO$PUTS, 1
                MOVE    R9, R8
                RSUB    IO$PUT_W_HEX, 1
                HALT
T_MOUNTED       MOVE    _SD$DEVICEHANDLE, R8
                MOVE    T_S_PATH, R9
                XOR     R10, R10
                RSUB    FAT32$CD, 1
                CMP     0, R9
                RBRA    T_CD, Z
                MOVE    T_S_ERR, R8
                RSUB    IO$PUTS, 1
                MOVE    R9, R8
                RSUB    IO$PUT_W_HEX, 1
                HALT
T_CD            MOVE    T_MAPBUF, R0            ; the firmware's case: two extents in the map already
                MOVE    2, @R0++                ; (the disk's and the floppy's): the files go behind
                MOVE    0x0100, @R0++           ; extent 0: first cluster 0x00010100, 0x00011342 clusters
                MOVE    0x0001, @R0++
                MOVE    0x1342, @R0++
                MOVE    0x0001, @R0++
                MOVE    0x1242, @R0++           ; extent 1: first 0x1242, 2000 clusters
                MOVE    0x0000, @R0++
                MOVE    0x07D0, @R0++
                MOVE    0x0000, @R0++
                MOVE    EXC_MAPN, R0
                MOVE    2, @R0
                MOVE    _SD$DEVICEHANDLE, R8
                MOVE    T_MAPBUF, R9
                MOVE    1025, R10
                MOVE    T_NOW_LO, R11
                MOVE    T_NOW_HI, R12
                RSUB    EXC_BUILD, 1
                CMP     0, R8
                RBRA    T_BUILT, Z
                MOVE    T_S_ERR, R8
                RSUB    IO$PUTS, 1
                HALT
T_BUILT         MOVE    T_S_LAYOUT, R8
                RSUB    IO$PUTS, 1
                MOVE    EXC_N, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_NFILES, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_NDIRS, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_SPC, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_TOTAL, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_ALBLST, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_CATBLKS, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_NN, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_VSECTS, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_VSECTS, R8
                ADD     1, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_DROPPED, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_NLEAF, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_DEPTH, R8
                RSUB    T_PUTV, 1
                MOVE    EXC_MAPN, R8
                RSUB    T_PUTV, 1
                MOVE    T_MAPBUF, R8
                RSUB    T_PUTV, 1
                RSUB    IO$PUT_CRLF, 1
                ; the table in the sorted order: "T i e: 24 words" and the record size
                XOR     R6, R6
T_TL            MOVE    EXC_N, R8
                CMP     @R8, R6
                RBRA    T_TE, !N
                MOVE    T_S_T, R8
                RSUB    IO$PUTS, 1
                MOVE    EXC_ORD, R8
                ADD     R6, R8
                MOVE    @R8, R8
                MOVE    R8, R7
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                MOVE    R7, R8
                RSUB    _EXC_RECSIZE, 1
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                MOVE    R7, R8
                MOVE    24, R9
                RSUB    MTH$MULU, 1
                MOVE    EXC_TAB, R0
                ADD     R10, R0
                MOVE    24, R1
T_TW            MOVE    @R0++, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                SUB     1, R1
                RBRA    T_TW, !Z
                RSUB    IO$PUT_CRLF, 1
                ADD     1, R6
                RBRA    T_TL, 1
T_TE            NOP
                ; the metadata sectors: 0 .. alblst + (1 + catblks) * spc - 1
                MOVE    EXC_CATBLKS, R8
                MOVE    @R8, R8
                ADD     1, R8
                MOVE    EXC_SPC, R9
                MOVE    @R9, R9
                RSUB    MTH$MULU, 1
                MOVE    EXC_ALBLST, R8
                ADD     @R8, R10
                MOVE    R10, R7                 ; R7: sectors to print
                XOR     R6, R6                  ; R6: the sector
T_SL            CMP     R7, R6
                RBRA    T_SE, !N
                MOVE    R6, R8
                XOR     R9, R9
                RSUB    T_PUTSEC, 1
                ADD     1, R6
                RBRA    T_SL, 1
T_SE            MOVE    EXC_VSECTS, R8          ; the alternate MDB
                MOVE    @R8++, R9
                MOVE    @R8, R10
                SUB     2, R9
                SUBC    0, R10
                MOVE    R9, R8
                MOVE    R10, R9
                RSUB    T_PUTSEC, 1
                ; the engine map
                MOVE    T_S_MAP, R8
                RSUB    IO$PUTS, 1
                MOVE    T_MAPBUF, R0
                MOVE    @R0, R1
                SHL     2, R1
                ADD     1, R1
T_ML            MOVE    @R0++, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                SUB     1, R1
                RBRA    T_ML, !Z
                RSUB    IO$PUT_CRLF, 1
                MOVE    T_S_DONE, R8
                RSUB    IO$PUTS, 1
                HALT

; T_PUTV: the word at R8, 4 hex digits and a space
T_PUTV          MOVE    @R8, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                RET

; T_PUTSEC: sector R9:R8 as "S hhhhllll " + 256 hex words
T_PUTSEC        INCRB
                MOVE    R8, R0
                MOVE    R9, R1
                MOVE    T_S_SEC, R8
                RSUB    IO$PUTS, 1
                MOVE    R1, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    R0, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                MOVE    R0, R8
                MOVE    R1, R9
                MOVE    T_SECBUF, R10
                RSUB    EXC_SECTOR, 1
                MOVE    T_SECBUF, R2
                MOVE    256, R3
T_PS_L          MOVE    @R2++, R8
                RSUB    IO$PUT_W_HEX, 1
                SUB     1, R3
                RBRA    T_PS_L, !Z
                RSUB    IO$PUT_CRLF, 1
                DECRB
                RET

T_S_HELLO       .ASCII_W "EXCHANGE HARNESS\n"
T_S_ERR         .ASCII_W "RESULT: ERROR "
T_S_PATH        .ASCII_W "/megamac/exchange"
T_S_LAYOUT      .ASCII_W "LAYOUT "
T_S_SEC         .ASCII_W "S "
T_S_T           .ASCII_W "T "
T_S_MAP         .ASCII_W "MAP "
T_S_DONE        .ASCII_W "RESULT: DONE\n"

#include "exchange.asm"

                .ORG    0xB000
T_MAPBUF        .BLOCK  1025
T_SECBUF        .BLOCK  256
#include "exchange_vars.asm"
#include "variables.asm"
