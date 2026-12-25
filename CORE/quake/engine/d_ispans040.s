;
; d_ispans040.s -- MegaMac: the world span drawer in integers (2026-12-08)
;
; D_DrawSpans16's picture (perspective correct every 16 pixels) without floating point:
; on the MegaMac's 68040 a 64-bit MULS.L costs 3 clocks and a 64/32 DIVU.L 19, an FADD or
; FMUL with a memory operand 8 and an FMOVE.L to memory 12.
;
; D_DrawSpans16 (d_scan.c) turns the surface's gradients into integers once:
;   Z = 1/z * 2^ez              ez so that the nearest point gives Z < 2^30
;   S = s/z * 2^(ez-8)          s, t in texels from the cache block's corner, 0..256
;   T = t/z * 2^(ez-8)
; Then q = 2^50 / Z, and the high half of S * q is s in 1/1024 texel. Points up to 2048
; times farther away than the surface's nearest one fit (q < 2^31).
;
; The surface cache's rows are 2^k bytes, k = 4..8 (d_surf.c), so a texel's offset is
; t << k | s in one word, and two longwords step it with their carries chained:
;   d0 = s fraction (16) | t >> (16-k): t integer (16-k), the fraction's upper k bits
;   d1 = the t fraction's lower 16-k bits | s integer (16+k)
;   d3 = (sstep << 16) + (tstep >> (16-k))      d4 = (tstep << (16+k)) + (sstep >> 16)
;   d6 = the mask for t's integer in d0
; (Rows of 256 bytes for all need no mask, but a floor then lives in a quarter of the 4 KB
; data cache: every second texel missed.)
; ADDX d3,d0 adds the t fraction's carry of the pixel before, ADDX d4,d1 the s fraction's.
; A negative lower field borrows from the one above it, and the carry comes out right as
; long as that field's step is not zero: hence the low bit set in both steps. The offset of
; the next pixel is made in d2 and d5 in turn, six instructions before its use.
;
; The steps are cut and the accumulators run on from block to block, so s and t may be a
; few hundredths of a texel off: d_scan.c keeps them that far from the block's borders
; (1/64 texel added to the origins, IS_SMAX / IS_TMAX 1/32 below the size).
;
; Round 2 (2026-12-08): the perspective correct points are 16, 32 or 64 pixels apart. A
; straight line over L pixels is at most L^2 * |s'| * |zu| / (4 * Z) texels off, so a span
; with Z >= 256 * |zu| gets 32 and one with Z >= 1024 * |zu| 64: at most a texel where a
; pixel steps over one, as with 16 and a wall at 30 degrees (floors and ceilings with a level view have zu = 0).
; The span's z-buffer part (d_zcover.c: only where something will read it) comes right after
; its pixels, in integers too. A conditional branch that falls through costs ~5 clocks on
; this 68040 and a taken one 1..2, so the usual way is the taken one.
;
	machine	68040

	xdef	_D_DrawISpans
	xref	_d_recip			; int [63]: 2^31 / n
	xref	_d_viewbuffer
	xref	_screenwidth
	xref	_r_spanbase
	xref	_d_zcov				; short [][2]: per row, z is written from x0 up to x1
	xref	_d_zwidth
	xref	_d_pzbuffer
	xref	_wqc_count

WQC_ZSPAN_PIXELS	equ	8		; (d_spans060.s)

IS_SU		equ	0			; S, T, Z: a pixel right
IS_TU		equ	4
IS_ZU		equ	8
IS_SR		equ	12			; at column u0 of row IS_V
IS_TR		equ	16
IS_ZR		equ	20
IS_SV		equ	24			; a line down
IS_TV		equ	28
IS_ZV		equ	32
IS_V		equ	36
IS_U0		equ	40
IS_SMAX		equ	44
IS_TMAX		equ	48
IS_S		equ	52			; s, t at the current block's start
IS_T		equ	56
IS_SPANS	equ	60			; the surface's spans
IS_K		equ	64			; 16-k, the mask, 16+k
IS_MASK		equ	68
IS_K2		equ	72
IS_BLOCK	equ	76			; the surface's cache block
IS_SN		equ	80			; a block's 2^IS_SH pixels right
IS_TN		equ	84
IS_ZN		equ	88
IS_SH		equ	92
IS_LEN		equ	96
IS_TH32		equ	100			; Z from which a block may have 32 and 64 pixels
IS_TH64		equ	104
IS_IZU		equ	108			; 1/z * 2^31: a pixel right, a line down, at u0, v0
IS_IZV		equ	112
IS_IZO		equ	116
IS_V0		equ	120
IS_SPAN		equ	124			; the current span
IS_SIZE		equ	128

