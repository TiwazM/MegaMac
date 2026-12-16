/*
 * MegaMac: the Floppy driver extension (2026-11-08) - a disk driver for the firmware's
 * "Floppy:" image on SCSI ID 1, installed at boot, so that an image mounted from the help
 * menu appears on the desktop like an inserted floppy, is ejected like one and written
 * like one.
 *
 * Why a driver of our own: the disk's Apple HD driver installs the partitions it finds at
 * boot and never looks at a target again - a medium that arrives later (the floppy image
 * the firmware mounts: mac_scsi raises "medium changed", exactly as for the CD) goes
 * unnoticed, the trace of 2026-11-08 shows it polling the CD (ID 3, the Apple CD-ROM
 * driver does that) and never ID 1. The Apple CD-ROM driver is read-only. So this one:
 *
 *  - a DRVR ".MegaMacFloppy" (built in the system heap at INIT time, its five entry
 *    points JMPs into this resident code resource), unit 33 = SCSI ID 1's slot (the ROM's
 *    SCSI driver numbering, 32 + ID), a free unit otherwise;
 *  - its Open adds one drive to the drive queue (the first free number), flagged "no
 *    disk", and asks for accRun time (dNeedTime, 60 ticks);
 *  - accRun polls the target: TEST UNIT READY; a medium that was not there before (or a
 *    UNIT ATTENTION "medium changed") is sized with READ CAPACITY (the image = the blocks
 *    behind the firmware's 128 virtual blocks, mac_scsi.vhd), checked for write
 *    protection (MODE SENSE header), given to the drive and announced with a disk-inserted
 *    event: the system mounts the volume, the Finder shows it. A medium that vanished
 *    takes the drive's volume with it (UnmountVol);
 *  - Prime reads and writes the image through the old SCSI Manager API (SCSIGet / Select /
 *    Cmd / Read / Write / Complete, READ 10 / WRITE 10), which the Quadra's SCSI Manager
 *    4.3 provides;
 *  - Control: Eject = START STOP UNIT with LoEj (mac_scsi's ejected state: the medium is
 *    gone until the firmware mounts the next image), the drive icon and location string
 *    (csCode 21/22), the drive info (23: removable, external), verify (5); Status 8 = the
 *    drive status record.
 *
 * Firmware side (m2m-rom.asm FLOP_BASE / FLOP_PREP): the target exists from the disk's
 * mount on with no medium (0 sectors), a mount sets 128 + the image's sectors, the virtual
 * blocks read as zeros (no driver descriptor: the ROM's scan at boot skips the target,
 * so the disk's HD driver never claims it).
 *
 * Built like the QDAccel INIT (CORE/qdaccel/qdinit.c): a flat code resource, no BSS (every
 * global is initialised), `RETRO68_RELOCATE()` at _start, the resource detached and locked.
 * Gestalt 'MMfd' answers the address of the state block (counters, the last error and
 * sense, what the installation did) for ramdump.py and a monitor.
 */
#include <Multiverse.h>
#include <Retro68Runtime.h>
#include "../qdaccel/blit.h"

#define MARK(tag, val) do { unsigned long _v = (unsigned long)(val); \
    BLT_REG(BLT_SRC_HI) = (unsigned short)(tag); BLT_REG(BLT_SRC_LO) = (unsigned short)(_v >> 16); \
    BLT_REG(BLT_BG_HI) = (unsigned short)(_v & 0xFFFF); } while (0)

#define FLP_MAGIC    0x4D4D6664UL   /* 'MMfd' */
#define FLP_ID       1              /* the floppy's SCSI ID (mac_scsi.vhd G_ID_FLP) */
#define FLP_VBLOCKS  128UL          /* the firmware's virtual blocks in front of the image */
#define FLP_UNIT     (32 + FLP_ID)  /* the ROM's unit for a SCSI driver of that ID */
#define SCSI_WAIT    300L           /* ticks SCSIComplete waits for the status (5 s) */
#define POLL_TICKS   60             /* accRun every second */

