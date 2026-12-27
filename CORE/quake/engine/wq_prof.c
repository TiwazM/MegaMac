// wq_prof.c -- warpQuake instrumentation, see wq_prof.h

#include "quakedef.h"
#include "wq_prof.h"

unsigned long	wqp_ticks[WQP_COUNT];
unsigned long	wqp_calls[WQP_COUNT];
unsigned long	wqc_count[WQC_COUNT];
int				wqp_qcdepth;
unsigned long	wqc_particlepeak;

qboolean		wqp_crcon;
qboolean		wqp_phases;

// -crc: a CRC-32 over every frame shown.  With a fixed host_framerate a
// timedemo renders the same frames on any machine at any speed, so two
// builds that print the same CRC drew the same pixels.
static unsigned long	crcTable[256];
static unsigned long	crcAll;         // CRC of the frames' CRCs
static unsigned long	crcFrames;
static unsigned long	crcSound;       // CRC of the mixed sound (-sndtest)
static unsigned long	crcSoundBytes;
static FILE				*crcFile;       // -crcfile: one line per frame
static unsigned long	crcDump;        // -crcdump <n>: frame n to a file

static qboolean	resetPending;
static qboolean	sampling;
static double	timerCostTicks;     // one QG_Ticks() call, in ticks

extern cvar_t	host_framerate;		// host.c

#define DEFAULT_LOG		"RAM:WarpQuake_prof.txt"
#define DEFAULT_SAMPLES	"RAM:WarpQuake.wprf"

// The report tree: depth is the indent.  A row with a "minus" list is
// derived: its own phase minus the listed ones (what is left inside it).
typedef struct
{
	int			depth;
	const char	*name;
	int			phase;
	int			minus[3];           // up to 3; -1 ends a shorter list
} wqp_row_t;

#define NONE	{-1}

static const wqp_row_t rows[] =
{
	{0, "input + console commands",	WQP_INPUT,		NONE},
	{0, "server",					WQP_SERVER,		NONE},
	{1, "QuakeC",					WQP_QC,			NONE},
	{0, "client (parse messages)",	WQP_CLIENT,		NONE},
	{0, "screen",					WQP_SCREEN,		NONE},
	{1, "3D view (R_RenderView)",	WQP_RENDER,		NONE},
	{2, "setup + mark leaves",		WQP_R_SETUP,	NONE},
	{2, "world BSP + edges",		WQP_R_WORLD,	NONE},
	{2, "brush models",				WQP_R_BMODELS,	NONE},
	{2, "scan edges (all)",			WQP_R_SCAN,		NONE},
	{3, "edge sort + span gen",		WQP_R_SCAN,		{WQP_D_SURFS, -1}},
	{3, "draw surfaces",			WQP_D_SURFS,	NONE},
	{4, "surface cache build",		WQP_D_CACHE,	NONE},
	{4, "spans, z, sky, water",		WQP_D_SURFS,	{WQP_D_CACHE, -1}},
	{2, "alias models + sprites",	WQP_R_ENTS,		NONE},
	{2, "view model",				WQP_R_VIEWMODEL, NONE},
	{2, "particles",				WQP_R_PARTICLES, NONE},
	{2, "underwater warp",			WQP_R_WARP,		NONE},
	{1, "2D: HUD, console, menu",	WQP_SCREEN,		{WQP_RENDER, WQP_BLIT, WQP_CRC}},
	{1, "blit to display",			WQP_BLIT,		NONE},
	{1, "frame CRC (-crc)",			WQP_CRC,		NONE},
	{0, "sound",					WQP_SOUND,		NONE},
	{0, "rest of the frame",		WQP_FRAME,		{WQP_INPUT, WQP_SERVER, WQP_CLIENT}},
};

static void CRCInit (void)
{
	unsigned long	c;
	int				i, k;

	for (i = 0 ; i < 256 ; i++)
	{
		c = i;
		for (k = 0 ; k < 8 ; k++)
			c = (c & 1) ? 0xEDB88320UL ^ (c >> 1) : c >> 1;
		crcTable[i] = c;
	}
}

static unsigned long CRCUpdate (unsigned long crc, const unsigned char *p, int n)
{
	while (n-- > 0)
		crc = crcTable[(crc ^ *p++) & 0xFF] ^ (crc >> 8);
	return crc;
}

