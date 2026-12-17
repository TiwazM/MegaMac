/* MegaMac Quake: the engine's view of the Macintosh C library glue (quakedef.h includes it) */
#ifndef MAC_ENGINE_H
#define MAC_ENGINE_H
#define MMQ_VERSION "1.0"      /* also in mac_quake.h and quake.r's 'vers' (release.sh checks) */
#include <stdio.h>
FILE *Mac_fopen(const char *path, const char *mode);    /* "id1/config.cfg" -> ":id1:config.cfg" */
#define fopen Mac_fopen
#endif
