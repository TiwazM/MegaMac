; bp.s = the branch DIRECTION windows for the island's predictor round (MegaMac M9, 2026-12-12).
; Every window is a 1024-turn loop (the backward bne at its end, in the BTB after the first turn);
; what differs is the conditional branch INSIDE the body. CPU clocks a turn from tb_move16's PERF
; line (c_cpu / 1024), the code in RAM at $9D00 as Mac OS code runs (MMU on, copyback), warm.
;   1 the bare counted loop (subq.l / bne)                       - the reference row
;   2 a forward beq NEVER taken (tst.l d6 / beq.b skip / addq)   - the fall-through cost
;   3 the same beq ALWAYS taken (d6 = 0)                         - a taken skip
;   4 alternating (bchg #0,d5 / beq.b)                           - T N T N
;   5 a period-32 pattern (rol.l #1,d4 / bcs.b)                  - data-dependent, 15 of 32 taken
;   6 taken 1 of 8 (and.l #7 / beq.b)                            - mostly not taken
;   7 taken 7 of 8 (and.l #7 / bne.b)                            - mostly taken
;   8 bsr + rts with a never-taken beq inside the subroutine     - the return path's words
;   9 a span body: two never-taken skips around ALU work         - Quake's inner loop shape
;  10 dbra                                                       - DBcc (reference)
;  11 a never-taken beq.W (two words)                            - the two-word branch
;  12 jsr (a1) + rts with a never-taken beq in the subroutine    - redirect fetches (JSR, RTS)
;  13 a never-taken beq as the FIRST instruction of the body     - the branch right after the loop head
;  14 if / else-if chain: beq (never) then bne (always) to the head of the body's end
;  15 phases: a forward bne taken for 64 turns, then not taken for 64 (bit 6 of the counter) - every
;     transition of the predictor (BTB-marked word guessed not taken, a not-taken guess corrected)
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
	; the test code to RAM at $9D00
	lea	code(pc),a0
	lea	$9D00,a1
	move.l	#511,d1			; 2 KB
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc
	move.l	#$9D00+(sub3-code),$21000	; the indirect call's target
	cpusha	bc
	; a warm-up run of everything (the code and data cached), then the windows
	jsr	$9D00
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect1-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect2-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect3-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect4-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect5-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect6-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect7-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect8-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect9-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect10-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect11-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect12-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect13-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect14-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect15-code)
	move.w	#0,$50F3DFF0
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

	org	$800		; tb_move16 writes SRC/DST/N/PASSES here at reset: nothing else may sit at $800-$80F
params:	dc.l	$00020000
	dc.l	$00030000
	dc.l	1
	dc.l	1

	org	$810
ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

code:	bsr.w	sect1
	bsr.w	sect2
	bsr.w	sect3
	bsr.w	sect4
	bsr.w	sect5
	bsr.w	sect6
	bsr.w	sect7
	bsr.w	sect8
	bsr.w	sect9
	bsr.w	sect10
	bsr.w	sect11
	bsr.w	sect12
	bsr.w	sect13
	bsr.w	sect14
	bsr.w	sect15
	rts
	; 1: the bare loop
sect1:	move.l	#1024,d7
.l:	subq.l	#1,d7
	bne.b	.l
	rts
	; 2: a forward beq never taken
sect2:	move.l	#1024,d7
	moveq	#1,d6
.l:	tst.l	d6
	beq.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 3: the same beq always taken
sect3:	move.l	#1024,d7
	moveq	#0,d6
.l:	tst.l	d6
	beq.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 4: alternating
sect4:	move.l	#1024,d7
	moveq	#0,d5
.l:	bchg	#0,d5
	beq.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 5: a period-32 pattern (bcs on the bit rotated out)
sect5:	move.l	#1024,d7
	move.l	#$9E3779B9,d4
.l:	rol.l	#1,d4
	bcs.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 6: taken 1 of 8
sect6:	move.l	#1024,d7
.l:	move.l	d7,d5
	and.l	#7,d5
	beq.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 7: taken 7 of 8
sect7:	move.l	#1024,d7
.l:	move.l	d7,d5
	and.l	#7,d5
	bne.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 8: bsr + rts, a never-taken beq inside
sect8:	move.l	#1024,d7
	moveq	#1,d6
.l:	bsr.w	sub2
	subq.l	#1,d7
	bne.b	.l
	rts
sub2:	tst.l	d6
	beq.b	.r
	addq.l	#1,d0
.r:	rts
	; 9: the span body: two never-taken skips around ALU work
sect9:	move.l	#1024,d7
	move.l	#$80000000,d6
	moveq	#0,d2
	moveq	#0,d3
	moveq	#3,d1
.l:	add.l	d1,d2
	cmp.l	d6,d2
	beq.b	.a
	addq.l	#1,d0
.a:	add.l	d1,d3
	cmp.l	d6,d3
	blt.b	.b
	addq.l	#1,d1
.b:	subq.l	#1,d7
	bne.b	.l
	rts
	; 10: dbra
sect10:	move.l	#1023,d7
.l:	dbra	d7,.l
	rts
	; 11: a never-taken beq.W
sect11:	move.l	#1024,d7
	moveq	#1,d6
.l:	tst.l	d6
	beq.w	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 12: jsr (a1) + rts, a never-taken beq inside
sect12:	move.l	#1024,d7
	moveq	#1,d6
	movea.l	$21000,a1
.l:	jsr	(a1)
	subq.l	#1,d7
	bne.b	.l
	rts
sub3:	tst.l	d6
	beq.b	.r
	addq.l	#1,d0
.r:	rts
	; 13: the never-taken beq as the body's first instruction (the Z of the loop's subq)
sect13:	move.l	#1024,d7
.l:	beq.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
	; 14: if / else-if: beq never taken, then bne always taken over the else part
sect14:	move.l	#1024,d7
	moveq	#1,d6
.l:	tst.l	d6
	beq.b	.a
	tst.l	d6
	bne.b	.b
	addq.l	#1,d0
.a:	addq.l	#1,d1
.b:	subq.l	#1,d7
	bne.b	.l
	rts
	; 15: phases of 64 taken / 64 not taken
sect15:	move.l	#1024,d7
.l:	move.l	d7,d5
	and.l	#64,d5
	bne.b	.sk
	addq.l	#1,d0
.sk:	subq.l	#1,d7
	bne.b	.l
	rts
codeend:
