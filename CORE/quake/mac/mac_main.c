/* MegaMac Quake: the start, the options file, the clock, errors and the end.
 *
 * The FPU runs with FPCR = extended precision, ROUND TO ZERO, for the whole program: a
 * plain FMOVE.L FPn,Dn then truncates as a C cast wants (fintrz.py and the assembly
 * files rely on it; a 68040 has no FINTRZ). */
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <Quickdraw.h>
#include <Fonts.h>
#include <Windows.h>
#include <Dialogs.h>
#include <Menus.h>
#include <Events.h>
#include <Memory.h>
#include <Gestalt.h>
#include <Files.h>
#include <ToolUtils.h>
#include "mac_quake.h"

#define STACK_SIZE  (640L * 1024)       /* R_EdgeDrawing alone keeps ~140 KB of edges and surfaces there */

extern void Sys_Quit(void);
void QG_Create(int argc, char *argv[]);
void QG_Tick(double duration);

static int    optArgc;
static char  *optArgv[64];
static char   optText[2048];
static FILE  *logFile;
static int    inited, closing;

/* ------------------------------------------------------------------ the log */
static int    logBuffered;                /* -hitch: written at the exit, not a flush a line */

void MacLogV(const char *fmt, va_list ap)
{
    if (!logFile) return;
    vfprintf(logFile, fmt, ap);
    if (!logBuffered) fflush(logFile);
}

void MacLog(const char *fmt, ...)
{
    va_list ap;

    va_start(ap, fmt);
    MacLogV(fmt, ap);
    va_end(ap);
}

/* ---------------------------------------------------------------- the clock */
static double timeBase;

static inline unsigned long Micros(unsigned long *hi)
{
    register unsigned long lo __asm__("d0");
    register unsigned long h __asm__("a0");
    __asm__ volatile(".word 0xA193" : "=r"(lo), "=r"(h) : : "d1", "a1", "cc");   /* _Microseconds */
    *hi = h;
    return lo;
}

double QG_FloatTime(void)
{
    unsigned long hi, lo = Micros(&hi);

    return ((double)hi * 4294967296.0 + (double)lo) * 1e-6 - timeBase;
}

unsigned long QG_Ticks(void)    { unsigned long hi; return Micros(&hi); }
unsigned long QG_TickRate(void) { return 1000000; }

/* ------------------------------------------------------------------ the FPU */
void MacSetFPU(void)
{
    __asm__ volatile("fmove.l %0,%%fpcr" : : "d"(0x10L));
}

/* -------------------------------------------------------------- the options */
/* "Quake Options", a text file next to the application (or the data): the command line
   a PC would give, e.g.   -mem 20 +map e1m1 */
static void ReadOptions(void)
{
    static const char *const dirs[2] = { "", macBaseDir };
    char path[300], *p;
    FILE *f = NULL;
    int i, n;

    optArgv[0] = "Quake";
    optArgc = 1;
    for (i = 0; i < 2 && !f; i++) {
        unsigned char m[256];
        sprintf(path, "%sQuake Options", dirs[i]);
        MacPath(path, m);
        m[m[0] + 1] = 0;
        f = fopen((char *)m + 1, "rb");
    }
    if (!f) return;
    n = fread(optText, 1, sizeof optText - 1, f);
    fclose(f);
    optText[n > 0 ? n : 0] = 0;
    for (p = optText; *p && optArgc < 63; ) {
        while (*p && *p <= ' ') *p++ = 0;
        if (!*p) break;
        if (*p == '"') {
            optArgv[optArgc++] = ++p;
            while (*p && *p != '"') p++;
            if (*p) *p++ = 0;
        } else {
            optArgv[optArgc++] = p;
            while (*p > ' ' || (unsigned char)*p > 127) p++;
        }
    }
}

int MacOption(const char *name)
{
    int i;

    for (i = 1; i < optArgc; i++)
        if (!strcmp(optArgv[i], name)) return i;
    return 0;
}

