/*
 * MegaMac: the blitter from the Macintosh side (M6, 2026-11-01). Megamiga's rtg_blitter
 * (CORE/vhdl/rtg_blitter.vhd) at $F9800800, 16-bit registers, VRAM byte offsets (the 2 MB
 * window at $F9000000 in 32-bit addressing mode). Shared by BlitTest, QDBench and QDAccel.
 */
#ifndef MEGAMAC_BLIT_H
#define MEGAMAC_BLIT_H

#define VRAM_BASE   0xF9000000UL
#define VRAM_SIZE   0x200000UL
#define BLT_BASE    0xF9800800UL
#define BLT_ID      0xB11B

#define BLT_REG(off) (*(volatile unsigned short *)(BLT_BASE + (off)))
#define BLT_SRC_HI   0x00
#define BLT_SRC_LO   0x02
#define BLT_DST_HI   0x04
#define BLT_DST_LO   0x06
#define BLT_SSTRIDE  0x08
#define BLT_DSTRIDE  0x0A
#define BLT_WIDTH    0x0C
#define BLT_HEIGHT   0x0E
#define BLT_PAT_HI   0x10
#define BLT_PAT_LO   0x12
#define BLT_BPP      0x14
#define BLT_CMD      0x16        /* write 1 fill, 2 copy, 3 template; read bit 0 = busy */
#define BLT_TBYTES   0x18
#define BLT_TCTRL    0x1A
#define BLT_IDREG    0x1E
#define BLT_BG_HI    0x20
#define BLT_BG_LO    0x22
#define BLT_MASK     0x24
#define BLT_ROP      0x26        /* 2026-11-14: 0 copy, 1 OR, 2 XOR, 3 old AND NOT new; reads back (an older core reads 0) */
#define BLT_RSRC_HI  0x28        /* 2026-11-16 (ram-copy): the Macintosh source address of CMD 4; the high word reads back */
#define BLT_RSRC_LO  0x2A
#define BLT_RCTRL    0x2C        /* ram-copy: bit 0 = the data cache is pushed (one handshake a copy); reads back */
#define BLT_DST2_HI  0x2E        /* dst2 (2026-11-16): the nibble template's shadow pass - a byte a pixel at DST2, */
#define BLT_DST2_LO  0x30        /* DSTRIDE2 apart a line, with TCTRL bit 7; TCTRL bit 7 reads back on a core with it */
#define BLT_DSTRIDE2 0x32

#define BLT_ROP_COPY 0
#define BLT_ROP_OR   1
#define BLT_ROP_XOR  2
#define BLT_ROP_BIC  3

#define BLT_CMD_FILL 1
#define BLT_CMD_COPY 2
#define BLT_CMD_TEMPLATE 3
#define BLT_CMD_RAMCOPY  4       /* ram-copy: the source is the Macintosh RAM (RSRC), SSTRIDE apart */

static inline int BltPresent(void) { return BLT_REG(BLT_IDREG) == BLT_ID; }
/* a core with the raster operations also drops the CPU's cached VRAM lines itself when a
   command ends (the sweep, busy held meanwhile): no flush is needed after a blit there */
static inline int BltHasRop(void)
{
    int r;
    BLT_REG(BLT_ROP) = BLT_ROP_XOR;
    r = (BLT_REG(BLT_ROP) & 7) == BLT_ROP_XOR;
    BLT_REG(BLT_ROP) = BLT_ROP_COPY;
    return r;
}
#ifndef BLT_SYNC
#define BLT_SYNC 0                 /* the extension: acc.syncEnd (version 13) - wait for the command to end */
#endif
static inline int BltBusy(void)    { return BLT_REG(BLT_CMD) & 1; }
/* 2026-11-15: the nibble template (a template with BPP 0 paints a nibble a bit, for 16-colour
   text): a core with it reads TCTRL back, bits 6:0; an older core reads 0 */