ZMIN	equ	$80001				; keeps q below 2^31
SMIN	equ	$400

	section	CODE,code

; EndPoint: Z in d4, S in a0, T in a2 -> s in d5, t in d3.  Uses d4.
EndPoint	macro
	cmp.l	#ZMIN,d4
	bge.s	.near\@
	move.l	#ZMIN,d4
.near\@
	move.l	#1<<18,d5			; 2^50 / Z
	moveq	#0,d3
	divu.l	d4,d5:d3
	move.l	a0,d4
	muls.l	d3,d5:d4
	move.l	a2,d4
	lsl.l	#6,d5				; 16.16
	muls.l	d3,d3:d4
	lsl.l	#6,d3
	cmp.l	IS_SMAX(a6),d5			; unsigned: below 0 too
	bls.s	.sok\@
	tst.l	d5
	blt.s	.slow\@
	move.l	IS_SMAX(a6),d5
	bra.s	.sok\@
.slow\@
	move.l	#SMIN,d5
.sok\@
	cmp.l	IS_TMAX(a6),d3
	bls.s	.done\@
	tst.l	d3
	blt.s	.tlow\@
	move.l	IS_TMAX(a6),d3
	bra.s	.done\@
.tlow\@
	move.l	#SMIN,d3
.done\@
	endm

; Steps: sstep in d6, tstep in d7 -> d3, d4, the mask in d6.  Uses d5, d7.
Steps	macro
	or.b	#1,d6
	or.b	#1,d7
	move.l	IS_K(a6),d5
	move.l	d7,d3
	swap	d6				; fraction : integer
	asr.l	d5,d3
	move.l	d6,d4
	move.l	IS_K2(a6),d5
	clr.w	d6
	ext.l	d4
	lsl.l	d5,d7
	add.l	d6,d3
	move.l	IS_MASK(a6),d6
	add.l	d7,d4
	endm

; Pixel: draw the texel at offset \1, step, the offset after it into \2
PIXEL_SIZE	equ	14
Pixel	macro
	addx.l	d3,d0
	addx.l	d4,d1
	move.w	d0,\2
	and.w	d6,\2
	or.w	d1,\2
	move.b	(a5,\1.l),(a1)+
	endm

;------------------------------------------------------------------------------
; void D_DrawISpans (ispan_t *is, int n)
;
; Round 4 (2026-12-25): the n surfaces of a batch in one call (is[0..n-1], n >= 1;
; spans NULL = drawn by the float drawer); before, a call a surface, ~700 a frame.
;
; a0, a2, a4 = S, T, Z at the current block's end, a3 = pixels left in the span,
; a5 = the cache block, a1 = the screen, a6 = is
;------------------------------------------------------------------------------
	cnop	0,4
_D_DrawISpans
	movem.l	d2-d7/a2-a6,-(sp)
	move.l	48(sp),a6			; is[0]; n at 52(sp)
.surf
	move.l	IS_SPANS(a6),d0
	beq	.surfnext
	move.l	d0,a0
	move.l	IS_BLOCK(a6),a5

.span
	movem.w	(a0),d0-d2			; u, v, count
	move.l	a0,IS_SPAN(a6)
	move.l	_screenwidth,d4
	move.l	d2,a3
	muls.l	d1,d4
	add.l	_d_viewbuffer,d4
	add.l	d0,d4
	move.l	d4,a1
	sub.l	IS_U0(a6),d0
	movem.l	IS_SR(a6),d2-d4			; S, T, Z at u0 of row IS_V
	cmp.l	IS_V(a6),d1
	beq.s	.row
	; another row than the one above the last: there
	move.l	d1,d5
	sub.l	IS_V(a6),d5
	move.l	d5,d6
	muls.l	IS_SV(a6),d6
	add.l	d6,d2
	move.l	d5,d6
	muls.l	IS_TV(a6),d6
	add.l	d6,d3
	muls.l	IS_ZV(a6),d5
	add.l	d5,d4
