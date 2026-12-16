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
// r_alias.c: routines for setting up to draw alias models

#include "quakedef.h"
#include "r_local.h"
#include "d_local.h"	// FIXME: shouldn't be needed (is needed for patch
						// right now, but that should move)

#define LIGHT_MIN	5		// lowest light value we'll allow, to avoid the
							//  need for inner-loop light clamping

mtriangle_t		*ptriangles;
affinetridesc_t	r_affinetridesc;

void *			acolormap;	// FIXME: should go away

trivertx_t		*r_apverts;

// TODO: these probably will go away with optimized rasterization
mdl_t				*pmdl;
vec3_t				r_plightvec;
int					r_ambientlight;
float				r_shadelight;
aliashdr_t			*paliashdr;
finalvert_t			*pfinalverts;
auxvert_t			*pauxverts;
float				ziscale;	// warpQuake: not static, r_alias060.s
static model_t		*pmodel;

static vec3_t		alias_forward, alias_right, alias_up;

static maliasskindesc_t	*pskindesc;

int				r_amodels_drawn;
int				a_skinwidth;
int				r_anumverts;

float	aliastransform[3][4];

typedef struct {
	int	index0;
	int	index1;
} aedge_t;

static aedge_t	aedges[12] = {
{0, 1}, {1, 2}, {2, 3}, {3, 0},
{4, 5}, {5, 6}, {6, 7}, {7, 4},
{0, 5}, {1, 4}, {2, 7}, {3, 6}
};

#define NUMVERTEXNORMALS	162

float	r_avertexnormals[NUMVERTEXNORMALS][3] = {
#include "anorms.h"
};

/*
warpQuake: a vertex's light depends only on its normal index (one of 162)
and on the entity's lighting, so it is computed once per index per entity
and looked up after that.  An entry is valid while its stamp is
r_alightstamp, which R_AliasSetupLighting advances for every entity.  The
value is the C's own expression, so the result is unchanged.
*/
typedef struct {
	int	stamp;
	int	light;
} alightcache_t;

alightcache_t	r_alightcache[NUMVERTEXNORMALS];
int				r_alightstamp;

/*
warpQuake: the 256 byte values as floats, so model vertices (bytes) load
straight into the FPU instead of through an integer conversion
(r_alias060.s).  Exact: every byte is a float.
*/
float			r_bytefloat[256];

void R_AliasTransformAndProjectFinalVerts (finalvert_t *fv,
	stvert_t *pstverts);
void R_AliasSetUpTransform (int trivial_accept);
void R_AliasTransformVector (vec3_t in, vec3_t out);
void R_AliasTransformFinalVert (finalvert_t *fv, auxvert_t *av,
	trivertx_t *pverts, stvert_t *pstverts);
void R_AliasProjectFinalVert (finalvert_t *fv, auxvert_t *av);
void R_AliasTransformClipVerts (finalvert_t *fv, auxvert_t *av,
	stvert_t *pstverts, int numverts);	// r_alias060.s


