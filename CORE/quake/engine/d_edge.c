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
// d_edge.c

#include "quakedef.h"
#include "wq_prof.h"
#include "d_local.h"

static int	miplevel;

float		scale_for_mip;
extern int			screenwidth;
int			ubasestep, errorterm, erroradjustup, erroradjustdown;
int			vstartscan;

// FIXME: should go away
extern void			R_RotateBmodel (void);
extern void			R_TransformFrustum (void);

vec3_t		transformed_modelorg;

/*
==============
D_DrawPoly

==============
*/
void D_DrawPoly (void)
{
// this driver takes spans, not polygons
}


/*
=============
D_MipLevelForScale
=============
*/
int D_MipLevelForScale (float scale)
{
	int		lmiplevel;

	if (scale >= d_scalemip[0] )
		lmiplevel = 0;
	else if (scale >= d_scalemip[1] )
		lmiplevel = 1;
	else if (scale >= d_scalemip[2] )
		lmiplevel = 2;
	else
		lmiplevel = 3;

	if (lmiplevel < d_minmip)
		lmiplevel = d_minmip;

	return lmiplevel;
}


/*
==============
D_DrawSolidSurface
==============
*/

// FIXME: clean this up

void D_DrawSolidSurface (surf_t *surf, int color)
{
	espan_t	*span;
	byte	*pdest;
	int		u, u2, pix;

	// warpQuake 16bpp
	if (r_pixbytes == 2)
	{
		unsigned short	c = d_8to16table[color];

		for (span=OFS_SPAN (surf->spans) ; span ; span=OFS_SPAN (span->next))
		{
			unsigned short	*pd = (unsigned short *)d_viewbuffer + screenwidth*span->v + span->u;

			for (u = span->count ; u > 0 ; u--)
				*pd++ = c;
		}
		return;
	}
	
	pix = (color<<24) | (color<<16) | (color<<8) | color;
	for (span=OFS_SPAN (surf->spans) ; span ; span=OFS_SPAN (span->next))
	{
		pdest = (byte *)d_viewbuffer + screenwidth*span->v;
		u = span->u;
		u2 = span->u + span->count - 1;
		((byte *)pdest)[u] = pix;

		if (u2 - u < 8)
		{
			for (u++ ; u <= u2 ; u++)
				((byte *)pdest)[u] = pix;
		}
		else
		{
			for (u++ ; u & 3 ; u++)
				((byte *)pdest)[u] = pix;

			u2 -= 4;
			for ( ; u <= u2 ; u+=4)
				*(int *)((byte *)pdest + u) = pix;
			u2 += 4;
			for ( ; u <= u2 ; u++)
				((byte *)pdest)[u] = pix;
		}
	}
}


/*
==============
D_CalcGradients
==============
*/
#if MEGAMAC
// Round 4 (2026-12-25): the float half of the gradients depends only on the texinfo, the mip
// level and the view (vright, vup, vpn, transformed_modelorg, the scales and the centre), which
// many of a frame's ~700 surfaces share. A small cache keyed by them, filled by the original
// expressions, so a hit gives the same values bit for bit; the per-face integer parts
// (texturemins, extents) are computed every time as before.
#define GC_N	64
static struct
{
	mtexinfo_t	*ti;
	int			mip, stamp;
	float		su, tu, sv, tv, so, to;
	fixed16_t	as, at;
} gc[GC_N];
static unsigned	gc_view[16];
static int		gc_stamp = 1;
static int		gc_trust;		// D_DrawBatch checked the view for this stretch of calls

static int GC_ViewChanged (void)
{
	static float * const	in[16] = {&vright[0], &vright[1], &vright[2], &vup[0], &vup[1], &vup[2],
		&vpn[0], &vpn[1], &vpn[2], &transformed_modelorg[0], &transformed_modelorg[1],
		&transformed_modelorg[2], &xscaleinv, &yscaleinv, &xcenter, &ycenter};
	int			i, changed = 0;
	unsigned	w;

	for (i = 0 ; i < 16 ; i++)
	{
		w = *(unsigned *)in[i];
		if (w != gc_view[i])
		{
			gc_view[i] = w;
			changed = 1;
		}
	}
	return changed;
}
#endif

