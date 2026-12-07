/* MegaMac Quake: the engine's sys.h calls (in place of engine/sys_null.c) */
#include "quakedef.h"
#include "errno.h"
#include "quakegeneric.h"

qboolean isDedicated;

extern int  MacOpenRead(const char *path, short *ref, long *len);
extern int  MacOpenWrite(const char *path, short *ref);
extern void MacClose(short ref);
extern void MacSeek(short ref, long pos);
extern long MacRead(short ref, void *dst, long n);
extern long MacWrite(short ref, void *src, long n);
extern void MacLogV(const char *fmt, va_list ap);

/* a handle is the File Manager's reference number (never 0 or negative for a file) */
int Sys_FileOpenRead (char *path, int *hndl)
{
	short	ref;
	long	len;

	if (!MacOpenRead (path, &ref, &len))
	{
		*hndl = -1;
		return -1;
	}
	*hndl = ref;
	return len;
}

int Sys_FileOpenWrite (char *path)
{
	short	ref;

	if (!MacOpenWrite (path, &ref))
		Sys_Error ("Cannot create the file %s", path);
	return ref;
}

void Sys_FileClose (int handle)						{ MacClose (handle); }
void Sys_FileSeek (int handle, int position)		{ MacSeek (handle, position); }
int Sys_FileRead (int handle, void *dest, int count)	{ return MacRead (handle, dest, count); }
int Sys_FileWrite (int handle, void *data, int count)	{ return MacWrite (handle, data, count); }

int Sys_FileTime (char *path)
{
	short	ref;
	long	len;

	if (!MacOpenRead (path, &ref, &len))
		return -1;
	MacClose (ref);
	return 1;
}

void Sys_mkdir (char *path)
{
	QG_Mkdir (path);
}

void Sys_MakeCodeWriteable (unsigned long startaddr, unsigned long length)
{
}

void Sys_Error (char *error, ...)
{
	va_list	argptr;
	char	text[1024];

	va_start (argptr, error);
	vsnprintf (text, sizeof(text), error, argptr);
	va_end (argptr);
	QG_Error (text);
	exit (1);
}

void Sys_Printf (char *fmt, ...)
{
	va_list	argptr;

	va_start (argptr, fmt);
	MacLogV (fmt, argptr);
	va_end (argptr);
}

void Sys_Quit (void)
{
	Host_Shutdown ();
	exit (0);
}

double Sys_FloatTime (void)			{ return QG_FloatTime (); }
char *Sys_ConsoleInput (void)		{ return NULL; }
void Sys_Sleep (void)				{ }
void Sys_SendKeyEvents (void)		{ QG_SendKeyEvents (); }
void Sys_HighFPPrecision (void)		{ }
void Sys_LowFPPrecision (void)		{ }
