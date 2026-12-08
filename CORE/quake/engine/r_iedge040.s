;
; r_iedge040.s -- MegaMac: world edges in integers (2026-12-08)
;
; R_ClipEdge with R_EmitEdge folded in, in place of r_draw060.s, whose floating point took a
; sixth of a busy frame on the MegaMac's 68040 (a plane test of an edge ~200 clocks, a
; vertex ~450, an edge ~350).
;
; A world vertex is turned into view space once per view (r_projstamp) with nine integer
; multiplies, and gets a verdict for each side of the view: inside, outside, or within a
; unit of it. An edge with both ends inside the sides in question is emitted, one with
; both ends outside is dropped; everything else goes through id's float clipping. What is
; emitted has u and v in 12.20 fixed point, a world vertex always from its entry in
; r_projverts, so that the edges that meet in it agree to the last bit.
;
; Scales (R_SetIProj, r_draw.c): the vertices in 1/32 unit, the axes * 2^12, so x, y, z in
; 2^-17 units; the sides' normals * 2^14.
;
	machine	68040

	xref	_cacheoffset		; unsigned: edge cache state of this edge
	xref	_r_framecount
	xref	_r_leftclipped		; qboolean
	xref	_r_rightclipped
	xref	_r_leftenter		; mvertex_t: where the edge crosses the left ...
	xref	_r_leftexit
	xref	_r_rightenter		; ... and the right plane
	xref	_r_rightexit
	xref	_r_lastvertvalid	; qboolean: r_u1, r_v1, r_lzi1, r_ceilv1 are pv0's
	xref	_r_u1				; float: the last emitted vertex, projected
	xref	_r_v1
	xref	_r_lzi1
	xref	_r_ceilv1			; int
	xref	_r_nearzi			; float: nearest 1/z of the surface
	xref	_r_nearzionly		; qboolean: right edges only update r_nearzi
	xref	_r_emitted			; int
	xref	_r_pedge			; medge_t *: the edge's owner
	xref	_edge_p				; edge_t *: next free edge
	xref	_surface_p			; surf_t *: the surface being built
	xref	_surfaces
	xref	_newedges			; edge_t *[MAXHEIGHT]: edges starting per line
	xref	_removeedges		; edge_t *[MAXHEIGHT]: edges ending per line
	xref	_modelorg			; vec3_t: eye in the model's frame
	xref	_vright				; vec3_t: view axes
	xref	_vup
	xref	_vpn
	xref	_xscale				; float
	xref	_yscale
	xref	_xcenter
	xref	_ycenter
	xref	_r_refdef			; refdef_t; clamps at the RD_* offsets
	xref	_r_projverts		; projvert_t *: projected world vertices
	xref	_r_projvertbase		; mvertex_t *: the world's vertices ...
	xref	_r_projlimit		; ... and their size in bytes
	xref	_r_projstamp		; int: entries with this stamp are valid
	xref	_r_projhits			; unsigned long: profile counters
	xref	_r_projmisses
	xref	_r_ip				; int [40]: IP_*

	xdef	_R_ClipEdge

IP_X		equ	0			; the right axis and the eye on it
IP_Y		equ	16			; up
IP_Z		equ	32			; forward
IP_SIDE		equ	48			; left, right, top, bottom: x or y's factor, z's
IP_XC		equ	80			; the view's centre, 12.20
IP_YC		equ	84
IP_XS		equ	88			; xscale, -yscale, 12.20
IP_YS		equ	92
IP_UMIN		equ	96
IP_UMAX		equ	100
IP_VMIN		equ	104
IP_VMAX		equ	108
IP_STAMP	equ	114			; r_projstamp, its lower word
IP_AXES		equ	116			; right, up, forward * 2^30

; projvert_t (r_local.h): 32 bytes, twice an mvertex_t
PV_U		equ	0			; u, v (12.20) and 1/z; x, y, z until it is projected
PV_V		equ	4
PV_LZI		equ	8
PV_STAMP	equ	12			; word
PV_NOTIN	equ	14			; byte, a bit per side: not surely inside; bit 7: projected
PV_OUT		equ	15			; byte: surely outside
PV_XYZ		equ	16			; the vertex * 32