#define BLT_TCTRL_JAM2  0x08
#define BLT_TCTRL_ODDS  0x20     /* the first byte's high nibble is outside the span */
#define BLT_TCTRL_ODDE  0x40     /* the last byte's low nibble is outside */
static inline int BltHasNibTpl(void)
{
    int r;
    BLT_REG(BLT_TCTRL) = BLT_TCTRL_ODDS | BLT_TCTRL_ODDE;
    r = (BLT_REG(BLT_TCTRL) & 0x60) == 0x60;
    BLT_REG(BLT_TCTRL) = 0;
    return r;
}
#define BLT_TCTRL_DST2  0x80     /* the shadow pass (dst2) */
static inline int BltHasDst2(void)
{
    int r;
    BLT_REG(BLT_TCTRL) = BLT_TCTRL_DST2;
    r = (BLT_REG(BLT_TCTRL) & 0x80) == 0x80;
    BLT_REG(BLT_TCTRL) = 0;
    return r;
}
static inline void BltWait(void)   { while (BltBusy()) ; }
/* ram-copy: a core with the copy from RAM reads RSRC's high word back; an older core reads 0 */
static inline int BltHasRamCopy(void)
{
    int r;
    BLT_REG(BLT_RSRC_HI) = 0x1234;
    r = BLT_REG(BLT_RSRC_HI) == 0x1234;
    BLT_REG(BLT_RSRC_HI) = 0;
    return r;
}
/* ram-copy: a core whose reader takes the "pushed" bit reads RCTRL back */
static inline int BltHasRamPush(void)
{
    int r;
    BLT_REG(BLT_RCTRL) = 1;
    r = (BLT_REG(BLT_RCTRL) & 1) == 1;
    BLT_REG(BLT_RCTRL) = 0;
    return r;
}
/* width x height bytes from the Macintosh RAM at src (sstride a line) to the board memory at dst;
   push: the data cache is pushed first (cpusha dc, every dirty line to the store queue, the L1
   emptied) and the reader handshakes the first line only - the island's queue drain - instead
   of every line (~0.5 us each through the arbiter and the clock crossings, 2026-11-16) */
static inline void BltRamCopy(unsigned long src, short sstride, unsigned long dst, short dstride,
                              unsigned short width, unsigned short height, unsigned short rop, int push)
{
    BltWait();
    if (push) __asm__ volatile(".word 0xF478" ::: "memory");     /* cpusha dc */
    BLT_REG(BLT_RCTRL)   = (unsigned short)(push ? 1 : 0);
    BLT_REG(BLT_ROP)     = rop;
    BLT_REG(BLT_RSRC_HI) = (unsigned short)(src >> 16);
    BLT_REG(BLT_RSRC_LO) = (unsigned short)src;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_SSTRIDE) = (unsigned short)sstride;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_MASK)    = 0xFF;
    BLT_REG(BLT_CMD)     = BLT_CMD_RAMCOPY;
    if (BLT_SYNC) while (BLT_REG(BLT_CMD) & 1) ;
}

/* the 68040's data cache holds VRAM lines (write-through): what the blitter wrote behind a
   cached line is stale until the cache is flushed. _HWPriv: selector 2 = FlushDataCache
   (CPUSHA DC), 1 = FlushInstructionCache; BlitTest checks which one works on this system. */
static inline void HWPrivSel(long sel)
{
    __asm__ volatile("move.l %0,%%d0\n\t.word 0xA198" : : "g"(sel) : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
}
static inline void FlushDCache(void) { HWPrivSel(2); }
/* _FlushCodeCache ($A0BD): on a 68040 Mac OS pushes and invalidates BOTH caches (CPUSHA BC) */
static inline void FlushBoth(void)
{
    __asm__ volatile(".word 0xA0BD" : : : "d0", "d1", "d2", "a0", "a1", "cc", "memory");
}
/* run flush candidate `sel` (0 = _FlushCodeCache, 1/2 = _HWPriv selectors; < 0 = none: the
   core sweeps the cache itself) */
static inline void FlushBy(long sel) { if (sel < 0) return; if (sel == 0) FlushBoth(); else HWPrivSel(sel); }

/* a fill: dst = VRAM byte offset of the first line, dstride = signed bytes to the next line,
   width in bytes, height in lines, pat = the four bytes in memory order, bpp = 1, 2 or 4 */
/* with a plane mask (2026-11-15: the half bytes at the odd edges of a 4-bit fill): only the bits
   set in mask change, the rest of every destination byte is kept (a read-modify-write) */
static inline void BltFillM(unsigned long dst, short dstride, unsigned short width, unsigned short height,
                            unsigned long pat, unsigned short bpp, unsigned short rop, unsigned short mask)
{
    BltWait();
    BLT_REG(BLT_ROP)     = rop;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_PAT_HI)  = (unsigned short)(pat >> 16);
    BLT_REG(BLT_PAT_LO)  = (unsigned short)pat;
    BLT_REG(BLT_BPP)     = bpp;
    BLT_REG(BLT_MASK)    = mask;
    BLT_REG(BLT_CMD)     = BLT_CMD_FILL;
    if (BLT_SYNC) while (BLT_REG(BLT_CMD) & 1) ;
}
static inline void BltFillR(unsigned long dst, short dstride, unsigned short width, unsigned short height,
                            unsigned long pat, unsigned short bpp, unsigned short rop)
{
    BltFillM(dst, dstride, width, height, pat, bpp, rop, 0xFF);
}
static inline void BltFill(unsigned long dst, short dstride, unsigned short width, unsigned short height,
                           unsigned long pat, unsigned short bpp)
{
    BltFillR(dst, dstride, width, height, pat, bpp, BLT_ROP_COPY);
}