/*
================
R_AliasBoxTest

MegaMac: R_AliasCheckBBox's test of entity e's frame box through the
model-to-view transform xf (R_AliasSetUpTransform's, unscaled): -1 if it is
trivially rejected, else its trivial_accept.  With bounds, also the screen
extent of the points it projects (minu, minv, maxu, maxv), for the z
coverage pass (d_zcover.c), which makes this test for every model before the
world is drawn and leaves the answer to R_AliasCheckBBox.
================
*/
static int R_AliasBoxTest (entity_t *e, mdl_t *mdl, aliashdr_t *pahdr,
	float xf[3][4], float *bounds)
{
	int					i, flags, frame, numv, accept;
	float				zi, basepts[8][3], v0, v1, frac;
	finalvert_t			*pv0, *pv1, viewpts[16];
	auxvert_t			*pa0, *pa1, viewaux[16];
	maliasframedesc_t	*pframedesc;
	qboolean			zclipped, zfullyclipped;
	unsigned			anyclip, allclip;
	int					minz;
	float				minu, minv, maxu, maxv;

// construct the base bounding box for this frame
	frame = e->frame;
// TODO: don't repeat this check when drawing?
	if ((frame >= mdl->numframes) || (frame < 0))
	{
		Con_DPrintf ("No such frame %d %s\n", frame,
				e->model->name);
		frame = 0;
	}

	pframedesc = &pahdr->frames[frame];

// x worldspace coordinates
	basepts[0][0] = basepts[1][0] = basepts[2][0] = basepts[3][0] =
			(float)pframedesc->bboxmin.v[0];
	basepts[4][0] = basepts[5][0] = basepts[6][0] = basepts[7][0] =
			(float)pframedesc->bboxmax.v[0];

// y worldspace coordinates
	basepts[0][1] = basepts[3][1] = basepts[5][1] = basepts[6][1] =
			(float)pframedesc->bboxmin.v[1];
	basepts[1][1] = basepts[2][1] = basepts[4][1] = basepts[7][1] =
			(float)pframedesc->bboxmax.v[1];

// z worldspace coordinates
	basepts[0][2] = basepts[1][2] = basepts[4][2] = basepts[5][2] =
			(float)pframedesc->bboxmin.v[2];
	basepts[2][2] = basepts[3][2] = basepts[6][2] = basepts[7][2] =
			(float)pframedesc->bboxmax.v[2];

	zclipped = false;
	zfullyclipped = true;

	minz = 9999;
	for (i=0; i<8 ; i++)
	{
		// R_AliasTransformVector, with xf
		viewaux[i].fv[0] = DotProduct(basepts[i], xf[0]) + xf[0][3];
		viewaux[i].fv[1] = DotProduct(basepts[i], xf[1]) + xf[1][3];
		viewaux[i].fv[2] = DotProduct(basepts[i], xf[2]) + xf[2][3];

		if (viewaux[i].fv[2] < ALIAS_Z_CLIP_PLANE)
		{
		// we must clip points that are closer than the near clip plane
			viewpts[i].flags = ALIAS_Z_CLIP;
			zclipped = true;
		}
		else
		{
			if (viewaux[i].fv[2] < minz)
				minz = viewaux[i].fv[2];
			viewpts[i].flags = 0;
			zfullyclipped = false;
		}
	}

	
	if (zfullyclipped)
	{
		return -1;	// everything was near-z-clipped
	}

	numv = 8;

	if (zclipped)
	{
	// organize points by edges, use edges to get new points (possible trivial
	// reject)
		for (i=0 ; i<12 ; i++)
		{
		// edge endpoints
			pv0 = &viewpts[aedges[i].index0];
			pv1 = &viewpts[aedges[i].index1];
			pa0 = &viewaux[aedges[i].index0];
			pa1 = &viewaux[aedges[i].index1];

		// if one end is clipped and the other isn't, make a new point
			if (pv0->flags ^ pv1->flags)
			{
				frac = (ALIAS_Z_CLIP_PLANE - pa0->fv[2]) /
					   (pa1->fv[2] - pa0->fv[2]);
				viewaux[numv].fv[0] = pa0->fv[0] +
						(pa1->fv[0] - pa0->fv[0]) * frac;
				viewaux[numv].fv[1] = pa0->fv[1] +
						(pa1->fv[1] - pa0->fv[1]) * frac;
				viewaux[numv].fv[2] = ALIAS_Z_CLIP_PLANE;
				viewpts[numv].flags = 0;
				numv++;
			}
		}
	}

// project the vertices that remain after clipping
	anyclip = 0;
	allclip = ALIAS_XY_CLIP_MASK;
	minu = minv = 1e30;
	maxu = maxv = -1e30;

// TODO: probably should do this loop in ASM, especially if we use floats
	for (i=0 ; i<numv ; i++)
	{
	// we don't need to bother with vertices that were z-clipped
		if (viewpts[i].flags & ALIAS_Z_CLIP)
			continue;

		zi = 1.0 / viewaux[i].fv[2];

	// FIXME: do with chop mode in ASM, or convert to float
		v0 = (viewaux[i].fv[0] * xscale * zi) + xcenter;
		v1 = (viewaux[i].fv[1] * yscale * zi) + ycenter;

		flags = 0;

		if (v0 < r_refdef.fvrectx)
			flags |= ALIAS_LEFT_CLIP;
		if (v1 < r_refdef.fvrecty)
			flags |= ALIAS_TOP_CLIP;
		if (v0 > r_refdef.fvrectright)
			flags |= ALIAS_RIGHT_CLIP;
		if (v1 > r_refdef.fvrectbottom)
			flags |= ALIAS_BOTTOM_CLIP;

		anyclip |= flags;
		allclip &= flags;

		if (bounds)
		{
			if (v0 < minu) minu = v0;
			if (v0 > maxu) maxu = v0;
			if (v1 < minv) minv = v1;
			if (v1 > maxv) maxv = v1;
		}
	}

	if (allclip)
		return -1;	// trivial reject off one side

	if (bounds)
	{
		bounds[0] = minu;
		bounds[1] = minv;
		bounds[2] = maxu;
		bounds[3] = maxv;
	}

	accept = !anyclip & !zclipped;

	if (accept)
	{
		if (minz > (r_aliastransition + (mdl->size * r_resfudge)))
		{
			accept |= 2;
		}
	}

	return accept;
}


