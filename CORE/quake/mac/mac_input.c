/* MegaMac Quake: keyboard and mouse.
 *
 * The keys: a task at every vertical blank compares the Macintosh's key map with what it
 * was and queues each change. A tap that begins and ends inside one slow frame arrives
 * as a press and a release (Quake's buttons handle both in one frame), which is what
 * ports that look at the keys once a frame lose.
 *
 * The mouse: a small routine in front of the ADB mouse's own service routine adds up the
 * raw counts (no acceleration, no screen edges) and passes every packet on, so the
 * Macintosh's hidden pointer goes on moving. It lives in the system heap and never goes
 * away before its neighbour: left behind by a crash, it only counts. */
#include <string.h>
#include <Events.h>
#include <Memory.h>
#include <Quickdraw.h>
#include <OSUtils.h>
#include "mac_quake.h"

#define LM_KeyMap   ((volatile unsigned char *)0x0174)
#define LM_MBState  (*(volatile unsigned char *)0x0172)

extern void Sys_Quit(void);

/* virtual key code -> Quake key (K_* or lower-case ASCII), by position of a US keyboard */
static const unsigned char keys[128] = {
/* 00 */ 'a','s','d','f','h','g','z','x','c','v', 0 ,'b','q','w','e','r',
/* 10 */ 'y','t','1','2','3','4','6','5','=','9','7','-','8','0',']','o',
/* 20 */ 'u','[','i','p', K_ENTER,'l','j','\'','k',';','\\',',','/','n','m','.',
/* 30 */ K_TAB, K_SPACE,'`', K_BACKSPACE, 0, K_ESCAPE, 0, K_ALT, K_SHIFT, 0, K_ALT, K_CTRL, 0, 0, 0, 0,
/* 40 */ 0,'.',0,'*',0,'+',0,0,0,0,0,'/', K_ENTER,0,'-',0,
/* 50 */ 0,'=', K_INS, K_END, K_DOWNARROW, K_PGDN, K_LEFTARROW,'5', K_RIGHTARROW, K_HOME,0, K_UPARROW, K_PGUP,0,0,0,
/* 60 */ K_F5, K_F6, K_F7, K_F3, K_F8, K_F9,0, K_F11,0, K_F12 /* F13 */,0,0,0, K_F10,0, K_F12,
/* 70 */ 0, K_PAUSE, K_INS, K_HOME, K_PGUP, K_DEL, K_F4, K_END, K_F2, K_PGDN, K_F1, K_LEFTARROW, K_RIGHTARROW, K_DOWNARROW, K_UPARROW,0
};

#define QSIZE 128                               /* a power of two */
static volatile struct { unsigned char key, down; } queue[QSIZE];
static volatile unsigned long qHead, qTail;
static unsigned char was[16], button;
static volatile int quitKeys;                    /* Command-Q was down */
static VBLTask vbl;
static int isOpen;

static void Put(int key, int down)
{
    if (!key || qHead - qTail >= QSIZE) return;
    queue[qHead & (QSIZE - 1)].key = key;
    queue[qHead & (QSIZE - 1)].down = down;
    qHead++;
}

static void Scan(void)
{
    int i, b, c, now;

    for (i = 0; i < 16; i++) {
        now = LM_KeyMap[i];
        c = now ^ was[i];
        if (!c) continue;
        was[i] = now;
        for (b = 0; b < 8; b++)
            if (c >> b & 1) Put(keys[i * 8 + b], now >> b & 1);
    }
    if ((was[0x37 >> 3] >> (0x37 & 7) & 1) && (was[0x0C >> 3] >> (0x0C & 7) & 1)) quitKeys = 1;
    now = !(LM_MBState & 0x80);
    if (now != button) {
        button = now;
        Put(K_MOUSE1, now);
    }
}

static void VBLProc(void)
{
    vbl.vblCount = 1;
    Scan();
}

/* ------------------------------------------------------------------ the mouse */
/* Entry (ADB service routine): a0 = the packet (a Pascal string), a1 = the completion
   routine, a2 = the data area, d0 = the command. */
__asm__(
"   .text\n"
"   .align 4\n"
"mouseStub:\n"
"   movem.l %d0-%d1/%a1,-(%sp)\n"
"   lea mouseData(%pc),%a1\n"
"   cmp.b #2,(%a0)\n"
"   jcs 1f\n"
"   move.b 1(%a0),%d0\n"                        /* button, dy (7 bits signed) */
"   add.b %d0,%d0\n"
"   asr.b #1,%d0\n"
"   ext.w %d0\n"
"   ext.l %d0\n"
"   add.l %d0,8(%a1)\n"
"   move.b 2(%a0),%d1\n"                        /* second button, dx */
"   add.b %d1,%d1\n"
"   asr.b #1,%d1\n"
"   ext.w %d1\n"
"   ext.l %d1\n"
"   add.l %d1,4(%a1)\n"
"1: movem.l (%sp)+,%d0-%d1/%a1\n"
"   move.l mouseData(%pc),-(%sp)\n"
"   rts\n"
"   .align 4\n"
"mouseData:\n"
"   .long 0,0,0\n"                              /* the original routine, dx, dy */
"mouseEnd:\n");
extern char mouseStub[], mouseData[], mouseEnd[];

