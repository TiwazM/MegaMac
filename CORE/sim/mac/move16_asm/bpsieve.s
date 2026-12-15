; bpsieve.s (bp, 2026-12-16): Speedometer's loop SHAPES as a compiler emits them, for the predictor's cost on the board
; (M9-bpS-R6: Sieve flat, Permute -16 %, Puzzle -6 %, the bubble-sort CPU figure -6 % against lat2). Each window runs
; between a write of 1 and of 0 to $50F3DFF0 (tb_move16's PERF line: CPU clocks).
;   1 the Byte sieve, BOTTOM-tested loops (THINK C's for-loops: the test at the end, `bls` back) - one pass
;   2 the Byte sieve as pipe4c's window 9 wrote it: TOP-tested inner loop (`bhi` forward exit, `bra` back) - one pass
;   3 Permute-like recursion: permute(n) = for i in 1..n { swap; permute(n-1); swap }, n = 6 (720 leaves)
;   4 a bubble-sort pass over 64 words with alternating swaps (pipe4c's 18), 64 turns
;   5 Puzzle-like nested loops: three nested loops over a 12x12x12 byte cube with a data-dependent skip
; vasmm68k_mot -Fbin -m68040 -no-opt
	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	move.l	#$80008000,d0
	movec	d0,cacr
	move.l	#$F900C060,d0
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$807FC040,d0
	movec	d0,itt1
	movec	d0,dtt1
	lea	$100000,a0
	move.l	#$10020A,(a0)
	move.l	#$10040A,128(a0)
	move.l	#$10060A,160(a0)
	lea	$100200,a0
	move.l	#$10080A,(a0)
	lea	$100400,a0
	move.l	#$100A0A,128(a0)
	lea	$100600,a0
	move.l	#$100C0A,240(a0)
	lea	$100800,a0
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	cpusha	bc
	; ---- 1: bottom-tested sieve
	move.w	#1,$50F3DFF0
	bsr.w	sieve_b
	move.w	#0,$50F3DFF0
	; ---- 2: top-tested sieve
	move.w	#1,$50F3DFF0
	bsr.w	sieve_t
	move.w	#0,$50F3DFF0
	; ---- 3: permute(6)
	move.w	#1,$50F3DFF0
	lea	$31000,a5
	moveq	#0,d0
.pf:	move.w	d0,(a5,d0.w*2)
	addq.w	#1,d0
	cmp.w	#8,d0
	bne.b	.pf
	clr.l	$31100
	moveq	#6,d0
	bsr.w	permute
	move.w	#0,$50F3DFF0
	; ---- 4: bubble sort pass x 64
	move.w	#1,$50F3DFF0
	move.w	#63,d7
.b4:	bsr.w	bubble
	dbra	d7,.b4
	move.w	#0,$50F3DFF0
	; ---- 5: puzzle-like cube
	move.w	#1,$50F3DFF0
	bsr.w	cube
	move.w	#0,$50F3DFF0
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang

sieve_b:
	lea	$30000,a0
	move.w	#8190,d0
.s:	st	(a0)+
	dbra	d0,.s
	moveq	#0,d2			; i
	lea	$30000,a0
.l:	tst.b	(a0,d2.w)
	beq.b	.n
	move.w	d2,d3
	add.w	d2,d3
	addq.w	#3,d3			; prime
	move.w	d2,d4
	add.w	d3,d4			; k
	cmp.w	#8190,d4
	bhi.b	.n
.m:	clr.b	(a0,d4.w)
	add.w	d3,d4
	cmp.w	#8190,d4
	bls.b	.m			; the test at the bottom
.n:	addq.w	#1,d2
	cmp.w	#8190,d2
	bls.b	.l
	rts

sieve_t:
	lea	$30000,a0
	move.w	#8190,d0
.s:	st	(a0)+
	dbra	d0,.s
	moveq	#0,d2
	lea	$30000,a0
.l:	tst.b	(a0,d2.w)
	beq.b	.n
	move.w	d2,d3
	add.w	d2,d3
	addq.w	#3,d3
	move.w	d2,d4
	add.w	d3,d4
.m:	cmp.w	#8190,d4
	bhi.b	.n
	clr.b	(a0,d4.w)
	add.w	d3,d4
	bra.b	.m
.n:	addq.w	#1,d2
	cmp.w	#8190,d2
	bls.b	.l
	rts

	; permute(d0 = n): if n <= 1 { leaves++ ; return }  for i = 1..n { swap(a[1],a[i]); permute(n-1); swap(a[1],a[i]) }
permute:
	cmp.w	#1,d0
	bhi.b	.rec
	addq.l	#1,$31100
	rts
.rec:	movem.l	d0/d1,-(a7)
	moveq	#1,d1
.i:	move.w	(a5,d1.w*2),d2
	move.w	2(a5),(a5,d1.w*2)
	move.w	d2,2(a5)
	move.w	d0,-(a7)
	move.w	d1,-(a7)
	subq.w	#1,d0
	bsr.w	permute
	move.w	(a7)+,d1
	move.w	(a7)+,d0
	move.w	(a5,d1.w*2),d2
	move.w	2(a5),(a5,d1.w*2)
	move.w	d2,2(a5)
	addq.w	#1,d1
	cmp.w	d0,d1
	bls.b	.i
	movem.l	(a7)+,d0/d1
	rts

bubble:	lea	$24000,a0		; the pattern: 1,0,3,2,...
	moveq	#0,d0
.f:	move.w	d0,2(a0)
	addq.w	#1,d0
	move.w	d0,(a0)+
	addq.w	#1,d0
	addq.l	#2,a0
	cmp.w	#64,d0
	bne.b	.f
	lea	$24000,a1
	lea	$24002,a2
	move.w	#62,d1
.c:	cmpm.w	(a1)+,(a2)+
	bls.b	.nx
	move.w	-2(a1),d2
	move.w	-2(a2),-2(a1)
	move.w	d2,-2(a2)
.nx:	dbra	d1,.c
	rts

cube:	lea	$32000,a0		; 12x12x12 bytes: (x+y+z) & 3 -> a data-dependent skip in the inner loop
	moveq	#0,d0
.z:	moveq	#0,d1
.y:	moveq	#0,d2
.x:	move.w	d0,d3
	add.w	d1,d3
	add.w	d2,d3
	and.w	#3,d3
	beq.b	.sk			; one in four skipped
	move.b	d3,(a0)
.sk:	addq.l	#1,a0
	addq.w	#1,d2
	cmp.w	#12,d2
	blt.b	.x
	addq.w	#1,d1
	cmp.w	#12,d1
	blt.b	.y
	addq.w	#1,d0
	cmp.w	#12,d0
	blt.b	.z
	rts

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