/*
================
R_AliasCheckBBox
================
*/
extern int		d_zcovgen;		// d_zcover.c
cvar_t	r_bbshare = {"r_bbshare", "1"};	// MegaMac: 0 = R_AliasCheckBBox's own transform and test

qboolean R_AliasCheckBBox (void)
{
	aliashdr_t			*pahdr;
	int					accept;

	currententity->trivial_accept = 0;
	pmodel = currententity->model;
	pahdr = Mod_Extradata (pmodel);
	pmdl = (mdl_t *)((byte *)pahdr + pahdr->model);

	// MegaMac: the z coverage pass made this test already this frame
	if (currententity->wq_bbframe == d_zcovgen && currententity->wq_bbmodel == pmodel
	 && currententity->wq_bbmframe == currententity->frame && r_bbshare.value)
		accept = currententity->wq_bbaccept;
	else
	{
		R_AliasSetUpTransform (0);
		accept = R_AliasBoxTest (currententity, pmdl, pahdr, aliastransform, NULL);
	}
	if (accept < 0)
		return false;
	currententity->trivial_accept = accept;
	return true;
}


/*
================
R_AliasBoxProject

MegaMac: R_AliasCheckBBox's test for e, by the z coverage pass (d_zcover.c),
with the transform R_AliasSetUpTransform then takes from e: false if the
model is not drawn, else bounds = minu, minv, maxu, maxv.
================
*/
static void R_AliasMakeTransform (entity_t *e, mdl_t *mdl, float xf[3][4],
	vec3_t forward, vec3_t right, vec3_t up);

qboolean R_AliasBoxProject (entity_t *e, float *bounds)
{
	aliashdr_t	*pahdr;
	mdl_t		*mdl;

	pahdr = Mod_Extradata (e->model);
	mdl = (mdl_t *)((byte *)pahdr + pahdr->model);
	if (e->wq_xfgen != d_zcovgen || e->wq_xfmdl != mdl)
	{
		R_AliasMakeTransform (e, mdl, e->wq_xf, e->wq_fwd, e->wq_right, e->wq_up);
		e->wq_xfgen = d_zcovgen;
		e->wq_xfmdl = mdl;
	}
	e->wq_bbaccept = R_AliasBoxTest (e, mdl, pahdr, e->wq_xf, bounds);
	e->wq_bbframe = d_zcovgen;
	e->wq_bbmodel = e->model;
	e->wq_bbmframe = e->frame;
	return e->wq_bbaccept >= 0;
}


/*
================
R_AliasTransformVector
================
*/
void R_AliasTransformVector (vec3_t in, vec3_t out)
{
	out[0] = DotProduct(in, aliastransform[0]) + aliastransform[0][3];
	out[1] = DotProduct(in, aliastransform[1]) + aliastransform[1][3];
	out[2] = DotProduct(in, aliastransform[2]) + aliastransform[2][3];
}


#if WQ_ASM
/*
================
R_AliasSetIMatrix

MegaMac: the model's transform and light as integers (r_ialias040.s). False if it does
not fit: the float code's model.
================
*/
int		r_aim[18];					// AM_* in r_ialias040.s
short	r_anormals16[NUMVERTEXNORMALS][4];
int R_AliasIVerts (finalvert_t *fv, stvert_t *pstverts, int clip);

static qboolean R_AliasSetIMatrix (qboolean clip)
{
	int		i, j;
	double	scale[3];

	if (clip)
	{
		scale[0] = aliasxscale * 1024.0;
		scale[1] = aliasyscale * 1024.0;
		scale[2] = 65536.0;
	}
	else	// R_AliasSetUpTransform has the screen's scale and 2^-31 in it
	{
		scale[0] = scale[1] = 2147483648.0 * 1024.0;
		scale[2] = 2147483648.0 * 65536.0;
	}
	for (i = 0 ; i < 3 ; i++)
	{
		if (fabs (aliastransform[i][3] * scale[i]) > 2000000000.0)
			return false;
		for (j = 0 ; j < 4 ; j++)
			r_aim[i*4 + j] = (int)(aliastransform[i][j] * scale[i]);
	}
	r_aim[12] = (int)(aliasxcenter * 1024.0);
	r_aim[13] = (int)(aliasycenter * 1024.0);
	r_aim[14] = clip && currententity == &cl.viewent;	// ziscale
	for (i = 0 ; i < 3 ; i++)
		((short *)&r_aim[15])[i] = (short)(r_plightvec[i] * 16384.0);
	r_aim[17] = (int)r_shadelight;
	if (!r_anormals16[0][0])
		for (i = 0 ; i < NUMVERTEXNORMALS ; i++)
			for (j = 0 ; j < 3 ; j++)
				r_anormals16[i][j] = (short)(r_avertexnormals[i][j] * 16384.0);
	return true;
}
#endif