typedef struct { void *orig; volatile long dx, dy; } MouseData;
static char         *stub;
static MouseData    *mouse;
static short         mouseAddr;
static ADBDataBlock  mouseInfo;

static inline short AdbCount(void)
{
    register short n __asm__("d0");
    __asm__ volatile(".word 0xA077" : "=r"(n) : : "d1", "d2", "a0", "a1", "cc");
    return n;
}
static inline short AdbGetInd(ADBDataBlock *b, short i)         /* -> the device's address */
{
    register ADBDataBlock *a __asm__("a0") = b;
    register short n __asm__("d0") = i;
    __asm__ volatile(".word 0xA078" : "+r"(n), "+r"(a) : : "d1", "d2", "a1", "cc", "memory");
    return n;
}
static inline short AdbSet(ADBSetInfoBlock *b, short addr)
{
    register ADBSetInfoBlock *a __asm__("a0") = b;
    register short n __asm__("d0") = addr;
    __asm__ volatile(".word 0xA07A" : "+r"(n), "+r"(a) : : "d1", "d2", "a1", "cc", "memory");
    return n;
}

static void MouseOpen(void)
{
    ADBSetInfoBlock set;
    short i, n = AdbCount(), addr;
    long size = mouseEnd - mouseStub;

    for (i = 1; i <= n; i++) {
        addr = AdbGetInd(&mouseInfo, i);
        if (addr > 0 && mouseInfo.origADBAddr == 3 && mouseInfo.dbServiceRtPtr) break;
    }
    if (i > n) { MacLog("no ADB mouse\n"); return; }
    stub = NewPtrSys(size);
    if (!stub) return;
    memcpy(stub, mouseStub, size);
    mouse = (MouseData *)(stub + (mouseData - mouseStub));
    mouse->orig = (void *)mouseInfo.dbServiceRtPtr;
    __asm__ volatile(".word 0xA0BD" : : : "d0", "d1", "d2", "a0", "a1", "cc", "memory");    /* _FlushCodeCache */
    mouseAddr = addr;
    set.siServiceRtPtr = (void *)stub;
    set.siDataAreaAddr = mouseInfo.dbDataAreaAddr;
    AdbSet(&set, addr);
    MacLog("ADB mouse at %d, handler %d\n", addr, mouseInfo.devType);
}

static void MouseClose(void)
{
    ADBDataBlock now;
    ADBSetInfoBlock set;
    short i, n = AdbCount();

    if (!stub) return;
    for (i = 1; i <= n; i++)
        if (AdbGetInd(&now, i) == mouseAddr && (char *)now.dbServiceRtPtr == stub) {
            set.siServiceRtPtr = mouseInfo.dbServiceRtPtr;
            set.siDataAreaAddr = mouseInfo.dbDataAreaAddr;
            AdbSet(&set, mouseAddr);
            DisposePtr(stub);
            break;
        }
    stub = NULL;
    mouse = NULL;
}

/* -------------------------------------------------------------- the engine's calls */
void MacInputOpen(void)
{
    int i;

    if (isOpen) return;
    isOpen = 1;
    for (i = 0; i < 16; i++) was[i] = LM_KeyMap[i];
    button = !(LM_MBState & 0x80);
    vbl.qType = 1;                              /* vType */
    vbl.vblAddr = (ProcPtr)VBLProc;
    vbl.vblCount = 1;
    vbl.vblPhase = 0;
    VInstall(&vbl);
    MouseOpen();
}

void MacInputClose(void)
{
    if (!isOpen) return;
    isOpen = 0;
    VRemove(&vbl);
    MouseClose();
}

void QG_SendKeyEvents(void)
{
    /* Command-Q, seen by the vertical blank task like the other keys; the events themselves
       are never read, so the queue is emptied here */
    if (quitKeys) Sys_Quit();
    FlushEvents(everyEvent, 0);
}

int QG_GetKey(int *down, int *key)
{
    if (qTail == qHead) return 0;
    *key = queue[qTail & (QSIZE - 1)].key;
    *down = queue[qTail & (QSIZE - 1)].down;
    qTail++;
    return 1;
}

void QG_GetMouseMove(int *x, int *y)
{
    static long lx, ly;
    long nx, ny;

    *x = *y = 0;
    if (!mouse) return;
    nx = mouse->dx;                             /* running sums, one longword read each: nothing to lock */
    ny = mouse->dy;
    *x = nx - lx;
    *y = ny - ly;
    lx = nx;
    ly = ny;
}

void QG_SetMouseMode(int raw)       { }

void QG_GetJoyAxes(float *axes)
{
    int i;

    for (i = 0; i < QUAKEGENERIC_JOY_MAX_AXES; i++) axes[i] = 0;
}
