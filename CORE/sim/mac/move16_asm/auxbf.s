; MegaMac (2026-12-17, A/UX): the kernel's memory-region code on the island - vadrspace's
; bit-field inserts through a memory-indirect address, ([-8,a6],$1c){o:w}, and the
; misaligned (2 mod 4) absolute-long store and load of the list head (pfdat_desc) in a
; copyback, a write-through and a non-cacheable page - A/UX 3.0.1 panicked in memreg_alloc
; with the list head = $22902F3C. The machine setup of misalign.s; reports $BAD1..$BAD6.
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
	move.l	#$0003C019,$100878	; page $3C000-$3DFFF: cacheable write-through
	move.l	#$00038079,$100870	; page $38000-$39FFF: non-cacheable (every access on the bus)
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	move.l	#$3E000,sp
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	lea	fault2C(pc),a0
	move.l	a0,$2C
	cpusha	dc
	move.w	#1,$50F3DFF0
	moveq	#0,d7
	lea	$3A800,a6		; the frame (copyback)
	lea	$3A900,a0		; the node
	move.l	#$CAFEBABE,-12(a6)
	move.l	a0,-8(a6)
	move.l	#$DEADBEEF,-4(a6)
	clr.l	$1c(a0)
	move.l	#$01020304,$18(a0)
	move.l	#$05060708,$20(a0)

	; 1: the four bfins of vadrspace
	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	move.w	#1,d0
	bfins	d0,([-8,a6],$1c){9:1}
	bfins	d0,([-8,a6],$1c){4:4}
	bfins	d0,([-8,a6],$1c){8:1}
	move.w	#$f,d0
	bfins	d0,([-8,a6],$1c){0:4}
	move.l	$1c(a0),d0
	cmp.l	#$F1C00000,d0
	bne	fail1
	move.l	-8(a6),d0
	cmp.l	#$3A900,d0
	bne	fail2
	move.l	-4(a6),d0
	cmp.l	#$DEADBEEF,d0
	bne	fail3
	move.l	-12(a6),d0
	cmp.l	#$CAFEBABE,d0
	bne	fail3
	move.l	$18(a0),d0
	cmp.l	#$01020304,d0
	bne	fail3
	move.l	$20(a0),d0
	cmp.l	#$05060708,d0
	bne	fail3

	; 2: the same with the pointer in a write-through and a non-cacheable page
	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	lea	$3C808,a6
	move.l	a0,-8(a6)
	clr.l	$1c(a0)
	move.w	#1,d0
	bfins	d0,([-8,a6],$1c){9:1}
	move.w	#$f,d0
	bfins	d0,([-8,a6],$1c){0:4}
	move.l	$1c(a0),d0
	cmp.l	#$F0400000,d0
	bne	fail1
	lea	$38808,a6
	move.l	a0,-8(a6)
	clr.l	$1c(a0)
	move.w	#1,d0
	bfins	d0,([-8,a6],$1c){9:1}
	move.w	#$f,d0
	bfins	d0,([-8,a6],$1c){0:4}
	move.l	$1c(a0),d0
	cmp.l	#$F0400000,d0
	bne	fail1

	; 3: memory indirect without a bit field: lea and move
	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	lea	$3A800,a6
	move.l	a0,-8(a6)
	lea	([-8,a6],$1c),a1
	cmp.l	#$3A91C,a1
	bne	fail4
	move.l	#$12345678,([-8,a6],$1c)
	move.l	$1c(a0),d0
	cmp.l	#$12345678,d0
	bne	fail4
	move.l	([-8,a6],$18),d0
	cmp.l	#$01020304,d0
	bne	fail4

	; 4: the list head at 2 mod 4 (memregadd: next = head; head = node; memreg_alloc: a2 = head)
	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	lea	$3A60A,a3		; copyback
	bsr	heads
	lea	$3C60A,a3		; write-through
	bsr	heads
	lea	$3860A,a3		; non-cacheable
	bsr	heads
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

heads:	move.l	a3,d6
	clr.l	(a3)
	lea	$3A900,a2		; node 1
	move.l	(a3),$c(a2)
	move.l	a2,(a3)
	lea	$3A940,a2		; node 2
	move.l	(a3),$c(a2)
	move.l	a2,(a3)
	move.l	(a3),a1			; through the cache
	cmp.l	#$3A940,a1
	bne	fail5
	move.l	$c(a1),a1
	cmp.l	#$3A900,a1
	bne	fail5
	cpusha	dc
	cinva	dc
	move.l	(a3),a1			; from memory
	cmp.l	#$3A940,a1
	bne	fail6
	move.l	$c(a1),a1
	cmp.l	#$3A900,a1
	bne	fail6
	rts

fail1:	move.l	d0,$50F3DFF8
	move.l	a0,$50F3DFFC
	move.w	#$BAD1,$50F3DFF2
	bra	stop
fail2:	move.l	d0,$50F3DFF8
	move.l	a6,$50F3DFFC
	move.w	#$BAD2,$50F3DFF2
	bra	stop
fail3:	move.l	d0,$50F3DFF8
	move.l	a6,$50F3DFFC
	move.w	#$BAD3,$50F3DFF2
	bra	stop
fail4:	move.l	d0,$50F3DFF8
	move.l	a1,$50F3DFFC
	move.w	#$BAD4,$50F3DFF2
	bra	stop
fail5:	move.l	a1,$50F3DFF8
	move.l	d6,$50F3DFFC
	move.w	#$BAD5,$50F3DFF2
	bra	stop
fail6:	move.l	a1,$50F3DFF8
	move.l	d6,$50F3DFFC
	move.w	#$BAD6,$50F3DFF2
	bra	stop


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
fault2C: move.l	2(sp),$50F3DFF8
	move.w	#$FA2C,$50F3DFF2
	bra	stop

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