/*
================
R_AliasAuxVert

MegaMac: vertex i's view space position, for the near plane clip
(R_AliasClipTriangle).  The integer vertices (R_AliasIVerts) leave
pauxverts empty and mark a vertex nearer than the plane, so the few that
a near clip needs are worked out here, as R_AliasTransformFinalVert does.
================
*/
qboolean	r_aliasauxok;	// pauxverts holds every vertex (the float path)

void R_AliasAuxVert (int i, auxvert_t *av)
{
	trivertx_t	*pv;

	if (r_aliasauxok)
	{
		*av = pauxverts[i];
		return;
	}
	pv = &r_apverts[i];
	av->fv[0] = DotProduct(pv->v, aliastransform[0]) + aliastransform[0][3];
	av->fv[1] = DotProduct(pv->v, aliastransform[1]) + aliastransform[1][3];
	av->fv[2] = DotProduct(pv->v, aliastransform[2]) + aliastransform[2][3];
}

/*
================
R_AliasPreparePoints

General clipped case
================
*/
void R_AliasPreparePoints (void)
{
	int			i;
	stvert_t	*pstverts;
	finalvert_t	*fv;
	auxvert_t	*av;
	mtriangle_t	*ptri;
	finalvert_t	*pfv[3];

	pstverts = (stvert_t *)((byte *)paliashdr + paliashdr->stverts);
	r_anumverts = pmdl->numverts;
 	fv = pfinalverts;
	av = pauxverts;

#if WQ_ASM
	r_aliasauxok = false;
	if (!R_AliasSetIMatrix (true) || !R_AliasIVerts (fv, pstverts, true))
	{
		R_AliasTransformClipVerts (fv, av, pstverts, r_anumverts);
		r_aliasauxok = true;
	}
#else
	for (i=0 ; i<r_anumverts ; i++, fv++, av++, r_apverts++, pstverts++)
	{
		R_AliasTransformFinalVert (fv, av, r_apverts, pstverts);
		if (av->fv[2] < ALIAS_Z_CLIP_PLANE)
			fv->flags |= ALIAS_Z_CLIP;
		else
		{
			 R_AliasProjectFinalVert (fv, av);

			if (fv->v[0] < r_refdef.aliasvrect.x)
				fv->flags |= ALIAS_LEFT_CLIP;
			if (fv->v[1] < r_refdef.aliasvrect.y)
				fv->flags |= ALIAS_TOP_CLIP;
			if (fv->v[0] > r_refdef.aliasvrectright)
				fv->flags |= ALIAS_RIGHT_CLIP;
			if (fv->v[1] > r_refdef.aliasvrectbottom)
				fv->flags |= ALIAS_BOTTOM_CLIP;	
		}
	}
#endif

//
// clip and draw all triangles
//
	r_affinetridesc.numtriangles = 1;

	ptri = (mtriangle_t *)((byte *)paliashdr + paliashdr->triangles);
	for (i=0 ; i<pmdl->numtris ; i++, ptri++)
	{
		pfv[0] = &pfinalverts[ptri->vertindex[0]];
		pfv[1] = &pfinalverts[ptri->vertindex[1]];
		pfv[2] = &pfinalverts[ptri->vertindex[2]];

		if ( pfv[0]->flags & pfv[1]->flags & pfv[2]->flags & (ALIAS_XY_CLIP_MASK | ALIAS_Z_CLIP) )
			continue;		// completely clipped
		
		if ( ! ( (pfv[0]->flags | pfv[1]->flags | pfv[2]->flags) &
			(ALIAS_XY_CLIP_MASK | ALIAS_Z_CLIP) ) )
		{	// totally unclipped
			r_affinetridesc.pfinalverts = pfinalverts;
			r_affinetridesc.ptriangles = ptri;
			D_PolysetDraw ();
		}
		else		
		{	// partially clipped
			R_AliasClipTriangle (ptri);
		}
	}
}


