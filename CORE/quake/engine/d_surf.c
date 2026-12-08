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
// d_surf.c: rasterization driver surface heap manager

#include "quakedef.h"
#include "wq_prof.h"
#include "d_local.h"
#include "r_local.h"
#include "quakegeneric.h"

float           surfscale;
qboolean        r_cache_thrash;         // set if surface cache is thrashing

/*
===============================================================================

MegaMac (2026-12-08): the surface cache for the integer span drawer (d_ispans040.s), whose
pixel loop wants rows of a power of two.

Surfaces live in cells of 16, 32, 64, 128 or 256 texels in each direction, handed out in
turn, the oldest one giving way. The counts are more than a frame uses: 13 MB in all, or
half and a quarter of the cells when there is less memory.

===============================================================================
*/

typedef struct
{
	int			count, next;
	surfcache_t	*cells;
} surfclass_t;

static surfclass_t	sc_class[5][5];		// [log2 width - 4][log2 height - 4]
static surfcache_t	*sc_headers;
static int			sc_numheaders;
surfcache_t			*sc_rover;			// (d_init.c looks at it)

static int	sc_shift;

static int SC_Cells (int w, int h)
{
	static const short	count[9] = {512, 512, 512, 256, 128, 64, 32, 24, 24};	// by log2 of the area - 8

	int		n = count[w + h] >> sc_shift;

	return (n < 16) ? 16 : n;			// more than D_DrawBatch's BATCH
}

int     D_SurfaceCacheForRes (int width, int height)
{
	int		w, h, size;

	for (sc_shift = 0 ; ; sc_shift++)
	{
		size = 16;
		for (w = 0 ; w < 5 ; w++)
			for (h = 0 ; h < 5 ; h++)
				size += SC_Cells (w, h) << (w + h + 8);
		if (sc_shift == 2 || size + 1024*1024 < QG_FreeMem ())
			return size;
	}
}

void D_InitCaches (void *buffer, int size)
{
	byte		*p = (byte *)(((intptr_t)buffer + 15) & ~(intptr_t)15);
	int			w, h, i;
	surfcache_t	*c;

	if (!msg_suppress_1)
		Con_Printf ("%ik surface cache\n", size/1024);
	free (sc_headers);
	for (w = 0, sc_numheaders = 0 ; w < 5 ; w++)
		for (h = 0 ; h < 5 ; h++)
			sc_numheaders += SC_Cells (w, h);
	c = sc_headers = calloc (sc_numheaders, sizeof(surfcache_t));
	if (!sc_headers)
		Sys_Error ("D_InitCaches: no memory");
	for (w = 0 ; w < 5 ; w++)
		for (h = 0 ; h < 5 ; h++)
		{
			sc_class[w][h].count = SC_Cells (w, h);
			sc_class[w][h].next = 0;
			sc_class[w][h].cells = c;
			for (i = 0 ; i < sc_class[w][h].count ; i++, c++, p += 1 << (w + h + 8))
			{
				c->pixels = p;
				c->rowbytes = 16 << w;
			}
		}
}

void D_FlushCaches (void)
{
	int		i;

	for (i = 0 ; i < sc_numheaders ; i++)
		if (sc_headers[i].owner)
		{
			*sc_headers[i].owner = NULL;
			sc_headers[i].owner = NULL;
		}
}

static surfcache_t *D_SCAlloc (int width, int height)
{
	int			w = 0, h = 0;
	surfclass_t	*k;
	surfcache_t	*c;

	while (width > (16 << w))
		w++;
	while (height > (16 << h))
		h++;
	if (w > 4 || h > 4)
		Sys_Error ("D_SCAlloc: bad surface size %dx%d", width, height);
	k = &sc_class[w][h];
	c = &k->cells[k->next];
	if (++k->next == k->count)
		k->next = 0;
	if (c->owner)
		*c->owner = NULL;
	c->owner = NULL;
	c->width = width;
	c->height = height;
	return c;
}

//=============================================================================

// if the num is not a power of 2, assume it will not repeat

int     MaskForNum (int num)
{
	if (num==128)
		return 127;
	if (num==64)
		return 63;
	if (num==32)
		return 31;
	if (num==16)
		return 15;
	return 255;
}

int D_log2 (int num)
{
	int     c;
	
	c = 0;
	
	while (num>>=1)
		c++;
	return c;
}

//=============================================================================

