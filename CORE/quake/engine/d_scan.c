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
// d_scan.c
//
// Portable C scan-level rasterization code, all pixel depths.

#include "quakedef.h"
#include "wq_prof.h"
#include "r_local.h"
#include "d_local.h"

unsigned char	*r_turb_pbase, *r_turb_pdest;
fixed16_t		r_turb_s, r_turb_t, r_turb_sstep, r_turb_tstep;
int				*r_turb_turb;
int				r_turb_spancount;

void D_DrawTurbulent8Span (void);
void D_DrawTurbulentRGBSpan (void);


#if MEGAMAC
// r_halflines: the warp runs inside R_RenderView, where vid.rowbytes is doubled; it stretches
// the half-high view over every line of the screen
extern int	r_vshift;
#define D_WARPROW	(vid.rowbytes >> r_vshift)
#else
#define D_WARPROW	vid.rowbytes
#endif

/*
=============
D_WarpScreen

// this performs a slight compression of the screen at the same time as
// the sine warp, to keep the edges from wrapping
=============
*/
void D_WarpScreen (void)
{
	int		w, h;
	int		u,v;
	byte	*dest;
	int		*turb;
	int		*col;
	byte	**row;
	byte	*rowptr[MAXHEIGHT+(AMP2*2)];
	int		column[MAXWIDTH+(AMP2*2)];
	float	wratio, hratio;

	w = r_refdef.vrect.width;
	h = r_refdef.vrect.height;

	wratio = w / (float)scr_vrect.width;
	hratio = h / (float)scr_vrect.height;

	for (v=0 ; v<scr_vrect.height+AMP2*2 ; v++)
	{
		rowptr[v] = d_viewbuffer + (r_refdef.vrect.y * screenwidth) +
				 (screenwidth * (int)((float)v * hratio * h / (h + AMP2 * 2)));
	}

	for (u=0 ; u<scr_vrect.width+AMP2*2 ; u++)
	{
		column[u] = r_refdef.vrect.x +
				(int)((float)u * wratio * w / (w + AMP2 * 2));
	}

	turb = intsintable + ((int)(cl.time*SPEED)&(CYCLE-1));

	// warpQuake 16bpp: the same, with 16-bit pixels (rowptr[] was set up in
	// pixels from a byte pointer: twice its offset is the row's address)
	if (r_pixbytes == 2)
	{
		unsigned short	*dest16 = (unsigned short *)vid.buffer + scr_vrect.y * D_WARPROW + scr_vrect.x;
		unsigned short	**row16;

		for (v=0 ; v<scr_vrect.height+AMP2*2 ; v++)
			rowptr[v] = d_viewbuffer + (rowptr[v] - d_viewbuffer) * 2;

		for (v=0 ; v<scr_vrect.height ; v++, dest16 += D_WARPROW)
		{
			col = &column[turb[v]];
			row16 = (unsigned short **)&rowptr[v];

			for (u=0 ; u<scr_vrect.width ; u+=4)
			{
				dest16[u+0] = row16[turb[u+0]][col[u+0]];
				dest16[u+1] = row16[turb[u+1]][col[u+1]];
				dest16[u+2] = row16[turb[u+2]][col[u+2]];
				dest16[u+3] = row16[turb[u+3]][col[u+3]];
			}
		}
		return;
	}

	dest = vid.buffer + scr_vrect.y * D_WARPROW + scr_vrect.x;

	for (v=0 ; v<scr_vrect.height ; v++, dest += D_WARPROW)
	{
		col = &column[turb[v]];
		row = &rowptr[v];

		for (u=0 ; u<scr_vrect.width ; u+=4)
		{
			dest[u+0] = row[turb[u+0]][col[u+0]];
			dest[u+1] = row[turb[u+1]][col[u+1]];
			dest[u+2] = row[turb[u+2]][col[u+2]];
			dest[u+3] = row[turb[u+3]][col[u+3]];
		}
	}
}

#if !WQ_ASM	// d_spans060.s
/*
=============
D_DrawTurbulent8Span
=============
*/
void D_DrawTurbulent8Span (void)
{
	int		sturb, tturb;

	do
	{
		sturb = ((r_turb_s + r_turb_turb[(r_turb_t>>16)&(CYCLE-1)])>>16)&63;
		tturb = ((r_turb_t + r_turb_turb[(r_turb_s>>16)&(CYCLE-1)])>>16)&63;
		*r_turb_pdest++ = *(r_turb_pbase + (tturb<<6) + sturb);
		r_turb_s += r_turb_sstep;
		r_turb_t += r_turb_tstep;
	} while (--r_turb_spancount > 0);
}