// The sound mixer's output, block by block as it is written (snd_mix.c),
// for checking a mixer change under -sndtest -crc.
void WQP_SoundCRC (const void *buf, int bytes)
{
	crcSound = CRCUpdate (crcSound, buf, bytes);
	crcSoundBytes += bytes;
}

void WQP_FrameCRC (const unsigned char *buf, int width, int height, int rowbytes)
{
	unsigned long	crc = 0xFFFFFFFFUL;
	unsigned char	be[4];
	int				y;

	for (y = 0 ; y < height ; y++)
		crc = CRCUpdate (crc, buf + y * rowbytes, width);
	crc ^= 0xFFFFFFFFUL;

	be[0] = crc >> 24; be[1] = crc >> 16; be[2] = crc >> 8; be[3] = crc;
	crcAll = CRCUpdate (crcAll, be, 4);
	crcFrames++;
	if (crcFile)
		fprintf (crcFile, "%lu %08lx\n", crcFrames, crc);

	// the raw 8-bit frame, to find what differs where two CRCs disagree
	if (crcDump && crcFrames % crcDump == 0)	// MegaMac: every n-th frame
	{
		FILE	*f = fopen (va ("%s/frame%lu.raw", com_gamedir, crcFrames), "wb");

		if (f)
		{
			for (y = 0 ; y < height ; y++)
				fwrite (buf + y * rowbytes, 1, width, f);
			fclose (f);
		}
	}
}

static void Reset (void)
{
	memset (wqp_ticks, 0, sizeof(wqp_ticks));
	memset (wqp_calls, 0, sizeof(wqp_calls));
	memset (wqc_count, 0, sizeof(wqc_count));
	wqp_qcdepth = 0;
	wqc_particlepeak = 0;
	{
		extern unsigned long	r_projhits, r_projmisses;
		r_projhits = r_projmisses = 0;
	}
	crcAll = 0xFFFFFFFFUL;
	crcFrames = 0;
	crcSound = 0xFFFFFFFFUL;
	crcSoundBytes = 0;
	if (crcFile)
		rewind (crcFile);
}

// What one timer read costs, so the report can say how much it disturbs.
static void CalibrateTimer (void)
{
	unsigned long	t0, t1;
	int				i;

	t0 = QG_Ticks ();
	for (i = 0 ; i < 1000 ; i++)
		QG_Ticks ();
	t1 = QG_Ticks ();
	timerCostTicks = (double)(t1 - t0) / 1000.0;
}

static double PhaseTicks (const wqp_row_t *r)
{
	double	t;
	int		i;

	t = (double)wqp_ticks[r->phase];
	for (i = 0 ; i < 3 && r->minus[i] >= 0 ; i++)
		t -= (double)wqp_ticks[r->minus[i]];
	// "rest of the frame" also leaves out the screen and sound
	if (r->phase == WQP_FRAME)
		t -= (double)wqp_ticks[WQP_SCREEN] + (double)wqp_ticks[WQP_SOUND];
	return t;
}

static void Out (FILE *f, char *fmt, ...)
{
	va_list		argptr;
	char		text[256];

	va_start (argptr, fmt);
	vsnprintf (text, sizeof(text), fmt, argptr);
	va_end (argptr);
	Con_Printf ("%s", text);
	if (f)
	{
		char	*c;

		for (c = text ; *c ; c++)		// MegaMac: the Macintosh's line ends
			if (*c == '\n')
				*c = '\r';
		fputs (text, f);
	}
}