void D_CalcGradients (msurface_t *pface)
{
	mplane_t	*pplane;
	float		mipscale;
	vec3_t		p_temp1;
	vec3_t		p_saxis, p_taxis;
	float		t;
	fixed16_t	as, at;
#if MEGAMAC
	mtexinfo_t	*ti = pface->texinfo;
	int			gi;

	if (!gc_trust && GC_ViewChanged ())
		gc_stamp++;
	gi = ((((unsigned)ti >> 2) * 0x9E3779B1u) >> 26) + miplevel & (GC_N - 1);
	if (gc[gi].ti == ti && gc[gi].mip == miplevel && gc[gi].stamp == gc_stamp)
	{
		d_sdivzstepu = gc[gi].su;
		d_tdivzstepu = gc[gi].tu;
		d_sdivzstepv = gc[gi].sv;
		d_tdivzstepv = gc[gi].tv;
		d_sdivzorigin = gc[gi].so;
		d_tdivzorigin = gc[gi].to;
		mipscale = 1.0 / (float)(1 << miplevel);
		t = 0x10000*mipscale;
		as = gc[gi].as;
		at = gc[gi].at;
		goto adjust;
	}
#endif

	pplane = pface->plane;

	mipscale = 1.0 / (float)(1 << miplevel);

	TransformVector (pface->texinfo->vecs[0], p_saxis);
	TransformVector (pface->texinfo->vecs[1], p_taxis);

	t = xscaleinv * mipscale;
	d_sdivzstepu = p_saxis[0] * t;
	d_tdivzstepu = p_taxis[0] * t;

	t = yscaleinv * mipscale;
	d_sdivzstepv = -p_saxis[1] * t;
	d_tdivzstepv = -p_taxis[1] * t;

	d_sdivzorigin = p_saxis[2] * mipscale - xcenter * d_sdivzstepu -
			ycenter * d_sdivzstepv;
	d_tdivzorigin = p_taxis[2] * mipscale - xcenter * d_tdivzstepu -
			ycenter * d_tdivzstepv;

	VectorScale (transformed_modelorg, mipscale, p_temp1);

	t = 0x10000*mipscale;
	as = (fixed16_t)(DotProduct (p_temp1, p_saxis) * 0x10000 + 0.5);
	at = (fixed16_t)(DotProduct (p_temp1, p_taxis) * 0x10000 + 0.5);
#if MEGAMAC
	gc[gi].ti = ti;
	gc[gi].mip = miplevel;
	gc[gi].stamp = gc_stamp;
	gc[gi].su = d_sdivzstepu;
	gc[gi].tu = d_tdivzstepu;
	gc[gi].sv = d_sdivzstepv;
	gc[gi].tv = d_tdivzstepv;
	gc[gi].so = d_sdivzorigin;
	gc[gi].to = d_tdivzorigin;
	gc[gi].as = as;
	gc[gi].at = at;
adjust:
#endif
	sadjust = as -
			((pface->texturemins[0] << 16) >> miplevel)
			+ pface->texinfo->vecs[0][3]*t;
	tadjust = at -
			((pface->texturemins[1] << 16) >> miplevel)
			+ pface->texinfo->vecs[1][3]*t;

//
// -1 (-epsilon) so we never wander off the edge of the texture
//
	bbextents = ((pface->extents[0] << 16) >> miplevel) - 1;
	bbextentt = ((pface->extents[1] << 16) >> miplevel) - 1;
}


/*
==============
D_DrawSurfaces
==============
*/
static void D_DrawSurfaces_ (void);

void D_DrawSurfaces (void)
{
	WQP_BEGIN (WQP_D_SURFS);
	D_DrawSurfaces_ ();
	WQP_END (WQP_D_SURFS);
}

/*
==============
D_DrawBatch

MegaMac: the plain textured surfaces, up to BATCH at a time and one phase after
the other: the cache blocks, the gradients, the pixels with the z-buffer. A surface
at a time ran through ~4 KB of code, all of the instruction cache, for each one.
(Every pixel belongs to one span, so the order does not matter; a batch is
smaller than any number of cells of one size in the cache, d_surf.c.)
==============
*/
#if WQ_ASM
#define BATCH	12

static struct { surf_t *s; surfcache_t *cache; int mip, drawn; } batch[BATCH];
static ispan_t	batchis[BATCH] __attribute__ ((aligned (16)));
static ispan_t	turbis __attribute__ ((aligned (16)));		// round 4: TurbulentI's
static int		batchn;

