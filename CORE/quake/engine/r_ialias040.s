;
; r_ialias040.s -- MegaMac: alias model vertices in integers (2026-12-08)
;
; Every vertex of a model transformed, projected and lit, in place of r_alias060.s's floating
; point (~470 clocks a vertex on the MegaMac's 68040). R_AliasSetIMatrix (r_alias.c) makes
; the matrix: x and y with the screen's scale in them * 2^10, z * 2^16. Then q = 2^48 / Z =
; 2^32 / z, and the high half of X * q is the distance from the view's centre in 1/1024
; pixel. Projected only at z >= 5 (ALIAS_Z_CLIP_PLANE).
;
	machine	68040

	xref	_r_apverts			; trivertx_t *: this frame's vertices
	xref	_r_anumverts		; int
	xref	_r_aim				; int []: AM_*
	xref	_r_alightcache		; alightcache_t [162]: {stamp, light}
	xref	_r_alightstamp		; int
	xref	_r_anormals16		; short [162][4]: the normals * 2^14
	xref	_r_ambientlight		; int
	xref	_r_refdef			; refdef_t

	xdef	_R_AliasIVerts

AM_X		equ	0			; int [3][4]
AM_Y		equ	16
AM_Z		equ	32
AM_XC		equ	48			; the centre * 2^10
AM_YC		equ	52
AM_WEAPON	equ	56			; 1/z three times as large
AM_LIGHT	equ	60			; short [3]: the light's direction * 2^14
AM_SHADE	equ	68			; int

; finalvert_t (d_iface.h), 32 bytes: int v[6] (u, v, s, t, light, 1/z), flags
FV_U		equ	0
FV_V		equ	4
FV_S		equ	8
FV_T		equ	12
FV_LIGHT	equ	16
FV_ZI		equ	20
FV_FLAGS	equ	24
FV_SIZE		equ	32

RD_ALIASVRECT_X		equ	20		; refdef_t (render.h): aliasvrect.x
RD_ALIASVRECT_Y		equ	24
RD_ALIASVRECTRIGHT	equ	48
RD_ALIASVRECTBOTTOM	equ	52
ALIAS_LEFT_CLIP		equ	$01		; r_shared.h
ALIAS_TOP_CLIP		equ	$02
ALIAS_RIGHT_CLIP	equ	$04
ALIAS_BOTTOM_CLIP	equ	$08
ALIAS_Z_CLIP		equ	$10

ZMIN	equ	5<<16

	section	CODE,code

Row	macro					; \2 = (d0, d1, d2) . row \1.  Uses d6
	move.l	d0,\2
	muls.l	\1(a5),\2
	move.l	d1,d6
	muls.l	\1+4(a5),d6
	add.l	d6,\2
	move.l	d2,d6
	muls.l	\1+8(a5),d6
	add.l	\1+12(a5),\2
	add.l	d6,\2
	endm

;------------------------------------------------------------------------------
; int R_AliasIVerts (finalvert_t *fv, stvert_t *pstverts, int clip)
;
; clip: set the screen edge flags too, and ALIAS_Z_CLIP for a vertex nearer than z = 5
; (unprojected). Without clip, 0 if a vertex is that near: the float code's model.
;
;   a0 = fv   a1 = pverts   a2 = pstverts   a3 = r_alightcache   a5 = r_aim
;   a4 = r_alightstamp   a6 = clip   d7 = vertices left   d0-d2 = the vertex   d4 = q
;------------------------------------------------------------------------------
	cnop	0,4
_R_AliasIVerts
	movem.l	d2-d7/a2-a6,-(sp)
	movem.l	11*4+4(sp),a0/a2/a6
	move.l	_r_apverts,a1
	lea	_r_alightcache,a3
	move.l	_r_alightstamp,a4
	lea	_r_aim,a5
	move.l	_r_anumverts,d7
	ble	.ok
	moveq	#0,d0
	moveq	#0,d1
	moveq	#0,d2

.vertex
	move.b	(a1)+,d0
	move.b	(a1)+,d1
	move.b	(a1)+,d2
	Row	AM_Z,d3
	cmp.l	#ZMIN,d3
	bge.s	.far
	cmp.w	#0,a6
	bne.s	.near
	moveq	#0,d0
	bra	.out
	; clip mode, a vertex nearer than the plane (the weapon, mostly): ALIAS_Z_CLIP,
	; not projected, s, t and light as for any other; R_AliasClipTriangle finds its
	; view space coordinates in floating point (R_AliasAuxVert)
.near
	move.l	(a2)+,d6			; onseam
	or.l	#ALIAS_Z_CLIP,d6
	clr.l	(a0)
	clr.l	FV_V(a0)
	move.l	(a2)+,FV_S(a0)
	move.l	(a2)+,FV_T(a0)
	clr.l	FV_ZI(a0)
	bra	.flags
.far
	move.l	#1<<16,d5			; 2^48 / Z
	moveq	#0,d4
	divu.l	d3,d5:d4
	Row	AM_X,d3
	move.l	d4,d6
	muls.l	d3,d5:d6
	Row	AM_Y,d3
	add.l	AM_XC(a5),d5
	move.l	d4,d6
	muls.l	d3,d3:d6
	asr.l	#8,d5
	add.l	AM_YC(a5),d3
	asr.l	#2,d5				; u
	asr.l	#8,d3
	lsr.l	#1,d4				; 2^31 / z
	asr.l	#2,d3				; v
	tst.l	AM_WEAPON(a5)
	beq.s	.zi
	move.l	d4,d6
	add.l	d4,d4
	add.l	d6,d4
.zi
	move.l	(a2)+,d6			; onseam, s, t
	move.l	d5,(a0)				; FV_U
	move.l	d3,FV_V(a0)
	move.l	(a2)+,FV_S(a0)
	move.l	(a2)+,FV_T(a0)
	move.l	d4,FV_ZI(a0)

	cmp.w	#0,a6
	beq.s	.flags
	cmp.l	_r_refdef+RD_ALIASVRECT_X,d5
	bge.s	.l
	addq.l	#ALIAS_LEFT_CLIP,d6
.l	cmp.l	_r_refdef+RD_ALIASVRECTRIGHT,d5
	ble.s	.r
	addq.l	#ALIAS_RIGHT_CLIP,d6
.r	cmp.l	_r_refdef+RD_ALIASVRECT_Y,d3
	bge.s	.t
	addq.l	#ALIAS_TOP_CLIP,d6
.t	cmp.l	_r_refdef+RD_ALIASVRECTBOTTOM,d3
	ble.s	.b
	addq.l	#ALIAS_BOTTOM_CLIP,d6
.b
.flags
	moveq	#0,d4
	move.l	d6,FV_FLAGS(a0)
	move.b	(a1)+,d4			; the normal's light
	move.l	(a3,d4.l*8),d5
	cmp.l	a4,d5
	bne	.light
	move.l	4(a3,d4.l*8),FV_LIGHT(a0)
.next
	lea	FV_SIZE(a0),a0
	subq.l	#1,d7
	bne	.vertex
.ok
	moveq	#1,d0
.out
	movem.l	(sp)+,d2-d7/a2-a6
	rts

	; a normal not seen yet for this entity:
	; ambient + min (0, light . normal) * shade, not below 0
.light
	lea	_r_anormals16,a4
	movem.w	(a4,d4.l*8),d3/d5/d6
	muls.w	AM_LIGHT(a5),d3
	muls.w	AM_LIGHT+2(a5),d5
	muls.w	AM_LIGHT+4(a5),d6
	add.l	d5,d3
	move.l	_r_ambientlight,d5
	add.l	d6,d3				; * 2^28
	bge.s	.lit
	moveq	#12,d6
	asr.l	d6,d3
	muls.l	AM_SHADE(a5),d3
	swap	d3
	ext.l	d3
	add.l	d3,d5
	bge.s	.lit
	moveq	#0,d5
.lit
	move.l	_r_alightstamp,a4
	move.l	d5,FV_LIGHT(a0)
	move.l	a4,(a3,d4.l*8)
	move.l	d5,4(a3,d4.l*8)
	bra	.next

	end