/* a copy: src/dst = VRAM byte offsets of the first line done, signed strides (negative:
   bottom-up, for a destination behind the source), width in bytes, height in lines */
static inline void BltCopyM(unsigned long src, short sstride, unsigned long dst, short dstride,
                            unsigned short width, unsigned short height, unsigned short rop, unsigned short mask)
{
    BltWait();
    BLT_REG(BLT_ROP)     = rop;
    BLT_REG(BLT_SRC_HI)  = (unsigned short)(src >> 16);
    BLT_REG(BLT_SRC_LO)  = (unsigned short)src;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_SSTRIDE) = (unsigned short)sstride;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_MASK)    = mask;
    BLT_REG(BLT_CMD)     = BLT_CMD_COPY;
    if (BLT_SYNC) while (BLT_REG(BLT_CMD) & 1) ;
}
static inline void BltCopyR(unsigned long src, short sstride, unsigned long dst, short dstride,
                            unsigned short width, unsigned short height, unsigned short rop)
{
    BltCopyM(src, sstride, dst, dstride, width, height, rop, 0xFF);
}
static inline void BltCopy(unsigned long src, short sstride, unsigned long dst, short dstride,
                           unsigned short width, unsigned short height)
{
    BltCopyR(src, sstride, dst, dstride, width, height, BLT_ROP_COPY);
}

/* Does candidate `sel` do its job SAFELY? (1) a VRAM line read into the data cache, then
   overwritten by the blitter, must read fresh afterwards; (2) a longword in RAM written just
   before (a dirty copyback line) must survive it - a bare invalidate would throw the write away
   and corrupt the heap. Returns 1 = fresh and safe, 0 = stale, -1 = DESTROYS dirty data.
   scratch: a VRAM byte offset nothing displays; ram: a longword in ordinary RAM. */
static inline int FlushCheck(long sel, unsigned long scratch, volatile unsigned long *ram)
{
    volatile unsigned long *p = (volatile unsigned long *)(VRAM_BASE + scratch);
    unsigned long v;
    p[0] = 0x12345678UL;
    v = p[0];
    BltFill(scratch, 16, 16, 1, 0xCAFEBABEUL, 1);           /* writes CA CA CA CA behind the cached line */
    BltWait();
    ram[0] = 0x600D0001UL;
    ram[1] = 0x600D0002UL;                                   /* dirty, in the cache */
    FlushBy(sel);
    if (ram[0] != 0x600D0001UL || ram[1] != 0x600D0002UL) return -1;
    v = p[0];
    return (v == 0xCACACACAUL) ? 1 : 0;
}

/* a template (M6.4, 2026-11-09): a 1-bit-per-pixel bitmap in the VRAM, MSB first, expanded to
   the destination's depth - a set bit writes the pixel `pat` (bpp bytes, memory order), a clear
   bit leaves the destination alone (JAM1; TCTRL bit 3 would write BGPAT, bit 4 inverts the
   bits). src = VRAM byte offset of the first line's first source byte, sstride = signed bytes
   to the next source line, tbytes = source bytes a line, tbit = the bit (0 = MSB) of the first
   source byte that is the first pixel; width = DESTINATION bytes a line, height in lines.
   Megamiga's BlitTemplate (CORE/rtg/Megamiga.card.asm), the model in CORE/prism/test_megamiga.c. */
static inline void BltTemplate(unsigned long src, short sstride, unsigned short tbytes, unsigned short tbit,
                               unsigned long dst, short dstride, unsigned short width, unsigned short height,
                               unsigned long pat, unsigned short bpp)
{
    BltWait();
    BLT_REG(BLT_ROP)     = BLT_ROP_COPY;
    BLT_REG(BLT_SRC_HI)  = (unsigned short)(src >> 16);
    BLT_REG(BLT_SRC_LO)  = (unsigned short)src;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_SSTRIDE) = (unsigned short)sstride;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_PAT_HI)  = (unsigned short)(pat >> 16);
    BLT_REG(BLT_PAT_LO)  = (unsigned short)pat;
    BLT_REG(BLT_BPP)     = bpp;
    BLT_REG(BLT_TBYTES)  = tbytes;
    BLT_REG(BLT_TCTRL)   = (unsigned short)(tbit & 7);
    BLT_REG(BLT_MASK)    = 0xFF;
    BLT_REG(BLT_CMD)     = BLT_CMD_TEMPLATE;
    if (BLT_SYNC) while (BLT_REG(BLT_CMD) & 1) ;
}
/* the template with the whole TCTRL word: the bit offset plus JAM2 / ODDS / ODDE; bpp 0 = the
   nibble template (width = destination BYTES, two pixels each); with BLT_TCTRL_DST2 in tctrl
   the shadow pass too: a byte a pixel at dst2, dstride2 apart a line (a core with dst2) */
