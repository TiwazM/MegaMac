/*
 * MegaMac: the QDAccel extension's state block (qdinit.c `acc`), found by the tools through
 * Gestalt 'MMqd' (the monitor qdaccel.c, TextCheck, QDBench) and by ramdump.py at the code
 * resource's base + `nm acc`. Fields are only ever APPENDED: the entry code in qdinit.c
 * addresses some by offset (asserted there), PatCheck reads 836/840, and an older tool must
 * still find what it knows in a newer extension (`version` says how far the block goes:
 * 2 = up to psm, 3 = the text fields, 4 = the old-style port counters, 5 = the raster
 * operations and the hardware sweep, 6 = the glyph cache's counters, ... 11 = textMax).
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
    /* version 4 (2026-11-09): old-style GrafPorts (a plain BitMap in portBits) whose bitmap is
       the screen are taken by StdRect and StdBits. Index 0 the rectangles, 1 the copies (2, 3
       unused; text stays refused for old ports): calls that came from an old port, those of
       them the blitter did, those whose bitmap is not the screen. opSmp: the last old port that
       was not the screen - [0] the port, [1] portBits.baseAddr, [2] rowBytes, [3] bounds
       top:left, [4] bounds bottom:right, [5] which call (0..1). opColor: classic colour values
       the mapping refused (the inverse table stale, a search procedure, another device, a
       copy with colours other than black on white). */
    unsigned long opCalls[4], opDone[4], opOff[4];
    unsigned long opSmp[6];
    unsigned long opColor;
    /* the _BitBlt hook's pattern gate (the expansion pointer must be RAM): the top of the
       logical RAM (Gestalt 'lram', at least BufPtr; until version 3 the bound was MemTop, which
       is $37E7C0 on a running System 7.5 - every application's pattern fill was refused), the
       refusals by reason ([0] null or below $1000, [1] above ramTop, [2] shorter than a pixel,
       [3] longer than 512 bytes) and the last one refused: the pointer, its size, PATROW */
    unsigned long ramTop;
    unsigned long bbGate[4];
    unsigned long bbGateSmp[3];
    /* the eight classic colours' pixel values on the 8-bit screen (Color2Index of QDColors),
       valid for the device colour table of seed ocSeed */
    unsigned long ocSeed, ocValid, ocPix[8];
    /* version 5 (2026-11-14, blit-rop / blit-sweep): hwRop = 1 when the core's blitter has the
       ROP register (OR / XOR / BIC with the old byte) and drops the data cache's VRAM lines
       itself when a command ends (busy stays set until then) - then flushSel is 0 and nothing
       is flushed after a blit. bbRop[op]: the _BitBlt calls done with a raster operation, by
       QuickDraw's op (1 Or, 2 Xor, 3 Bic; [0] unused); the inverts (InvertRect, hilite, the
       caret) are notPatXor = XOR with the inverted pattern - and StdRect's invert verb, which
       PatchRect does itself as an XOR fill of all ones, counts in [2] too. */
    unsigned long hwRop;
    unsigned long bbRop[4];
    /* version 6 (2026-11-15): the glyph cache - template blits done (one per glyph with ink),
       glyphs rendered into the cache (the ROM, once per glyph of a strike), cache resets */
    unsigned long txBlits, txMiss, txReset;
    /* version 7 (2026-11-15): 4-bit screens - fills and copies done (packed + shadow), copies refused (odd parity) */
    unsigned long nibFill, nibCopy, nibOdd;
    /* version 8 (2026-11-15): the core's blitter has the nibble template (text at 4 bit); nibText = 4-bit
       text on it (0 = to the ROM: with two commands a glyph it loses from 10 characters on, QDBench
       2026-11-15 - until the blitter writes the shadow in the same command; the monitor's `n`) */
    unsigned long hwNib, nibText;
    /* version 9 (2026-11-16): the blitter's copy from RAM (M6-ramcopy): hwRam = the core has it and the
       Macintosh runs 32-bit clean without virtual memory; rcCopies = CopyBits from a RAM PixMap done
       on it; rcWhy = refused: 0 not in RAM (or a BitMap), 1 another depth, 2 another colour table
       (ctSeed), 3 a 4-bit screen */
    unsigned long hwRam, rcCopies, rcWhy[4];
    unsigned long hwRamPush;       /* the core's reader takes the "pushed" bit (M6-ramcopy3): one handshake a copy */
    /* version 10 (2026-11-16): the blitter's nibble template writes the expander's shadow in the same command
       (dst2, M6-dst2): one command a glyph at 4 bit, so nibText starts ON on such a core */
    unsigned long hwDst2;
    /* version 11 (2026-12-08): the longest string taken on the blitter (0 = no cap). On the M9 cores
       (the island's M8 rounds + the VRAM prefetcher) the ROM's own text is ~20x November's (QDBench
       at 8 bit: 43 chars 90 us against the glyph cache's 135; 1 char 70 / 43, 10 chars 67 / 62), so
       the blitter wins only short strings: 12 at install; the monitor's [ / ] move it, QDBench and
       TextCheck lift it for their runs */
    unsigned long textMax;
} Ctx;

/* why a StdText call went to the ROM (textWhy). T_NOTCOLOR: an old-style port; T_EMPTY: nothing
   of the port visible (the ROM's, it clips at once) or the string outside the clip (done, only
   the pen moved). */
enum { T_OFF, T_BUSY, T_NOTCOLOR, T_NOTSCREEN, T_RECORD, T_MODE, T_SCALE, T_STYLE, T_SPACING, T_FONT,
       T_REGION, T_COUNT, T_HEIGHT, T_WIDTH, T_OVERFLOW, T_EMPTY };

#endif
