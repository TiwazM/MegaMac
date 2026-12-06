; MegaMac (2026-12-05): StuffIt's decoder on M8-r3b-R6 - the unstuff's PC profile at instruction
; level (pcprof.py -b 16, the code read out of RAM and disassembled) sits on the C call frames:
; the instruction after every link.w (a movem.l or move.l push through the fresh a7), the pops,
; unlk, rts, loop heads behind taken branches, divu.l in the bit reader. These windows are the
; disassembled sequences (1024 turns each, CPU clocks a turn from tb_move16's PERF lines):
;   1 the six-register C function ($3932F1A): push arg, bsr, link, movem.l 6 regs, a load through
;     the arg, movem.l pop, unlk, rts, addq.w #4,a7
;   2 the one-bit reader ($3933004): link, two pushes, the shift/and/store body, two pops, unlk, rts
;   3 the CRC-a-byte call ($3934126): a byte push + the object push, link, push, table step, pop, unlk
;   4 move.l / divu.l <mem>,d0 / tst.l d1 / bne (the arithmetic decoder's range check)
;   5 the virtual call with a MEMORY operand pushed and reloaded ($3932FD8): move.l 4(a2),-(a7);
;     movea.l (a7),a0; movea.l (a0),a1; movea.l $c(a1),a1; jsr (a1); addq.w #4,a7
;   6 addq.l #1,$52(a2) / move.l $52(a2),d0 (the RMW and its reload, $3933274)
;   7 the table scan: addq.l #4,a2 / add.l (a2),d3 / cmp.l d4,d3 / bls ($3932F48)
;   8 the frame alone: link / push / pop / unlk
;   9 two pushes, two pops
;  10 window 1 with the stack at 2 mod 4 (StuffIt's word pushes leave it there)
;  11 window 2 at 2 mod 4
;  12 the byte-shift loop of pipe.s (the MTF step), the reference row
;  13 window 9 (two pushes, two pops) at 2 mod 4
;  14 four pushes a turn (then lea 16(a7),a7), aligned
;  15 four pops a turn (lea -16(a7),a7 first), aligned
;  16 four pushes at 2 mod 4
;  17 four pops at 2 mod 4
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
	move.l	#511,d1
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc			; (walloc, 2026-12-06) the copied code to memory: the data cache allocates on a store miss now
	; objects: $21000 = the reader/CRC object (+$c bits, +$10 count, +$42 divisor 7, +$46 1,
	; +$52 counter, +4..+$404 the CRC table, +$404 the crc); $21800 = the virtual object,
	; its vtable at $21900, slot $c -> sub (in RAM); $23000 = 2048 longwords of 1 (the scan)
	lea	$21000,a0
	move.l	#$12345678,$c(a0)
	move.l	#100000,$10(a0)
	move.l	#7,$42(a0)
	move.l	#1,$46(a0)
	clr.l	$52(a0)
	clr.l	$404(a0)
	move.l	#$21900,$21800
	move.l	#$9D00+(sub-code),$2190C
	move.l	#$21800,$21004		; 4(a2) of window 5 = the virtual object
	lea	$23000,a0
	move.l	#2047,d1
.ones:	move.l	#1,(a0)+
	dbra	d1,.ones
	cpusha	bc
	; a warm-up run of everything (the code and data cached), then the windows
	jsr	$9D00
	moveq	#1,d6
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
	subq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect1-code)	; 10: window 1 at 2 mod 4
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect2-code)	; 11: window 2 at 2 mod 4
	move.w	#0,$50F3DFF0
	addq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect12-code)
	move.w	#0,$50F3DFF0
	subq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect9-code)	; 13: window 9 at 2 mod 4
	move.w	#0,$50F3DFF0
	addq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect14-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect15-code)
	move.w	#0,$50F3DFF0
	subq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect14-code)	; 16: pushes at 2 mod 4
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect15-code)	; 17: pops at 2 mod 4
	move.w	#0,$50F3DFF0
	addq.l	#2,a7
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect18-code)	; 18: Speedometer's CPU test (a bubble pass), the array at 0 mod 4
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect19-code)	; 19: the same, the array at 2 mod 4
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect20-code)	; 20: window 18 with a CPUSHA BC a turn (the test's harness flushes
	move.w	#0,$50F3DFF0		;     both caches through the Memory Manager every iteration)
	move.w	#1,$50F3DFF0
	jsr	$9D00+(sect21-code)	; 21: the test's real size - a pass over 2048 words at 2 mod 4 (4 KB =
	move.w	#0,$50F3DFF0		;     the whole L1 D: the stack and the globals evict array lines), 16 turns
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
	bsr.w	sect12
	bsr.w	sect14
	bsr.w	sect15
	bsr.w	sect18
	bsr.w	sect19
	bsr.w	sect20
	bsr.w	sect21
	rts
	; 1: the six-register C function
sect1:	move.l	#1024,d7
	lea	$21000,a3
.l1:	move.l	a3,-(a7)
	bsr.w	f6
	addq.w	#4,a7
	subq.l	#1,d7
	bne.b	.l1
	rts
f6:	link.w	a6,#0
	movem.l	d3-d6/a2-a3,-(a7)
	movea.l	8(a6),a3
	move.l	$c(a3),d0
	movem.l	(a7)+,d3-d6/a2-a3
	unlk	a6
	rts
	; 2: the one-bit reader
sect2:	move.l	#1024,d7
	lea	$21000,a3
.l2:	move.l	a3,-(a7)
	bsr.w	getbit
	addq.w	#4,a7
	subq.l	#1,d7
	bne.b	.l2
	rts
getbit:	link.w	a6,#0
	move.l	a2,-(a7)
	move.l	d3,-(a7)
	movea.l	8(a6),a2
	moveq	#1,d0
	cmp.l	$10(a2),d0
	ble.b	.gb
	nop
.gb:	moveq	#1,d3
	and.l	$c(a2),d3
	move.l	$c(a2),d0
	lsr.l	#1,d0
	move.l	d0,$c(a2)
	subq.l	#1,$10(a2)
	move.l	d3,d0
	move.l	(a7)+,d3
	movea.l	(a7)+,a2
	unlk	a6
	rts
	; 3: the CRC call
sect3:	move.l	#1024,d7
	lea	$21000,a3
	moveq	#$5a,d4
.l3:	move.b	d4,-(a7)
	move.l	a3,-(a7)
	bsr.w	crc
	addq.w	#6,a7
	subq.l	#1,d7
	bne.b	.l3
	rts
crc:	link.w	a6,#0
	move.l	d4,-(a7)
	movea.l	8(a6),a0
	move.l	$404(a0),d2
	move.l	d2,d0
	lsr.l	#8,d0
	move.b	$c(a6),d1
	extb.l	d1
	move.l	d2,d4
	eor.l	d1,d4
	andi.l	#$ff,d4
	move.l	4(a0,d4.l),d4
	eor.l	d0,d4
	move.l	d4,$404(a0)
	move.l	(a7)+,d4
	unlk	a6
	rts
	; 4: divu.l from memory
sect4:	move.l	#1024,d7
	lea	$21000,a2
	moveq	#0,d4
.l4:	move.l	d4,d0
	divu.l	$42(a2),d0
	tst.l	d1
	bne.b	.s4
	nop
.s4:	addq.l	#1,d4
	subq.l	#1,d7
	bne.b	.l4
	rts
	; 5: the virtual call with a memory operand pushed
sect5:	move.l	#1024,d7
	lea	$21000,a2
.l5:	move.l	4(a2),-(a7)
	movea.l	(a7),a0
	movea.l	(a0),a1
	movea.l	$c(a1),a1
	jsr	(a1)
	addq.w	#4,a7
	subq.l	#1,d7
	bne.b	.l5
	rts
	; 6: the RMW and its reload
sect6:	move.l	#1024,d7
	lea	$21000,a2
.l6:	addq.l	#1,$52(a2)
	move.l	$52(a2),d0
	subq.l	#1,d7
	bne.b	.l6
	rts
	; 7: the table scan
sect7:	lea	$23000,a2
	moveq	#0,d3
	move.l	#1024,d4
.l7:	addq.l	#4,a2
	add.l	(a2),d3
	cmp.l	d4,d3
	bls.b	.l7
	rts
	; 8: the frame alone
sect8:	move.l	#1024,d7
.l8:	link.w	a6,#0
	move.l	d4,-(a7)
	move.l	(a7)+,d4
	unlk	a6
	subq.l	#1,d7
	bne.b	.l8
	rts
	; 9: two pushes, two pops
sect9:	move.l	#1024,d7
.l9:	move.l	a2,-(a7)
	move.l	d3,-(a7)
	move.l	(a7)+,d3
	movea.l	(a7)+,a2
	subq.l	#1,d7
	bne.b	.l9
	rts
	; 12: the byte-shift loop
sect12:	lea	$20000+1024,a2
	move.l	#1024,d3
.l12:	move.b	-1(a2),(a2)
	subq.l	#1,a2
	subq.l	#1,d3
	bne.b	.l12
	rts
	; 14: four pushes a turn
sect14:	move.l	#1024,d7
.l14:	move.l	d0,-(a7)
	move.l	d1,-(a7)
	move.l	d2,-(a7)
	move.l	d3,-(a7)
	lea	16(a7),a7
	subq.l	#1,d7
	bne.b	.l14
	rts
	; 15: four pops a turn
sect15:	move.l	#1024,d7
.l15:	lea	-16(a7),a7
	move.l	(a7)+,d0
	move.l	(a7)+,d1
	move.l	(a7)+,d2
	move.l	(a7)+,d3
	subq.l	#1,d7
	bne.b	.l15
	rts
	; 18/19: Speedometer 4's Performance Test "CPU" = CPUTest at $01F281D2 (2026-12-05, read out of
	; RAM): a bubble sort of 2048 words at -$5a66(a5) - cmpm.w (a1)+,(a2)+ / bls / swap / dbra, 93 %
	; of the test's samples (56 % on the dbra, 18 % on the bls). Here one pass over 64 words a turn,
	; the words refilled first (alternating pairs: every second compare swaps, as a random sort's
	; average), the array at 0 mod 4 (18) or at 2 mod 4 (19, the test's a5-relative odd-word offset)
sect18:	lea	$24000,a3
	moveq	#0,d4
	bra.b	bub
sect19:	lea	$24002,a3
	moveq	#0,d4
	bra.b	bub
sect20:	lea	$24000,a3
	moveq	#1,d4			; a flush a turn
bub:	lea	$24100,a0		; the source pattern: words 1,0,3,2,5,4,...
	moveq	#0,d0
.i:	move.w	d0,2(a0)
	addq.w	#1,d0
	move.w	d0,(a0)+
	addq.w	#1,d0
	addq.l	#2,a0
	cmpi.w	#64,d0
	bne.b	.i
	move.l	#256,d7			; (256 turns: 64 compares + 64 moves a turn would run the bench past its wall)
.t:	tst.w	d4
	beq.b	.nf
	cpusha	bc
.nf:	lea	$24100,a0		; refill (64 word moves, the same in both RTLs)
	movea.l	a3,a1
	moveq	#63,d0
.c:	move.w	(a0)+,(a1)+
	dbra	d0,.c
	movea.l	a3,a1			; the pass, the test's own instructions
	move.l	#62,d1
	lea	2(a1),a2
.l:	cmpm.w	(a1)+,(a2)+
	bls.b	.n
	move.w	-(a1),d3
	move.w	-(a2),(a1)+
	move.w	d3,(a2)+
	bset	#0,d2
.n:	dbra	d1,.l
	subq.l	#1,d7
	bne.b	.t
	rts
sect21:	lea	$26000,a0		; the pattern: 2048 words 1,0,3,2,...
	moveq	#0,d0
.i21:	move.w	d0,2(a0)
	addq.w	#1,d0
	move.w	d0,(a0)+
	addq.w	#1,d0
	addq.l	#2,a0
	cmpi.w	#2048,d0
	bne.b	.i21
	moveq	#16,d7
.t21:	lea	$26000,a0		; refill 2048 words
	lea	$24002,a1
	move.w	#2047,d0
.c21:	move.w	(a0)+,(a1)+
	dbra	d0,.c21
	lea	$24002,a1		; the pass: CPUTest's own instructions over its size
	move.l	#$7ff,d1
	subq.w	#1,d1
	lea	2(a1),a2
	bclr	#0,d2
	subq.w	#1,d1
.l21:	cmpm.w	(a1)+,(a2)+
	bls.b	.n21
	move.w	-(a1),d3
	move.w	-(a2),(a1)+
	move.w	d3,(a2)+
	bset	#0,d2
.n21:	dbra	d1,.l21
	subq.l	#1,d7
	bne.b	.t21
	rts
sub:	rts

