/* MegaMac Quake: the screen.
 *
 * The main screen at 256 colours (switched there and back if it is at another depth), a
 * black window over all of it, and the frame copied straight into the video memory:
 * pixel for pixel, or every pixel doubled in both directions. On the MegaMac the blitter
 * (CORE/vhdl/rtg_blitter.vhd, the registers in blit.h) makes the second line
 * of every doubled pair by itself while the next frame is being drawn; another 68040 Mac
 * writes both lines with the CPU. A MegaMac core with the doubled scan-out (mac_dafb.vhd,
 * register $400, 2026-12-08) shows the screen's top-left quarter with every pixel doubled,
 * so there the game draws straight into the video memory, into a hidden part to the right of
 * that quarter, and the blitter copies the finished frame over (QG_DirectBuffer): no lines of
 * a frame buffer in RAM pass through the data cache. The colours go to the video driver directly (SetEntries
 * of the driver, not of the Color Manager, which would rebuild its tables after every
 * damage flash), and on the MegaMac, while the game runs, straight into the RAMDAC: the
 * driver waits for the vertical blank, 11 ms on average, and Quake changes the palette in
 * two frames of five. */
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <Quickdraw.h>
#include <Windows.h>
#include <Menus.h>
#include <Memory.h>
#include <Devices.h>
#include <Events.h>
#include "mac_quake.h"
#include "blit.h"

extern unsigned long wqh_pal, wqh_palticks;    /* engine/wq_prof.c: -hitch */

#define LM_MBarHeight   (*(volatile short *)0x0BAA)

typedef struct { short start, count; } SERange;
typedef struct { ColorSpec *table; short start, count; } SetEntryRec;   /* VDSetEntryRecord */

static struct { short w, h, zoom; } modes[] = {
    { 320, 200, 2 }, { 320, 240, 2 }, { 400, 300, 2 }, { 416, 312, 2 }, { 512, 384, 2 },
    { 320, 200, 1 }, { 320, 240, 1 }, { 400, 300, 1 }, { 512, 384, 1 }, { 640, 480, 1 }
};
#define NMODES ((int)(sizeof modes / sizeof modes[0]))

static GDHandle  gd;
static short     oldDepth, oldMBar;
static RgnHandle oldGray;
static WindowPtr win;
static int       mode;                      /* index into modes */
static int       isOpen, hasBlt;
static int       hasScan, scanOn;           /* the core can double the picture; it does */
static unsigned char *backBase;             /* the hidden frame buffer, NULL: it is in RAM */
static unsigned char *screenBase, *frameBase;   /* the screen; the picture's first pixel there */
static long      screenRow;
static int       screenW, screenH;
static ColorSpec oldColors[256], colors[256];
static int       colorsSaved;

/* ------------------------------------------------------------------- colours */
static void DriverEntries(ColorSpec *t)
{
    SetEntryRec r;
    CntrlParam  pb;

    r.table = t;
    r.start = 0;
    r.count = 255;
    memset(&pb, 0, sizeof pb);
    pb.ioCRefNum = (*gd)->gdRefNum;
    pb.csCode = 3;                          /* cscSetEntries */
    *(SetEntryRec **)pb.csParam = &r;
    PBControlSync((ParmBlkPtr)&pb);
}

/* the RAMDAC beside the DAFB, a byte an access as the ROM's driver writes it (mac_dafb.vhd:
   $200 the index, $210 red, green, blue; a longword would count twice) */
#define DAC_INDEX   (*(volatile unsigned char *)0xF9800203)
#define DAC_DATA    (*(volatile unsigned char *)0xF9800213)
static int           direct;                /* the RAMDAC is ours */
static unsigned char gammaTab[3][256];

