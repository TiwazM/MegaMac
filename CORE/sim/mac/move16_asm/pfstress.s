; MegaMac (2026-10-31): the island on the Quadra ROM's own memory patterns, under tb_dmastress.sv
; (the machine setup of dmastress.s: MMU on, RAM copyback, the bench's DMA storm and interrupts
; on unless +nodma / +noirq). Written for the move16line regression (M5-move16line-R6 and
; M5-trapcc-R6 stop in the ROM's boot-device scan after the first 28 sector reads: the loaded
; driver or its checksum fails; sonic9 boots). Each iteration, at varying line offsets:
;   1  a 4 KB buffer filled by longword stores (the SCSI driver's PDMA loop), then the ROM's
;      byte checksum over it (add.w, rol.w #1: the pmBootCksum of the partition map) -
;      sequential line fills with the next-line prefetch - against the checksum computed from
;      the register values as they were stored                      -> $BAD4
;   2  the ROM's BlockMove loop (two MOVE16 (a0)+,(a1)+ per turn) of that buffer into a second
;      one, then the checksum of the copy                            -> $BAD5
;   3  an in-place transform (read, eor, write back, every longword), then its checksum -> $BAD6
;   4  a forward copy of the buffer onto itself 16 bytes up with longword moves (stores to
;      line n+1 while line n is read: the destructive memmove, every line becomes line 0),
;      then every line compared with the saved line 0                -> $BAD7
; Every other iteration pushes and invalidates the data cache first (cpusha dc), so the
; stores of step 1 miss (write-through, no allocation) or hit (an update in place, dirty).
; A report ($50F3DFF8: the address, $50F3DFFC: the value found) goes with each failure.
	org	0
	dc.l	$0003F000
	dc.l	$40800400

BUFA	equ	$10000
BUFB	equ	$14000
LINE0	equ	$3D000
ITER	equ	8			; (every buffer-B offset, each with and without the flush; ~75 s of
					; simulation a turn, the failing turn of move16line was the second)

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

	move.l	#$3E000,sp
	lea	irq2(pc),a0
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
	cpusha	dc			; the vectors into the RAM
	move.w	#$2000,sr		; interrupts open
	move.w	#1,$50F3DFF0		; the storm may start
	move.l	#ITER,d7
loop:	move.w	d7,$50F3DFF0		; progress
	btst	#0,d7
	beq	.nopush
	cpusha	dc			; every other turn: the buffers leave the data cache
.nopush:
	bsr	offa			; a0 = buffer A at this turn's offset
	move.l	a0,a3			; (kept: A)

	; 1: the buffer filled by longword stores; the ROM's byte checksum of the data stored,
	; computed from the register, in d6
	move.l	#$12345678,d1
	add.l	d7,d1
	moveq	#0,d0
	move.l	#1023,d2
.f1:	move.l	d1,(a0)+
	bsr	ck4			; d1's four bytes into d0 (d1 unchanged)
	add.l	#$9E3779B9,d1
	rol.l	#5,d1
	dbra	d2,.f1
	move.w	d0,d6
	move.l	a3,a1
	bsr	cksum			; the ROM's loop over the buffer: d0
	cmp.w	d6,d0
	bne	fail4

	; 2: the ROM's BlockMove loop into buffer B, then the copy's checksum
	bsr	offb			; a1 = buffer B at this turn's offset
	move.l	a1,a4			; (kept: B)
	move.l	a3,a0
	move.l	#127,d2
.bm:	move16	(a0)+,(a1)+
	move16	(a0)+,(a1)+
	dbra	d2,.bm
	move.l	a4,a1
	bsr	cksum
	cmp.w	d6,d0
	bne	fail5

	; 3: the in-place transform of A (read, eor, write back), its checksum from the
	; registers, then the checksum read back
	move.l	d7,d3
	swap	d3
	or.l	#$5A5A0000,d3
	move.l	a3,a0
	moveq	#0,d0
	move.l	#1023,d2
.ip:	move.l	(a0),d1
	eor.l	d3,d1
	move.l	d1,(a0)+
	bsr	ck4
	dbra	d2,.ip
	move.w	d0,d6
	move.l	a3,a1
	bsr	cksum
	cmp.w	d6,d0
	bne	fail6

	; 4: the forward overlapping copy (A -> A + 16, longword moves): every line becomes
	; line 0; line 0 saved first, then every line compared with it
	lea	LINE0,a1
	move.l	a3,a0
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	(a0)+,(a1)+
	move.l	a3,a0
	lea	16(a3),a1
	move.l	#1019,d2
.ov:	move.l	(a0)+,(a1)+
	dbra	d2,.ov
	lea	LINE0,a1
	move.l	(a1)+,d0
	move.l	(a1)+,d1
	move.l	(a1)+,d3
	move.l	(a1)+,d5
	move.l	a3,a2
	move.l	#255,d2
.v:	cmp.l	(a2)+,d0
	bne	fail7
	cmp.l	(a2)+,d1
	bne	fail7
	cmp.l	(a2)+,d3
	bne	fail7
	cmp.l	(a2)+,d5
	bne	fail7
	dbra	d2,.v

	subq.l	#1,d7
	bne	loop
	move.l	$3C000,d0
	move.l	d0,$50F3DFF8		; the interrupts taken
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

; a0 = BUFA + (d7 & 3) * 16; a1 = BUFB + (d7 & 7) * 16 (both line-aligned, as MOVE16 needs)
offa:	move.l	d7,d4
	and.l	#3,d4
	lsl.l	#4,d4
	lea	BUFA,a0
	add.l	d4,a0
	rts
offb:	move.l	d7,d4
	and.l	#7,d4
	lsl.l	#4,d4
	lea	BUFB,a1
	add.l	d4,a1
	rts

; d1's four bytes, most significant first, into the checksum d0 (the ROM's add.w + rol.w #1);
; d1 is rotated back to its value
ck4:	rol.l	#8,d1
	moveq	#0,d5
	move.b	d1,d5
	add.w	d5,d0
	rol.w	#1,d0
	rol.l	#8,d1
	moveq	#0,d5
	move.b	d1,d5
	add.w	d5,d0
	rol.w	#1,d0
	rol.l	#8,d1
	moveq	#0,d5
	move.b	d1,d5
	add.w	d5,d0
	rol.w	#1,d0
	rol.l	#8,d1
	moveq	#0,d5
	move.b	d1,d5
	add.w	d5,d0
	rol.w	#1,d0
	rts

; the ROM's checksum loop (40807446): 4096 bytes from a1 into d0
cksum:	moveq	#0,d0
	move.l	#4095,d2
.c:	moveq	#0,d5
	move.b	(a1)+,d5
	add.w	d5,d0
	rol.w	#1,d0
	dbra	d2,.c
	rts

irq2:	move.l	d0,-(sp)		; a level 2 interrupt: count it
	move.l	$3C000,d0
	addq.l	#1,d0
	move.l	d0,$3C000
	move.w	#1,$50F3DFF6		; the device withdraws (the bench)
	move.l	(sp)+,d0
	rte
spur:	addq.l	#1,$3C004
	rte
fault8:	move.l	2(sp),$50F3DFF8		; the frame's PC
	move.l	8(sp),$50F3DFFC		; the fault address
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
fail4:	move.l	a3,$50F3DFF8		; the buffer, the checksum found (expected in d6)
	move.l	d0,$50F3DFFC
	move.w	#$BAD4,$50F3DFF2
	bra	stop
fail5:	move.l	a3,a0			; the first longword of the copy that differs: its index in
	move.l	a4,a1			; the marker, the value found at $50F3DFF8, the source's at $50F3DFFC
	moveq	#0,d2
.m:	move.l	(a0)+,d0
	move.l	(a1)+,d1
	cmp.l	d0,d1
	bne	.mm
	addq.l	#1,d2
	cmp.l	#1024,d2
	bne	.m
.mm:	move.l	d7,d3			; the marker: iteration << 10 | index; the report: the value found
	moveq	#10,d5			; (the bench keeps one report longword: DFF8 and DFFC share it)
	lsl.l	d5,d3
	or.l	d2,d3
	move.w	d3,$50F3DFF0
	move.l	d1,$50F3DFF8
	move.w	#$BAD5,$50F3DFF2
	bra	stop
fail6:	move.l	a3,$50F3DFF8
	move.l	d0,$50F3DFFC
	move.w	#$BAD6,$50F3DFF2
	bra	stop
fail7:	move.l	a2,$50F3DFF8		; the address after the mismatching longword, the value found
	move.l	-4(a2),$50F3DFFC
	move.w	#$BAD7,$50F3DFF2
	bra	stop

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
