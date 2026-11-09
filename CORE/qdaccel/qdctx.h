/*
 * MegaMac: the QDAccel extension's state block (qdinit.c `acc`), found by the tools through
 * Gestalt 'MMqd' (the monitor qdaccel.c, TextCheck, QDBench) and by ramdump.py at the code
 * resource's base + `nm acc`. Fields are only ever APPENDED: the entry code in qdinit.c
 * addresses some by offset (asserted there), PatCheck reads 836/840, and an older tool must
 * still find what it knows in a newer extension (`version` says how far the block goes:
 * 2 = up to psm, 3 = the text fields).
 */
#ifndef MEGAMAC_QDCTX_H
#define MEGAMAC_QDCTX_H

typedef pascal void (*StdRectProc)(GrafVerb verb, const Rect *r);
typedef pascal void (*StdBitsProc)(const BitMap *src, const Rect *srcR, const Rect *dstR, INTEGER mode, RgnHandle mask);
typedef pascal void (*StdTextProc)(short count, Ptr textAddr, Point numer, Point denom);

#define QD_MAGIC   0x4D4D7164UL   /* 'MMqd' */
#define QD_GESTALT 0x4D4D7164UL

typedef struct Ctx {
    unsigned long magic;
    long          version;
    long          enabled;         /* 0 = everything to the ROM (the monitor's switch) */
    long          flushSel;        /* 1 + the flush candidate (0 _FlushCodeCache, 2/1 _HWPriv selectors); 0 = none */
    StdRectProc   oldRect;
    StdBitsProc   oldBits;
    unsigned long rectCalls, rectDone, bitsCalls, bitsDone;
    unsigned long why[16];         /* why a call went to the ROM (W_*) */
    unsigned long verbs[8];        /* StdRect calls by verb */
    unsigned long smp[3][32];      /* the last pattern refused for paint / erase / fill on a rect of
                                      QDBench's size, COPIED here (the serial RAM reader stops at 32 MB,
                                      application heaps sit above): [0] the handle, [1..6] the PixPat
                                      record (24 bytes), [7..22] the expanded data's first 64 bytes,
                                      [23..31] the expanded PixMap's first 36 bytes */
    unsigned long starts, exitWhy; /* _start entries; where the last one ended (X_*) */
    unsigned long logN;            /* blits done, the log holds the last 16: kind, dst, w:h, src/pattern */
    unsigned long log[16][4];
    /* M6.2: the _BitBlt hook (QuickDraw's one blit routine for rectangular cases, entered
       after clipping and pattern expansion): the ROM's routine, calls, fills and copies
       done, the reasons the rest went to the ROM (B_*) */
    unsigned long oldBitBlt, bbCalls, bbFill, bbCopy, bbWhy[8];
    /* M6.3: pattern fills - rows done as strided fills (bbPatFill: fills whose rows repeat
       within four bytes) or as copies from the pattern rows laid out behind the screen
       (bbPatCopy); the scratch cache: the expansion it holds, its size, its row stride, where */
    unsigned long bbPatFill, bbPatCopy, bbWhy2[4];
    unsigned long pcN, pcRow, pcWb, pcScr;
    unsigned char pc[512];
    /* the pattern locals of the ROM's frame (-152..-117, 9 longs) and the expansion's first
       64 bytes of the last pattern fill refused (psm[0]) and the last one done (psm[1]) */
    unsigned long psm[2][25];
    /* M6.4 (version 3): text. The ROM's _StdText, the switch (0 = text to the ROM), the
       shortest string taken (the monitor's +/-), the template self-test at install (0 not run,
       1 passed, -(1 + case * 256 + byte) the first wrong byte, -100000 the offscreen port
       could not be opened), the calls seen / done / their characters, the reasons the rest
       went to the ROM (T_*) */
    StdTextProc   oldText;
    long          textOn;
    long          textMin;
    long          tplTest;
    unsigned long textCalls, textDone, textChars;
    unsigned long textWhy[16];
    /* what the _BitBlt hook refuses ON THE SCREEN for its mode, an invert flag, a source that
       is not the screen or another depth (the material for the blitter's next raster
       operations): calls by transfer mode (& 63), and a ring of the last 16 -
       [0] reason << 24 | source shift << 16 | mode, [1] the invert flag, [2] the source
       PixMap's address, [3] the return address in the frame (who drew), [4] width << 16 | height */
    unsigned long bbModes[64];
    unsigned long bbRingN;
    unsigned long bbRing[16][5];
} Ctx;

/* why a StdText call went to the ROM (textWhy) */
enum { T_OFF, T_BUSY, T_NOTCOLOR, T_NOTSCREEN, T_RECORD, T_MODE, T_SCALE, T_STYLE, T_SPACING, T_FONT,
       T_REGION, T_COUNT, T_HEIGHT, T_WIDTH, T_OVERFLOW, T_EMPTY };

#endif