static void Report (const char *logpath)
{
	FILE			*f = NULL;
	unsigned long	frames;
	double			rate, frameMs, msPerTick, t, pixels;
	unsigned long	reads;
	int				i;
	const wqp_row_t	*r;

	frames = wqp_calls[WQP_FRAME];
	if (!frames)
	{
		Con_Printf ("prof: no frames measured\n");
		return;
	}
	if (logpath)
		f = fopen (logpath, "w");

	rate = (double)QG_TickRate ();
	msPerTick = 1000.0 / rate;
	frameMs = (double)wqp_ticks[WQP_FRAME] * msPerTick / frames;
	// the 3D view, not the screen: the status bar is not rendered in 3D
	pixels = (double)r_refdef.vrect.width * r_refdef.vrect.height;

	Out (f, "---- MegaMac Quake " MMQ_VERSION ": %lu frames, %.2f ms/frame (%.1f fps) ----\n",
			frames, frameMs, 1000.0 / frameMs);
#if MEGAMAC
	{
		extern cvar_t	r_halflines;
		Out (f, "%dx%d (3D view %dx%d%s), %s\n", vid.width, vid.height,
				r_refdef.vrect.width, r_refdef.vrect.height,
				!r_halflines.value ? "" : r_halflines.value >= 2 ? ", half lines + black" : ", half lines",
				QG_VideoInfo ());
		if (r_halflines.value)
			pixels /= 2;
	}
#else
	Out (f, "%dx%d (3D view %dx%d), %s\n", vid.width, vid.height,
			r_refdef.vrect.width, r_refdef.vrect.height, QG_VideoInfo ());
#endif
	if (!wqp_phases)
		Out (f, "(phase timers off: run with -prof for the breakdown)\n");
	else
		Out (f, "%-30s %8s %6s %7s\n", "phase", "ms/frm", "%", "calls");
	for (r = rows ; wqp_phases && r < rows + sizeof(rows)/sizeof(rows[0]) ; r++)
	{
		char	name[40];

		t = PhaseTicks (r) * msPerTick / frames;
		sprintf (name, "%*s%s", r->depth * 2, "", r->name);
		if (r->minus[0] >= 0 || r->phase == WQP_FRAME)
			Out (f, "%-30s %8.2f %5.1f%%\n", name, t, 100.0 * t / frameMs);
		else
			Out (f, "%-30s %8.2f %5.1f%% %7.1f\n", name, t, 100.0 * t / frameMs,
					(double)wqp_calls[r->phase] / frames);
	}

	Out (f, "-- work per frame\n");
	Out (f, "world span pixels   %8.0f  (%.2fx the 3D view; 1 B each + 1 B texel read)\n",
			(double)wqc_count[WQC_SPAN_PIXELS] / frames, (double)wqc_count[WQC_SPAN_PIXELS] / frames / pixels);
	Out (f, "world spans         %8.0f  (%.1f pixels each)\n", (double)wqc_count[WQC_SPANS] / frames,
			wqc_count[WQC_SPANS] ? (double)wqc_count[WQC_SPAN_PIXELS] / wqc_count[WQC_SPANS] : 0.0);
	Out (f, "z-buffer words      %8.0f  (2 B each)\n", (double)wqc_count[WQC_ZSPAN_PIXELS] / frames);
	Out (f, "water/lava pixels   %8.0f\n", (double)wqc_count[WQC_TURB_PIXELS] / frames);
	Out (f, "alias span pixels   %8.0f  (tested against z; not all are written)\n",
			(double)wqc_count[WQC_POLY_PIXELS] / frames);
	Out (f, "surface cache       %8.1f blocks, %.1f KB built\n",
			(double)wqc_count[WQC_CACHE_BUILDS] / frames, wqc_count[WQC_CACHE_BYTES] / 1024.0 / frames);
	Out (f, "blit                %8.1f KB\n", wqc_count[WQC_BLIT_BYTES] / 1024.0 / frames);
	{
		extern unsigned long	r_projhits, r_projmisses;
		Out (f, "world vertices      %8.1f projected, %.1f reused\n",
				(double)r_projmisses / frames, (double)r_projhits / frames);
	}
	{
		extern int	r_numparticles;
		Out (f, "particles           %8.1f active, %lu at most (limit %d)\n",
				(double)wqc_count[WQC_PARTICLES] / frames, wqc_particlepeak, r_numparticles);
	}

	reads = 2 * frames;
	if (wqp_phases)
		for (i = 0 ; i < WQP_COUNT ; i++)
			if (i != WQP_FRAME)
				reads += 2 * wqp_calls[i];
	Out (f, "-- timer: %.0f Hz, %.2f us/read, %.1f reads/frame = %.3f ms/frame (%.2f%%) of overhead\n",
			rate, timerCostTicks * 1000.0 * msPerTick, (double)reads / frames,
			timerCostTicks * reads / frames * msPerTick, 100.0 * timerCostTicks * reads / frames * msPerTick / frameMs);

	if (wqp_crcon)
		Out (f, "-- frame CRC-32: %08lx over %lu frames%s\n", crcAll ^ 0xFFFFFFFFUL, crcFrames,
				host_framerate.value > 0 ? "" : " (host_framerate is 0: not reproducible)");
	if (wqp_crcon && crcSoundBytes)
		Out (f, "-- sound CRC-32: %08lx over %lu bytes\n", crcSound ^ 0xFFFFFFFFUL, crcSoundBytes);

	if (f)
	{
		fclose (f);
		Con_Printf ("prof: written to %s\n", logpath);
	}
}

static const char *ArgValue (const char *name, const char *def)
{
	int	i = COM_CheckParm ((char *)name);

	if (i && i < com_argc - 1)
		return com_argv[i+1];
	return def;
}

static void SampleStart (void)
{
	if (sampling)
		return;
	sampling = QG_SampleStart ();
	Con_Printf (sampling ? "profsample: sampling\n" : "profsample: could not start\n");
}

static void SampleStop (void)
{
	const char		*path;
	unsigned long	n;

	if (!sampling)
		return;
	sampling = false;
	path = ArgValue ("-samplefile", DEFAULT_SAMPLES);
	n = QG_SampleStop (path);
	Con_Printf ("profsample: %lu samples written to %s\n", n, path);
}

static void Prof_f (void)
{
	Report (Cmd_Argc () > 1 ? Cmd_Argv (1) : NULL);
}

static void ProfReset_f (void)
{
	resetPending = true;
}

// membench: what the board's memory costs, per access pattern (amiga_bench.c)
static void MemBench_f (void)
{
	const char	*text = QG_MemBench ();
	FILE		*f;

	Con_Printf ("%s", text);
	f = fopen ("membench.txt", "w");
	if (f)
	{
		fputs (text, f);
		fclose (f);
		Con_Printf ("membench: written to RAM:WarpQuake_membench.txt\n");
	}
}

static void ProfSample_f (void)
{
	if (Cmd_Argc () > 1 && !Q_strcmp (Cmd_Argv (1), "stop"))
		SampleStop ();
	else
		SampleStart ();
}

// MegaMac: "bench [demo]" - a timedemo with the phase timers on; the table goes to the
// console and to profile.txt next to the pak files
static void Bench_f (void)
{
	wqp_phases = true;
	Cbuf_AddText (va ("timedemo %s\n", Cmd_Argc () > 1 ? Cmd_Argv (1) : "demo1"));
}

#if MEGAMAC
qboolean		wqp_hitch;
unsigned long	wqh_pal, wqh_palticks, wqh_prints;
int				wqh_flash;
static unsigned long	wqh_loads, wqh_loadbytes;
static char				wqh_names[80];
static unsigned long	hlast[WQP_COUNT], hcache;
static double			havg;
static int				hframes;

void WQP_HitchLoad (const char *name, int bytes)
{
	if (!wqp_hitch)
		return;
	wqh_loads++;
	wqh_loadbytes += bytes;
	if (strlen (wqh_names) + strlen (name) + 2 < sizeof (wqh_names))
	{
		strcat (wqh_names, " ");
		strcat (wqh_names, name);
	}
}

static char		hbuf[30000];		// written at the exit: id1/hitches.txt
static int		hlen, hfull;
#define HFRAMES	24000				// the frame lines stop here, the summary gets the rest

unsigned long	wqh_steps, wqh_stmts, wqh_bcalls, wqh_traces, wqh_hnodes, wqh_links;
unsigned long	wqh_bicount[128];
unsigned long	wqh_tclients, wqh_tphys, wqh_tsend;
static double	hs_frames, hs_sv, hs_qc, hs_rc, hs_ph, hs_se, hs_all;	// the session, frames with a server
static double	hs_steps, hs_stmts, hs_bcalls, hs_traces, hs_hnodes, hs_links;

static void HPrintf (const char *fmt, ...)
{
	va_list		ap;
	char		line[400];
	int			n;

	if (hfull)
		return;
	va_start (ap, fmt);
	n = vsprintf (line, fmt, ap);
	va_end (ap);
	if (hlen + n + 40 >= (fmt[0] == '%' && fmt[1] == 'c' ? HFRAMES : (int)sizeof (hbuf)))
	{
		strcpy (hbuf + hlen, "-- full\n");
		hlen += strlen (hbuf + hlen);
		hfull = 1;
		return;
	}
	memcpy (hbuf + hlen, line, n);
	hlen += n;
}

