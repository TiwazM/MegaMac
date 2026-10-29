; MegaMac (2026-10-29): the island under a DMA storm (tb_dmastress.sv). The machine setup of
; dmacoh.s (MMU on, RAM copyback); then a loop that flushes the ATC (table walks every
; iteration), fills lines from the DMA region ($20000..$2FFFF, which the bench's agent writes
; at random all the time), checksums a constant table, dirties a work region and pushes and
; pops on a stack at 2 mod 4. A checksum mismatch, a crash or a hang is the failure.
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

	; the constant table at $38000: 64 longwords, and their sum in d6
	lea	$38000,a1
	move.l	#$12345678,d1
	moveq	#0,d6
	moveq	#63,d0
.fill:	move.l	d1,(a1)+
	add.l	d1,d6
	rol.l	#5,d1
	add.l	#$9E3779B9,d1
	dbra	d0,.fill
	move.l	#STK,sp			; the stack: $3E002 (2 mod 4, as Mac OS keeps it) or $3E000
	lea	irq2(pc),a0		; (the running address: the code is linked at $400, runs at $40800400)
	move.l	a0,$68			; level 2 autovector (VBR = 0)
	lea	spur(pc),a0
	move.l	a0,$60			; spurious interrupt
	lea	fault8(pc),a0		; bus error, address error, illegal, F-line: fail (which one)
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	lea	fault2C(pc),a0
	move.l	a0,$2C
	clr.l	$3C000			; the interrupt counter
	clr.l	$3C004			; the spurious interrupts
	cpusha	dc			; the vectors into the RAM (does the vector fetch read the cache?)
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the storm may start
	move.l	#400,d7
loop:	pflusha
	lea	$20000,a0
	moveq	#15,d0
.rd:	move.l	(a0),d1			; lines of the DMA region into the caches
	add.l	d1,d3
	lea	1024(a0),a0
	dbra	d0,.rd
	lea	$38000,a1
	moveq	#0,d2
	moveq	#63,d0
.cs:	add.l	(a1)+,d2
	dbra	d0,.cs
	cmp.l	d6,d2
	bne	fail1			; the constant table's checksum
	bsr	sub1
	lea	$3A000,a2
	moveq	#15,d0
.wr:	move.l	d7,(a2)			; dirty lines in the work region
	lea	64(a2),a2
	dbra	d0,.wr
	lea	$3A000,a2
	moveq	#15,d0
.vf:	cmp.l	(a2),d7
	bne	fail2			; the work region
	lea	64(a2),a2
	dbra	d0,.vf
	move.w	d7,d0
	and.w	#15,d0
	bne	.nomk
	move.w	d7,$50F3DFF0		; progress
.nomk:	subq.l	#1,d7
	bne	loop
	move.l	$3C000,d0
	move.l	d0,$50F3DFF8		; the interrupts taken
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

irq2:	move.l	d0,-(sp)		; a level 2 interrupt: count it (the frame sits on the 2 mod 4 stack)
	move.l	$3C000,d0
	addq.l	#1,d0
	move.l	d0,$3C000
	move.w	#1,$50F3DFF6		; the device withdraws (the bench)
	move.l	(sp)+,d0
	rte
spur:	addq.l	#1,$3C004
	rte
fault8:	move.l	2(sp),$50F3DFF8		; the frame's PC
	move.l	8(sp),$50F3DFFC		; the fault address (format 7: effective address at +8)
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
fail1:	move.w	#$BAD1,$50F3DFF2
	bra	stop
fail2:	move.l	a2,$50F3DFF8		; the address, then the value found
	move.l	(a2),$50F3DFFC
	move.w	#$BAD2,$50F3DFF2
	bra	stop
fail3:	move.l	d0,$50F3DFF8		; the value found instead of 1234
	move.l	sp,$50F3DFFC
	move.w	#$BAD3,$50F3DFF2
	bra	stop

sub1:	move.l	d2,-(sp)
	pea	1234
	bsr	sub2
	addq.l	#4,sp
	move.l	(sp)+,d2
	rts
sub2:	movem.l	d0-d3/a0-a2,-(sp)
	move.l	8*4(sp),d0		; the pea'd value
	cmp.l	#1234,d0
	bne	fail3			; the stack (the pea'd value under the movem frame)
	movem.l	(sp)+,d0-d3/a0-a2
	rts

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
