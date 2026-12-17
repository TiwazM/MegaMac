/* MegaMac Quake: what the Macintosh platform files share. The engine sees only
 * quakegeneric.h (the QG_* calls) and mac_engine.h; the Toolbox headers and Quake's never
 * meet in one file. */
#ifndef MAC_QUAKE_H
#define MAC_QUAKE_H
#define MMQ_VERSION "1.0"      /* also in mac_engine.h and quake.r's 'vers' (release.sh checks) */

#include "quakegeneric.h"

/* mac_main.c */
void MacLog(const char *fmt, ...);              /* the log file (option -log), else nothing */
void MacSetFPU(void);                           /* FPCR = extended precision, round to zero */
#include <stdio.h>
FILE *Mac_fopen(const char *path, const char *mode);
int  MacOption(const char *name);               /* 1 if "name" is among the options */

/* mac_file.c */
void MacPath(const char *in, unsigned char *out);       /* C path with '/' -> a Pascal Mac path */
int  MacFindData(void);                         /* look for id1:pak0.pak; 0 = nowhere */
extern char macBaseDir[256];
void MacFlushVolumes(void);                     /* settings and saved games to the disk */

/* mac_vid.c */
void MacVideoClose(void);

/* mac_input.c */
void MacInputOpen(void);
void MacInputClose(void);

/* mac_blit.s */
void MacMove16(const void *src, void *dst, long bytes);                       /* all 16-byte aligned */
void MacBlit2x(const void *src, void *dst, long srcrow, long dstrow, long width, long rows, long twice);
extern unsigned short macDupTable[256];

#endif