static inline void BltTemplateX(unsigned long src, short sstride, unsigned short tbytes, unsigned short tctrl,
                                unsigned long dst, short dstride, unsigned short width, unsigned short height,
                                unsigned long pat, unsigned short bpp, unsigned long dst2, short dstride2)
{
    BltWait();
    BLT_REG(BLT_ROP)     = BLT_ROP_COPY;
    BLT_REG(BLT_DST2_HI) = (unsigned short)(dst2 >> 16);
    BLT_REG(BLT_DST2_LO) = (unsigned short)dst2;
    BLT_REG(BLT_DSTRIDE2) = (unsigned short)dstride2;
    BLT_REG(BLT_SRC_HI)  = (unsigned short)(src >> 16);
    BLT_REG(BLT_SRC_LO)  = (unsigned short)src;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_SSTRIDE) = (unsigned short)sstride;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_PAT_HI)  = (unsigned short)(pat >> 16);
    BLT_REG(BLT_PAT_LO)  = (unsigned short)pat;
    BLT_REG(BLT_BPP)     = bpp;
    BLT_REG(BLT_TBYTES)  = tbytes;
    BLT_REG(BLT_TCTRL)   = tctrl;
    BLT_REG(BLT_MASK)    = 0xFF;
    BLT_REG(BLT_CMD)     = BLT_CMD_TEMPLATE;
    if (BLT_SYNC) while (BLT_REG(BLT_CMD) & 1) ;
}

/* Does the template command do on this core what the model says? MegaMac had never run it
   before the text path (Megamiga's Picasso96 driver has). A 2-line bitmap is written to
   `stage` (CPU writes only: nothing of it is ever read back, so no stale cache line), blitted
   into `scratch` (2 lines of 64 bytes, filled with $11 by the blitter first) for four cases -
   8 and 16 bit, even and odd source and destination bytes, bit offsets 0/3/5/7 - and every
   byte of the scratch lines compared with the model after flush candidate `sel`.
   Returns 1 = all right, else -(1 + case * 256 + the first wrong byte's index). */
static inline long TemplateCheck(long sel, unsigned long stage, unsigned long scratch)
{
    static const unsigned char bits[2][8] = { { 0xA5, 0x3C, 0xF0, 0x0F, 0x81, 0x7E, 0x55, 0xAA },
                                              { 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC, 0xDE, 0xF1 } };
    static const unsigned char cs[4][5] = {    /* source byte, bit, destination byte, bpp, pixels */
        { 0, 0, 0, 1, 21 }, { 1, 5, 1, 1, 37 }, { 0, 3, 2, 2, 13 }, { 3, 7, 0, 2, 9 } };
    volatile unsigned long *sp = (volatile unsigned long *)(VRAM_BASE + stage);
    volatile unsigned char *dp = (volatile unsigned char *)(VRAM_BASE + scratch);
    int c, y, i;
    for (y = 0; y < 2; y++)
        for (i = 0; i < 2; i++)
            sp[y * 2 + i] = ((unsigned long)bits[y][i * 4] << 24) | ((unsigned long)bits[y][i * 4 + 1] << 16) |
                            ((unsigned long)bits[y][i * 4 + 2] << 8) | bits[y][i * 4 + 3];
    for (c = 0; c < 4; c++) {
        int soff = cs[c][0], tbit = cs[c][1], doff = cs[c][2], bpp = cs[c][3], wpx = cs[c][4];
        int width = wpx * bpp;
        unsigned long pat = (bpp == 1) ? 0xC3000000UL : 0xC35A0000UL;
        BltFill(scratch, 64, 64, 2, 0x11111111UL, 1);
        BltTemplate(stage + soff, 8, (unsigned short)((tbit + wpx + 7) >> 3), (unsigned short)tbit,
                    scratch + doff, 64, (unsigned short)width, 2, pat, (unsigned short)bpp);
        BltWait();
        FlushBy(sel);
        for (y = 0; y < 2; y++)
            for (i = 0; i < 64; i++) {
                unsigned char want = 0x11, got = dp[y * 64 + i];
                int k = i - doff;
                if (k >= 0 && k < width) {
                    int bit = tbit + k / bpp;
                    if ((bits[y][soff + bit / 8] >> (7 - bit % 8)) & 1) want = (unsigned char)(pat >> (24 - 8 * (k % bpp)));
                }
                if (got != want) return -(1L + c * 256 + y * 64 + i);
            }
    }
    return 1;
}

#endif