; refdef_t (render.h)
RD_FVRECTX_ADJ		equ	68
RD_FVRECTY_ADJ		equ	72
RD_VRECT_X_ADJ_SHIFT20	equ	76
RD_VRECTRIGHT_ADJ_SHIFT20	equ	80
RD_FVRECTRIGHT_ADJ	equ	84
RD_FVRECTBOTTOM_ADJ	equ	88
; edge_t (r_shared.h)
E_U		equ	0
E_USTEP		equ	4
E_NEXT		equ	8
E_SURF0		equ	12
E_NEXTREMOVE	equ	20
E_NEARZI	equ	24
E_OWNER		equ	28
E_SIZE		equ	48

FULLY_CLIPPED_CACHED	equ	$80000000
FRAMECOUNT_MASK		equ	$7FFFFFFF

; clipplane_t (r_local.h)
CP_DIST		equ	12
CP_NEXT		equ	16
CP_LEFTEDGE	equ	20			; byte
CP_RIGHTEDGE	equ	21			; byte
CP_BIT		equ	22			; byte: 1 << the side

NEARZ		equ	1<<18			; 2 units: closer is the float code's

	section	CODE,code

ClipVert	macro
	fmove.x	fp3,fp1
	fsub.x	fp4,fp1
	fmove.x	fp1,fp0
	fmove.x	fp3,fp1
	fdiv.x	fp0,fp1				; f
	fmove.s	(\2),fp2
	fmove.s	(\1),fp0
	fsub.x	fp0,fp2
	fmul.x	fp1,fp2
	fadd.x	fp0,fp2
	fmove.s	fp2,(\3)
	fmove.s	4(\2),fp2
	fmove.s	4(\1),fp0
	fsub.x	fp0,fp2
	fmul.x	fp1,fp2
	fadd.x	fp0,fp2
	fmove.s	fp2,4(\3)
	fmove.s	8(\2),fp2
	fmove.s	8(\1),fp0
	fsub.x	fp0,fp2
	fmul.x	fp2,fp1
	fadd.x	fp0,fp1
	fmove.s	fp1,8(\3)
	endm

; CopyVert buffer, dest: a 12-byte vertex (r_leftexit = clipvert ...)
CopyVert	macro
	move.l	(\1),\2
	move.l	4(\1),4+\2
	move.l	8(\1),8+\2
	endm

ProjectInto	macro
	fmove.s	(\1),fp0
	fsub.s	_modelorg,fp0
	fmove.s	fp0,v_loc
	fmove.s	4(\1),fp0
	fsub.s	4+_modelorg,fp0
	fmove.s	fp0,v_loc+4
	fmove.s	8(\1),fp0
	fsub.s	8+_modelorg,fp0
	fmove.s	fp0,v_loc+8
	fmove.s	_vright,fp0
	fmul.s	v_loc,fp0
	fmove.s	4+_vright,fp1
	fmul.s	v_loc+4,fp1
	fadd.x	fp1,fp0
	fmove.s	8+_vright,fp1
	fmul.s	v_loc+8,fp1
	fadd.x	fp0,fp1
	fmove.s	fp1,v_tr
	fmove.s	_vup,fp0
	fmul.s	v_loc,fp0
	fmove.s	4+_vup,fp1
	fmul.s	v_loc+4,fp1
	fadd.x	fp1,fp0
	fmove.s	8+_vup,fp1
	fmul.s	v_loc+8,fp1
	fadd.x	fp0,fp1
	fmove.s	fp1,v_tr+4
	fmove.s	_vpn,fp0
	fmul.s	v_loc,fp0
	fmove.s	4+_vpn,fp1
	fmul.s	v_loc+4,fp1
	fadd.x	fp1,fp0
	fmove.s	8+_vpn,fp1
	fmul.s	v_loc+8,fp1
	fadd.x	fp0,fp1
	fmove.s	fp1,v_tr+8
	fmove.s	v_tr+8,fp0
	fcmp.d	#$3f847ae147ae147b,fp0		; NEAR_CLIP 0.01
	fbge	.nc\@
	move.l	#$3c23d70a,v_tr+8		; 0.01f
