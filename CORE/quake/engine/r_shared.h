/*
Copyright (C) 1996-1997 Id Software, Inc.

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  

See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.

*/
// r_shared.h: general refresh-related stuff shared between the refresh and the
// driver

// FIXME: clean up and move into d_iface.h

#ifndef _R_SHARED_H_
#define _R_SHARED_H_

#define	MAXVERTS	16					// max points in a surface polygon
#define MAXWORKINGVERTS	(MAXVERTS+4)	// max points in an intermediate
										//  polygon (while processing)
// !!! if this is changed, it must be changed in d_ifacea.h too !!!
#define	MAXHEIGHT		1024
#define	MAXWIDTH		1280
#define MAXDIMENSION	((MAXHEIGHT > MAXWIDTH) ? MAXHEIGHT : MAXWIDTH)

#define SIN_BUFFER_SIZE	(MAXDIMENSION+CYCLE)

#define INFINITE_DISTANCE	0x10000		// distance that's always guaranteed to
										//  be farther away than anything in
										//  the scene

//===================================================================

extern void	R_DrawLine (polyvert_t *polyvert0, polyvert_t *polyvert1);

extern int		cachewidth;
extern pixel_t	*cacheblock;
extern int		screenwidth;

extern	float	pixelAspect;

extern int		r_drawnpolycount;

extern cvar_t	r_clearcolor;

extern int	sintable[SIN_BUFFER_SIZE];
extern int	intsintable[SIN_BUFFER_SIZE];

extern	vec3_t	vup, base_vup;
extern	vec3_t	vpn, base_vpn;
extern	vec3_t	vright, base_vright;
extern	entity_t		*currententity;

#define NUMSTACKEDGES		2400
#define	MINEDGES			NUMSTACKEDGES
#define NUMSTACKSURFACES	800
#define MINSURFACES			NUMSTACKSURFACES
#define	MAXSPANS			3000

// !!! if this is changed, it must be changed in asm_draw.h too !!!
// MegaMac: 8 bytes, two to a cache line (it was 16: 30 KB of spans in a busy frame)
typedef struct espan_s
{
	short			u, v, count;
	unsigned short	next;			// offset from r_spanbase, 0 = the last one
} espan_t;

extern espan_t	*r_spanbase;		// (its first element is not used)
#define SPAN_OFS(p)		((unsigned short)((byte *)(p) - (byte *)r_spanbase))
#define OFS_SPAN(o)		((o) ? (espan_t *)((byte *)r_spanbase + (o)) : (espan_t *)NULL)

// FIXME: compress, make a union if that will help
// insubmodel is only 1, flags is fewer than 32, spanstate could be a byte
typedef struct surf_s
{
	struct surf_s	*next;			// active surface stack in r_edge.c
	struct surf_s	*prev;			// used in r_edge.c for active surf stack
	// MegaMac: all that the scan looks at is in the first 16 bytes, one line of the
	// data cache (it was spread over three)
	short		key;				// sorting key (BSP order)
	short		last_u;				// set during tracing
	signed char	spanstate;			// 0 = not in span
									// 1 = in span
									// -1 = in inverted span (end before
									//  start)
	byte		insubmodel;
	unsigned short	spans;			// linked list of spans to draw: OFS_SPAN
	int			flags;				// currentface flags
	void		*data;				// associated data like msurface_t
	entity_t	*entity;
	float		nearzi;				// nearest 1/z on surface, for mipmapping
	float		d_ziorigin, d_zistepu, d_zistepv;

	int			pad[9];				// MegaMac: to 80 bytes, 5 cache lines: at 64 the hot first
									// lines of all surfaces shared a quarter of the cache
} surf_t;

// edge_t.surfs: the surface's offset in bytes (65535 / 80 surfaces at most)
#define SURF_OFS(s)		((unsigned short)((byte *)(s) - (byte *)surfaces))
#define OFS_SURF(o)		((surf_t *)((byte *)surfaces + (o)))
#define MAXSURFACES		818

// MegaMac: the 1/z gradients of a world surface, when it turns out to have spans
void R_SurfaceGradients (surf_t *s);

extern	surf_t	*surfaces, *surface_p, *surf_max;

// surfaces are generated in back to front order by the bsp, so if a surf
// pointer is greater than another one, it should be drawn in front
// surfaces[1] is the background, and is used as the active surface stack.
// surfaces[0] is a dummy, because index 0 is used to indicate no surface
//  attached to an edge_t

//===================================================================

extern vec3_t	sxformaxis[4];	// s axis transformed into viewspace
extern vec3_t	txformaxis[4];	// t axis transformed into viewspac

extern vec3_t	modelorg, base_modelorg;

extern	float	xcenter, ycenter;
extern	float	xscale, yscale;
extern	float	xscaleinv, yscaleinv;
extern	float	xscaleshrink, yscaleshrink;

extern	int d_lightstylevalue[256]; // 8.8 frac of base light value

extern void TransformVector (vec3_t in, vec3_t out);
// warpQuake: inline - called per surface (D_CalcGradients) and per sprite, and
// as a call it was 1.2% of the frame on a 68060.  The same expressions as the
// function in r_misc.c, so the results are the same.
#define TransformVector(in, out) \
	((out)[0] = DotProduct ((in), vright), \
	 (out)[1] = DotProduct ((in), vup), \
	 (out)[2] = DotProduct ((in), vpn))
extern void SetUpForLineScan(fixed8_t startvertu, fixed8_t startvertv,
	fixed8_t endvertu, fixed8_t endvertv);

extern int	r_skymade;
extern void R_MakeSky (void);

extern int	ubasestep, errorterm, erroradjustup, erroradjustdown;

// flags in finalvert_t.flags
#define ALIAS_LEFT_CLIP				0x0001
#define ALIAS_TOP_CLIP				0x0002
#define ALIAS_RIGHT_CLIP			0x0004
#define ALIAS_BOTTOM_CLIP			0x0008
#define ALIAS_Z_CLIP				0x0010
// !!! if this is changed, it must be changed in d_ifacea.h too !!!
#define ALIAS_ONSEAM				0x0020	// also defined in modelgen.h;
											//  must be kept in sync
#define ALIAS_XY_CLIP_MASK			0x000F

// !!! if this is changed, it must be changed in asm_draw.h too !!!
typedef struct edge_s
{
	fixed16_t		u;
	fixed16_t		u_step;
	struct edge_s	*next;			// MegaMac: the scan's fields in one cache line
	unsigned short	surfs[2];
	struct edge_s	*prev;
	struct edge_s	*nextremove;
	float			nearzi;
	medge_t			*owner;
	int				pad[4];			// 48 bytes, for the same reason as surf_t's
} edge_t;

#endif	// _R_SHARED_H_