static void D_DrawBatch (vec3_t world_transformed_modelorg)
{
	int			i;
	surf_t		*s;
	entity_t	*ent;
	vec3_t		local_modelorg;

	for (i = 0 ; i < batchn ; i++)
	{
		s = batch[i].s;
		R_SurfaceGradients (s);
		currententity = s->insubmodel ? s->entity : &cl_entities[0];	// animated textures
		batch[i].mip = D_MipLevelForScale (s->nearzi * scale_for_mip
				* ((msurface_t *)s->data)->texinfo->mipadjust);
		batch[i].cache = D_CacheSurface (s->data, batch[i].mip);
	}

	currententity = ent = &cl_entities[0];
	if (GC_ViewChanged ())				// MegaMac round 4: once a batch, and at a switch below
		gc_stamp++;
	gc_trust = 1;
	for (i = 0 ; i < batchn ; i++)
	{
		s = batch[i].s;
		if ((s->insubmodel ? s->entity : &cl_entities[0]) != ent)
		{
			// into this brush model's space, or back to the world's
			if (ent != &cl_entities[0])
			{
				VectorCopy (base_vpn, vpn);
				VectorCopy (base_vup, vup);
				VectorCopy (base_vright, vright);
				VectorCopy (base_modelorg, modelorg);
			}
			currententity = ent = s->insubmodel ? s->entity : &cl_entities[0];
			if (s->insubmodel)
			{
				VectorSubtract (r_origin, ent->origin, local_modelorg);
				TransformVector (local_modelorg, transformed_modelorg);
				R_RotateBmodel ();
			}
			else
				VectorCopy (world_transformed_modelorg, transformed_modelorg);
			if (GC_ViewChanged ())
				gc_stamp++;
		}
		d_zistepu = s->d_zistepu;
		d_zistepv = s->d_zistepv;
		d_ziorigin = s->d_ziorigin;
		miplevel = batch[i].mip;
		cacheblock = (pixel_t *)batch[i].cache->pixels;
		cachewidth = batch[i].cache->rowbytes;
		D_CalcGradients (s->data);
		batch[i].drawn = !D_SetISpans (&batchis[i], OFS_SPAN (s->spans), s->nearzi);
		if (batch[i].drawn)
		{
			D_DrawSpans16f (OFS_SPAN (s->spans));
			D_DrawZSpans (OFS_SPAN (s->spans));
		}
	}
	if (ent != &cl_entities[0])
	{
		currententity = &cl_entities[0];
		VectorCopy (world_transformed_modelorg, transformed_modelorg);
		VectorCopy (base_vpn, vpn);
		VectorCopy (base_vup, vup);
		VectorCopy (base_vright, vright);
		VectorCopy (base_modelorg, modelorg);
		R_TransformFrustum ();
	}
	gc_trust = 0;

	for (i = 0 ; i < batchn ; i++)
		if (batch[i].drawn)
			batchis[i].spans = NULL;		// MegaMac round 4: the batch in one call
	D_DrawISpans (batchis, batchn);
	batchn = 0;
}
#endif