// the session's server: per frame, and the builtins and QuakeC functions that ran the most
static void HitchSummary (void)
{
	int		i, j, best, n;
	static int	done[1024];
	double	fr = hs_frames ? hs_frames : 1;

	hfull = 0;
	HPrintf ("-- the server, %.0f frames: %.1f ms of %.1f (qc %.1f; clients %.1f physics %.1f send %.1f), "
			"%.2f steps, %.0f statements, %.0f builtin calls, %.0f traces, %.0f hull nodes, %.0f links a frame\n",
			hs_frames, hs_sv / fr, hs_all / fr, hs_qc / fr, hs_rc / fr, hs_ph / fr, hs_se / fr,
			hs_steps / fr, hs_stmts / fr, hs_bcalls / fr, hs_traces / fr, hs_hnodes / fr, hs_links / fr);
	if (!progs || !pr_functions)
		return;
	HPrintf ("builtins a frame:");
	for (n = 0 ; n < 15 ; n++)
	{
		best = -1;
		for (i = 1 ; i < 128 ; i++)
			if (wqh_bicount[i] && (best < 0 || wqh_bicount[i] > wqh_bicount[best]))
				best = i;
		if (best < 0)
			break;
		for (j = 0 ; j < progs->numfunctions && pr_functions[j].first_statement != -best ; j++)
			;
		HPrintf (" %s %.1f", j < progs->numfunctions ? pr_strings + pr_functions[j].s_name : "?",
				wqh_bicount[best] / fr);
		wqh_bicount[best] = 0;
	}
	HPrintf ("\nQuakeC statements a frame:");
	for (n = 0 ; n < 20 ; n++)
	{
		best = -1;
		for (i = 0 ; i < progs->numfunctions && i < 1024 ; i++)
			if (!done[i] && pr_functions[i].profile && (best < 0 || pr_functions[i].profile > pr_functions[best].profile))
				best = i;
		if (best < 0)
			break;
		done[best] = 1;
		HPrintf (" %s %.0f", pr_strings + pr_functions[best].s_name, pr_functions[best].profile / fr);
	}
	HPrintf ("\n");
}

static void HitchWrite (void)
{
	FILE	*f;
	int		i;

	HitchSummary ();
	f = fopen (va ("%s/hitches.txt", com_gamedir), "w");

	for (i = 0 ; i < hlen ; i++)		// the Macintosh's line ends, as Out's
		if (hbuf[i] == '\n')
			hbuf[i] = '\r';
	if (f)
	{
		fwrite (hbuf, 1, hlen, f);
		fclose (f);
	}
}

void WQP_HitchFrame (void)
{
	double		d[WQP_COUNT], ms, scale = 1000.0 / QG_TickRate ();
	int			p, flash;

	if (!wqp_hitch)
		return;
	for (p = 0 ; p < WQP_COUNT ; p++)
	{
		d[p] = (wqp_ticks[p] - hlast[p]) * scale;
		hlast[p] = wqp_ticks[p];
	}
	ms = d[WQP_FRAME];
	{	// the frame's QuakeC statements: the functions' profile counters (a counter a
		// statement in the interpreter cost a store in its loop)
		static unsigned long	last;
		unsigned long			n = 0;

		if (progs)
			for (p = 0 ; p < progs->numfunctions ; p++)
				n += pr_functions[p].profile;
		wqh_stmts = n >= last ? n - last : n;		// new progs (a map) start at 0
		last = n;
	}
	flash = wqh_flash > 0;
	if (flash)
		wqh_flash--;
	if ((hframes > 30 && ms > 1.5 * havg && ms > havg + 15) || flash)
	{
		// one line a frame, so that the file stays small enough for SimpleText (32 KB)
		HPrintf ("%c %d %.0f/%.0f sv%.1f qc%.1f cl%.1f 3d%.1f 2d%.1f bl%.1f sn%.1f r%.1f pal%lu/%.2f ld%lu pr%lu cb%lu",
				flash ? 'P' : 'H', host_framecount, ms, havg, d[WQP_SERVER], d[WQP_QC], d[WQP_CLIENT],
				d[WQP_RENDER], d[WQP_SCREEN] - d[WQP_RENDER] - d[WQP_BLIT] - d[WQP_CRC], d[WQP_BLIT],
				d[WQP_SOUND], ms - d[WQP_INPUT] - d[WQP_SERVER] - d[WQP_CLIENT] - d[WQP_SCREEN] - d[WQP_SOUND],
				wqh_pal, wqh_palticks * scale, wqh_loads, wqh_prints, wqc_count[WQC_CACHE_BUILDS] - hcache);
		if (!flash)			// a slow frame of its own: where in the 3D view
			HPrintf ("%c(wo%.1f bm%.1f sc%.1f ca%.1f en%.1f vm%.1f pa%.1f)", ' ', d[WQP_R_WORLD], d[WQP_R_BMODELS],
					d[WQP_R_SCAN], d[WQP_D_CACHE], d[WQP_R_ENTS], d[WQP_R_VIEWMODEL], d[WQP_R_PARTICLES]);
		if (wqh_steps)		// the server: steps, QuakeC statements, builtins, traces, hull nodes, links; ms
			HPrintf ("%c[st%lu qs%lu bi%lu tr%lu hn%lu ln%lu rc%.1f ph%.1f se%.1f]", ' ', wqh_steps, wqh_stmts,
					wqh_bcalls, wqh_traces, wqh_hnodes, wqh_links, wqh_tclients * scale, wqh_tphys * scale,
					wqh_tsend * scale);
		HPrintf ("%s%s\n", wqh_loads ? " " : "", wqh_loads ? wqh_names : "");
	}
	if (wqh_steps && !wqh_loads && ms < 1000)	// play, not a map's or a model's loading
	{
		hs_frames++;
		hs_all += ms;
		hs_sv += d[WQP_SERVER];
		hs_qc += d[WQP_QC];
		hs_rc += wqh_tclients * scale;
		hs_ph += wqh_tphys * scale;
		hs_se += wqh_tsend * scale;
		hs_steps += wqh_steps;
		hs_stmts += wqh_stmts;
		hs_bcalls += wqh_bcalls;
		hs_traces += wqh_traces;
		hs_hnodes += wqh_hnodes;
		hs_links += wqh_links;
	}
	wqh_steps = wqh_stmts = wqh_bcalls = wqh_traces = wqh_hnodes = wqh_links = 0;
	wqh_tclients = wqh_tphys = wqh_tsend = 0;
	if (hframes++ < 30)
		havg = havg ? havg + (ms - havg) / 4 : ms;
	else
		havg += ((ms < 2 * havg ? ms : 2 * havg) - havg) / 16;
	hcache = wqc_count[WQC_CACHE_BUILDS];
	wqh_pal = wqh_palticks = wqh_prints = wqh_loads = wqh_loadbytes = 0;
	wqh_names[0] = 0;
}
#endif

