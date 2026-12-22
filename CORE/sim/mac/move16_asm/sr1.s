; MegaMac (2026-12-22): move to SR in the island, reduced from irqlvl.s. T selects the shape.
	org	0
	dc.l	$0003F000
	dc.l	$40800400
	org	$400
	include	"sr_setup.inc"
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	cpusha	dc
	move.w	#$2700,sr
	move.w	#1,$50F3DFF0
	move.l	#300,d7
loop:
	if T=1
	bsr	m1			; a subroutine that writes SR, then rts
	move.w	#$2000,sr
	endif
	if T=2
	bsr	m2			; the same with a nop loop
	move.w	#$2000,sr
	endif
	if T=3
	move.w	#$2700,sr		; inline, no subroutine
	moveq	#20,d0
.d3:	nop
	dbra	d0,.d3
	move.w	#$2000,sr
	endif
	if T=4
	bsr	m4			; a subroutine with a plain rts (no SR write)
	move.w	#$2000,sr
	endif
	if T=5
	bsr	m5			; SR written by andi/ori instead of move
	move.w	#$2000,sr
	endif
	if T=6
	move.w	#$2700,sr		; inline: SR write, a store, SR write (A/UX's shape, no call)
	move.l	d7,(sp)
	move.w	#$2000,sr
	move.l	d7,(sp)
	endif
	if T=7
	moveq	#$10,d0			; the full-format EA with the base suppressed and a WORD displacement
	lea	$12345678,a0		; (bd.w,Xn): vasm's encoding of `$60(d0.w)` - the island hung on it (2026-12-22)
	move.l	a0,$60(d0.w)		; bd.w (the vector table's unused $70, noirq)
	move.l	$70,d1
	cmp.l	a0,d1
	bne	fault10
	move.l	a0,$3B020(d0.l)		; the long-displacement form, as the A/UX kernel's hd_bus(d2.l*4)
	move.l	$3B030,d1
	cmp.l	a0,d1
	bne	fault10
	endif
	move.w	d7,d0
	and.w	#15,d0
	bne	.nomk
	move.w	d7,$50F3DFF0
.nomk:	subq.l	#1,d7
	bne	loop
	move.l	d7,$50F3DFF8
	move.w	#$600D,$50F3DFF2
stop:	bra	stop
m1:	move.w	#$2700,sr
	rts
m2:	move.w	#$2700,sr
	moveq	#20,d0
.d:	nop
	dbra	d0,.d
	rts
m4:	moveq	#20,d0
.d4:	nop
	dbra	d0,.d4
	rts
m5:	ori.w	#$0700,sr
	rts
fault8:	move.l	2(sp),$50F3DFF8
	move.l	8(sp),$50F3DFFC
	move.w	#$FA08,$50F3DFF2
	bra	stop
faultC:	move.l	2(sp),$50F3DFF8
	move.w	#$FA0C,$50F3DFF2
	bra	stop
fault10: move.l	2(sp),$50F3DFF8
	move.w	#$FA10,$50F3DFF2
	bra	stop
ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