static void GetGamma(void)                  /* the driver's table, so that the colours stay the same */
{
    struct { short version, type, formulaSize, chanCnt, dataCnt, dataWidth; unsigned char data[1]; } *g = NULL;
    struct { void *table; } r;
    CntrlParam pb;
    int c, i;

    memset(&pb, 0, sizeof pb);
    r.table = NULL;
    pb.ioCRefNum = (*gd)->gdRefNum;
    pb.csCode = 8;                          /* cscGetGamma */
    *(void **)pb.csParam = &r;
    if (PBStatusSync((ParmBlkPtr)&pb) == noErr) g = r.table;
    for (c = 0; c < 3; c++)
        for (i = 0; i < 256; i++)
            gammaTab[c][i] = g && g->dataCnt == 256 && g->dataWidth == 8
                ? g->data[g->formulaSize + (g->chanCnt == 3 ? c * 256 : 0) + i] : i;
}

static void DirectEntries(unsigned char *p)
{
    int i;

    DAC_INDEX = 0;
    for (i = 0; i < 256; i++) {
        DAC_DATA = gammaTab[0][*p++];
        DAC_DATA = gammaTab[1][*p++];
        DAC_DATA = gammaTab[2][*p++];
    }
}

void QG_SetPalette(unsigned char palette[768])
{
    int i;
    unsigned long t0 = QG_Ticks();

    wqh_pal++;
    if (isOpen && direct) {
        DirectEntries(palette);
        wqh_palticks += QG_Ticks() - t0;
        return;
    }

    for (i = 0; i < 256; i++) {
        colors[i].value = i;
        colors[i].rgb.red   = palette[3 * i] * 0x101;
        colors[i].rgb.green = palette[3 * i + 1] * 0x101;
        colors[i].rgb.blue  = palette[3 * i + 2] * 0x101;
    }
    if (isOpen) DriverEntries(colors);
    wqh_palticks += QG_Ticks() - t0;
}

/* ------------------------------------------------------- the doubled scan-out */
#define SCAN_REG    (*(volatile unsigned short *)0xF9800400)

static void FindScan(void)
{
    /* only these screens have a half that the HDMI side shows 2:1; the halves of the others
       would change the HDMI mode */
    hasScan = hasBlt && !MacOption("-noscan") && (SCAN_REG >> 8) == 0x4D &&
              ((screenW == 640 && screenH == 480) || (screenW == 800 && screenH == 600) ||
               (screenW == 1024 && screenH == 768));
    /* for tests in QEMU: the same drawing, the picture stays small in the top left corner */
    if (MacOption("-scantest")) hasScan = 1;
}

static void SetScan(int on)
{
    scanOn = on;
    if (hasBlt && hasScan) SCAN_REG = on;
}

/* ------------------------------------------------------------------ the modes */
static int Fits(int m)
{
    return modes[m].w * modes[m].zoom <= screenW && modes[m].h * modes[m].zoom <= screenH;
}

static void PrefsPath(char *path)   { sprintf(path, "%sQuake Screen", macBaseDir); }

static void ChooseMode(void)
{
    char path[300];
    FILE *f;
    int i, w, h, z;

    mode = 0;                               /* 320x200 doubled fits every 640x480 screen */
    while (mode < NMODES - 1 && !Fits(mode)) mode++;
    PrefsPath(path);
    f = Mac_fopen(path, "r");
    if (!f) return;
    if (fscanf(f, "%dx%dx%d", &w, &h, &z) == 3)
        for (i = 0; i < NMODES; i++)
            if (modes[i].w == w && modes[i].h == h && modes[i].zoom == z && Fits(i)) mode = i;
    fclose(f);
}

static void Place(void)
{
    long x = (screenW - modes[mode].w * modes[mode].zoom) / 2;
    long y = (screenH - modes[mode].h * modes[mode].zoom) / 2;

    SetScan(hasScan && modes[mode].zoom == 2);
    if (scanOn) { x /= 2; y /= 2; }         /* the middle of the top left quarter */
    frameBase = screenBase + y * screenRow + x;
    frameBase = (unsigned char *)((unsigned long)frameBase & ~15UL);    /* MOVE16 wants whole lines */
    if (frameBase < screenBase + y * screenRow) frameBase += 16;
}