/*
================
R_AliasSetUpTransform
================
*/
static void R_AliasMakeTransform (entity_t *e, mdl_t *mdl, float xf[3][4],
	vec3_t forward, vec3_t right, vec3_t up)
{
	int				i;
	float			rotationmatrix[3][4], t2matrix[3][4];
	static float	tmatrix[3][4];
	static float	viewmatrix[3][4];
	vec3_t			angles, mo;

// TODO: should really be stored with the entity instead of being reconstructed
// TODO: should use a look-up table
// TODO: could cache lazily, stored in the entity

	angles[ROLL] = e->angles[ROLL];
	angles[PITCH] = -e->angles[PITCH];
	angles[YAW] = e->angles[YAW];
	AngleVectors (angles, forward, right, up);

	tmatrix[0][0] = mdl->scale[0];
	tmatrix[1][1] = mdl->scale[1];
	tmatrix[2][2] = mdl->scale[2];

	tmatrix[0][3] = mdl->scale_origin[0];
	tmatrix[1][3] = mdl->scale_origin[1];
	tmatrix[2][3] = mdl->scale_origin[2];

// TODO: can do this with simple matrix rearrangement

	for (i=0 ; i<3 ; i++)
	{
		t2matrix[i][0] = forward[i];
		t2matrix[i][1] = -right[i];
		t2matrix[i][2] = up[i];
	}

	// modelorg, as the callers of R_AliasDrawModel set it
	VectorSubtract (r_origin, e->origin, mo);
	t2matrix[0][3] = -mo[0];
	t2matrix[1][3] = -mo[1];
	t2matrix[2][3] = -mo[2];

// FIXME: can do more efficiently than full concatenation
	R_ConcatTransforms (t2matrix, tmatrix, rotationmatrix);

// TODO: should be global, set when vright, etc., set
	VectorCopy (vright, viewmatrix[0]);
	VectorCopy (vup, viewmatrix[1]);
	VectorInverse (viewmatrix[1]);
	VectorCopy (vpn, viewmatrix[2]);

//	viewmatrix[0][3] = 0;
//	viewmatrix[1][3] = 0;
//	viewmatrix[2][3] = 0;

	R_ConcatTransforms (viewmatrix, rotationmatrix, xf);
}

void R_AliasSetUpTransform (int trivial_accept)
{
	int				i;

	// MegaMac: made by the z coverage pass this frame (R_AliasBoxProject)?
	if (currententity->wq_xfgen == d_zcovgen && currententity->wq_xfmdl == pmdl)
	{
		memcpy (aliastransform, currententity->wq_xf, sizeof(aliastransform));
		VectorCopy (currententity->wq_fwd, alias_forward);
		VectorCopy (currententity->wq_right, alias_right);
		VectorCopy (currententity->wq_up, alias_up);
	}
	else
		R_AliasMakeTransform (currententity, pmdl, aliastransform,
				alias_forward, alias_right, alias_up);

// do the scaling up of x and y to screen coordinates as part of the transform
// for the unclipped case (it would mess up clipping in the clipped case).
// Also scale down z, so 1/z is scaled 31 bits for free, and scale down x and y
// correspondingly so the projected x and y come out right
// FIXME: make this work for clipped case too?
	if (trivial_accept)
	{
		for (i=0 ; i<4 ; i++)
		{
			aliastransform[0][i] *= aliasxscale *
					(1.0 / ((float)0x8000 * 0x10000));
			aliastransform[1][i] *= aliasyscale *
					(1.0 / ((float)0x8000 * 0x10000));
			aliastransform[2][i] *= 1.0 / ((float)0x8000 * 0x10000);

		}
	}
}


/*
================
R_AliasVertexLight

warpQuake: the light of a vertex with normal index i, through r_alightcache.
================
*/
static int R_AliasVertexLight (int i)
{
	int		temp;
	float	lightcos, *plightnormal;

	if (r_alightcache[i].stamp == r_alightstamp)
		return r_alightcache[i].light;

	plightnormal = r_avertexnormals[i];
	lightcos = DotProduct (plightnormal, r_plightvec);
	temp = r_ambientlight;

	if (lightcos < 0)
	{
		temp += (int)(r_shadelight * lightcos);

	// clamp; because we limited the minimum ambient and shading light, we
	// don't have to clamp low light, just bright
		if (temp < 0)
			temp = 0;
	}

	r_alightcache[i].stamp = r_alightstamp;
	r_alightcache[i].light = temp;
	return temp;
}

/*
================
R_AliasTransformFinalVert
================
*/
void R_AliasTransformFinalVert (finalvert_t *fv, auxvert_t *av,
	trivertx_t *pverts, stvert_t *pstverts)
{

	av->fv[0] = DotProduct(pverts->v, aliastransform[0]) +
			aliastransform[0][3];
	av->fv[1] = DotProduct(pverts->v, aliastransform[1]) +
			aliastransform[1][3];
	av->fv[2] = DotProduct(pverts->v, aliastransform[2]) +
			aliastransform[2][3];

	fv->v[2] = pstverts->s;
	fv->v[3] = pstverts->t;

	fv->flags = pstverts->onseam;

	fv->v[4] = R_AliasVertexLight (pverts->lightnormalindex);
}

