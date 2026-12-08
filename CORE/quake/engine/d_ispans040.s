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
	machine	68040

	xdef	_D_DrawISpans
	xref	_d_recip			; int [15]: 2^31 / n
	xref	_d_viewbuffer
	xref	_screenwidth

IS_SU		equ	0			; S: a pixel right, a line down, at 0,0
IS_SV		equ	4
IS_SO		equ	8			; (at the first span's start)
IS_TU		equ	12
IS_TV		equ	16
IS_TO		equ	20
IS_ZU		equ	24
IS_ZV		equ	28
IS_ZO		equ	32
IS_SU16		equ	36			; 16 pixels right
IS_TU16		equ	40
IS_ZU16		equ	44
IS_SMAX		equ	48
IS_TMAX		equ	52
IS_S		equ	56			; s, t at the current block's start (on entry: the
IS_T		equ	60			; u, v that the origins are for)
IS_NEXT		equ	64
IS_K		equ	68			; 16-k, the mask, 16+k
IS_MASK		equ	72
IS_K2		equ	76
IS_BLOCK	equ	80			; the surface's cache block
IS_SPANS	equ	84			; its spans

ZMIN	equ	$80001				; keeps q below 2^31
SMIN	equ	$400

	section	CODE,code

; EndPoint: Z in d4, S in a0, T in a2 -> s in d5, t in d3.  Uses d4.
EndPoint	macro
	cmp.l	#ZMIN,d4
	blt	.far\@
.near\@
	move.l	#1<<18,d5			; 2^50 / Z
	moveq	#0,d3
	divu.l	d4,d5:d3
	move.l	a0,d4
	muls.l	d3,d5:d4
	lsl.l	#6,d5				; 16.16
	move.l	a2,d4
	muls.l	d3,d3:d4
	lsl.l	#6,d3
	cmp.l	IS_SMAX(a6),d5			; unsigned: below 0 too
	bhi	.sfix\@
.sok\@
	cmp.l	IS_TMAX(a6),d3
	bls	.done\@
	tst.l	d3
	blt	.tlow\@
	move.l	IS_TMAX(a6),d3
	bra	.done\@
.tlow\@
	move.l	#SMIN,d3
	bra	.done\@
.sfix\@
	tst.l	d5
	blt	.slow\@
	move.l	IS_SMAX(a6),d5
	bra	.sok\@
.slow\@
	move.l	#SMIN,d5
	bra	.sok\@
.far\@
	move.l	#ZMIN,d4
	bra	.near\@
.done\@
	endm

; At: \4 = \1 + v * \2 + u * \3 (u = d0, v = d1).  Uses d5.
At	macro
	move.l	d1,\4
	muls.l	\2(a6),\4
	move.l	d0,d5
	muls.l	\3(a6),d5
	add.l	\1(a6),\4
	add.l	d5,\4
	endm

; Steps: sstep in d6, tstep in d7 -> d3, d4.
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
; void D_DrawISpans (ispan_t *is)
;
; a0, a2, a4 = S, T, Z at the current block's end, a3 = pixels left in the span,
; a5 = the cache block, a1 = the screen, a6 = is
;------------------------------------------------------------------------------
	cnop	0,4
_D_DrawISpans
	move.l	4(sp),a0
	movem.l	d2-d7/a2-a6,-(sp)
	move.l	a0,a6
	move.l	IS_BLOCK(a6),a5
	move.l	IS_SPANS(a6),a0
	move.l	IS_S(a6),v_u0
	move.l	IS_T(a6),v_v0

.span
	movem.l	(a0),d0-d3			; u, v, count, next
	move.l	d3,IS_NEXT(a6)
	move.l	d2,a3
	move.l	_screenwidth,d4
	muls.l	d1,d4
	move.l	_d_viewbuffer,a1
	add.l	d0,d4
	add.l	d4,a1
	sub.l	v_u0,d0
	sub.l	v_v0,d1

	At	IS_SO,IS_SV,IS_SU,d2
	At	IS_TO,IS_TV,IS_TU,d3
	move.l	d2,a0
	move.l	d3,a2
	At	IS_ZO,IS_ZV,IS_ZU,d4
	move.l	d4,a4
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

	; 16 pixels and more to come
	add.l	IS_ZU16(a6),a4
	add.l	IS_SU16(a6),a0
	move.l	a4,d4
	add.l	IS_TU16(a6),a2
	sub.l	d7,a3
	EndPoint
	move.l	d5,d6
	sub.l	IS_S(a6),d6
	move.l	d5,IS_S(a6)
	move.l	d3,d7
	sub.l	IS_T(a6),d7
	move.l	d3,IS_T(a6)
	asr.l	#4,d6
	asr.l	#4,d7
	Steps
	move.l	d2,d5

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
.next
	move.l	IS_NEXT(a6),d0
	move.l	d0,a0
	bne	.span
	movem.l	(sp)+,d2-d7/a2-a6
	rts

.one
	move.b	(a5,d2.l),(a1)+
	bra	.next

.last
	; the last n = d6 pixels: s and t at the last one, the steps by 1/(n-1)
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
	moveq	#16,d7				; into the loop where n pixels are left
	sub.l	a3,d7
	mulu.w	#PIXEL_SIZE,d7
	sub.l	a3,a3
	move.l	d2,d5
	lea	.pixels(pc),a0
	jmp	(a0,d7.l)

	section	BSS,bss
	cnop	0,4
v_u0	ds.l	1
v_v0	ds.l	1

	end