/*
=============
D_DrawTurbulentRGBSpan

warpQuake 16bpp: the same, through the palette (water is not lit)
=============
*/
void D_DrawTurbulentRGBSpan (void)
{
	int		sturb, tturb;
	unsigned short	*pdest = (unsigned short *)r_turb_pdest;

	do
	{
		sturb = ((r_turb_s + r_turb_turb[(r_turb_t>>16)&(CYCLE-1)])>>16)&63;
		tturb = ((r_turb_t + r_turb_turb[(r_turb_s>>16)&(CYCLE-1)])>>16)&63;
		*pdest++ = d_8to16table[*(r_turb_pbase + (tturb<<6) + sturb)];
		r_turb_s += r_turb_sstep;
		r_turb_t += r_turb_tstep;
	} while (--r_turb_spancount > 0);
	r_turb_pdest = (unsigned char *)pdest;
}

#endif	// !WQ_ASM

/*
=============
Turbulent8
=============
*/
void Turbulent8 (espan_t *pspan)
{
	int				count;
	fixed16_t		snext, tnext;
	float			sdivz, tdivz, zi, z, du, dv, spancountminus1;
	float			sdivz16stepu, tdivz16stepu, zi16stepu;
	void			(*drawspan)(void);	// warpQuake: 8 or 16 bpp
	
	drawspan = (r_pixbytes == 2) ? D_DrawTurbulentRGBSpan : D_DrawTurbulent8Span;
	r_turb_turb = sintable + ((int)(cl.time*SPEED)&(CYCLE-1));

	r_turb_sstep = 0;	// keep compiler happy
	r_turb_tstep = 0;	// ditto

	r_turb_pbase = (unsigned char *)cacheblock;

	sdivz16stepu = d_sdivzstepu * 16;
	tdivz16stepu = d_tdivzstepu * 16;
	zi16stepu = d_zistepu * 16;

	do
	{
		r_turb_pdest = (unsigned char *)((byte *)d_viewbuffer +
				((screenwidth * pspan->v) + pspan->u) * r_pixbytes);

		count = pspan->count;
		WQC_ADD (WQC_TURB_PIXELS, count);

	// calculate the initial s/z, t/z, 1/z, s, and t and clamp
		du = (float)pspan->u;
		dv = (float)pspan->v;

		sdivz = d_sdivzorigin + dv*d_sdivzstepv + du*d_sdivzstepu;
		tdivz = d_tdivzorigin + dv*d_tdivzstepv + du*d_tdivzstepu;
		zi = d_ziorigin + dv*d_zistepv + du*d_zistepu;
		z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

		r_turb_s = (int)(sdivz * z) + sadjust;
		if (r_turb_s > bbextents)
			r_turb_s = bbextents;
		else if (r_turb_s < 0)
			r_turb_s = 0;

		r_turb_t = (int)(tdivz * z) + tadjust;
		if (r_turb_t > bbextentt)
			r_turb_t = bbextentt;
		else if (r_turb_t < 0)
			r_turb_t = 0;

		do
		{
		// calculate s and t at the far end of the span
			if (count >= 16)
				r_turb_spancount = 16;
			else
				r_turb_spancount = count;

			count -= r_turb_spancount;

			if (count)
			{
			// calculate s/z, t/z, zi->fixed s and t at far end of span,
			// calculate s and t steps across span by shifting
				sdivz += sdivz16stepu;
				tdivz += tdivz16stepu;
				zi += zi16stepu;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 16)
					snext = 16;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 16)
					tnext = 16;	// guard against round-off error on <0 steps

				r_turb_sstep = (snext - r_turb_s) >> 4;
				r_turb_tstep = (tnext - r_turb_t) >> 4;
			}
			else
			{
			// calculate s/z, t/z, zi->fixed s and t at last pixel in span (so
			// can't step off polygon), clamp, calculate s and t steps across
			// span by division, biasing steps low so we don't run off the
			// texture
				spancountminus1 = (float)(r_turb_spancount - 1);
				sdivz += d_sdivzstepu * spancountminus1;
				tdivz += d_tdivzstepu * spancountminus1;
				zi += d_zistepu * spancountminus1;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point
				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 16)
					snext = 16;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 16)
					tnext = 16;	// guard against round-off error on <0 steps

				if (r_turb_spancount > 1)
				{
					r_turb_sstep = (snext - r_turb_s) / (r_turb_spancount - 1);
					r_turb_tstep = (tnext - r_turb_t) / (r_turb_spancount - 1);
				}
			}

			r_turb_s = r_turb_s & ((CYCLE<<16)-1);
			r_turb_t = r_turb_t & ((CYCLE<<16)-1);

			(*drawspan) ();

			r_turb_s = snext;
			r_turb_t = tnext;

		} while (count > 0);

	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}