#if !WQ_ASM	// r_alias060.s
/*
================
R_AliasTransformAndProjectFinalVerts
================
*/
void R_AliasTransformAndProjectFinalVerts (finalvert_t *fv, stvert_t *pstverts)
{
	int			i;
	float		zi;
	trivertx_t	*pverts;

	pverts = r_apverts;

	for (i=0 ; i<r_anumverts ; i++, fv++, pverts++, pstverts++)
	{
	// transform and project
		zi = 1.0 / (DotProduct(pverts->v, aliastransform[2]) +
				aliastransform[2][3]);

	// x, y, and z are scaled down by 1/2**31 in the transform, so 1/z is
	// scaled up by 1/2**31, and the scaling cancels out for x and y in the
	// projection
		fv->v[5] = zi;

		fv->v[0] = ((DotProduct(pverts->v, aliastransform[0]) +
				aliastransform[0][3]) * zi) + aliasxcenter;
		fv->v[1] = ((DotProduct(pverts->v, aliastransform[1]) +
				aliastransform[1][3]) * zi) + aliasycenter;

		fv->v[2] = pstverts->s;
		fv->v[3] = pstverts->t;
		fv->flags = pstverts->onseam;

		fv->v[4] = R_AliasVertexLight (pverts->lightnormalindex);
	}
}
#endif	// !WQ_ASM

/*
================
R_AliasProjectFinalVert
================
*/
void R_AliasProjectFinalVert (finalvert_t *fv, auxvert_t *av)
{
	float	zi;

// project points
	zi = 1.0 / av->fv[2];

	fv->v[5] = zi * ziscale;

	fv->v[0] = (av->fv[0] * aliasxscale * zi) + aliasxcenter;
	fv->v[1] = (av->fv[1] * aliasyscale * zi) + aliasycenter;
}


/*
================
R_AliasPrepareUnclippedPoints
================
*/
void R_AliasPrepareUnclippedPoints (void)
{
	stvert_t	*pstverts;
	finalvert_t	*fv;

	pstverts = (stvert_t *)((byte *)paliashdr + paliashdr->stverts);
	r_anumverts = pmdl->numverts;
// FIXME: just use pfinalverts directly?
	fv = pfinalverts;

#if WQ_ASM
	if (!R_AliasSetIMatrix (false) || !R_AliasIVerts (fv, pstverts, false))
#endif
	R_AliasTransformAndProjectFinalVerts (fv, pstverts);

	if (r_affinetridesc.drawtype)
		D_PolysetDrawFinalVerts (fv, r_anumverts);

	r_affinetridesc.pfinalverts = pfinalverts;
	r_affinetridesc.ptriangles = (mtriangle_t *)
			((byte *)paliashdr + paliashdr->triangles);
	r_affinetridesc.numtriangles = pmdl->numtris;

	D_PolysetDraw ();
}

/*
===============
R_AliasSetupSkin
===============
*/
void R_AliasSetupSkin (void)
{
	int					skinnum;
	int					i, numskins;
	maliasskingroup_t	*paliasskingroup;
	float				*pskinintervals, fullskininterval;
	float				skintargettime, skintime;

	skinnum = currententity->skinnum;
	if ((skinnum >= pmdl->numskins) || (skinnum < 0))
	{
		Con_DPrintf ("R_AliasSetupSkin: no such skin # %d\n", skinnum);
		skinnum = 0;
	}

	pskindesc = ((maliasskindesc_t *)
			((byte *)paliashdr + paliashdr->skindesc)) + skinnum;
	a_skinwidth = pmdl->skinwidth;

	if (pskindesc->type == ALIAS_SKIN_GROUP)
	{
		paliasskingroup = (maliasskingroup_t *)((byte *)paliashdr +
				pskindesc->skin);
		pskinintervals = (float *)
				((byte *)paliashdr + paliasskingroup->intervals);
		numskins = paliasskingroup->numskins;
		fullskininterval = pskinintervals[numskins-1];
	
		skintime = cl.time + currententity->syncbase;
	
	// when loading in Mod_LoadAliasSkinGroup, we guaranteed all interval
	// values are positive, so we don't have to worry about division by 0
		skintargettime = skintime -
				((int)(skintime / fullskininterval)) * fullskininterval;
	
		for (i=0 ; i<(numskins-1) ; i++)
		{
			if (pskinintervals[i] > skintargettime)
				break;
		}
	
		pskindesc = &paliasskingroup->skindescs[i];
	}

	r_affinetridesc.pskindesc = pskindesc;
	r_affinetridesc.pskin = (void *)((byte *)paliashdr + pskindesc->skin);
	r_affinetridesc.skinwidth = a_skinwidth;
	r_affinetridesc.seamfixupX16 =  (a_skinwidth >> 1) << 16;
	r_affinetridesc.skinheight = pmdl->skinheight;
}

