/* MegaMac Quake: the screen.
 *
 * The main screen at 256 colours (switched there and back if it is at another depth), a
 * black window over all of it, and the frame copied straight into the video memory:
 * pixel for pixel, or every pixel doubled in both directions. On the MegaMac the blitter
 * (CORE/vhdl/rtg_blitter.vhd, the registers in blit.h) makes the second line
 * of every doubled pair by itself while the next frame is being drawn; another 68040 Mac
 * writes both lines with the CPU. The colours go to the video driver directly (SetEntries
 * of the driver, not of the Color Manager, which would rebuild its tables after every
 * damage flash). */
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

void QG_SetPalette(unsigned char palette[768])
{
    int i;

    for (i = 0; i < 256; i++) {
        colors[i].value = i;
        colors[i].rgb.red   = palette[3 * i] * 0x101;
        colors[i].rgb.green = palette[3 * i + 1] * 0x101;
        colors[i].rgb.blue  = palette[3 * i + 2] * 0x101;
    }
    if (isOpen) DriverEntries(colors);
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
    isOpen = 1;
    ChooseMode();
    DriverEntries(black);
    Blacken();
    Place();
    MacInputOpen();
    MacLog("screen %dx%d at %p, %ld bytes a row (it was at %d bits), blitter %s\n", screenW, screenH,
           screenBase, screenRow, oldDepth, hasBlt ? "yes" : "no");
}

void MacVideoClose(void)
{
    if (!isOpen) return;
    isOpen = 0;
    if (hasBlt) { BltWait(); BLT_REG(BLT_ROP) = BLT_ROP_COPY; }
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
    const unsigned char *src = (const unsigned char *)pixels + y * (long)modes[mode].w;
    unsigned char *dst = frameBase + y * modes[mode].zoom * screenRow;
    int w = modes[mode].w;

    if (!isOpen) return;
    if (hasBlt) BltWait();                  /* the last frame's second lines */
    if (modes[mode].zoom == 2) {
        MacBlit2x(src, dst, w, 2 * screenRow, w, rows, !hasBlt);
        if (hasBlt) {
            unsigned long o = (unsigned long)dst - VRAM_BASE;
            BltCopy(o, 2 * screenRow, o + screenRow, 2 * screenRow, 2 * w, rows);
        }
    } else
        for (; rows > 0; rows--, src += w, dst += screenRow) MacMove16(src, dst, w);
}

void QG_DrawFrame(void *pixels)     { QG_DrawFrameRows(pixels, 0, modes[mode].h); }

void QG_GetVideoSize(int *width, int *height)
{
    *width = modes[mode].w;
    *height = modes[mode].h;
}

int QG_GetPixelFormat(void)                     { return QG_PIX_CLUT8; }
void QG_SetBlitMode(int m)                      { }
void QG_SetBlend(int r, int g, int b, int a)    { }

const char *QG_VideoInfo(void)
{
    static char s[64];

    sprintf(s, "%dx%d %s%s", modes[mode].w, modes[mode].h, modes[mode].zoom == 2 ? "doubled" : "actual size",
            hasBlt ? ", blitter" : "");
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