.nc\@
	fmove.s	v_tr+8,fp0
	fmove.x	fp0,fp6
	fmove.d	#$3ff0000000000000,fp0
	fdiv.x	fp6,fp0				; 1.0 / z
	fmove.x	fp0,fp3
	fmove.s	_xscale,fp0
	fmul.x	fp3,fp0
	fmul.s	v_tr,fp0
	fmove.s	_xcenter,fp1
	fadd.x	fp0,fp1				; u
	fcmp.s	RD_FVRECTX_ADJ+_r_refdef,fp1
	fbge	.ul\@
	fmove.s	RD_FVRECTX_ADJ+_r_refdef,fp1
.ul\@
	fcmp.s	RD_FVRECTRIGHT_ADJ+_r_refdef,fp1
	fble	.uh\@
	fmove.s	RD_FVRECTRIGHT_ADJ+_r_refdef,fp1
.uh\@
	fmove.s	_yscale,fp0
	fmul.x	fp3,fp0
	fmul.s	v_tr+4,fp0
	fmove.s	_ycenter,fp7
	fsub.x	fp0,fp7				; v
	fcmp.s	RD_FVRECTY_ADJ+_r_refdef,fp7
	fbge	.vl\@
	fmove.s	RD_FVRECTY_ADJ+_r_refdef,fp7
.vl\@
	fcmp.s	RD_FVRECTBOTTOM_ADJ+_r_refdef,fp7
	fble	.vh\@
	fmove.s	RD_FVRECTBOTTOM_ADJ+_r_refdef,fp7
.vh\@
	fmove.s	fp1,(\2)
	fmove.s	fp7,4(\2)
	fmove.s	fp3,8(\2)
	endm

FreeBuffer	macro
	lea	v_cv,a3
	cmpa.l	a3,a5
	beq.s	.used\@
	cmpa.l	a3,a6
	bne.s	.free\@
.used\@
	lea	12(a3),a3
	cmpa.l	a3,a5
	beq.s	.used2\@
	cmpa.l	a3,a6
	bne.s	.free\@
.used2\@
	lea	12(a3),a3
	cmpa.l	a3,a5
	beq.s	.used\@			; (cannot happen twice: two pointers,
	cmpa.l	a3,a6				;  three buffers)
	beq.s	.used\@
.free\@
	endm

;------------------------------------------------------------------------------
; Vert: a0 = the r_projverts entry of the world vertex at byte offset d0, in view space
; and judged.  a2 = r_ip.  Uses d0-d3, a1.
;------------------------------------------------------------------------------
Row	macro					; \2 = (d1, d2, d3) . axis \1 - the eye
	move.l	d1,\2
	muls.l	\1(a2),\2
	move.l	d2,d0
	muls.l	\1+4(a2),d0
	add.l	d0,\2
	move.l	d3,d0
	muls.l	\1+8(a2),d0
	add.l	\1+12(a2),\2
	add.l	d0,\2
	endm

Side	macro					; side \1, its coordinate in \2
	move.l	\2,d0
	muls.l	IP_SIDE+8*\1(a2),d0
	move.l	d6,d1
	muls.l	IP_SIDE+8*\1+4(a2),d1
	add.l	d1,d0
	cmp.l	d7,d0
	bge	.in\@
	or.w	#$100<<\1,d3
	add.l	d7,d0
	bgt	.in\@
	or.w	#1<<\1,d3
.in\@
	endm

	cnop	0,4
Vert
	move.l	_r_projverts,a0
	add.l	d0,a0
	add.l	d0,a0
	move.w	PV_STAMP(a0),d1
	cmp.w	IP_STAMP(a2),d1
	bne	.new
	rts