/* the whole screen black (entry 0 of Quake's palette is black, the Mac's is white) */
static void Blacken(void)
{
    int y;

    if (hasBlt) BltWait();
    for (y = 0; y < screenH; y++) memset(screenBase + y * screenRow, 0, screenW);
}

/* --------------------------------------------------------------- open, close */
void QG_Init(void)
{
    static ColorSpec black[256];
    Rect  r;
    RgnHandle full;
    PixMapHandle pm;
    int i;

    gd = GetMainDevice();
    pm = (*gd)->gdPMap;
    oldDepth = (*pm)->pixelSize;
    if (oldDepth != 8) {
        if (!HasDepth(gd, 8, 1, 1) || SetDepth(gd, 8, 1, 1) != noErr) {
            QG_Error("Quake needs a screen with 256 colors.");
            exit(1);
        }
        pm = (*gd)->gdPMap;
    }
    r = (*gd)->gdRect;
    screenW = r.right - r.left;
    screenH = r.bottom - r.top;

    HideCursor();
    /* the menu bar away: the desktop region grows over the whole screen while we run */
    oldMBar = LM_MBarHeight;
    oldGray = NewRgn();
    CopyRgn(GetGrayRgn(), oldGray);
    full = NewRgn();
    RectRgn(full, &r);
    UnionRgn(GetGrayRgn(), full, GetGrayRgn());
    DisposeRgn(full);
    LM_MBarHeight = 0;
    win = NewCWindow(NULL, &r, "\p", true, plainDBox, (WindowPtr)-1, false, 0);
    SetPort(win);

    for (i = 0; i < 256; i++) oldColors[i] = (*(*pm)->pmTable)->ctTable[i];
    for (i = 0; i < 256; i++) oldColors[i].value = black[i].value = i;
    colorsSaved = 1;
    for (i = 0; i < 256; i++) macDupTable[i] = i * 0x101;

    screenBase = (unsigned char *)StripAddress((*pm)->baseAddr);
    screenRow = (*pm)->rowBytes & 0x3FFF;
    /* the MegaMac's blitter sits beside the built-in video of slot 9; its ID register tells
       it from a real Quadra's (and QEMU's) DAFB */
    hasBlt = ((unsigned long)screenBase >> 24) == 0xF9 && BltPresent() && BltHasRop();
    direct = hasBlt || (((unsigned long)screenBase >> 24) == 0xF9 && MacOption("-directdac"));
    if (direct) GetGamma();
    FindScan();
    isOpen = 1;
    ChooseMode();
    DriverEntries(black);
    Blacken();
    Place();
    MacInputOpen();
    MacLog("screen %dx%d at %p, %ld bytes a row (it was at %d bits), blitter %s, doubled scan-out %s\n", screenW, screenH,
           screenBase, screenRow, oldDepth, hasBlt ? "yes" : "no", hasScan ? "yes" : "no");
}

void MacVideoClose(void)
{
    if (!isOpen) return;
    isOpen = 0;
    if (hasBlt) { BltWait(); BLT_REG(BLT_ROP) = BLT_ROP_COPY; }
    SetScan(0);
    if (colorsSaved) DriverEntries(oldColors);
    LM_MBarHeight = oldMBar;
    if (oldGray) {
        CopyRgn(oldGray, GetGrayRgn());
        DisposeRgn(oldGray);
        oldGray = NULL;
    }
    if (win) DisposeWindow(win);
    win = NULL;
    if (oldDepth != 8) SetDepth(gd, oldDepth, 1, 1);
    DrawMenuBar();
    ShowCursor();
}