.row
	; the next span is most likely a row up
	subq.l	#1,d1
	move.l	d2,d5
	move.l	d1,IS_V(a6)
	sub.l	IS_SV(a6),d5
	move.l	d3,d6
	move.l	d5,IS_SR(a6)
	sub.l	IS_TV(a6),d6
	move.l	d4,d7
	move.l	d6,IS_TR(a6)
	sub.l	IS_ZV(a6),d7
	move.l	d0,d5
	move.l	d7,IS_ZR(a6)
	muls.l	IS_SU(a6),d5
	add.l	d5,d2
	move.l	d0,d5
	move.l	d2,a0
	muls.l	IS_TU(a6),d5
	add.l	d5,d3
	muls.l	IS_ZU(a6),d0
	move.l	d3,a2
	add.l	d0,d4
	move.l	d4,a4
	moveq	#16,d6
	cmp.l	d6,a3
	ble.s	.short
	; how far apart may the points be here?
	moveq	#4,d6
	cmp.l	IS_TH32(a6),d4
	blt.s	.class
	moveq	#5,d6
	cmp.l	IS_TH64(a6),d4
	blt.s	.class
	moveq	#6,d6
.class
	cmp.l	IS_SH(a6),d6
	beq.s	.short
	move.l	d6,IS_SH(a6)
	move.l	IS_SU(a6),d5
	lsl.l	d6,d5
	move.l	d5,IS_SN(a6)
	move.l	IS_TU(a6),d5
	lsl.l	d6,d5
	move.l	d5,IS_TN(a6)
	move.l	IS_ZU(a6),d5
	lsl.l	d6,d5
	move.l	d5,IS_ZN(a6)
	moveq	#1,d5
	lsl.l	d6,d5
	move.l	d5,IS_LEN(a6)
.short
	EndPoint				; s, t at the first pixel
	move.l	d5,IS_S(a6)
	move.l	d3,IS_T(a6)
	move.l	d3,d0
	move.l	IS_K(a6),d4
	move.l	IS_K2(a6),d6
	swap	d5				; s fraction : s integer
	lsr.l	d4,d0
	moveq	#0,d1
	move.w	d5,d1
	clr.w	d5
	lsl.l	d6,d3
	or.l	d5,d0
	moveq	#0,d2
	or.l	d3,d1
	move.w	d0,d2				; the first texel's offset
	and.w	IS_MASK+2(a6),d2
	or.w	d1,d2

.block
	move.l	a3,d6
	moveq	#16,d7
	cmp.l	d7,d6
	ble	.last
	cmp.l	IS_LEN(a6),d6
	ble	.last

	; IS_LEN pixels and more to come
	add.l	IS_ZN(a6),a4
	add.l	IS_SN(a6),a0
	move.l	a4,d4
	add.l	IS_TN(a6),a2
	sub.l	IS_LEN(a6),a3
	EndPoint
	move.l	d5,d6
	sub.l	IS_S(a6),d6
	move.l	d5,IS_S(a6)
	move.l	d3,d7
	sub.l	IS_T(a6),d7
	move.l	IS_SH(a6),d4
	move.l	d3,IS_T(a6)
	asr.l	d4,d6
	asr.l	d4,d7
	Steps
	move.l	IS_LEN(a6),d7
	move.l	d2,d5
	lsr.l	#4,d7				; times 16 pixels
	subq.l	#1,d7
	bne	.pixelsn

	cnop	0,4
.pixels
	rept	8
	Pixel	d2,d5
	Pixel	d5,d2
	endr
.pixels_end
	if	(.pixels_end-.pixels)<>(16*PIXEL_SIZE)
	fail	"D_DrawISpans: a Pixel must be PIXEL_SIZE bytes"
	endif
	move.l	a3,d6
	bne	.block

	; the span's pixels are done: its z, where something reads it
.zfill
	move.l	IS_SPAN(a6),a0
	movem.w	(a0),d0-d3			; u, v, count, next
	lea	_d_zcov,a2
	move.l	d3,a0
	movem.w	(a2,d1.l*4),d4/d5		; x0, x1
	add.l	d0,d2				; the span's end
	cmp.l	d0,d5
	ble	.next
	cmp.l	d4,d2
	ble	.next
	cmp.l	d4,d0
	ble.s	.zlo
	move.l	d0,d4
.zlo
	cmp.l	d5,d2
	bge.s	.zhi
	move.l	d2,d5
.zhi
	sub.l	d4,d5				; d5 pixels from d4
	ble	.next
	add.l	d5,_wqc_count+WQC_ZSPAN_PIXELS
	move.l	_d_zwidth,d6
	muls.l	d1,d6
	add.l	d4,d6
	add.l	d6,d6
	add.l	_d_pzbuffer,d6
	move.l	d6,a2
	sub.l	IS_U0(a6),d4
	muls.l	IS_IZU(a6),d4
	sub.l	IS_V0(a6),d1
	muls.l	IS_IZV(a6),d1
	add.l	IS_IZO(a6),d4
	move.l	IS_IZU(a6),d3
	add.l	d1,d4				; 1/z * 2^31
	btst	#1,d6
	beq.s	.zaligned
	move.l	d4,d0
	swap	d0
	move.w	d0,(a2)+
	add.l	d3,d4
	subq.l	#1,d5
.zaligned
	; pairs: d4 = the first pixel's 1/z, d6 = the second's with the halves swapped
	move.l	d4,d6
	add.l	d3,d6
	add.l	d3,d3
	swap	d6
	move.l	d3,d2
	moveq	#0,d7
	swap	d2
	move.l	d5,d1
	lsr.l	#1,d1
	bra.s	.zin
.zpair
	move.w	d6,d0
	add.l	d3,d4
	add.l	d2,d6
	move.l	d0,(a2)+
	addx.l	d7,d6
.zin
	move.l	d4,d0
	dbra	d1,.zpair
	btst	#0,d5
	beq.s	.next
	swap	d4
	move.w	d4,(a2)
.next
	move.l	a0,d0				; (offsets stay below 32768)
	add.l	_r_spanbase,a0
	tst.l	d0
	bne	.span
.surfnext
	lea	IS_SIZE(a6),a6
	subq.l	#1,52(sp)
	bne	.surf
	movem.l	(sp)+,d2-d7/a2-a6
	rts

.one
	move.b	(a5,d2.l),(a1)+
	bra	.zfill

	; a block or last part of more than 16 pixels: d7 + 1 times 16
	cnop	0,4
.pixelsn
	rept	8
	Pixel	d2,d5
	Pixel	d5,d2
	endr
	dbra	d7,.pixelsn
	move.l	a3,d6
	bne	.block
	bra	.zfill

	; the last n = d6 pixels: s and t at the last one, the steps by 1/(n-1)
.last
	subq.l	#1,d6
	beq	.one
	move.l	d6,d4
	muls.l	IS_ZU(a6),d4
	move.l	d6,d3
	muls.l	IS_SU(a6),d3
	add.l	a4,d4
	move.l	d6,d5
	add.l	d3,a0
	muls.l	IS_TU(a6),d5
	add.l	d5,a2
	EndPoint
	lea	_d_recip-4,a0
	move.l	(a0,d6.l*4),d4
	sub.l	IS_S(a6),d5
	muls.l	d4,d6:d5
	sub.l	IS_T(a6),d3
	muls.l	d4,d7:d3
	add.l	d6,d6
	add.l	d7,d7
	Steps
	move.l	d2,d5
	moveq	#16,d7				; into the loop where n pixels are left
	sub.l	a3,d7				; (X has to be 0 there: no carry pending)
	bge.s	.upto16
	bra.s	.long
.upto16
	lea	.pixels(pc),a0
	mulu.w	#PIXEL_SIZE,d7
	sub.l	a3,a3
	jmp	(a0,d7.l)
.long
	move.l	a3,d7				; 17..64: (n - 1) % 16 + 1 of the first 16, then
	subq.l	#1,d7				; (n - 1) / 16 times 16
	lsr.l	#4,d7
	move.l	d7,a4
	lsl.l	#4,d7
	add.l	#16,d7
	sub.l	a3,d7				; the pixels to leave out
	lea	.pixelsn(pc),a0
	mulu.w	#PIXEL_SIZE,d7
	add.l	d7,a0
	move.l	a4,d7
	sub.l	a3,a3
	jmp	(a0)

	end