/*
================
R_AliasSetupLighting
================
*/
void R_AliasSetupLighting (alight_t *plighting)
{

// guarantee that no vertex will ever be lit below LIGHT_MIN, so we don't have
// to clamp off the bottom
	r_ambientlight = plighting->ambientlight;

	if (r_ambientlight < LIGHT_MIN)
		r_ambientlight = LIGHT_MIN;

	r_ambientlight = (255 - r_ambientlight) << VID_CBITS;

	if (r_ambientlight < LIGHT_MIN)
		r_ambientlight = LIGHT_MIN;

	r_shadelight = plighting->shadelight;

	if (r_shadelight < 0)
		r_shadelight = 0;

	r_shadelight *= VID_GRADES;

// rotate the lighting vector into the model's frame of reference
	r_plightvec[0] = DotProduct (plighting->plightvec, alias_forward);
	r_plightvec[1] = -DotProduct (plighting->plightvec, alias_right);
	r_plightvec[2] = DotProduct (plighting->plightvec, alias_up);

// warpQuake: a new entity's lighting, so every cached vertex light is stale
	r_alightstamp++;
	if (r_bytefloat[255] == 0)
	{
		int		i;

		for (i=0 ; i<256 ; i++)
			r_bytefloat[i] = (float)i;
	}
}

/*
=================
R_AliasSetupFrame

set r_apverts
=================
*/
void R_AliasSetupFrame (void)
{
	int				frame;
	int				i, numframes;
	maliasgroup_t	*paliasgroup;
	float			*pintervals, fullinterval, targettime, time;

	frame = currententity->frame;
	if ((frame >= pmdl->numframes) || (frame < 0))
	{
		Con_DPrintf ("R_AliasSetupFrame: no such frame %d\n", frame);
		frame = 0;
	}

	if (paliashdr->frames[frame].type == ALIAS_SINGLE)
	{
		r_apverts = (trivertx_t *)
				((byte *)paliashdr + paliashdr->frames[frame].frame);
		return;
	}
	
	paliasgroup = (maliasgroup_t *)
				((byte *)paliashdr + paliashdr->frames[frame].frame);
	pintervals = (float *)((byte *)paliashdr + paliasgroup->intervals);
	numframes = paliasgroup->numframes;
	fullinterval = pintervals[numframes-1];

	time = cl.time + currententity->syncbase;

//
// when loading in Mod_LoadAliasGroup, we guaranteed all interval values
// are positive, so we don't have to worry about division by 0
//
	targettime = time - ((int)(time / fullinterval)) * fullinterval;

	for (i=0 ; i<(numframes-1) ; i++)
	{
		if (pintervals[i] > targettime)
			break;
	}

	r_apverts = (trivertx_t *)
				((byte *)paliashdr + paliasgroup->frames[i].frame);
}


static void *R_AliasColormap16 (void);

/*
================
R_AliasDrawModel
================
*/
void R_AliasDrawModel (alight_t *plighting)
{
	finalvert_t		finalverts[MAXALIASVERTS +
						((CACHE_SIZE - 1) / sizeof(finalvert_t)) + 1];
	auxvert_t		auxverts[MAXALIASVERTS];

	r_amodels_drawn++;

// cache align
	pfinalverts = (finalvert_t *)
			(((intptr_t)&finalverts[0] + CACHE_SIZE - 1) & ~(CACHE_SIZE - 1));
	pauxverts = &auxverts[0];

	paliashdr = (aliashdr_t *)Mod_Extradata (currententity->model);
	pmdl = (mdl_t *)((byte *)paliashdr + paliashdr->model);

	R_AliasSetupSkin ();
	R_AliasSetUpTransform (currententity->trivial_accept);
	R_AliasSetupLighting (plighting);
	R_AliasSetupFrame ();

	if (!currententity->colormap)
		Sys_Error ("R_AliasDrawModel: !currententity->colormap");

	r_affinetridesc.drawtype = (currententity->trivial_accept == 3) &&
			r_recursiveaffinetriangles;

	if (r_affinetridesc.drawtype)
	{
		D_PolysetUpdateTables ();		// FIXME: precalc...
	}

	acolormap = currententity->colormap;
	if (r_pixbytes == 2)
		acolormap = R_AliasColormap16 ();

	if (currententity != &cl.viewent)
		ziscale = (float)0x8000 * (float)0x10000;
	else
		ziscale = (float)0x8000 * (float)0x10000 * 3.0;

	if (currententity->trivial_accept)
		R_AliasPrepareUnclippedPoints ();
	else
		R_AliasPreparePoints ();
}


