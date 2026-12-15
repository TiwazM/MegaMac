; bpcost.s (bp, 2026-12-16): the COST of one guess, each window ONE pass of the same code so the PERF clocks compare
; directly (the marker writes are the same in every window). A forward beq (`fwd`) and a backward bne (`bwd`) are first
; TRAINED 1024 turns outside the window, then the window takes one turn:
;   1 fwd trained NOT taken, then TAKEN once        = a WRONG not-taken guess (predictor on); static: a right taken guess
;   2 fwd trained TAKEN, then taken once            = a right taken guess (the old ID-redirect path, the BTB marked)
;   3 fwd trained NOT taken, then not taken once    = a right not-taken guess (new); static: the old mispredict
;   4 fwd trained TAKEN, then NOT taken once        = a wrong taken guess (the old mispredict-and-correct path)
;   5 bwd loop entered 1024 times with ONE turn each (the branch never taken), then a 2-turn pass (taken once)
;                                                   = a WRONG not-taken guess on a BACKWARD branch; static: right
;   6 bwd loop trained with 2-turn passes, then a 2-turn pass = a right taken guess on a backward branch (marked)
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
	lea	$30000,a6		; a6 = a scratch byte: the branch condition
	; ---- 1: fwd trained not taken (d1 = 0 -> beq not taken? we test d1 != 0: `tst.b d1; beq` taken when d1 == 0)
	moveq	#1,d1			; d1 = 1: beq NOT taken
	move.w	#1023,d7
.t1:	bsr.w	fwd
	dbra	d7,.t1
	moveq	#0,d1			; now taken
	move.w	#1,$50F3DFF0
	bsr.w	fwd
	move.w	#0,$50F3DFF0
	; ---- 2: fwd trained taken, then taken
	moveq	#0,d1
	move.w	#1023,d7
.t2:	bsr.w	fwd
	dbra	d7,.t2
	move.w	#1,$50F3DFF0
	bsr.w	fwd
	move.w	#0,$50F3DFF0
	; ---- 3: fwd trained not taken, then not taken
	moveq	#1,d1
	move.w	#1023,d7
.t3:	bsr.w	fwd
	dbra	d7,.t3
	move.w	#1,$50F3DFF0
	bsr.w	fwd
	move.w	#0,$50F3DFF0
	; ---- 4: fwd trained taken, then not taken
	moveq	#0,d1
	move.w	#1023,d7
.t4:	bsr.w	fwd
	dbra	d7,.t4
	moveq	#1,d1
	move.w	#1,$50F3DFF0
	bsr.w	fwd
	move.w	#0,$50F3DFF0
	; ---- 5: bwd: 1024 entries of a one-turn loop (never taken), then a two-turn pass
	moveq	#1,d2			; d2 = the turn count a pass runs
	move.w	#1023,d7
.t5:	bsr.w	bwd
	dbra	d7,.t5
	moveq	#2,d2
	move.w	#1,$50F3DFF0
	bsr.w	bwd
	move.w	#0,$50F3DFF0
	; ---- 6: bwd trained with two-turn passes, then a two-turn pass
	moveq	#2,d2
	move.w	#1023,d7
.t6:	bsr.w	bwd
	dbra	d7,.t6
	move.w	#1,$50F3DFF0
	bsr.w	bwd
	move.w	#0,$50F3DFF0
	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang

	; the forward branch: taken when d1 == 0; both arms the same length
fwd:	tst.b	d1
	beq.b	.tk
	addq.l	#1,(a6)
	addq.l	#1,(a6)
	addq.l	#1,(a6)
	addq.l	#1,(a6)
	rts
.tk:	subq.l	#1,(a6)
	subq.l	#1,(a6)
	subq.l	#1,(a6)
	subq.l	#1,(a6)
	rts

	; the backward branch: d2 turns (d2 = 1: the branch is not taken; 2: taken once)
bwd:	move.w	d2,d3
.lp:	addq.l	#1,(a6)
	addq.l	#1,(a6)
	subq.w	#1,d3
	bne.b	.lp
	rts

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
