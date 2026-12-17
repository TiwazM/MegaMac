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
// d_part.c: software driver module for drawing particles

#include "quakedef.h"
#include "d_local.h"


/*
==============
D_EndParticles
==============
*/
void D_EndParticles (void)
{
// not used by software driver
}


/*
==============
D_StartParticles
==============
*/
void D_StartParticles (void)
{
// not used by software driver
}

/*
==============
D_ProjectParticle

warpQuake: D_DrawParticle's projection, as its own step.  The z coverage
pass (d_zcover.c) runs it before the world is drawn, to know where the
particle will draw, and D_DrawParticle then reuses the result instead of
projecting again.  One function for both, so both see exactly the same
pixel whatever the compiler does with the floats.
==============
*/
void D_ProjectParticle (particle_t *pparticle)
{
	vec3_t	local, transformed;
	float	zi;
	int		u, v;

	pparticle->wq_frame = r_framecount;
	pparticle->wq_u = -1;		// not drawn, until proven otherwise

// transform point
	VectorSubtract (pparticle->org, r_origin, local);

	// MegaMac: a step at a time, for those behind the view or beside it
	transformed[2] = DotProduct(local, r_ppn);		

	if (transformed[2] < PARTICLE_Z_CLIP)
		return;

// project the point
// FIXME: preadjust xcenter and ycenter
	zi = 1.0 / transformed[2];
	transformed[0] = DotProduct(local, r_pright);
	u = (int)(xcenter + zi * transformed[0] + 0.5);
	if (u > d_vrectright_particle || u < d_vrectx)
		return;
	transformed[1] = DotProduct(local, r_pup);
	v = (int)(ycenter - zi * transformed[1] + 0.5);
	if (v > d_vrectbottom_particle || v < d_vrecty)
		return;

	pparticle->wq_u = u;
	pparticle->wq_v = v;
	pparticle->wq_izi = (int)(zi * 0x8000);
}

/*
==============
D_DrawParticle
==============
*/
#if MEGAMAC
// r_halflines: a row of the view is two lines of the screen, so a particle gets half its
// rows (rounded up) and stays square
extern int	r_vshift;
#define PROWS(n)	((((n) << d_y_aspect_shift) + r_vshift) >> r_vshift)
#else
#define PROWS(n)	((n) << d_y_aspect_shift)
#endif

void D_DrawParticle (particle_t *pparticle)
{
	byte	*pdest;
	short	*pz;
	int		i, izi, pix, count, u, v;

	if (pparticle->wq_frame != r_framecount)
		D_ProjectParticle (pparticle);
	if (pparticle->wq_u < 0)
		return;
	u = pparticle->wq_u;
	v = pparticle->wq_v;
	izi = pparticle->wq_izi;

	pz = d_pzbuffer + (d_zwidth * v) + u;
	pdest = d_viewbuffer + d_scantable[v] + u;

	pix = izi >> d_pix_shift;

	if (pix < d_pix_min)
		pix = d_pix_min;
	else if (pix > d_pix_max)
		pix = d_pix_max;

	// warpQuake 16bpp: one loop for every size (particles are few)
	if (r_pixbytes == 2)
	{
		unsigned short	*pd = (unsigned short *)d_viewbuffer + d_scantable[v] + u;
		unsigned short	c = d_8to16table[(int)pparticle->color & 255];	// a float here

		for (count = PROWS (pix) ; count ; count--, pz += d_zwidth, pd += screenwidth)
		{
			for (i=0 ; i<pix ; i++)
			{
				if (pz[i] <= izi)
				{
					pz[i] = izi;
					pd[i] = c;
				}
			}
		}
		return;
	}

	switch (pix)
	{
	case 1:
		count = PROWS (1);

		for ( ; count ; count--, pz += d_zwidth, pdest += screenwidth)
		{
			if (pz[0] <= izi)
			{
				pz[0] = izi;
				pdest[0] = pparticle->color;
			}
		}
		break;

	case 2:
		count = PROWS (2);

		for ( ; count ; count--, pz += d_zwidth, pdest += screenwidth)
		{
			if (pz[0] <= izi)
			{
				pz[0] = izi;
				pdest[0] = pparticle->color;
			}

			if (pz[1] <= izi)
			{
				pz[1] = izi;
				pdest[1] = pparticle->color;
			}
		}
		break;

	case 3:
		count = PROWS (3);

		for ( ; count ; count--, pz += d_zwidth, pdest += screenwidth)
		{
			if (pz[0] <= izi)
			{
				pz[0] = izi;
				pdest[0] = pparticle->color;
			}

			if (pz[1] <= izi)
			{
				pz[1] = izi;
				pdest[1] = pparticle->color;
			}

			if (pz[2] <= izi)
			{
				pz[2] = izi;
				pdest[2] = pparticle->color;
			}
		}
		break;

	case 4:
		count = PROWS (4);

		for ( ; count ; count--, pz += d_zwidth, pdest += screenwidth)
		{
			if (pz[0] <= izi)
			{
				pz[0] = izi;
				pdest[0] = pparticle->color;
			}

			if (pz[1] <= izi)
			{
				pz[1] = izi;
				pdest[1] = pparticle->color;
			}

			if (pz[2] <= izi)
			{
				pz[2] = izi;
				pdest[2] = pparticle->color;
			}

			if (pz[3] <= izi)
			{
				pz[3] = izi;
				pdest[3] = pparticle->color;
			}
		}
		break;

	default:
		count = PROWS (pix);

		for ( ; count ; count--, pz += d_zwidth, pdest += screenwidth)
		{
			for (i=0 ; i<pix ; i++)
			{
				if (pz[i] <= izi)
				{
					pz[i] = izi;
					pdest[i] = pparticle->color;
				}
			}
		}
		break;
	}
}