.new
	movem.l	d4-d7,-(sp)
	movem.l	PV_XYZ(a0),d1-d3
	Row	IP_X,d4
	Row	IP_Y,d5
	Row	IP_Z,d6
	movem.l	d4-d6,(a0)
	moveq	#15,d7				; to 1/4 unit
	asr.l	d7,d4
	asr.l	d7,d5
	asr.l	d7,d6
	move.l	#65536,d7			; 1 unit (1/4 * 2^-14)
	moveq	#0,d3
	Side	0,d4
	Side	1,d4
	Side	2,d5
	Side	3,d5
	swap	d3
	move.w	IP_STAMP(a2),d3
	swap	d3
	move.l	d3,PV_STAMP(a0)			; and PV_NOTIN, PV_OUT: not projected yet
	movem.l	(sp)+,d4-d7
	rts

;------------------------------------------------------------------------------
; Proj: a0 = the projected vertex a1 (u, v, 1/z): its entry if it is a world vertex, else
; the entry a0 points to.  a2 = r_ip.  Uses d0-d3, a1, fp0, fp1.
;------------------------------------------------------------------------------
	cnop	0,4
Proj
	move.l	a1,d0
	sub.l	_r_projvertbase,d0
	cmp.l	_r_projlimit,d0
	bcc	ClippedVert
	move.l	a1,-(sp)
	bsr	Vert
	move.l	(sp)+,a1
	tst.b	PV_NOTIN(a0)
	bpl	.project
	rts
.project
	bset	#7,PV_NOTIN(a0)
Project
	move.l	PV_LZI(a0),d3			; z
	cmp.l	#NEARZ,d3
	blt	FProj
	fmove.l	d3,fp0				; 1/z, divided while the integer unit works
	fmove.s	#131072,fp1
	fdiv.x	fp0,fp1
	move.l	PV_U(a0),d0
	muls.l	IP_XS(a2),d1:d0
	divs.l	d3,d1:d0
	bvs	FProj
	add.l	IP_XC(a2),d0
	cmp.l	IP_UMIN(a2),d0
	bge	.ul
	move.l	IP_UMIN(a2),d0
.ul	cmp.l	IP_UMAX(a2),d0
	ble	.uh
	move.l	IP_UMAX(a2),d0
.uh	move.l	PV_V(a0),d2
	muls.l	IP_YS(a2),d1:d2
	divs.l	d3,d1:d2
	bvs	FProj
	add.l	IP_YC(a2),d2
	cmp.l	IP_VMIN(a2),d2
	bge	.vl
	move.l	IP_VMIN(a2),d2
.vl	cmp.l	IP_VMAX(a2),d2
	ble	.vh
	move.l	IP_VMAX(a2),d2
.vh	move.l	d0,PV_U(a0)
	move.l	d2,PV_V(a0)
	fmove.s	fp1,PV_LZI(a0)
	rts

; a clipped vertex, or a brush model's, at a1: x, y, z in integers too, from the eye
EyeRow	macro					; d1 = (d4, d5, d6) . axis \1, 2^-17 units.  Uses d0, d2
	move.l	d4,d0
	muls.l	IP_AXES+12*\1(a2),d1:d0
	move.l	d5,d0
	muls.l	IP_AXES+12*\1+4(a2),d2:d0
	add.l	d2,d1
	move.l	d6,d0
	muls.l	IP_AXES+12*\1+8(a2),d2:d0
	add.l	d2,d1
	add.l	d1,d1
	endm

	cnop	0,4
