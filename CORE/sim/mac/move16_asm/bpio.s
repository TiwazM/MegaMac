; bpio.s (bp, 2026-12-12): are loads issued behind a conditional branch that is not resolved yet?
; tb_move16.sv's read-sensitive register at $50F3DFF4 (a word read returns a counter and ADVANCES
; it, as does $50F3DFF6, the second half of a longword read) stands in for a FIFO; $50F3DFF8 reads
; the counter without touching it. Every window puts a
; read of the counter on one side of a conditional branch and checks the count afterwards (a
; failed check writes $BADn to $50F3DFF2 - the bench prints FAIL; $600D at the end = all passed).
;   1 a forward beq never taken, the read on the fall-through           +1024
;   2 the same beq always taken over the read                            +0
;   3 alternating                                                        +512
;   4 a bne never taken, the read at its TARGET (the old taken side)     +0
;   5 the FIFO poll shape: bne never taken, the read right behind it     +1024
;   6 a bne always taken (guessed not taken first), a read on BOTH sides +1024
;   7 phases of 64 taken / 64 not taken, a read on both sides            +1024
;   9 the ROM's driver load and check, with the image's real Apple_Driver43 (move16_asm/driver43.hex,
;     the bench's byte stream at $50F3DFFC - regenerate: python3 -c "d=open('disk.img','rb').read()[512*64:
;     512*83]; open('driver43.hex','w').write('\n'.join('%04x'%int.from_bytes(d[i:i+2],'big') for i in
;     range(0,len(d),2)))"): the ROM's 32 x move.l (a1),(a2)+ blind read of 9728 bytes into RAM, then the
;     ROM's checksum routine ($40807444, over pmBootSize 9392 bytes) must give pmBootCksum $F624
;  10 the ROM's SCSI status wait loop (and.b status / cmpi / dbne) against a status register that
;     flips +stflip clocks after the arming write: every round must see the change
;   +iowait=N makes every I/O sub-cycle wait N clocks for its acknowledge, as the board's I/O slice
;   does (the default run of tb_move16 acknowledges at once)
;   8 the ROM's data-in shape: a BACKWARD beq never taken, then four longword pDMA reads into RAM
;     (move.l (a0),(a2)+ x 4, the ROM's $408D1FB6), 1024 turns: +8192, and the RAM holds the
;     counter's sequence (first/last longword and the sum of all 4096)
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
	move.l	#255,d1			; 1 KB
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc
	; the checks, from RAM; $600D = all passed (a failed check wrote $BADn and stopped)
	jsr	$9D00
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

code:	lea	$50F3DFF4,a0		; the read-sensitive counter (a word read advances it)
	lea	$50F3DFF8,a1		; the counter, read without touching it
	moveq	#0,d5
	; 1: a forward beq never taken, the read on the fall-through: +1024
	move.l	#1024,d7
	moveq	#1,d6
.l1:	tst.l	d6
	beq.b	.s1
	move.w	(a0),d0
.s1:	subq.l	#1,d7
	bne.b	.l1
	move.w	(a1),d0
	cmp.w	#1024,d0
	beq.b	.ok1
	move.w	#$BAD1,$50F3DFF2
	bra.w	hang
.ok1:
	; 2: the same beq always taken over the read: +0
	move.l	#1024,d7
	moveq	#0,d6
.l2:	tst.l	d6
	beq.b	.s2
	move.w	(a0),d0
.s2:	subq.l	#1,d7
	bne.b	.l2
	move.w	(a1),d0
	cmp.w	#1024,d0
	beq.b	.ok2
	move.w	#$BAD2,$50F3DFF2
	bra.w	hang
.ok2:
	; 3: alternating (the first turn taken): +512
	move.l	#1024,d7
.l3:	bchg	#0,d5
	beq.b	.s3
	move.w	(a0),d0
.s3:	subq.l	#1,d7
	bne.b	.l3
	move.w	(a1),d0
	cmp.w	#1536,d0
	beq.b	.ok3
	move.w	#$BAD3,$50F3DFF2
	bra.w	hang
.ok3:
	; 4: a bne never taken, the read at its TARGET (the old taken side): +0
	move.l	#1024,d7
	moveq	#0,d6
.l4:	tst.l	d6
	bne.b	.r4
	bra.b	.s4
.r4:	move.w	(a0),d0
.s4:	subq.l	#1,d7
	bne.b	.l4
	move.w	(a1),d0
	cmp.w	#1536,d0
	beq.b	.ok4
	move.w	#$BAD4,$50F3DFF2
	bra.w	hang
.ok4:
	; 5: the FIFO poll shape: a bne never taken, the read right behind it: +1024
	move.l	#1024,d7
.l5:	tst.l	d6
	bne.b	.s5
	move.w	(a0),d0
.s5:	subq.l	#1,d7
	bne.b	.l5
	move.w	(a1),d0
	cmp.w	#2560,d0
	beq.b	.ok5
	move.w	#$BAD5,$50F3DFF2
	bra.w	hang
.ok5:
	; 6: a bne always taken (guessed not taken until the table learns), a read on BOTH sides: +1024
	move.l	#1024,d7
	moveq	#1,d6
.l6:	tst.l	d6
	bne.b	.r6
	move.w	(a0),d0
	bra.b	.s6
.r6:	move.w	(a0),d0
.s6:	subq.l	#1,d7
	bne.b	.l6
	move.w	(a1),d0
	cmp.w	#3584,d0
	beq.b	.ok6
	move.w	#$BAD6,$50F3DFF2
	bra.w	hang
.ok6:
	; 7: phases of 64 taken / 64 not taken, a read on both sides: +1024
	move.l	#1024,d7
.l7:	move.l	d7,d5
	and.l	#64,d5
	bne.b	.r7
	move.w	(a0),d0
	bra.b	.s7
.r7:	move.w	(a0),d0
.s7:	subq.l	#1,d7
	bne.b	.l7
	move.w	(a1),d0
	cmp.w	#4608,d0
	beq.b	.ok7
	move.w	#$BAD7,$50F3DFF2
	bra.w	hang
.ok7:
	; 8: the ROM's data-in shape - a backward beq (static guess taken; the table learns it is not)
	;    guarding four longword reads of the port into RAM
	move.l	#1024,d7
	moveq	#1,d6
	lea	$24000,a2
.l8:	tst.l	d6
	beq.b	.l8
	move.l	(a0),(a2)+
	move.l	(a0),(a2)+
	move.l	(a0),(a2)+
	move.l	(a0),(a2)+
	subq.l	#1,d7
	bne.b	.l8
	move.w	(a1),d0
	cmp.w	#12800,d0
	beq.b	.ok8a
	move.w	#$BAD8,$50F3DFF2
	bra.w	hang
.ok8a:	cmpi.l	#$12001201,$24000	; the first longword read = {4608, 4609}
	beq.b	.ok8b
	move.w	#$BAD9,$50F3DFF2
	bra.w	hang
.ok8b:	cmpi.l	#$31FE31FF,-4(a2)	; the last = {12798, 12799}
	beq.b	.ok8c
	move.w	#$BADA,$50F3DFF2
	bra.w	hang
.ok8c:	lea	$24000,a2		; the sum of the 4096 longwords
	move.l	#4095,d1
	moveq	#0,d0
.s8:	add.l	(a2)+,d0
	dbra	d1,.s8
	cmpi.l	#$F2200000,d0
	beq.b	.ok8
	move.w	#$BADB,$50F3DFF2
	bra.w	hang
.ok8:
	; 9: the driver load (the ROM's $408D22FC block: 32 longwords a turn) and the ROM's checksum
	lea	$50F3DFFC,a1
	lea	$30000,a2
	moveq	#76-1,d4		; 9728 bytes = 76 x 128
.l9:	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	move.l	(a1),(a2)+
	dbra	d4,.l9
	cmpi.l	#$34546869,-4(a2)		; the driver's last longword
	beq.b	.ok9a
	move.w	#$BADC,$50F3DFF2
	bra.w	hang
.ok9a:	lea	$30000,a0		; the ROM's checksum routine, verbatim ($40807444)
	move.l	#9392,d1		; pmBootSize
	moveq	#0,d0
	moveq	#0,d7
	bra.b	.c9
.b9:	move.b	(a0)+,d7
	add.w	d7,d0
	rol.w	#1,d0
.c9:	dbra	d1,.b9
	tst.w	d0
	bne.b	.c9b
	subq.w	#1,d0
.c9b:	cmp.w	#$F624,d0		; pmBootCksum
	beq.b	.ok9
	move.w	#$BADD,$50F3DFF2
	bra.w	hang
.ok9:
	; 10: the ROM's SCSI wait loop ($408D1A84: moveq / and.b status / cmpi / dbne) on the bench's
	;     status register at $50F3DFFA, which flips +stflip clocks after the write that arms it; the
	;     loop must see the change (a dbne timeout = $BADE), 64 rounds with the arming write at
	;     different distances from the poll
	lea	$50F3DFFA,a4
	moveq	#63,d6
.r10:	move.w	#2,(a4)			; the "command": status 2 = the command phase, flips to 3
	move.l	d6,d5
	and.w	#7,d5
.g10:	dbra	d5,.g10			; 0..7 extra turns before the first poll
	move.l	#20000,d0
.p10:	moveq	#7,d3
	and.b	(a4),d3
	cmpi.b	#2,d3
	dbne	d0,.p10
	tst.l	d0
	bpl.b	.o10
	move.w	#$BADE,$50F3DFF2
	bra.w	hang
.o10:	dbra	d6,.r10
	rts
hang:	bra.b	hang
codeend:
