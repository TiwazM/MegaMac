; MegaMac (2026-12-04): what StuffIt Expander's hot loops cost on the island - the PC profile of
; an unstuff (pcprof.py) sat on dependent loads, pushes of loaded values, virtual calls through
; three pointer loads + jsr (a1), rts and a byte-copy loop's backward branch, not on arithmetic.
; Six measured windows (tb_move16.sv's PERF lines: the CPU clocks of each), the code in RAM at
; $209D00 as Mac OS code runs, the machine setup of move16.s (MMU on, RAM copyback):
;   1 the byte-shift loop (move.b -1(a2),(a2) / subq / subq / bne), 4096 iterations
;   2 bsr + rts, 4096
;   3 the virtual call: push the object, load it back, its vtable, the slot, jsr (a1), rts, 4096
;   4 four dependent loads (movea.l (a0),a0 x 4) a turn, 4096
;   5 the bare counted loop (subq.l / bne), 4096
;   6 eight addq.l between the subq.l / bne, 4096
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
	lea	$100220,a0		; pointer entry 8: logical $200000..$23FFFF -> the page table at $100E00
	move.l	#$100E0A,(a0)
	lea	$100E00,a0
	move.l	#$00200039,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	; the test code to RAM at $209D00
	lea	code(pc),a0
	lea	$209D00,a1
	move.l	#191,d1
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc			; (walloc, 2026-12-06) the copied code to memory: the data cache allocates on a store miss now
	; the virtual call's object at $21000 -> vtable at $21100, slot $c -> sub (in RAM)
	move.l	#$21100,$21000
	move.l	#$209D00+(sub-code),$2110C
	move.l	#$22000,$22000		; the pointer ring: one node pointing at itself
	cpusha	bc
	; a warm-up run of everything (the code and data cached), then the six windows
	jsr	$209D00
	moveq	#1,d6
.w:	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect1-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect2-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect3-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect4-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect5-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect6-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect7-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect8-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect9-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	$209D00+(sect10-code)
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	sect5			; 11: the bare loop from the ROM copy of the code
	move.w	#0,$50F3DFF0
	move.w	#1,$50F3DFF0
	jsr	sect10			; 12: eight nops from the ROM copy
	move.w	#0,$50F3DFF0
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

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
	rts
	; 1: the byte-shift loop
sect1:	lea	$20000+1024,a2
	move.l	#1024,d3
.l1:	move.b	-1(a2),(a2)
	subq.l	#1,a2
	subq.l	#1,d3
	bne.b	.l1
	rts
	; 2: bsr + rts
sect2:	move.l	#1024,d7
.l2:	bsr.w	sub
	subq.l	#1,d7
	bne.b	.l2
	rts
	; 3: the virtual call
sect3:	move.l	#1024,d7
	lea	$21000,a3
.l3:	move.l	a3,-(a7)
	movea.l	(a7),a0
	movea.l	(a0),a1
	movea.l	$c(a1),a1
	jsr	(a1)
	addq.w	#4,a7
	subq.l	#1,d7
	bne.b	.l3
	rts
	; 4: dependent loads
sect4:	move.l	#1024,d7
	lea	$22000,a0
.l4:	movea.l	(a0),a0
	movea.l	(a0),a0
	movea.l	(a0),a0
	movea.l	(a0),a0
	subq.l	#1,d7
	bne.b	.l4
	rts
	; 5: the bare loop
sect5:	move.l	#1024,d7
.l5:	subq.l	#1,d7
	bne.b	.l5
	rts
	; 6: eight ALU ops a turn
sect6:	move.l	#1024,d7
.l6:	addq.l	#1,d0
	addq.l	#1,d1
	addq.l	#1,d2
	addq.l	#1,d0
	addq.l	#1,d1
	addq.l	#1,d2
	addq.l	#1,d0
	addq.l	#1,d1
	subq.l	#1,d7
	bne.b	.l6
	rts
	; 7: dbra
sect7:	move.l	#1023,d7
.l7:	dbra	d7,.l7
	rts
	; 8: the flag-setting subq four nops before the bne
sect8:	move.l	#1024,d7
.l8:	subq.l	#1,d7
	nop
	nop
	nop
	nop
	bne.b	.l8
	rts
	; 9: eight independent moveq
sect9:	move.l	#1024,d7
.l9:	moveq	#1,d0
	moveq	#2,d1
	moveq	#3,d2
	moveq	#4,d3
	moveq	#1,d0
	moveq	#2,d1
	moveq	#3,d2
	moveq	#4,d3
	subq.l	#1,d7
	bne.b	.l9
	rts
	; 10: eight nops
sect10:	move.l	#1024,d7
.l10:	nop
	nop
	nop
	nop
	nop
	nop
	nop
	nop
	subq.l	#1,d7
	bne.b	.l10
	rts
sub:	rts

	org	$800
params:	dc.l	$00020000
	dc.l	$00030000
	dc.l	1
	dc.l	1