ClippedVert
	fmove.s	(a1),fp0
	move.l	d4,-(sp)
	fsub.s	_modelorg,fp0
	move.l	d5,-(sp)
	fmul.s	#262144,fp0			; * 2^18
	move.l	d6,-(sp)
	fmove.l	fp0,d4
	fmove.s	4(a1),fp0
	fsub.s	4+_modelorg,fp0
	fmul.s	#262144,fp0
	fmove.l	fp0,d5
	fmove.s	8(a1),fp0
	fsub.s	8+_modelorg,fp0
	fmul.s	#262144,fp0
	fmove.l	fp0,d6
	EyeRow	0
	move.l	d1,PV_U(a0)
	EyeRow	1
	move.l	d1,PV_V(a0)
	EyeRow	2
	move.l	d1,PV_LZI(a0)
	move.l	(sp)+,d6
	move.l	(sp)+,d5
	move.l	(sp)+,d4
	bra	Project

; a very near vertex: id's float projection
FProj
	fmovem.x	fp3/fp6/fp7,-(sp)
	ProjectInto	a1,a0
	fmove.s	PV_U(a0),fp0
	fmul.s	#$49800000,fp0			; * 0x100000
	fmove.l	fp0,PV_U(a0)
	fmove.s	PV_V(a0),fp0
	fmul.s	#$49800000,fp0
	fmove.l	fp0,PV_V(a0)
	fmovem.x	(sp)+,fp3/fp6/fp7
	rts

;------------------------------------------------------------------------------
; void R_ClipEdge (mvertex_t *pv0, mvertex_t *pv1, clipplane_t *clip)
;
;   a5 = pv0   a6 = pv1   a4 = clip   a2 = r_ip
;   in the float clipping: fp5 = 0.0, a3 = the buffer for the clipped vertex
;------------------------------------------------------------------------------
	cnop	0,4
_R_ClipEdge
	movem.l	d2-d7/a2-a6,-(sp)
	move.l	4+11*4(sp),a5
	move.l	8+11*4(sp),a6
	lea	_r_ip,a2
	move.l	12+11*4(sp),d0
	beq	.emit
	move.l	d0,a4
	moveq	#-1,d7				; the sides an end may be outside of

	move.l	a5,d6				; both world vertices?
	sub.l	_r_projvertbase,d6
	move.l	_r_projlimit,d1
	cmp.l	d1,d6
	bcc	.slow
	move.l	a6,d5
	sub.l	_r_projvertbase,d5
	cmp.l	d1,d5
	bcc	.slow
	moveq	#0,d4				; the sides in question
.mask
	move.l	d0,a0
	or.b	CP_BIT(a0),d4
	move.l	CP_NEXT(a0),d0
	bne	.mask

	move.l	d6,d0
	bsr	Vert
	move.w	PV_NOTIN(a0),d6
	move.l	d5,d0
	bsr	Vert
	move.w	PV_NOTIN(a0),d5
	move.w	d6,d0
	or.w	d5,d0
	lsr.w	#8,d0
	and.b	d4,d0
	beq	.emit				; both ends inside
	move.b	d0,d7
	and.b	d5,d6
	and.b	d4,d6				; sides both ends are outside of
	beq	.slow
	move.b	CP_BIT(a4),d1
	and.b	d6,d1
	bne	.reject				; the first one id would test
	and.b	#3,d0
	bne	.slow				; it may cross the left or right side before
.reject
	tst.l	_r_leftclipped
	bne	.done
	move.l	_r_framecount,d0
	and.l	#FRAMECOUNT_MASK,d0
	or.l	#FULLY_CLIPPED_CACHED,d0
	move.l	d0,_cacheoffset
.done
	movem.l	(sp)+,d2-d7/a2-a6
	rts

.slow
	fmovem.x	fp2-fp5,-(sp)
	fmove.s	#$00000000,fp5

