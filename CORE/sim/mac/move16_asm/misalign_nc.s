; MegaMac (2026-10-30, MISLINE): every misaligned access that stays inside a cache line, as
; one cache access (tb_dmastress.sv, +nodma +noirq). The machine setup of dmastress.s (MMU
; on, RAM copyback, page $3C000 write-through, $38000 non-cacheable); then for a copyback, a
; write-through and a non-cacheable region, for a word and a longword at every offset 0..15 of a line (line crossings included:
; the bus unit splits those), with the line resident ("hit") and not ("miss"): a store, checked
; byte by byte through the cache and again from memory; then a read, checked against the
; pattern. A mismatch reports $BAD4 (a store's byte: address, i/found/expected) or $BAD5 (a
; read: address, found); the marker counts the cases.
	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	move.l	#$00000000,d0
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

	moveq	#0,d7			; the case counter (the marker)
	lea	$3A000,a3		; copyback
	bsr	region
	lea	$3C100,a3		; write-through
	bsr	region
	lea	$38100,a3		; non-cacheable
	bsr	region
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

region:	moveq	#2,d5			; a word ...
	bsr	sizes
	moveq	#4,d5			; ... and a longword at every offset
sizes:	moveq	#0,d4
.o:	bsr	one
	addq.w	#1,d4
	cmp.w	#16,d4
	bne	.o
	rts

; one offset (d4) and size (d5) in region a3: variant d3 = 0 resident, 1 not resident
one:	moveq	#0,d3
.var:	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	bsr	fill
	bsr	prime
	lea	(a3,d4.w),a0
	move.l	#$11223344,d6
	cmp.w	#2,d5
	beq	.w
	move.l	d6,(a0)
	bra	.v
.w:	move.w	d6,(a0)
.v:	bsr	verify			; through the cache
	cpusha	dc
	cinva	dc
	bsr	verify			; from memory
	bsr	fill
	bsr	prime
	lea	(a3,d4.w),a0
	cmp.w	#2,d5
	beq	.rw
	move.l	(a0),d0
	bra	.rc
.rw:	move.w	(a0),d0
	and.l	#$FFFF,d0
.rc:	bsr	expx
	cmp.l	d0,d1
	bne	failr
	addq.w	#1,d3
	cmp.w	#2,d3
	bne	.var
	rts

fill:	lea	(a3),a0			; 32 bytes: $A0 + i
	move.w	#$A0,d0
	moveq	#31,d1
.f:	move.b	d0,(a0)+
	addq.b	#1,d0
	dbra	d1,.f
	rts

prime:	tst.w	d3
	bne	.miss
	move.l	(a3),d0			; both lines resident
	move.l	16(a3),d0
	rts
.miss:	cpusha	dc			; the pattern in memory, nothing in the cache
	cinva	dc
	rts

verify:	moveq	#0,d2			; i
.v:	move.b	(a3,d2.w),d0
	bsr	expb
	cmp.b	d0,d1
	bne	fails
	addq.w	#1,d2
	cmp.w	#32,d2
	bne	.v
	rts

expb:	move.w	d2,d1			; the byte i of the area after the store: k = i - o
	sub.w	d4,d1
	bmi	.pat
	cmp.w	d5,d1
	bge	.pat
	neg.w	d1
	add.w	d5,d1
	subq.w	#1,d1			; n - 1 - k
	lsl.w	#3,d1
	move.l	d0,a1
	move.l	d6,d0
	lsr.l	d1,d0
	and.l	#$FF,d0
	move.l	d0,d1
	move.l	a1,d0
	rts
.pat:	move.w	d2,d1
	add.w	#$A0,d1
	and.l	#$FF,d1
	rts

expx:	move.l	d0,-(sp)		; the n pattern bytes from offset o, as one value
	moveq	#0,d1
	move.w	d4,d0
	add.w	#$A0,d0
	move.w	d5,d2
	subq.w	#1,d2
.e:	lsl.l	#8,d1
	move.b	d0,d1
	addq.b	#1,d0
	dbra	d2,.e
	move.l	(sp)+,d0
	rts

fails:	move.l	a0,$50F3DFF8		; the misaligned address
	lsl.l	#8,d0
	move.b	d1,d0
	swap	d0
	move.w	d2,d0
	move.l	d0,$50F3DFFC		; found, expected, i
	move.w	#$BAD4,$50F3DFF2
	bra	stop
failr:	move.l	a0,$50F3DFF8
	move.l	d0,$50F3DFFC		; found
	move.w	#$BAD5,$50F3DFF2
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
