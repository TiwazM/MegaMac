; MegaMac mount check (mntchk.asm): the QNICE emulator harness (run.sh). Mounts the
; card image gen.py made, opens each file of the table below and runs MCK_CHECK on it
; as the firmware's DISK_PREP / FLOP_PREP do (a map buffer, the unit), and prints the
; verdict over the UART: "T <name> u=<unit> r9=<code> n=<extents> msg=<text>|"; the
; text is the message MCK_CHECK built (MCK_BUF) or "fat" (DISK_ERR_FAT, a FAT32 error
; of the library's). "E 1" / "E 2" = the CD's / the floppy's eject (MCK_V1 / MCK_V2
; cleared, as DISK_EJECT / FLOP_EJECT do). compare.py holds the lines against the
; expectations.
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

DISK_ERR_FAT    .ASCII_W "Reading the image's cluster chain\nfailed.\n"

#include "mntchk.asm"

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
T_MOUNTED       MOVE    T_TAB, R6               ; R6: the table
T_LOOP          MOVE    @R6++, R5               ; R5: the name
                MOVE    @R6++, R7               ; R7: the unit, or an action
                CMP     0xFFFF, R7
                RBRA    T_END, Z
                CMP     0x0101, R7
                RBRA    T_E1, Z
                CMP     0x0102, R7
                RBRA    T_E2, Z

                MOVE    _SD$DEVICEHANDLE, R8
                MOVE    T_FDH, R9
                MOVE    R5, R10
                XOR     R11, R11
                RSUB    FAT32$FILE_OPEN, 1
                CMP     0, R10
                RBRA    T_OPEN, Z
                MOVE    T_S_OPENERR, R8
                RSUB    IO$PUTS, 1
                MOVE    R5, R8
                RSUB    IO$PUTS, 1
                MOVE    0x0020, R8
                RSUB    IO$PUTCHAR, 1
                MOVE    R10, R8
                RSUB    IO$PUT_W_HEX, 1
                RSUB    IO$PUT_CRLF, 1
                RBRA    T_LOOP, 1

T_OPEN          MOVE    T_FDH, R8
                MOVE    T_MAPBUF, R9
                MOVE    1025, R10
                MOVE    R7, R11
                RSUB    MCK_CHECK, 1
                MOVE    R9, R2                  ; R2: the code
                MOVE    R10, R3                 ; R3: the extents
                MOVE    T_S_T, R8
                RSUB    IO$PUTS, 1
                MOVE    R5, R8
                RSUB    IO$PUTS, 1
                MOVE    T_S_U, R8
                RSUB    IO$PUTS, 1
                MOVE    R7, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    T_S_R9, R8
                RSUB    IO$PUTS, 1
                MOVE    R2, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    T_S_N, R8
                RSUB    IO$PUTS, 1
                MOVE    R3, R8
                RSUB    IO$PUT_W_HEX, 1
                MOVE    T_S_MSG, R8
                RSUB    IO$PUTS, 1
                MOVE    MCK_MSG, R8
                MOVE    @R8, R8
                CMP     MCK_BUF, R8
                RBRA    T_MSGB, Z
                MOVE    T_S_FAT, R8
T_MSGB          RSUB    IO$PUTS, 1
                MOVE    T_S_BAR, R8
                RSUB    IO$PUTS, 1
                RSUB    IO$PUT_CRLF, 1
                RBRA    T_LOOP, 1

T_E1            MOVE    MCK_V1, R1
                MOVE    0, @R1
                MOVE    T_S_E1, R8
                RSUB    IO$PUTS, 1
                RBRA    T_LOOP, 1
T_E2            MOVE    MCK_V2, R1
                MOVE    0, @R1
                MOVE    T_S_E2, R8
                RSUB    IO$PUTS, 1
                RBRA    T_LOOP, 1

T_END           MOVE    T_S_DONE, R8
                RSUB    IO$PUTS, 1
                HALT

; the tests: name, unit (0 Disk, 1 CD, 2 Floppy); 0x0101 / 0x0102 = eject CD / floppy
T_TAB           .DW     N_GOOD, 0
                .DW     N_FRAG, 1
                .DW     N_LONG, 1
                .DW     N_FREE, 1
                .DW     N_BADC, 1
                .DW     N_SHORT, 1
                .DW     N_CROSS, 1
                .DW     N_CROSS, 2
                .DW     N_GOOD2, 1
                .DW     N_CROSS2, 2
                .DW     0, 0x0101
                .DW     N_CROSS2, 2
                .DW     N_GOOD, 0
                .DW     N_EMPTY, 1
                .DW     N_ONE, 1
                .DW     N_CROSS, 1
                .DW     N_GOOD2, 0
                .DW     0, 0x0102
                .DW     N_GOOD2, 0
                .DW     0, 0xFFFF

N_GOOD          .ASCII_W "GOOD.IMG"
N_FRAG          .ASCII_W "FRAG.IMG"
N_LONG          .ASCII_W "LONG.IMG"
N_FREE          .ASCII_W "FREE.IMG"
N_BADC          .ASCII_W "BADC.IMG"
N_SHORT         .ASCII_W "SHORT.IMG"
N_CROSS         .ASCII_W "CROSS.IMG"
N_GOOD2         .ASCII_W "GOOD2.IMG"
N_CROSS2        .ASCII_W "CROSS2.IMG"
N_EMPTY         .ASCII_W "EMPTY.IMG"
N_ONE           .ASCII_W "ONE.IMG"

T_S_HELLO       .ASCII_W "mntchk harness\n"
T_S_ERR         .ASCII_W "ERR "
T_S_OPENERR     .ASCII_W "OPENERR "
T_S_T           .ASCII_W "T "
T_S_U           .ASCII_W " u="
T_S_R9          .ASCII_W " r9="
T_S_N           .ASCII_W " n="
T_S_MSG         .ASCII_W " msg="
T_S_FAT         .ASCII_W "fat"
T_S_BAR         .ASCII_W "|"
T_S_E1          .ASCII_W "E 1\n"
T_S_E2          .ASCII_W "E 2\n"
T_S_DONE        .ASCII_W "DONE\n"

                .ORG    0xB000
T_FDH           .BLOCK FAT32$FDH_STRUCT_SIZE
T_MAPBUF        .BLOCK 1025
#include "mntchk_vars.asm"
#include "variables.asm"