.plane
	move.b	CP_BIT(a4),d0			; both ends surely inside: so is every point
	and.b	d7,d0				; between them
	beq	.nextplane
	; d0, d1: the two ends' distances to this plane (kept extended, as vbcc
	; keeps them in registers)
	fmove.s	(a5),fp1
	fmove.s	(a4),fp0
	fmul.x	fp0,fp1
	fmove.s	4(a4),fp2
	fmul.s	4(a5),fp2
	fadd.x	fp2,fp1
	fmove.s	8(a4),fp2
	fmul.s	8(a5),fp2
	fadd.x	fp2,fp1
	fmove.x	fp1,fp3
	fsub.s	CP_DIST(a4),fp3			; d0
	fmul.s	(a6),fp0
	fmove.s	4(a4),fp1
	fmul.s	4(a6),fp1
	fadd.x	fp1,fp0
	fmove.s	8(a4),fp1
	fmul.s	8(a6),fp1
	fadd.x	fp1,fp0
	fmove.x	fp0,fp4
	fsub.s	CP_DIST(a4),fp4			; d1
	fcmp.x	fp3,fp5
	fbgt	.p0clipped
	fcmp.x	fp4,fp5
	fble	.nextplane			; both ends in front: unclipped here

	; only pv1 is clipped: clip it, then go on with pv0 .. clipvert
	move.l	#$7fffffff,_cacheoffset		; clipped edges are not cached
	FreeBuffer
	ClipVert	a5,a6,a3
	tst.b	CP_LEFTEDGE(a4)
	beq	.notleft1
	move.l	#1,_r_leftclipped
	CopyVert	a3,_r_leftexit
	bra	.go1
.notleft1
	tst.b	CP_RIGHTEDGE(a4)
	beq	.go1
	move.l	#1,_r_rightclipped
	CopyVert	a3,_r_rightexit
.go1
	move.l	a3,a6				; pv1 = clipvert
	bra	.nextplane

.p0clipped
	fcmp.x	fp4,fp5
	fble	.only0
	; both ends clipped: done; a fully clipped edge is cached
	tst.l	_r_leftclipped
	bne	.fdone
	move.l	_r_framecount,d0
	and.l	#FRAMECOUNT_MASK,d0
	or.l	#FULLY_CLIPPED_CACHED,d0
	move.l	d0,_cacheoffset
	bra	.fdone

.only0
	; only pv0 is clipped: clip it, then go on with clipvert .. pv1
	move.l	#$7fffffff,_cacheoffset
	FreeBuffer
	ClipVert	a5,a6,a3
	tst.b	CP_LEFTEDGE(a4)
	beq	.notleft0
	move.l	#1,_r_leftclipped
	CopyVert	a3,_r_leftenter
	bra	.go0
.notleft0
	tst.b	CP_RIGHTEDGE(a4)
	beq	.go0
	move.l	#1,_r_rightclipped
	CopyVert	a3,_r_rightenter
.go0
	move.l	a3,a5				; pv0 = clipvert

.nextplane
	move.l	CP_NEXT(a4),a4
	move.l	a4,d0
	bne	.plane
	fmovem.x	(sp)+,fp2-fp5
	bra	.emit
.fdone
	fmovem.x	(sp)+,fp2-fp5
	bra	.done

;------------------------------------------------------------------------------
; R_EmitEdge (pv0 = a5, pv1 = a6)
;------------------------------------------------------------------------------
.emit
	move.l	a5,a1
	lea	v_t0,a0
	bsr	Proj
	move.l	a0,a3
	move.l	a6,a1
	lea	v_t1,a0
	bsr	Proj
	move.l	PV_LZI(a3),d7			; the nearer 1/z (floats > 0 compare as integers)
	move.l	PV_LZI(a0),d0
	cmp.l	d7,d0
	ble	.lzi
	move.l	d0,d7
.lzi
	cmp.l	_r_nearzi,d7			; for mipmap finding
	ble	.near
	move.l	d7,_r_nearzi
.near
	tst.l	_r_nearzionly			; right edges: only the 1/z
	bne	.done
	move.l	#1,_r_emitted
	movem.l	(a3),d2-d3			; u0, v0
	movem.l	(a0),d4-d5			; u1, v1
	move.l	#$fffff,d6
	moveq	#20,d1
	move.l	d3,d0
	add.l	d6,d0
	asr.l	d1,d0				; ceil (v0)
	add.l	d5,d6
	asr.l	d1,d6				; ceil (v1)
	cmp.l	d0,d6
	bne	.notflat
	; a horizontal edge: cached as fully clipped (unless it was clipped)
	cmp.l	#$7fffffff,_cacheoffset
	beq	.done
	move.l	#FRAMECOUNT_MASK,d0
	and.l	_r_framecount,d0
	or.l	#FULLY_CLIPPED_CACHED,d0
	move.l	d0,_cacheoffset
	bra	.done