const char *QG_BaseDir(void)    { return macBaseDir; }

/* ------------------------------------------------------------ the end, errors */
static void Cleanup(void)
{
    if (closing) return;
    closing = 1;
    QG_SoundShutdown();
    MacInputClose();
    MacVideoClose();
    FlushEvents(everyEvent, 0);
    if (logFile) fclose(logFile);
    logFile = NULL;
    MacFlushVolumes();
}

void QG_Quit(void)  { Cleanup(); }

static void Message(const char *msg)
{
    unsigned char s[256];
    int n = strlen(msg);

    if (n > 255) n = 255;
    s[0] = n;
    memcpy(s + 1, msg, n);
    ParamText(s, "\p", "\p", "\p");
    InitCursor();
    StopAlert(128, NULL);
}

void QG_Error(const char *msg)
{
    MacLog("ERROR: %s\n", msg);
    Cleanup();
    if (inited) Message(msg);
}

/* no sampling profiler here: CORE/tools/pcprof.py samples the PC from outside */
int QG_SampleStart(void)                        { return 0; }
unsigned long QG_SampleStop(const char *path)   { return 0; }
const char *QG_MemBench(void)                   { return "no memory benchmark in this port\n"; }

/* ------------------------------------------------------------------ the game */
void MacGame(void)
{
    double last, now;
    long cpu = 0, fpu = 0;
    int i;

    MacSetFPU();
    InitGraf(&qd.thePort);
    InitFonts();
    InitWindows();
    InitMenus();
    TEInit();
    InitDialogs(NULL);
    InitCursor();
    FlushEvents(everyEvent, 0);
    inited = 1;

    Gestalt(gestaltProcessorType, &cpu);
    Gestalt(gestaltFPUType, &fpu);
    if (cpu < gestalt68040 || fpu == 0) {
        Message("This Quake needs a 68040 with its floating-point unit.");
        return;
    }
    if (!MacFindData()) {
        Message("Quake's data is missing: put the folder \"id1\" with pak0.pak (and pak1.pak) "
                "next to this application, or in a folder \"Quake\" on any disk.");
        return;
    }
    atexit(Cleanup);
    ReadOptions();
    if (MacOption("-log")) {
        char path[300];
        sprintf(path, "%sQuake Log", macBaseDir);
        logFile = Mac_fopen(path, "w");
        /* a flush a line writes to the disk at every console message (an item picked up
           prints one): with -hitch the log is kept in memory and written when Quake quits */
        if (logFile && MacOption("-hitch") && setvbuf(logFile, NULL, _IOFBF, 512 * 1024) == 0)
            logBuffered = 1;
    }
    MacLog("MegaMac Quake " MMQ_VERSION ": data in \"%s\", %ld KB of stack, code at %p\n", macBaseDir, StackSpace() / 1024, MacGame);
    for (i = 1; i < optArgc; i++) MacLog(" %s", optArgv[i]);
    MacLog("\n");

    timeBase = QG_FloatTime() - 1.0;
    QG_Create(optArgc, optArgv);
    last = QG_FloatTime();
    for (;;) {
        now = QG_FloatTime();
        QG_Tick(now - last);
        last = now;
    }
}

int main(void)
{
    SetApplLimit((Ptr)(*(long *)0x0130 /* ApplLimit */ - STACK_SIZE));
    MaxApplZone();
    MoreMasters(); MoreMasters();
    /* a 16-byte aligned stack: every push, pop and call frame stays inside its cache line */
    __asm__ volatile(
        "move.l %%sp,%%d3\n\t"
        "move.l %%sp,%%d0\n\t"
        "and.l #-16,%%d0\n\t"
        "move.l %%d0,%%sp\n\t"
        "jsr MacGame\n\t"
        "move.l %%d3,%%sp" : : : "d0", "d1", "d3", "a0", "a1", "fp0", "fp1", "cc", "memory");
    return 0;
}