typedef struct Ctx {
    unsigned long magic;
    long          version;
    unsigned long starts, exitWhy;          /* _start entries; where the last one ended (X_*) */
    long          refNum, unit, drive;      /* the driver and the drive */
    long          hasDisk, wprot, sects;    /* the medium: present, write protected, the image's blocks */
    unsigned long polls, mounts, departs, ejects, reads, writes, errs;
    long          lastErr, lastStatus, lastSense, lastOp;   /* the last SCSI round: the Manager's error,
                                                               the status byte, key << 8 | ASC, the opcode */
    long          lastPrime[4];             /* the last Prime: position, count, write, result */
    unsigned long marks[8];
    long          stale;                    /* Prime met a changed medium: the old volume has to go at the next poll */
    unsigned long romMounts;                /* media the ROM's own disk driver had mounted at boot (left to it, 2026-12-17) */
} Ctx;

enum { X_BUTTON = 1, X_NOT32, X_UNIT, X_INSTALL, X_OPEN, X_INSTALLED };

/* initialised data, not bss: the block lives inside the code resource (system heap, locked) */
Ctx flp = { FLP_MAGIC, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, {0}, {0}, 0, 0 };

/* the drive queue element with its four flag bytes in front: byte 0 bit 7 = locked, byte 1 =
   0 no disk / 2 disk in place; qType 1 = dQDrvSz2 holds the high word of the size */
struct DQ { unsigned long flags; DrvQEl q; };
struct DQ dq = { 0, { NULL, 1, 0, 0, 0, 0, 0 } };

/* the drive's icon (csCode 21/22): a 32x32 ICN# with its mask, then the location string */
static const unsigned long iconRec[64] = {
    0x00000000UL, 0x00000000UL, 0x1FFFFFF0UL, 0x103FFE08UL,
    0x10200208UL, 0x10207A08UL, 0x10207A08UL, 0x10207A08UL,
    0x10207A08UL, 0x10207A08UL, 0x10207A08UL, 0x10200208UL,
    0x103FFE08UL, 0x10000008UL, 0x10000008UL, 0x10000008UL,
    0x10000008UL, 0x11FFFF88UL, 0x11000088UL, 0x11000088UL,
    0x117FFE88UL, 0x11000088UL, 0x11000088UL, 0x117FFE88UL,
    0x11000088UL, 0x11000088UL, 0x117F8088UL, 0x11000088UL,
    0x11FFFF88UL, 0x1FFFFFF8UL, 0x00000000UL, 0x00000000UL,
    0x00000000UL, 0x00000000UL, 0x1FFFFFF0UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x1FFFFFF8UL,
    0x1FFFFFF8UL, 0x1FFFFFF8UL, 0x00000000UL, 0x00000000UL
};
static const unsigned char iconWhere[] = "\pMegaMac Floppy (SD card image)";

/* ------------------------------------------------------- the old SCSI Manager (_SCSIDispatch) */
typedef struct TIB { short op; long p1, p2; } __attribute__((packed)) TIB;
enum { scInc = 1, scStop = 7 };