/*
================
R_AliasColormap16

warpQuake 16bpp: the 16-bit colormap for the current entity.  A player's
colours come as a translated copy of the 8-bit colormap (CL_NewTranslation);
the 16-bit one is translated the same way, from the scoreboard colours, and
kept per slot until they or the colour tables change.
================
*/
static void *R_AliasColormap16 (void)
{
	static unsigned short	*trans16[MAX_SCOREBOARD];
	static int				transcolors[MAX_SCOREBOARD], transgen[MAX_SCOREBOARD];
	byte			map[256];
	unsigned short	*dest;
	const unsigned short	*src;
	int				slot, i, j, top, bottom;

	for (slot = 0 ; slot < cl.maxclients && slot < MAX_SCOREBOARD ; slot++)
		if (currententity->colormap == cl.scores[slot].translations)
			break;
	if (slot >= cl.maxclients || slot >= MAX_SCOREBOARD)
		return vid.colormap16;

	if (!trans16[slot])
	{
		trans16[slot] = malloc (VID_GRADES*256*sizeof(unsigned short));
		if (!trans16[slot])
			return vid.colormap16;
		transgen[slot] = -1;
	}
	if (transgen[slot] != d_rgbgeneration || transcolors[slot] != cl.scores[slot].colors)
	{
		// CL_NewTranslation's ranges, as an index map
		top = cl.scores[slot].colors & 0xf0;
		bottom = (cl.scores[slot].colors & 15) << 4;
		for (i = 0 ; i < 256 ; i++)
			map[i] = i;
		for (j = 0 ; j < 16 ; j++)
		{
			map[TOP_RANGE+j] = (top < 128) ? top + j : top + 15 - j;
			map[BOTTOM_RANGE+j] = (bottom < 128) ? bottom + j : bottom + 15 - j;
		}
		dest = trans16[slot];
		src = vid.colormap16;
		for (i = 0 ; i < VID_GRADES ; i++, dest += 256, src += 256)
			for (j = 0 ; j < 256 ; j++)
				dest[j] = src[map[j]];
		transgen[slot] = d_rgbgeneration;
		transcolors[slot] = cl.scores[slot].colors;
	}
	return trans16[slot];
}


/*
================
R_AliasWorldCorners

warpQuake z coverage (d_zcover.c): the 8 corners of entity e's current frame
bounding box, in world space - the corners R_AliasCheckBBox starts from,
through the model half of R_AliasSetUpTransform (scale, angles, origin).
For a group the frame's box covers all its poses.
================
*/
void R_AliasWorldCorners (entity_t *e, vec3_t corners[8])
{
	int					i, frame;
	aliashdr_t			*pahdr;
	mdl_t				*mdl;
	maliasframedesc_t	*pframedesc;
	vec3_t				angles, forward, right, up, p;

	pahdr = Mod_Extradata (e->model);
	mdl = (mdl_t *)((byte *)pahdr + pahdr->model);
	frame = e->frame;
	if ((frame >= mdl->numframes) || (frame < 0))
		frame = 0;
	pframedesc = &pahdr->frames[frame];

	angles[ROLL] = e->angles[ROLL];
	angles[PITCH] = -e->angles[PITCH];
	angles[YAW] = e->angles[YAW];
	AngleVectors (angles, forward, right, up);

	for (i=0 ; i<8 ; i++)
	{
		p[0] = (float)((i & 4) ? pframedesc->bboxmax.v[0] : pframedesc->bboxmin.v[0]);
		p[1] = (float)((i & 2) ? pframedesc->bboxmax.v[1] : pframedesc->bboxmin.v[1]);
		p[2] = (float)((i & 1) ? pframedesc->bboxmax.v[2] : pframedesc->bboxmin.v[2]);
		p[0] = p[0] * mdl->scale[0] + mdl->scale_origin[0];
		p[1] = p[1] * mdl->scale[1] + mdl->scale_origin[1];
		p[2] = p[2] * mdl->scale[2] + mdl->scale_origin[2];
		corners[i][0] = e->origin[0] + forward[0]*p[0] - right[0]*p[1] + up[0]*p[2];
		corners[i][1] = e->origin[1] + forward[1]*p[0] - right[1]*p[1] + up[1]*p[2];
		corners[i][2] = e->origin[2] + forward[2]*p[0] - right[2]*p[1] + up[2]*p[2];
	}
}