#if !WQ_ASM	// d_spans060.s has both D_DrawSpans8 and D_DrawZSpans

/*
=============
D_DrawSpans8

warpQuake: frozen.  d_spans060.s reproduces vbcc's float code for this exact
function, and vbcc rounds a float local to single only where it spills it -
which moves with any edit here, even one added counter line.  Change it, and
the -crc comparison with the asm build has to be re-matched (vc -S).
=============
*/
void D_DrawSpans8 (espan_t *pspan)
{
	int				count, spancount;
	unsigned char	*pbase, *pdest;
	fixed16_t		s, t, snext, tnext, sstep, tstep;
	float			sdivz, tdivz, zi, z, du, dv, spancountminus1;
	float			sdivz8stepu, tdivz8stepu, zi8stepu;

	sstep = 0;	// keep compiler happy
	tstep = 0;	// ditto

	pbase = (unsigned char *)cacheblock;

	sdivz8stepu = d_sdivzstepu * 8;
	tdivz8stepu = d_tdivzstepu * 8;
	zi8stepu = d_zistepu * 8;

	do
	{
		pdest = (unsigned char *)((byte *)d_viewbuffer +
				(screenwidth * pspan->v) + pspan->u);

		count = pspan->count;
		WQC_ADD (WQC_SPAN_PIXELS, count);

	// calculate the initial s/z, t/z, 1/z, s, and t and clamp
		du = (float)pspan->u;
		dv = (float)pspan->v;

		sdivz = d_sdivzorigin + dv*d_sdivzstepv + du*d_sdivzstepu;
		tdivz = d_tdivzorigin + dv*d_tdivzstepv + du*d_tdivzstepu;
		zi = d_ziorigin + dv*d_zistepv + du*d_zistepu;
		z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

		s = (int)(sdivz * z) + sadjust;
		if (s > bbextents)
			s = bbextents;
		else if (s < 0)
			s = 0;

		t = (int)(tdivz * z) + tadjust;
		if (t > bbextentt)
			t = bbextentt;
		else if (t < 0)
			t = 0;

		do
		{
		// calculate s and t at the far end of the span
			if (count >= 8)
				spancount = 8;
			else
				spancount = count;

			count -= spancount;

			if (count)
			{
			// calculate s/z, t/z, zi->fixed s and t at far end of span,
			// calculate s and t steps across span by shifting
				sdivz += sdivz8stepu;
				tdivz += tdivz8stepu;
				zi += zi8stepu;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				sstep = (snext - s) >> 3;
				tstep = (tnext - t) >> 3;
			}
			else
			{
			// calculate s/z, t/z, zi->fixed s and t at last pixel in span (so
			// can't step off polygon), clamp, calculate s and t steps across
			// span by division, biasing steps low so we don't run off the
			// texture
				spancountminus1 = (float)(spancount - 1);
				sdivz += d_sdivzstepu * spancountminus1;
				tdivz += d_tdivzstepu * spancountminus1;
				zi += d_zistepu * spancountminus1;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point
				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				if (spancount > 1)
				{
					sstep = (snext - s) / (spancount - 1);
					tstep = (tnext - t) / (spancount - 1);
				}
			}

			do
			{
				*pdest++ = *(pbase + (s >> 16) + (t >> 16) * cachewidth);
				s += sstep;
				t += tstep;
			} while (--spancount > 0);

			s = snext;
			t = tnext;

		} while (count > 0);

	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}

/*
=============
D_DrawSpans16

warpQuake: D_DrawSpans8 with 16-pixel blocks - what id's x86 asm drew
(d_draw16.s), restored as C so the 68060 asm has a reference to match.
Frozen for the same reason as D_DrawSpans8: d_spans060.s repeats vbcc's
float code for it.
=============
*/
void D_DrawSpans16f (espan_t *pspan)
{
	int				count, spancount;
	unsigned char	*pbase, *pdest;
	fixed16_t		s, t, snext, tnext, sstep, tstep;
	float			sdivz, tdivz, zi, z, du, dv, spancountminus1;
	float			sdivz16stepu, tdivz16stepu, zi16stepu;

	sstep = 0;	// keep compiler happy
	tstep = 0;	// ditto

	pbase = (unsigned char *)cacheblock;

	sdivz16stepu = d_sdivzstepu * 16;
	tdivz16stepu = d_tdivzstepu * 16;
	zi16stepu = d_zistepu * 16;

	do
	{
		pdest = (unsigned char *)((byte *)d_viewbuffer +
				(screenwidth * pspan->v) + pspan->u);

		count = pspan->count;
		WQC_ADD (WQC_SPAN_PIXELS, count);

	// calculate the initial s/z, t/z, 1/z, s, and t and clamp
		du = (float)pspan->u;
		dv = (float)pspan->v;

		sdivz = d_sdivzorigin + dv*d_sdivzstepv + du*d_sdivzstepu;
		tdivz = d_tdivzorigin + dv*d_tdivzstepv + du*d_tdivzstepu;
		zi = d_ziorigin + dv*d_zistepv + du*d_zistepu;
		z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

		s = (int)(sdivz * z) + sadjust;
		if (s > bbextents)
			s = bbextents;
		else if (s < 0)
			s = 0;

		t = (int)(tdivz * z) + tadjust;
		if (t > bbextentt)
			t = bbextentt;
		else if (t < 0)
			t = 0;

		do
		{
		// calculate s and t at the far end of the span
			if (count >= 16)
				spancount = 16;
			else
				spancount = count;

			count -= spancount;

			if (count)
			{
			// calculate s/z, t/z, zi->fixed s and t at far end of span,
			// calculate s and t steps across span by shifting
				sdivz += sdivz16stepu;
				tdivz += tdivz16stepu;
				zi += zi16stepu;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				sstep = (snext - s) >> 4;
				tstep = (tnext - t) >> 4;
			}
			else
			{
			// calculate s/z, t/z, zi->fixed s and t at last pixel in span (so
			// can't step off polygon), clamp, calculate s and t steps across
			// span by division, biasing steps low so we don't run off the
			// texture
				spancountminus1 = (float)(spancount - 1);
				sdivz += d_sdivzstepu * spancountminus1;
				tdivz += d_tdivzstepu * spancountminus1;
				zi += d_zistepu * spancountminus1;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point
				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				if (spancount > 1)
				{
					sstep = (snext - s) / (spancount - 1);
					tstep = (tnext - t) / (spancount - 1);
				}
			}

			do
			{
				*pdest++ = *(pbase + (s >> 16) + (t >> 16) * cachewidth);
				s += sstep;
				t += tstep;
			} while (--spancount > 0);

			s = snext;
			t = tnext;

		} while (count > 0);

	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}

/*
=============
D_DrawSpansRGB

warpQuake 16bpp: D_DrawSpans16 with 16-bit texels and pixels (the surface
cache holds lit RGB pixels)
=============
*/
void D_DrawSpansRGB (espan_t *pspan)
{
	int				count, spancount;
	unsigned short	*pbase, *pdest;
	fixed16_t		s, t, snext, tnext, sstep, tstep;
	float			sdivz, tdivz, zi, z, du, dv, spancountminus1;
	float			sdivz16stepu, tdivz16stepu, zi16stepu;

	sstep = 0;	// keep compiler happy
	tstep = 0;	// ditto

	pbase = (unsigned short *)cacheblock;

	sdivz16stepu = d_sdivzstepu * 16;
	tdivz16stepu = d_tdivzstepu * 16;
	zi16stepu = d_zistepu * 16;

	do
	{
		pdest = (unsigned short *)d_viewbuffer +
				(screenwidth * pspan->v) + pspan->u;

		count = pspan->count;
		WQC_ADD (WQC_SPAN_PIXELS, count);

	// calculate the initial s/z, t/z, 1/z, s, and t and clamp
		du = (float)pspan->u;
		dv = (float)pspan->v;

		sdivz = d_sdivzorigin + dv*d_sdivzstepv + du*d_sdivzstepu;
		tdivz = d_tdivzorigin + dv*d_tdivzstepv + du*d_tdivzstepu;
		zi = d_ziorigin + dv*d_zistepv + du*d_zistepu;
		z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

		s = (int)(sdivz * z) + sadjust;
		if (s > bbextents)
			s = bbextents;
		else if (s < 0)
			s = 0;

		t = (int)(tdivz * z) + tadjust;
		if (t > bbextentt)
			t = bbextentt;
		else if (t < 0)
			t = 0;

		do
		{
		// calculate s and t at the far end of the span
			if (count >= 16)
				spancount = 16;
			else
				spancount = count;

			count -= spancount;

			if (count)
			{
			// calculate s/z, t/z, zi->fixed s and t at far end of span,
			// calculate s and t steps across span by shifting
				sdivz += sdivz16stepu;
				tdivz += tdivz16stepu;
				zi += zi16stepu;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point

				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				sstep = (snext - s) >> 4;
				tstep = (tnext - t) >> 4;
			}
			else
			{
			// calculate s/z, t/z, zi->fixed s and t at last pixel in span (so
			// can't step off polygon), clamp, calculate s and t steps across
			// span by division, biasing steps low so we don't run off the
			// texture
				spancountminus1 = (float)(spancount - 1);
				sdivz += d_sdivzstepu * spancountminus1;
				tdivz += d_tdivzstepu * spancountminus1;
				zi += d_zistepu * spancountminus1;
				z = (float)0x10000 / zi;	// prescale to 16.16 fixed-point
				snext = (int)(sdivz * z) + sadjust;
				if (snext > bbextents)
					snext = bbextents;
				else if (snext < 8)
					snext = 8;	// prevent round-off error on <0 steps from
								//  from causing overstepping & running off the
								//  edge of the texture

				tnext = (int)(tdivz * z) + tadjust;
				if (tnext > bbextentt)
					tnext = bbextentt;
				else if (tnext < 8)
					tnext = 8;	// guard against round-off error on <0 steps

				if (spancount > 1)
				{
					sstep = (snext - s) / (spancount - 1);
					tstep = (tnext - t) / (spancount - 1);
				}
			}

			do
			{
				*pdest++ = *(pbase + (s >> 16) + (t >> 16) * cachewidth);
				s += sstep;
				t += tstep;
			} while (--spancount > 0);

			s = snext;
			t = tnext;

		} while (count > 0);

	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}

/*
=============
D_DrawZSpans
=============
*/
void D_DrawZSpans (espan_t *pspan)
{
	int				count, doublecount, izistep;
	int				izi;
	short			*pdest;
	double			zi;
	float			du, dv;

// FIXME: check for clamping/range problems
// we count on FP exceptions being turned off to avoid range problems
	izistep = (int)(d_zistepu * 0x8000 * 0x10000);

	do
	{
		int		lo, hi;

	// warpQuake: only the part of the row anything will read (d_zcover.c)
		lo = d_zcov[pspan->v][0];
		hi = d_zcov[pspan->v][1];
		if (lo < pspan->u)
			lo = pspan->u;
		if (hi > pspan->u + pspan->count)
			hi = pspan->u + pspan->count;
		if (lo >= hi)
			continue;

		pdest = d_pzbuffer + (d_zwidth * pspan->v) + lo;

		count = hi - lo;
		WQC_ADD (WQC_ZSPAN_PIXELS, count);

	// calculate the initial 1/z
		du = (float)pspan->u;
		dv = (float)pspan->v;

		zi = d_ziorigin + dv*d_zistepv + du*d_zistepu;
	// we count on FP exceptions being turned off to avoid range problems
		izi = (int)(zi * 0x8000 * 0x10000);
	// ... and where stepping from the span's start would have it at lo
		izi += (lo - pspan->u) * izistep;

		if ((intptr_t)pdest & 0x02)
		{
			*pdest++ = (short)(izi >> 16);
			izi += izistep;
			count--;
		}

		if ((doublecount = count >> 1) > 0)
		{
		// warpQuake: id packed the pair into one int with the second pixel
		// in the high half - right on x86, swapped on a big-endian 68k.
		// Two shorts are endian-neutral; d_spans060.s packs them correctly.
			do
			{
				pdest[0] = (short)(izi >> 16);
				izi += izistep;
				pdest[1] = (short)(izi >> 16);
				izi += izistep;
				pdest += 2;
			} while (--doublecount > 0);
		}

		if (count & 1)
			*pdest = (short)(izi >> 16);

	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}

#endif	// !WQ_ASM

/*
=============
D_SetISpans

MegaMac: the current surface's gradients as integers for the integer span
drawer (d_ispans040.s, which explains the scales). Surfaces without a nearest
1/z and slivers seen edge on are left to the float drawer.
=============
*/
cvar_t	d_intspans = {"d_intspans", "1"};
int		d_recip[63];				// 2^31 / n

// MegaMac round 4: sx = extra bits off S and T, for faces wider than 256 texels (the water:
// TurbulentI shifts its points back); 0 for the span drawer, as before
qboolean D_SetISpansX (ispan_t *is, espan_t *pspan, float nearzi, int sx)
{
	union { float f; unsigned u; }	x;
	double			scale, sscale, adj, zu, zv, zo, su, sv, tu, tv, u0, v0;
	int				e, i;

	x.f = nearzi;
	e = (int)(x.u >> 23) - 127;			// nearzi < 2^(e+1); a negative one gives a large e
	if (e < -60 || e > -1)				// (the z-buffer's 1/z * 2^31 has to fit)
		return false;
	if (!d_recip[1])
		for (i = 1 ; i < 64 ; i++)
			d_recip[i-1] = (i == 1) ? 0x7fffffff : (int)(0x80000000u / i);

	x.u = (unsigned)(29 - e + 127) << 23;
	scale = x.f;
	sscale = scale * (1.0 / 256.0) / (double)(1 << sx);
	zu = d_zistepu * scale;
	zv = d_zistepv * scale;
	// s and t from the cache block's corner, 1/64 texel inside (the drawer's margin)
	adj = (sadjust + 0x400) * (1.0 / 16777216.0) / (double)(1 << sx);
	su = d_sdivzstepu * sscale + zu * adj;
	sv = d_sdivzstepv * sscale + zv * adj;
	// the origin is the first span's start: at 0,0 the plane can be far out of range
	u0 = pspan->u;
	v0 = pspan->v;
	zo = d_ziorigin + u0 * d_zistepu + v0 * d_zistepv;
	is->izo = (int)(zo * 2147483648.0);
	zo *= scale;
	is->sr = (int)((d_sdivzorigin + u0 * d_sdivzstepu + v0 * d_sdivzstepv) * sscale + zo * adj);
	adj = (tadjust + 0x400) * (1.0 / 16777216.0) / (double)(1 << sx);
	tu = d_tdivzstepu * sscale + zu * adj;
	tv = d_tdivzstepv * sscale + zv * adj;
	is->tr = (int)((d_tdivzorigin + u0 * d_tdivzstepu + v0 * d_tdivzstepv) * sscale + zo * adj);

	// a sliver seen edge on: a pixel's step does not fit
#define TOOBIG(x)	(fabs (x) >= 1073741824.0)
	if (TOOBIG (zu) || TOOBIG (zv) || TOOBIG (su) || TOOBIG (sv) || TOOBIG (tu) || TOOBIG (tv))
		return false;
	is->su = (int)su;
	is->sv = (int)sv;
	is->tu = (int)tu;
	is->tv = (int)tv;
	is->zu = (int)zu;
	is->zv = (int)zv;
	is->zr = (int)zo;
	is->izu = (int)(d_zistepu * 2147483648.0);
	is->izv = (int)(d_zistepv * 2147483648.0);
	is->v = is->v0 = pspan->v;
	is->u0 = pspan->u;
	// the perspective correct points: how far apart (d_ispans040.s)
	is->sh = 4;
	is->len = 16;
	is->sn = is->su << 4;
	is->tn = is->tu << 4;
	is->zn = is->zu << 4;
	i = abs (is->zu);
	is->th32 = (i < 0x400000) ? i * 256 : 0x7fffffff;
	is->th64 = (i < 0x100000) ? i * 1024 : 0x7fffffff;
	is->smax = bbextents - 0x800;
	is->tmax = bbextentt - 0x800;
	for (i = 4 ; (1 << i) < cachewidth ; i++)
		;
	is->k = 16 - i;
	is->mask = (-1 << i) & 0xffff;
	is->k2 = 16 + i;
	is->block = (byte *)cacheblock;
	is->spans = pspan;
	return true;
}

#if MEGAMAC
/*
=============
TurbulentI

MegaMac round 4 (2026-12-25): Turbulent8 with D_SetISpans' integer gradients instead of a
float divide and two conversions every 16 pixels - the points as d_ispans040.s's EndPoint
makes them (q = 2^50 / Z, s = the high half of S * q, x 64, 16.16), clamped inside the block
as there; the last block's steps by d_recip as there. The pixels are D_DrawTurbulent8Span's.
=============
*/
#define ZMIN_I	0x80001
#define SMIN_I	0x400

static inline unsigned TurbQ (int Z)		// 2^50 / Z
{
	int		hi = 1 << 18, lo = 0;

	if (Z < ZMIN_I)
		Z = ZMIN_I;
	__asm__ ("divu.l %2,%0:%1" : "+d" (hi), "+d" (lo) : "d" (Z));
	return lo;
}

static int	turb_sh;				// 6 + TurbulentI's sx

static inline int TurbAt (int S, unsigned q, int max)	// s in 16.16, clamped
{
	int		s = MulHi (S, q) << turb_sh;

	if ((unsigned)s > (unsigned)max)
		s = (s < 0) ? SMIN_I : max;
	return s;
}

void TurbulentI (ispan_t *is, int sx)
{
	espan_t		*pspan = is->spans;
	int			count, n, du, dv, Z, S, T, s, t, snext, tnext, r;
	unsigned	q;

	turb_sh = 6 + sx;
	r_turb_turb = sintable + ((int)(cl.time*SPEED)&(CYCLE-1));
	r_turb_pbase = (unsigned char *)cacheblock;
	do
	{
		r_turb_pdest = (unsigned char *)d_viewbuffer + screenwidth * pspan->v + pspan->u;
		count = pspan->count;
		WQC_ADD (WQC_TURB_PIXELS, count);
		du = pspan->u - is->u0;
		dv = pspan->v - is->v0;
		Z = is->zr + du * is->zu + dv * is->zv;
		S = is->sr + du * is->su + dv * is->sv;
		T = is->tr + du * is->tu + dv * is->tv;
		q = TurbQ (Z);
		s = TurbAt (S, q, is->smax);
		t = TurbAt (T, q, is->tmax);
		do
		{
			n = (count >= 16) ? 16 : count;
			count -= n;
			if (count)
			{
				Z += is->zu << 4;
				S += is->su << 4;
				T += is->tu << 4;
				q = TurbQ (Z);
				snext = TurbAt (S, q, is->smax);
				tnext = TurbAt (T, q, is->tmax);
				r_turb_sstep = (snext - s) >> 4;
				r_turb_tstep = (tnext - t) >> 4;
			}
			else
			{
				q = TurbQ (Z + (n - 1) * is->zu);
				snext = TurbAt (S + (n - 1) * is->su, q, is->smax);
				tnext = TurbAt (T + (n - 1) * is->tu, q, is->tmax);
				if (n > 1)
				{
					r = d_recip[n - 2];				// 2^31 / (n - 1)
					r_turb_sstep = MulHi (snext - s, r) << 1;
					r_turb_tstep = MulHi (tnext - t, r) << 1;
				}
			}
			r_turb_s = s & ((CYCLE<<16)-1);
			r_turb_t = t & ((CYCLE<<16)-1);
			r_turb_spancount = n;
			D_DrawTurbulent8Span ();
			s = snext;
			t = tnext;
		} while (count > 0);
	} while ((pspan = OFS_SPAN (pspan->next)) != NULL);
}
#endif

qboolean D_SetISpans (ispan_t *is, espan_t *pspan, float nearzi)
{
	return D_SetISpansX (is, pspan, nearzi, 0);
}

// the one-surface path (d_intspans 0, d_subdiv16 changes)
void D_DrawSpans16 (espan_t *pspan)
{
	D_DrawSpans16f (pspan);
}