static void D_DrawSurfaces_ (void)
{
	surf_t			*s;
#if MEGAMAC
	int				sx;
#endif
	msurface_t		*pface;
	surfcache_t		*pcurrentcache;
	vec3_t			world_transformed_modelorg;
	vec3_t			local_modelorg;

	currententity = &cl_entities[0];
	TransformVector (modelorg, transformed_modelorg);
	VectorCopy (transformed_modelorg, world_transformed_modelorg);

// TODO: could preset a lot of this at mode set time
	if (r_drawflat.value)
	{
		for (s = &surfaces[1] ; s<surface_p ; s++)
		{
			if (!s->spans)
				continue;

			R_SurfaceGradients (s);
			d_zistepu = s->d_zistepu;
			d_zistepv = s->d_zistepv;
			d_ziorigin = s->d_ziorigin;

			D_DrawSolidSurface (s, (intptr_t)s->data & 0xFF);
			D_DrawZSpans (OFS_SPAN (s->spans));
		}
	}
	else
	{
		for (s = &surfaces[1] ; s<surface_p ; s++)
		{
			if (!s->spans)
				continue;

			r_drawnpolycount++;

#if WQ_ASM
			if (d_intspans.value && d_drawspans == D_DrawSpans16
					&& !(s->flags & (SURF_DRAWSKY | SURF_DRAWBACKGROUND | SURF_DRAWTURB)))
			{
				batch[batchn++].s = s;
				if (batchn == BATCH)
					D_DrawBatch (world_transformed_modelorg);
				continue;
			}
#endif

			R_SurfaceGradients (s);
			d_zistepu = s->d_zistepu;
			d_zistepv = s->d_zistepv;
			d_ziorigin = s->d_ziorigin;

			if (s->flags & SURF_DRAWSKY)
			{
				if (!r_skymade)
				{
					R_MakeSky ();
				}

				D_DrawSkyScans8 (OFS_SPAN (s->spans));
				D_DrawZSpans (OFS_SPAN (s->spans));
			}
			else if (s->flags & SURF_DRAWBACKGROUND)
			{
			// set up a gradient for the background surface that places it
			// effectively at infinity distance from the viewpoint
				d_zistepu = 0;
				d_zistepv = 0;
				d_ziorigin = -0.9;

				D_DrawSolidSurface (s, (int)r_clearcolor.value & 0xFF);
				D_DrawZSpans (OFS_SPAN (s->spans));
			}
			else if (s->flags & SURF_DRAWTURB)
			{
				pface = s->data;
				miplevel = 0;
				cacheblock = (pixel_t *)
						((byte *)pface->texinfo->texture +
						pface->texinfo->texture->offsets[0]);
				cachewidth = 64;

				if (s->insubmodel)
				{
				// FIXME: we don't want to do all this for every polygon!
				// TODO: store once at start of frame
					currententity = s->entity;	//FIXME: make this passed in to
												// R_RotateBmodel ()
					VectorSubtract (r_origin, currententity->origin,
							local_modelorg);
					TransformVector (local_modelorg, transformed_modelorg);

					R_RotateBmodel ();	// FIXME: don't mess with the frustum,
										// make entity passed in
				}

				D_CalcGradients (pface);
#if MEGAMAC
				// (the integer scheme holds s and t up to 256 texels, a surface cache
				// block's most; Mod_LoadFaces gives every water face 16384 from -8192,
				// so sx = 6 bits fewer: the points to 1/16 texel)
				for (sx = 0 ; sx < 7 && (bbextents >= (256 << (16 + sx))
						|| bbextentt >= (256 << (16 + sx))) ; sx++)
					;
				if (d_intspans.value && r_pixbytes == 1 && sx < 7
						&& D_SetISpansX (&turbis, OFS_SPAN (s->spans), s->nearzi, sx))
					TurbulentI (&turbis, sx);
				else
#endif
				Turbulent8 (OFS_SPAN (s->spans));
				D_DrawZSpans (OFS_SPAN (s->spans));

				if (s->insubmodel)
				{
				//
				// restore the old drawing state
				// FIXME: we don't want to do this every time!
				// TODO: speed up
				//
					currententity = &cl_entities[0];
					VectorCopy (world_transformed_modelorg,
								transformed_modelorg);
					VectorCopy (base_vpn, vpn);
					VectorCopy (base_vup, vup);
					VectorCopy (base_vright, vright);
					VectorCopy (base_modelorg, modelorg);
					R_TransformFrustum ();
				}
			}
			else
			{
				if (s->insubmodel)
				{
				// FIXME: we don't want to do all this for every polygon!
				// TODO: store once at start of frame
					currententity = s->entity;	//FIXME: make this passed in to
												// R_RotateBmodel ()
					VectorSubtract (r_origin, currententity->origin, local_modelorg);
					TransformVector (local_modelorg, transformed_modelorg);

					R_RotateBmodel ();	// FIXME: don't mess with the frustum,
										// make entity passed in
				}

				pface = s->data;
				miplevel = D_MipLevelForScale (s->nearzi * scale_for_mip
				* pface->texinfo->mipadjust);

			// FIXME: make this passed in to D_CacheSurface
				pcurrentcache = D_CacheSurface (pface, miplevel);

				cacheblock = (pixel_t *)pcurrentcache->pixels;
				cachewidth = pcurrentcache->rowbytes;

				D_CalcGradients (pface);

				(*d_drawspans) (OFS_SPAN (s->spans));

				D_DrawZSpans (OFS_SPAN (s->spans));

				if (s->insubmodel)
				{
				//
				// restore the old drawing state
				// FIXME: we don't want to do this every time!
				// TODO: speed up
				//
					currententity = &cl_entities[0];
					VectorCopy (world_transformed_modelorg,
								transformed_modelorg);
					VectorCopy (base_vpn, vpn);
					VectorCopy (base_vup, vup);
					VectorCopy (base_vright, vright);
					VectorCopy (base_modelorg, modelorg);
					R_TransformFrustum ();
				}
			}
		}
#if WQ_ASM
		if (batchn)
			D_DrawBatch (world_transformed_modelorg);
#endif
	}
}