.notflat
	move.l	_edge_p,a3
	lea	E_SIZE(a3),a0
	move.l	a0,_edge_p
	move.l	_r_pedge,E_OWNER(a3)
	move.l	d7,E_NEARZI(a3)
	move.l	_surface_p,d1
	sub.l	_surfaces,d1
	cmp.l	d0,d6
	blt	.leading
	swap	d1				; a trailing edge: surfs[0]
	bra	.sides
.leading
	exg	d2,d4				; a leading edge, surfs[1]: from p1 to p0
	exg	d3,d5
	exg	d0,d6
.sides
	move.l	d1,E_SURF0(a3)
	; down from u d2, v d3 (first line d0) to u d4, v d5 (last line d6 - 1)
	move.l	d0,a5
	subq.l	#1,d6
	sub.l	d2,d4				; du
	sub.l	d3,d5				; dv > 0
	moveq	#20,d7
	lsl.l	d7,d0
	sub.l	d3,d0				; from v to the first line, <= dv
	move.l	d4,d1
	muls.l	d0,d3:d1
	divs.l	d5,d3:d1
	add.l	d1,d2				; u there
	moveq	#0,d1
	cmp.l	a5,d6
	beq	.oneline			; a single line: no step
	move.l	d4,d3				; u_step = du / dv, dv > 1 line
	moveq	#12,d0
	move.l	d4,d1
	asr.l	d0,d3
	lsl.l	d7,d1
	divs.l	d5,d3:d1
.oneline
	move.l	d1,E_USTEP(a3)
	add.l	#$fffff,d2
	cmp.l	RD_VRECT_X_ADJ_SHIFT20+_r_refdef,d2
	bge	.ulo
	move.l	RD_VRECT_X_ADJ_SHIFT20+_r_refdef,d2
.ulo
	cmp.l	RD_VRECTRIGHT_ADJ_SHIFT20+_r_refdef,d2
	ble	.uhi
	move.l	RD_VRECTRIGHT_ADJ_SHIFT20+_r_refdef,d2
.uhi
	move.l	d2,E_U(a3)

	; sort it into newedges[v] (trailers after leaders at the same u)
	tst.w	E_SURF0(a3)
	beq	.ucheck
	addq.l	#1,d2				; u_check
.ucheck
	lea	_newedges,a0
	move.l	a5,d0
	lea	(a0,d0.l*4),a0			; &newedges[v]
	move.l	(a0),d0
	beq	.head
	move.l	d0,a2
	cmp.l	E_U(a2),d2
	ble	.head
.walk
	move.l	E_NEXT(a2),d0
	beq	.insert
	move.l	d0,a1
	cmp.l	E_U(a1),d2
	ble	.insert
	move.l	a1,a2
	bra	.walk
.insert
	move.l	d0,E_NEXT(a3)
	move.l	a3,E_NEXT(a2)
	bra	.remove
.head
	move.l	d0,E_NEXT(a3)
	move.l	a3,(a0)
.remove
	lea	_removeedges,a0
	lea	(a0,d6.l*4),a0
	move.l	(a0),E_NEXTREMOVE(a3)
	move.l	a3,(a0)
	bra	.done

	section	BSS,bss

	cnop	0,4
v_cv	ds.l	9				; three clip vertex buffers, 12 bytes each
v_loc	ds.l	3				; local[] of the vertex being projected
v_tr	ds.l	3				; transformed[]
v_t0	ds.l	4				; projvert_t for clipped vertices (the first line)
v_t1	ds.l	4

	end
