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

#define BLT_CMD_FILL 1
#define BLT_CMD_COPY 2

static inline int BltPresent(void) { return BLT_REG(BLT_IDREG) == BLT_ID; }
static inline int BltBusy(void)    { return BLT_REG(BLT_CMD) & 1; }
static inline void BltWait(void)   { while (BltBusy()) ; }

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
/* run flush candidate `sel` (0 = _FlushCodeCache, 1/2 = _HWPriv selectors) */
static inline void FlushBy(long sel) { if (sel == 0) FlushBoth(); else HWPrivSel(sel); }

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

/* a fill: dst = VRAM byte offset of the first line, dstride = signed bytes to the next line,
   width in bytes, height in lines, pat = the four bytes in memory order, bpp = 1, 2 or 4 */
static inline void BltFill(unsigned long dst, short dstride, unsigned short width, unsigned short height,
                           unsigned long pat, unsigned short bpp)
{
    BltWait();
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_PAT_HI)  = (unsigned short)(pat >> 16);
    BLT_REG(BLT_PAT_LO)  = (unsigned short)pat;
    BLT_REG(BLT_BPP)     = bpp;
    BLT_REG(BLT_MASK)    = 0xFF;
    BLT_REG(BLT_CMD)     = BLT_CMD_FILL;
}

/* a copy: src/dst = VRAM byte offsets of the first line done, signed strides (negative:
   bottom-up, for a destination behind the source), width in bytes, height in lines */
static inline void BltCopy(unsigned long src, short sstride, unsigned long dst, short dstride,
                           unsigned short width, unsigned short height)
{
    BltWait();
    BLT_REG(BLT_SRC_HI)  = (unsigned short)(src >> 16);
    BLT_REG(BLT_SRC_LO)  = (unsigned short)src;
    BLT_REG(BLT_DST_HI)  = (unsigned short)(dst >> 16);
    BLT_REG(BLT_DST_LO)  = (unsigned short)dst;
    BLT_REG(BLT_SSTRIDE) = (unsigned short)sstride;
    BLT_REG(BLT_DSTRIDE) = (unsigned short)dstride;
    BLT_REG(BLT_WIDTH)   = width;
    BLT_REG(BLT_HEIGHT)  = height;
    BLT_REG(BLT_MASK)    = 0xFF;
    BLT_REG(BLT_CMD)     = BLT_CMD_COPY;
}

#endif