void WQP_Init (void)
{
	Cmd_AddCommand ("bench", Bench_f);
	Cmd_AddCommand ("prof", Prof_f);
	Cmd_AddCommand ("profreset", ProfReset_f);
	Cmd_AddCommand ("profsample", ProfSample_f);
	Cmd_AddCommand ("membench", MemBench_f);
	CalibrateTimer ();
	CRCInit ();
	wqp_crcon = COM_CheckParm ("-crc") != 0;
	wqp_phases = COM_CheckParm ("-prof") != 0;
#if MEGAMAC
	wqp_hitch = COM_CheckParm ("-hitch") != 0;
	if (wqp_hitch)
	{
		wqp_phases = true;			// the phase timers: ~0.4 ms a frame on the MegaMac
		HPrintf ("hitches: H = a frame 1.5x the average and 15 ms over it, P = the 12 frames after a pickup\n"
				"frame ms/avg, ms: sv server (qc QuakeC) cl client 3d view 2d HUD bl blit sn sound r rest;\n"
				"pal palette changes/ms, ld files read, pr prints, cb cache blocks built\n");
		atexit (HitchWrite);
	}
#endif
	if (wqp_crcon && COM_CheckParm ("-crcfile") && COM_CheckParm ("-crcfile") < com_argc - 1)
		crcFile = fopen (com_argv[COM_CheckParm ("-crcfile") + 1], "w");
	crcDump = (unsigned long)Q_atoi ((char *)ArgValue ("-crcdump", "0"));
	Reset ();
}

void WQP_FrameStart (void)
{
	if (resetPending)
	{
		resetPending = false;
		Reset ();
	}
}

void WQP_TimedemoCommand (void)
{
	// _Host_Frame calls rand() on every pass, filtered-out ones included,
	// so how many calls came before depends on the machine's speed.  The
	// particles draw from it: reseed, or no two runs render alike.
	if (wqp_crcon)
		srand (0);
}

void WQP_TimedemoStart (void)
{
	// mid-frame: the reset waits for the next frame to begin
	resetPending = true;
	if (COM_CheckParm ("-sample"))
		SampleStart ();
}

void WQP_TimedemoEnd (void)
{
	SampleStop ();
	// MegaMac: next to the game data, for reading back on the MEGA65's side
	Report (ArgValue ("-proflog", va ("%s/profile.txt", com_gamedir)));
	if (crcFile)
	{
		fclose (crcFile);
		crcFile = NULL;
	}
}