/*
================
D_DlightReaches

MegaMac: R_MarkLights marks every surface of a node whose plane a dynamic light
reaches, however far along the plane it is. The test R_AddDynamicLights makes per
light map point, once for the nearest point of the surface.
================
*/
static qboolean D_DlightReaches (msurface_t *surf)
{
	int			lnum, i, sd, td, bits;
	float		dist, rad, minlight, local;
	vec3_t		impact;
	mtexinfo_t	*tex = surf->texinfo;
	int			d[2];

	for (lnum = 0, bits = surf->dlightbits ; bits ; lnum++, bits = (unsigned)bits >> 1)
	{
		if (!(bits & 1))
			continue;
		rad = cl_dlights[lnum].radius;
		dist = DotProduct (cl_dlights[lnum].origin, surf->plane->normal) - surf->plane->dist;
		rad -= fabs (dist);
		minlight = cl_dlights[lnum].minlight;
		if (rad < minlight)
			continue;
		minlight = rad - minlight;
		for (i = 0 ; i < 3 ; i++)
			impact[i] = cl_dlights[lnum].origin[i] - surf->plane->normal[i] * dist;
		for (i = 0 ; i < 2 ; i++)
		{
			local = DotProduct (impact, tex->vecs[i]) + tex->vecs[i][3] - surf->texturemins[i];
			d[i] = (int)local;
			if (d[i] >= 0)
			{
				d[i] -= surf->extents[i];
				if (d[i] < 0)
					d[i] = 0;
			}
			else
				d[i] = -d[i];
		}
		sd = d[0];
		td = d[1];
		dist = (sd > td) ? sd + (td >> 1) : td + (sd >> 1);
		if (dist < minlight)
			return true;
	}
	return false;
}

/*
================
D_CacheSurface
================
*/
surfcache_t *D_CacheSurface (msurface_t *surface, int miplevel)
{
	surfcache_t     *cache;

//
// if the surface is animating or flashing, flush the cache
//
	r_drawsurf.texture = R_TextureAnimation (surface->texinfo->texture);
	r_drawsurf.lightadj[0] = d_lightstylevalue[surface->styles[0]];
	r_drawsurf.lightadj[1] = d_lightstylevalue[surface->styles[1]];
	r_drawsurf.lightadj[2] = d_lightstylevalue[surface->styles[2]];
	r_drawsurf.lightadj[3] = d_lightstylevalue[surface->styles[3]];
	
	if (surface->dlightframe == r_framecount && !D_DlightReaches (surface))
		surface->dlightframe = 0;

//
// see if the cache holds apropriate data
//
	cache = surface->cachespots[miplevel];

	if (cache && !cache->dlight && surface->dlightframe != r_framecount
			&& cache->texture == r_drawsurf.texture
			&& cache->lightadj[0] == r_drawsurf.lightadj[0]
			&& cache->lightadj[1] == r_drawsurf.lightadj[1]
			&& cache->lightadj[2] == r_drawsurf.lightadj[2]
			&& cache->lightadj[3] == r_drawsurf.lightadj[3] )
		return cache;

//
// determine shape of surface
//
	surfscale = 1.0 / (1<<miplevel);
	r_drawsurf.surfmip = miplevel;
	r_drawsurf.surfwidth = surface->extents[0] >> miplevel;
	r_drawsurf.surfheight = surface->extents[1] >> miplevel;
	
//
// allocate memory if needed
//
	if (!cache)     // if a texture just animated, don't reallocate it
	{
		cache = D_SCAlloc (r_drawsurf.surfwidth, r_drawsurf.surfheight);
		surface->cachespots[miplevel] = cache;
		cache->owner = &surface->cachespots[miplevel];
		cache->mipscale = surfscale;
	}
	
	if (surface->dlightframe == r_framecount)
		cache->dlight = 1;
	else
		cache->dlight = 0;

	r_drawsurf.surfdat = (pixel_t *)cache->pixels;
	r_drawsurf.rowbytes = cache->rowbytes;
	
	cache->texture = r_drawsurf.texture;
	cache->lightadj[0] = r_drawsurf.lightadj[0];
	cache->lightadj[1] = r_drawsurf.lightadj[1];
	cache->lightadj[2] = r_drawsurf.lightadj[2];
	cache->lightadj[3] = r_drawsurf.lightadj[3];

//
// draw and light the surface texture
//
	r_drawsurf.surf = surface;

	c_surf++;
	WQC_ADD (WQC_CACHE_BUILDS, 1);
	WQC_ADD (WQC_CACHE_BYTES, r_drawsurf.surfwidth * r_drawsurf.surfheight);
	{
		WQP_BEGIN (WQP_D_CACHE);
		R_DrawSurface ();
		WQP_END (WQP_D_CACHE);
	}

	return surface->cachespots[miplevel];
}


