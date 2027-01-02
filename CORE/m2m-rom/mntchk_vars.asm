; mntchk.asm's variables (2027-01-02): the card's file system checked at a mount
MCK_MSG         .BLOCK 1                        ; the message of MCK_CHECK's last error: DISK_ERR_FAT or MCK_BUF
MCK_WARN        .BLOCK 1                        ; PREP_START: a start-up mount's error message for the screen (0 none)
MCK_WNAME       .BLOCK 1                        ; ... and the image's path
MCK_CACHE       .BLOCK 2                        ; _F32_FATNEXT's FAT sector cache
MCK_VAL                                         ; per unit (0 Disk, 1 CD, 2 Floppy): 1 = a single-extent image is
MCK_V0          .BLOCK 1                        ; mounted and MCK_RANGE holds its clusters (DISK_EJECT, FLOP_EJECT,
MCK_V1          .BLOCK 1                        ; FLOP_AWAY clear it)
MCK_V2          .BLOCK 1
MCK_RANGE       .BLOCK 12                       ; per unit: first cluster lo/hi, last cluster lo/hi
MCK_BUF         .BLOCK 192                      ; the message built for the screen