static short SCSIGet(void)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.w #1,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSISelect(short id)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.w %1,-(%%sp)\n\tmove.w #2,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "d"(id) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSICmd(const void *cdb, short len)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.w %2,-(%%sp)\n\tmove.w #3,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(cdb), "d"(len) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSIComplete(short *stat, short *msg, long wait)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.l %2,-(%%sp)\n\tmove.l %3,-(%%sp)\n\tmove.w #4,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(stat), "a"(msg), "d"(wait) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSIRead(const TIB *tib)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.w #5,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(tib) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}
static short SCSIWrite(const TIB *tib)
{
    short r;
    __asm__ volatile("clr.w -(%%sp)\n\tmove.l %1,-(%%sp)\n\tmove.w #6,-(%%sp)\n\t.word 0xA815\n\tmove.w (%%sp)+,%0"
                     : "=d"(r) : "a"(tib) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}

/* one command to the floppy target: the CDB, a data phase of len bytes in or out (0: none);
   returns the Manager's error (0 = the bus round went through) and the status byte in
   flp.lastStatus. The TIB lives on the stack (no BSS). */
static short Cmd(const unsigned char *cdb, short cdblen, void *buf, long len, int out)
{
    TIB tib[2];
    short err, err2, stat = -1, msg = 0;
    flp.lastOp = cdb[0];
    err = SCSIGet();
    if (err != 0) { flp.lastErr = err; flp.lastStatus = -1; return err; }
    err = SCSISelect(FLP_ID);
    if (err != 0) { flp.lastErr = err; flp.lastStatus = -1; return err; }
    err = SCSICmd(cdb, cdblen);
    if (err == 0 && len > 0) {
        tib[0].op = scInc; tib[0].p1 = (long)buf; tib[0].p2 = len;
        tib[1].op = scStop; tib[1].p1 = 0; tib[1].p2 = 0;
        err = out ? SCSIWrite(tib) : SCSIRead(tib);
        if (err == 5 /* scPhaseErr */ || err == 2 /* scCommErr */) err = 0;   /* the target skipped the data phase: CHECK CONDITION follows */
    }
    err2 = SCSIComplete(&stat, &msg, SCSI_WAIT);
    flp.lastStatus = stat;
    if (err == 0) err = err2;
    flp.lastErr = err;
    return err;
}

/* REQUEST SENSE after a CHECK CONDITION: key << 8 | ASC, -1 when it failed */
static long Sense(void)
{
    unsigned char cdb[6] = { 0x03, 0, 0, 0, 18, 0 };
    unsigned char sense[18];
    int i;
    for (i = 0; i < 18; i++) sense[i] = 0;
    if (Cmd(cdb, 6, sense, 18, 0) != 0 || flp.lastStatus != 0) { flp.lastSense = -1; return -1; }
    flp.lastSense = ((long)(sense[2] & 0x0F) << 8) | sense[12];
    return flp.lastSense;
}

static short PostDiskEvent(long drive);

/* ------------------------------------------------------------------------- the medium */
static void Depart(void)
{
    VCB *v;
    flp.hasDisk = 0;
    flp.sects = 0;
    dq.flags = 0;                       /* no disk, not locked */
    dq.q.dQDrvSz = 0;
    dq.q.dQDrvSz2 = 0;
    flp.departs++;
    /* a volume still mounted from this drive goes with the medium (fBsyErr with files
       open: the File Manager then reports the disk offline on its next access) */
    for (v = (VCB *)LMGetVCBQHdr().qHead; v != NULL; v = (VCB *)v->qLink)
        if (v->vcbDrvNum == (short)flp.drive) { UnmountVol(NULL, v->vcbVRefNum); break; }
}

static void Arrive(void)
{
    unsigned char cdb[10] = { 0x25, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    unsigned char cap[8], mode[4];
    unsigned long last, sects;
    int i;
    for (i = 0; i < 8; i++) cap[i] = 0;
    if (Cmd(cdb, 10, cap, 8, 0) != 0 || flp.lastStatus != 0) return;
    last  = ((unsigned long)cap[0] << 24) | ((unsigned long)cap[1] << 16) | ((unsigned long)cap[2] << 8) | cap[3];
    sects = last + 1;
    if (sects <= FLP_VBLOCKS) return;                 /* the virtual blocks only: no volume */
    sects -= FLP_VBLOCKS;
    /* an image mounted at power-up carries a partition map with the disk's own driver
       (the firmware's virtual blocks, 2026-12-17), so that the ROM can boot it; the ROM's
       scan then loads that driver for ID 1 and it posts the image as a plain disk - a
       drive of exactly the image's size under another driver: it is theirs, not ours */
    {
        DrvQEl *e;
        for (e = (DrvQEl *)LMGetDrvQHdr().qHead; e != NULL; e = (DrvQEl *)e->qLink) {
            unsigned long sz = ((unsigned long)(unsigned short)e->dQDrvSz2 << 16) | (unsigned short)e->dQDrvSz;
            if (e != &dq.q && e->qType == 1 && sz == sects) {
                flp.sects = (long)sects;
                flp.hasDisk = 1;                 /* known, but not ours: no event, no drive size */
                flp.romMounts++;
                return;
            }
        }
    }
    /* write protection: the MODE SENSE header's device-specific byte, bit 7 */
    cdb[0] = 0x1A; cdb[1] = 0x08; cdb[2] = 0x3F; cdb[4] = 4;
    for (i = 0; i < 4; i++) mode[i] = 0;
    flp.wprot = (Cmd(cdb, 6, mode, 4, 0) == 0 && flp.lastStatus == 0 && (mode[2] & 0x80)) ? 1 : 0;
    flp.sects = (long)sects;
    flp.hasDisk = 1;
    dq.q.dQDrvSz  = (unsigned short)(sects & 0xFFFF);
    dq.q.dQDrvSz2 = (unsigned short)(sects >> 16);
    dq.flags = (flp.wprot ? 0x80000000UL : 0) | 0x00020000UL;   /* disk in place */
    flp.mounts++;
    PostDiskEvent(flp.drive);                    /* the system mounts it, the Finder shows it */
}

/* accRun: is a medium there? Three rounds at most (a UNIT ATTENTION is answered by the
   next command, a REQUEST SENSE clears it). */
static void Poll(void)
{
    unsigned char tur[6] = { 0, 0, 0, 0, 0, 0 };
    int round;
    flp.polls++;
    if (flp.stale) { flp.stale = 0; Depart(); }       /* Prime saw the swap first: the old volume goes */
    for (round = 0; round < 3; round++) {
        if (Cmd(tur, 6, NULL, 0, 0) != 0) {           /* no target (selection timeout): no medium */
            if (flp.hasDisk) Depart();
            return;
        }
        if (flp.lastStatus == 0) {                    /* ready: a medium */
            if (!flp.hasDisk) Arrive();
            return;
        }
        if (flp.lastStatus != 2) return;              /* busy or odd: next second */
        switch (Sense() >> 8) {
            case 6:                                   /* UNIT ATTENTION: the medium changed */
                if (flp.hasDisk) Depart();
                continue;                             /* and ask again: is there a new one? */
            case 2:                                   /* NOT READY: no medium */
                if (flp.hasDisk) Depart();
                return;
            default:
                return;
        }
    }
}

/* the Finder's Eject: the medium leaves (mac_scsi's ejected state, until the firmware mounts
   the next image) */
static short EjectMedium(void)
{
    unsigned char cdb[6] = { 0x1B, 0, 0, 0, 0x02, 0 };   /* START STOP UNIT: LoEj, Stop */
    Cmd(cdb, 6, NULL, 0, 0);
    flp.hasDisk = 0;
    flp.sects = 0;
    dq.flags = 0;
    dq.q.dQDrvSz = 0;
    dq.q.dQDrvSz2 = 0;
    flp.ejects++;
    return noErr;
}

/* ------------------------------------------------------------------ the driver routines */
short FlpOpen(IOParam *pb, DCtlPtr dce);
short FlpPrime(IOParam *pb, DCtlPtr dce);
short FlpCtl(CntrlParam *pb, DCtlPtr dce);
short FlpStat(CntrlParam *pb, DCtlPtr dce);
short FlpClose(IOParam *pb, DCtlPtr dce);

/* _PostEvent ($A02F): A0 = the event number, D0 = the message (no glue in Multiverse) */
static short PostDiskEvent(long drive)
{
    short r;
    __asm__ volatile("move.l #7,%%a0\n\tmove.l %1,%%d0\n\t.word 0xA02F\n\tmove.w %%d0,%0"
                     : "=d"(r) : "g"(drive) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}

static void AddDrive(DrvQEl *q, long d0)
{
    __asm__ volatile("move.l %0,%%a0\n\tmove.l %1,%%d0\n\t.word 0xA04E"
                     : : "g"(q), "g"(d0) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
}

short FlpOpen(IOParam *pb, DCtlPtr dce)
{
    DrvQEl *e;
    short drive = 4;
    (void)pb;
    if (flp.drive != 0) return noErr;                 /* open already */
    for (e = (DrvQEl *)LMGetDrvQHdr().qHead; e != NULL; e = (DrvQEl *)e->qLink)
        if (e->dQDrive > drive) drive = e->dQDrive;
    drive++;
    dq.flags = 0;
    dq.q.qLink = NULL;
    dq.q.qType = 1;
    dq.q.dQDrive = drive;
    dq.q.dQRefNum = dce->dCtlRefNum;
    dq.q.dQFSID = 0;
    dq.q.dQDrvSz = 0;
    dq.q.dQDrvSz2 = 0;
    AddDrive(&dq.q, ((long)drive << 16) | (unsigned short)dce->dCtlRefNum);
    flp.drive = drive;
    dce->dCtlFlags |= 0x2000;                         /* dNeedTime: accRun calls */
    dce->dCtlDelay = POLL_TICKS;
    Poll();                                           /* an image mounted before the boot */
    return noErr;
}

short FlpClose(IOParam *pb, DCtlPtr dce)
{
    (void)pb; (void)dce;
    return -24;                                       /* the drive stays */
}

short FlpPrime(IOParam *pb, DCtlPtr dce)
{
    unsigned char cdb[10];
    unsigned long pos = (unsigned long)dce->dCtlPosition, lba, n;
    long cnt = pb->ioReqCount;
    int out = (pb->ioTrap & 0xFF) == aWrCmd;
    short err;
    pb->ioActCount = 0;
    flp.lastPrime[0] = (long)pos; flp.lastPrime[1] = cnt; flp.lastPrime[2] = out;
    if (!flp.hasDisk) { flp.lastPrime[3] = offLinErr; return offLinErr; }
    if (((pos | (unsigned long)cnt) & 511) != 0 || cnt <= 0) { flp.lastPrime[3] = paramErr; return paramErr; }
    lba = pos >> 9;
    n = (unsigned long)cnt >> 9;
    if (lba + n > (unsigned long)flp.sects || n > 0xFFFF) { flp.lastPrime[3] = paramErr; return paramErr; }
    if (out && flp.wprot) { flp.lastPrime[3] = wPrErr; return wPrErr; }
    lba += FLP_VBLOCKS;
    cdb[0] = out ? 0x2A : 0x28; cdb[1] = 0;
    cdb[2] = (unsigned char)(lba >> 24); cdb[3] = (unsigned char)(lba >> 16);
    cdb[4] = (unsigned char)(lba >> 8);  cdb[5] = (unsigned char)lba;
    cdb[6] = 0; cdb[7] = (unsigned char)(n >> 8); cdb[8] = (unsigned char)n; cdb[9] = 0;
    err = Cmd(cdb, 10, pb->ioBuffer, cnt, out);
    if (err != 0 || flp.lastStatus != 0) {
        flp.errs++;
        if (flp.lastStatus == 2) {
            long key = Sense() >> 8;
            if (key == 7) { flp.lastPrime[3] = wPrErr; return wPrErr; }
            /* the image was swapped (or taken away) under a mounted volume and this access met
               the UNIT ATTENTION before the poll did - which is now consumed: the poll would find
               the target ready and leave the OLD volume on the NEW image. No access goes through
               until the poll has unmounted it (not here: this is a File Manager call). */
            if (key == 6 || key == 2) {
                flp.hasDisk = 0; flp.stale = 1;
                flp.lastPrime[3] = offLinErr; return offLinErr;
            }
        }
        flp.lastPrime[3] = ioErr;
        return ioErr;
    }
    if (out) flp.writes++; else flp.reads++;
    pb->ioActCount = cnt;
    dce->dCtlPosition += cnt;
    flp.lastPrime[3] = noErr;
    return noErr;
}

short FlpCtl(CntrlParam *pb, DCtlPtr dce)
{
    (void)dce;
    switch (pb->csCode) {
        case 1:  return noErr;                        /* killCode (answered by the entry stub) */
        case 5:  return noErr;                        /* verify */
        case 6:  return controlErr;                   /* format: the firmware's job */
        case 7:  return EjectMedium();
        case 21: case 22:                             /* the drive's / the medium's icon and where it is */
            *(const unsigned long **)&pb->csParam[0] = iconRec;
            return noErr;
        case 23:                                      /* drive info: type 1, removable, external */
            *(long *)&pb->csParam[0] = 0x00000401L;
            return noErr;
        case 65: Poll(); return noErr;                /* accRun */
        default: return controlErr;
    }
}

short FlpStat(CntrlParam *pb, DCtlPtr dce)
{
    DrvSts *s = (DrvSts *)&pb->csParam[0];
    (void)dce;
    if (pb->csCode != 8) return statusErr;
    s->track = 0;
    s->writeProt = flp.wprot ? (SignedByte)0x80 : 0;
    s->diskInPlace = flp.hasDisk ? 2 : 0;
    s->installed = 1;
    s->sides = -1;
    s->qLink = dq.q.qLink;
    s->qType = dq.q.qType;
    s->dQDrive = dq.q.dQDrive;
    s->dQRefNum = dq.q.dQRefNum;
    s->dQFSID = dq.q.dQFSID;
    s->twoSideFmt = -1;
    s->needsFlush = 0;
    s->diskErrs = (short)flp.errs;
    return noErr;
}

/* the entry stubs the DRVR header jumps to: A0 = the parameter block, A1 = the DCE, the
   result in D0. Open and Close return with RTS; Prime, Control and Status return with RTS
   for an immediate call (noQueueBit in ioTrap) and through IODone (JIODone, $8FC) for a
   queued one; killCode (Control csCode 1) and accRun (65) always return with RTS. The C routines get the
   two pointers as arguments and may clobber D0-D1/A0-A1 only. */
__asm__(
    "    .text\n"
    "    .globl DrvOpen\n"
    "DrvOpen:\n"
    "    movem.l %d2-%d7/%a2-%a6,-(%sp)\n"
    "    move.l %a1,-(%sp)\n"
    "    move.l %a0,-(%sp)\n"
    "    jsr FlpOpen\n"
    "    addq.l #8,%sp\n"
    "    ext.l %d0\n"
    "    movem.l (%sp)+,%d2-%d7/%a2-%a6\n"
    "    rts\n"
    "    .globl DrvClose\n"
    "DrvClose:\n"
    "    movem.l %d2-%d7/%a2-%a6,-(%sp)\n"
    "    move.l %a1,-(%sp)\n"
    "    move.l %a0,-(%sp)\n"
    "    jsr FlpClose\n"
    "    addq.l #8,%sp\n"
    "    ext.l %d0\n"
    "    movem.l (%sp)+,%d2-%d7/%a2-%a6\n"
    "    rts\n"
    "    .globl DrvPrime\n"
    "DrvPrime:\n"
    "    movem.l %d2-%d7/%a2-%a6,-(%sp)\n"
    "    movea.l %a0,%a2\n"
    "    movea.l %a1,%a3\n"
    "    move.l %a1,-(%sp)\n"
    "    move.l %a0,-(%sp)\n"
    "    jsr FlpPrime\n"
    "    bra.s DrvDone\n"
    "    .globl DrvCtl\n"
    "DrvCtl:\n"
    "    cmpi.w #1,26(%a0)\n"              /* killCode: no IODone */
    "    bne.s 0f\n"
    "    moveq #0,%d0\n"
    "    rts\n"
    "0:  movem.l %d2-%d7/%a2-%a6,-(%sp)\n"
    "    movea.l %a0,%a2\n"
    "    movea.l %a1,%a3\n"
    "    move.l %a1,-(%sp)\n"
    "    move.l %a0,-(%sp)\n"
    "    jsr FlpCtl\n"
    "    cmpi.w #65,26(%a2)\n"             /* accRun (SystemTask's own call): RTS, never IODone */
    "    bne.s DrvDone\n"
    "    addq.l #8,%sp\n"
    "    ext.l %d0\n"
    "    movea.l %a2,%a0\n"
    "    movea.l %a3,%a1\n"
    "    movem.l (%sp)+,%d2-%d7/%a2-%a6\n"
    "    rts\n"
    "    .globl DrvStat\n"
    "DrvStat:\n"
    "    movem.l %d2-%d7/%a2-%a6,-(%sp)\n"
    "    movea.l %a0,%a2\n"
    "    movea.l %a1,%a3\n"
    "    move.l %a1,-(%sp)\n"
    "    move.l %a0,-(%sp)\n"
    "    jsr FlpStat\n"
    "DrvDone:\n"
    "    addq.l #8,%sp\n"
    "    ext.l %d0\n"
    "    movea.l %a2,%a0\n"
    "    movea.l %a3,%a1\n"
    "    movem.l (%sp)+,%d2-%d7/%a2-%a6\n"
    "    btst #1,6(%a0)\n"                 /* noQueueBit (bit 9 of ioTrap) */
    "    bne.s 1f\n"
    "    move.l 0x8FC,-(%sp)\n"            /* JIODone */
    "1:  rts\n");
extern void DrvOpen(void), DrvClose(void), DrvPrime(void), DrvCtl(void), DrvStat(void);

/* ------------------------------------------------------------------- the installation */
/* the DRVR header the Device Manager reads, built in the system heap: flags, delay, event
   mask, menu, the five routine offsets, the name, then five JMPs to the stubs above */
typedef struct DrvrHdr {
    short flags, delay, emask, menu;
    short open, prime, ctl, status, close;
    unsigned char name[16];
    unsigned short jmp[5][3];
} DrvrHdr;

static short DrvrInstall(Handle h, short refNum)
{
    short r;
    __asm__ volatile("move.l %1,%%a0\n\tmove.w %2,%%d0\n\t.word 0xA03D\n\tmove.w %%d0,%0"
                     : "=d"(r) : "g"(h), "g"(refNum) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
    return r;
}

static void SetJmp(unsigned short *j, void (*p)(void))
{
    unsigned long a = (unsigned long)p;
    j[0] = 0x4EF9;                                    /* JMP abs.l */
    j[1] = (unsigned short)(a >> 16);
    j[2] = (unsigned short)a;
}

static short NewGestaltSel(unsigned long sel, void *proc)
{
    register unsigned long d0 __asm__("d0") = sel;
    register void *a0 __asm__("a0") = proc;
    __asm__ volatile(".word 0xA3AD" : "+d"(d0), "+a"(a0) : : "d1", "d2", "a1", "cc", "memory");
    return (short)d0;
}

pascal OSErr GestaltFlp(OSType selector, long *response)
{
    (void)selector;
    *response = (long)&flp;
    return noErr;
}

/* the icon parade (ShowINIT's convention), as the QDAccel INIT does it */
static void ShowIcon(void)
{
    short *px = (short *)0x92C, *pchk = (short *)0x92E;
    short x = (*pchk == (short)(*px ^ 0x1021)) ? *px : 8;
    GrafPtr wm, save;
    GDHandle gd = GetMainDevice();
    BitMap bm;
    Rect src, dst;
    if (gd == NULL) return;
    GetPort(&save);
    GetWMgrPort(&wm);
    SetPort(wm);
    bm.baseAddr = (Ptr)iconRec;
    bm.rowBytes = 4;
    SetRect(&bm.bounds, 0, 0, 32, 32);
    src = bm.bounds;
    SetRect(&dst, x, (**gd).gdRect.bottom - 40, x + 32, (**gd).gdRect.bottom - 8);
    CopyBits(&bm, &wm->portBits, &src, &dst, srcCopy, NULL);
    SetPort(save);
    *px = x + 40;
    *pchk = (short)(*px ^ 0x1021);
}

extern char _rsrc_start[];     /* the start of the code resource (Elf2Mac's flat linker script) */

static const unsigned char drvrName[] = "\p.MegaMacFloppy";

void _start(void)
{
    Handle h, dh;
    DrvrHdr *d;
    DCtlHandle dce;
    DCtlHandlePtr ut;
    long resp;
    short unit, refNum, err, i;
    RETRO68_RELOCATE();
    flp.starts++;
    h = RecoverHandle((Ptr)_rsrc_start);
    MARK(0x0101, h);
    if (h != NULL) { DetachResource(h); HLock(h); }
    if (Button()) { flp.exitWhy = X_BUTTON; return; }
    if (!((Gestalt(gestaltAddressingModeAttr, &resp) == noErr) && (resp & (1L << gestalt32BitAddressing)))) { flp.exitWhy = X_NOT32; return; }

    /* the unit: the ROM's slot for SCSI ID 1 when it is free (no driver loaded for the
       target: the firmware serves no driver descriptor), else the first free one */
    ut = LMGetUTableBase();
    unit = -1;
    if (ut[FLP_UNIT] == NULL) unit = FLP_UNIT;
    else for (i = 48; i < LMGetUnitNtryCnt(); i++) if (ut[i] == NULL) { unit = i; break; }
    MARK(0x0102, unit);
    if (unit < 0) { flp.exitWhy = X_UNIT; return; }
    refNum = (short)(-(unit + 1));
    flp.unit = unit;

    dh = NewHandleSysClear(sizeof(DrvrHdr));
    if (dh == NULL) { flp.exitWhy = X_INSTALL; return; }
    HLock(dh);
    d = (DrvrHdr *)*dh;
    d->flags = 0x0F00 | 0x2000;                       /* read, write, control, status enabled; needs time */
    d->delay = POLL_TICKS;
    d->emask = 0;
    d->menu = 0;
    d->open   = (short)((char *)&d->jmp[0] - (char *)d);
    d->prime  = (short)((char *)&d->jmp[1] - (char *)d);
    d->ctl    = (short)((char *)&d->jmp[2] - (char *)d);
    d->status = (short)((char *)&d->jmp[3] - (char *)d);
    d->close  = (short)((char *)&d->jmp[4] - (char *)d);
    for (i = 0; i <= drvrName[0]; i++) d->name[i] = drvrName[i];
    SetJmp(d->jmp[0], DrvOpen);
    SetJmp(d->jmp[1], DrvPrime);
    SetJmp(d->jmp[2], DrvCtl);
    SetJmp(d->jmp[3], DrvStat);
    SetJmp(d->jmp[4], DrvClose);

    err = DrvrInstall(dh, refNum);
    MARK(0x0103, err);
    if (err != noErr) { flp.exitWhy = X_INSTALL; flp.lastErr = err; return; }
    dce = ut[unit];                                   /* GetDCtlEntry: the unit table entry */
    MARK(0x0104, dce);
    if (dce == NULL) { flp.exitWhy = X_INSTALL; return; }
    (**dce).dCtlDriver = (umacdriverptr)dh;           /* _DrvrInstall of old leaves these to the caller */
    (**dce).dCtlFlags |= 0x0040 | 0x0F00 | 0x2000;    /* dRAMBased + the header's flags */
    (**dce).dCtlDelay = POLL_TICKS;
    (**dce).dCtlEMask = 0;
    (**dce).dCtlMenu = 0;
    flp.refNum = refNum;

    err = OpenDriver(drvrName, &refNum);
    MARK(0x0105, err);
    if (err != noErr) { flp.exitWhy = X_OPEN; flp.lastErr = err; return; }
    MARK(0x0106, flp.drive);
    MARK(0x0107, NewGestaltSel(FLP_MAGIC, (void *)GestaltFlp));
    ShowIcon();
    flp.exitWhy = X_INSTALLED;
}