/* ------------------------------------------------------------------ the frame */
void QG_DrawFrameRows(void *pixels, int y, int rows)
{
    long srcRow = backBase ? screenRow : modes[mode].w;
    const unsigned char *src = (const unsigned char *)pixels + y * srcRow;
    int w = modes[mode].w, zoom = scanOn ? 1 : modes[mode].zoom;
    unsigned char *dst = frameBase + y * zoom * screenRow;

    if (!isOpen) return;
    if (hasBlt) BltWait();                  /* the last frame's second lines */
    if (zoom == 2) {
        MacBlit2x(src, dst, w, 2 * screenRow, w, rows, !hasBlt);
        if (hasBlt) {
            unsigned long o = (unsigned long)dst - VRAM_BASE;
            BltCopy(o, 2 * screenRow, o + screenRow, 2 * screenRow, 2 * w, rows);
        }
    } else if (backBase && hasBlt)
        BltCopy((unsigned long)src - VRAM_BASE, screenRow, (unsigned long)dst - VRAM_BASE, screenRow, w, rows);
    else
        for (; rows > 0; rows--, src += srcRow, dst += screenRow) MacMove16(src, dst, w);
}

/* the doubled scan-out shows the left half of the screen's rows: the right half is free */
void *QG_DirectBuffer(int *rowbytes)
{
    int y;

    backBase = NULL;
    if (!scanOn || MacOption("-nodirect")) return NULL;
    backBase = screenBase + (screenRow / 2 & ~15L);
    *rowbytes = screenRow;
    if (hasBlt) BltWait();
    for (y = 0; y < modes[mode].h; y++) memset(backBase + y * screenRow, 0, modes[mode].w);
    return backBase;
}

void QG_WaitFrame(void)             { if (backBase && hasBlt) BltWait(); }

/* r_halflines: the view was drawn into the even lines; the blitter fills the odd ones when
   the frame is in the video memory (and is done before the status bar and the menus are drawn
   over it), else the CPU */
void QG_HalfLines(unsigned char *p, int rowbytes, int width, int pairs, int black)
{
    if (pairs <= 0 || width <= 0) return;
    if (hasBlt && ((unsigned long)p >> 24) == (VRAM_BASE >> 24)) {
        unsigned long o = (unsigned long)p - VRAM_BASE;
        if (black) BltFill(o + rowbytes, 2 * rowbytes, width, pairs, 0, 1);
        else BltCopy(o, 2 * rowbytes, o + rowbytes, 2 * rowbytes, width, pairs);
        BltWait();
        return;
    }
    for (; pairs > 0; pairs--, p += 2 * rowbytes)
        if (black) memset(p + rowbytes, 0, width);
        else memcpy(p + rowbytes, p, width);
}

void QG_DrawFrame(void *pixels)     { QG_DrawFrameRows(pixels, 0, modes[mode].h); }

void QG_GetVideoSize(int *width, int *height)
{
    *width = modes[mode].w;
    *height = modes[mode].h;
}

long QG_FreeMem(void)                           { return MaxBlock(); }
int QG_GetPixelFormat(void)                     { return QG_PIX_CLUT8; }
void QG_SetBlitMode(int m)                      { }
void QG_SetBlend(int r, int g, int b, int a)    { }

const char *QG_VideoInfo(void)
{
    static char s[64];

    sprintf(s, "%dx%d %s%s", modes[mode].w, modes[mode].h, modes[mode].zoom == 2 ? "doubled" : "actual size",
            backBase ? ", scan-out, direct" : scanOn ? ", scan-out" : hasBlt ? ", blitter" : "");
    return s;
}

/* the video menu's list: "bpp" is the zoom (2 = the left column, "Full screen") */
int QG_ListModes(qgmode_t *out, int max)
{
    int i, n = 0;

    for (i = 0; i < NMODES && n < max; i++)
        if (Fits(i)) {
            out[n].id = i + 1;
            out[n].width = modes[i].w;
            out[n].height = modes[i].h;
            out[n].bpp = modes[i].zoom;
            n++;
        }
    return n;
}

unsigned long QG_GetMode(void)      { return mode + 1; }

int QG_SetMode(unsigned long id)
{
    char path[300];
    FILE *f;

    if (id < 1 || id > NMODES || !Fits(id - 1)) return 0;
    mode = id - 1;
    Blacken();
    Place();
    PrefsPath(path);
    f = Mac_fopen(path, "w");
    if (f) {
        fprintf(f, "%dx%dx%d\n", modes[mode].w, modes[mode].h, modes[mode].zoom);
        fclose(f);
    }
    return 1;
}
