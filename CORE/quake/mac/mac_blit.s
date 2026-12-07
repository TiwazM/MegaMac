;
; MegaMac Quake: the frame to the screen.
;
; The video memory takes a whole line of 16 bytes (MOVE16) about twice as fast as four
; longword stores, so both copies end in MOVE16: straight from the frame, or, for the
; doubled picture, from a line buffer that stays in the data cache.
;
	machine	68040

	xdef	_MacMove16
	xdef	_MacBlit2x
	xdef	_macDupTable

	section	CODE,code

;------------------------------------------------------------------------------
; void MacMove16 (const void *src, void *dst, long bytes): all multiples of 16
;------------------------------------------------------------------------------
	cnop	0,4
_MacMove16
	move.l	4(sp),a0
	move.l	8(sp),a1
	move.l	12(sp),d0
	lsr.l	#4,d0
	move.l	d0,d1
	lsr.l	#2,d0
	and.l	#3,d1
	bra.s	.in4
.l4	move16	(a0)+,(a1)+
	move16	(a0)+,(a1)+
	move16	(a0)+,(a1)+
	move16	(a0)+,(a1)+
.in4	dbf	d0,.l4
	bra.s	.in1
.l1	move16	(a0)+,(a1)+
.in1	dbf	d1,.l1
	rts

;------------------------------------------------------------------------------
; void MacBlit2x (const void *src, void *dst, long srcrow, long dstrow, long width,
;                 long rows, long twice)
;
; Every pixel of a row doubled into linebuf (macDupTable: byte b -> word bb), the line then
; to dst; dstrow is the distance of two screen lines. twice: the line also goes to the
; screen line below (dst + dstrow/2) - otherwise the blitter copies those afterwards.
; width: a multiple of 8, dst and 2 * width multiples of 16.
;------------------------------------------------------------------------------
	cnop	0,4
_MacBlit2x
	movem.l	d2-d7/a2-a6,-(sp)
.args	equ	11*4+4
	move.l	.args+0(sp),a3			; src row
	move.l	.args+4(sp),a4			; dst row
	move.l	.args+16(sp),d6			; width
	lsr.l	#3,d6				; 8 pixels = one line of 16 bytes
	subq.l	#1,d6
	move.l	.args+20(sp),d7			; rows
	move.l	#linebuf+15,d0
	and.w	#$fff0,d0
	move.l	d0,a5
	lea	_macDupTable,a2
	moveq	#0,d0
	moveq	#0,d1
	moveq	#0,d2
	moveq	#0,d3
	bra	.nextrow
.row
	move.l	a3,a0
	move.l	a5,a1
	move.l	d6,d4
.dup
	move.b	(a0)+,d0			; four bytes ahead, so no index register is
	move.b	(a0)+,d1			; used straight after its load
	move.b	(a0)+,d2
	move.b	(a0)+,d3
	move.w	(a2,d0.l*2),(a1)+
	move.w	(a2,d1.l*2),(a1)+
	move.w	(a2,d2.l*2),(a1)+
	move.w	(a2,d3.l*2),(a1)+
	move.b	(a0)+,d0
	move.b	(a0)+,d1
	move.b	(a0)+,d2
	move.b	(a0)+,d3
	move.w	(a2,d0.l*2),(a1)+
	move.w	(a2,d1.l*2),(a1)+
	move.w	(a2,d2.l*2),(a1)+
	move.w	(a2,d3.l*2),(a1)+
	dbf	d4,.dup

	move.l	a5,a0
	move.l	a4,a1
	move.l	d6,d4
.out	move16	(a0)+,(a1)+
	dbf	d4,.out

	tst.l	.args+24(sp)
	beq.s	.once
	move.l	.args+12(sp),d5
	lsr.l	#1,d5
	move.l	a5,a0
	lea	(a4,d5.l),a1
	move.l	d6,d4
.out2	move16	(a0)+,(a1)+
	dbf	d4,.out2
.once
	add.l	.args+8(sp),a3
	add.l	.args+12(sp),a4
.nextrow
	subq.l	#1,d7
	bpl	.row
	movem.l	(sp)+,d2-d7/a2-a6
	rts

	section	BSS,bss
	cnop	0,4
_macDupTable	ds.w	256
linebuf		ds.b	2048+16

	end
