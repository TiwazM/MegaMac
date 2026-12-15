; bpbus.s (bp, 2026-12-15): the board's shape (end_k8 ring, M9-bpF/C/D): a 16-bit status read in a poll loop whose
; exit is now a CORRECTLY predicted branch (no pipeline flush), straight into four 32-bit reads of a FIFO port on the
; 16-bit bus (two sub-cycles each, wait states: +iowait), the data stored to RAM (a2)+. The FIFO is tb_move16's
; read-sensitive counter ($50F3DFF4/6 advance per sub-cycle, $50F3DFF8 reads it), the status is $50F3DFFA (flips
; +stflip clocks after the arming write). Every turn: arm, poll, burst, then check the four longwords in RAM against
; {c, c+1}, {c+2, c+3}, {c+4, c+5}, {c+6, c+7} (c = the counter before the burst) and the counter afterwards = c + 8.
;   1 the exit a FORWARD beq (fall-through = not taken = the guess) into nop + four move.l (build D's case)
;   2 the exit a BACKWARD beq (the ROM's $408D1FB2 shape: predicted taken statically, not taken by the table)
;   3 as 1 with a FIFO-flags read ($50F3DFF8, 16-bit) between the poll and the burst (the ROM's btst $70(a3))
;   4 as 1 with the status read as a longword (move.l $50F3DFF8,d0: a 32-bit I/O read right before the burst)
; A failed check writes the notes (turn, longword index, got hi, got lo, expected hi, expected lo) then $BAD1..4.
; vasmm68k_mot -Fbin -m68040 -no-opt
	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	ifnd	MMUOFF
MMUOFF	equ	0
	endif
	ifnd	MIRROR
MIRROR	equ	0
	endif
PORT	equ	$50F3DFF4+$40000*MIRROR	; the FIFO port: in the status registers' page, or in the page with bit 18 set
	move.l	#$80008000,d0
	movec	d0,cacr
	ifne	MMUOFF
	; the ROM's boot state: MMU off (RAM and ROM in the 68040's default mode, cacheable write-through),
	; the I/O space serialized through DTT1 as the ROM sets it ($40804072)
	move.l	#$807FC040,d0
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$500FC040,d0
	movec	d0,itt1
	movec	d0,dtt1
	moveq	#0,d0
	movec	d0,tc
	pflusha
	else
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
	move.l	#$10160A,244(a0)		; + $50F40000..$50F7FFFF (the mirror page)
	lea	$100800,a0
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0
	move.l	#$50F00059,d0
	bsr	ptab
	lea	$101600,a0
	move.l	#$50F40059,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0
	movec	d0,tc
	endif
	cpusha	bc
	lea	$30000,a2		; the RAM buffer (copyback)
	moveq	#0,d7

; ---- window 1: forward exit
	move.w	#255,d6
w1:	move.w	$50F3DFF8,d5		; c
	move.w	#0,$50F3DFFA		; arm: the status flips to 1 in +stflip clocks
	lea	$30000,a2
w1p:	move.w	$50F3DFFA,d0
	btst	#0,d0
	beq.b	w1w			; forward: not taken once the bit is set -> the burst
	nop
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	moveq	#1,d4
	bsr.w	check
	dbra	d6,w1
	bra.b	w2
w1w:	nop
	bra.b	w1p

; ---- window 2: backward exit
w2:	move.w	#255,d6
w2a:	move.w	$50F3DFF8,d5
	move.w	#0,$50F3DFFA
	lea	$30000,a2
w2p:	move.w	$50F3DFFA,d0
	btst	#0,d0
	beq.b	w2p			; backward: taken while waiting, not taken at the exit
	nop
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	moveq	#2,d4
	bsr.w	check
	dbra	d6,w2a

; ---- window 3: forward exit, a flags read between
	move.w	#255,d6
w3:	move.w	$50F3DFF8,d5
	move.w	#0,$50F3DFFA
	lea	$30000,a2
w3p:	move.w	$50F3DFFA,d0
	btst	#0,d0
	beq.b	w3w
	move.w	$50F3DFF8,d1		; the FIFO flags
	cmp.w	d5,d1
	bne.w	badc
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	moveq	#3,d4
	bsr.w	check
	dbra	d6,w3
	bra.b	w4
w3w:	nop
	bra.b	w3p

; ---- window 4: the status read as a longword right before the burst
w4:	move.w	#255,d6
w4a:	move.w	$50F3DFF8,d5
	move.w	#0,$50F3DFFA
	lea	$30000,a2
w4p:	move.l	$50F3DFF8,d0		; {c, c}: a 32-bit I/O read (two sub-cycles) in the poll
	swap	d0
	cmp.w	d5,d0
	bne.w	badc
	move.w	$50F3DFFA,d0
	btst	#0,d0
	beq.b	w4w
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	move.l	PORT,(a2)+
	moveq	#4,d4
	bsr.w	check
	dbra	d6,w4a
	bra.b	done
w4w:	nop
	bra.b	w4p

; ---- window 5: a store to an I/O address, then a load of the same address right behind it (the ROM writes the
; STC at (a3) and polls TC with tst.b (a3)): the load must read the DEVICE ($50F3DFF8 ignores writes, reads the
; counter), never the store's data - a 68040 serialized access forwards nothing
	move.w	#255,d6
w5:	move.w	$50F3DFF8,d5
	move.w	#$5A5A,$50F3DFF8
	move.w	$50F3DFF8,d0
	cmp.w	d5,d0
	bne.b	w5bad
	move.l	#$5A5A5A5A,$50F3DFF8
	move.l	$50F3DFF8,d0
	swap	d0
	cmp.w	d5,d0
	bne.b	w5bad
	move.b	#$5A,$50F3DFF8
	nop
	move.w	$50F3DFF8,d0
	cmp.w	d5,d0
	bne.b	w5bad
	dbra	d6,w5
	bra.b	done
w5bad:	move.w	d6,$50F3DFF6
	move.w	#$00FD,$50F3DFF6
	move.w	d0,$50F3DFF6
	move.w	d5,$50F3DFF6
	move.w	#$BAD5,$50F3DFF2
	bra.w	hang

done:	move.w	#$600D,$50F3DFF2
hang:	bra.b	hang

; check: the four longwords at $30000 = {c+2k, c+2k+1}, the counter = c + 8; d4 = the window, d5 = c, d6 = the turn
check:	lea	$30000,a0
	moveq	#0,d1
.l:	move.w	d5,d0
	add.w	d1,d0
	add.w	d1,d0
	swap	d0
	move.w	d5,d0
	add.w	d1,d0
	add.w	d1,d0
	addq.w	#1,d0			; {c+2k, c+2k+1}
	cmp.l	(a0)+,d0
	bne.b	.bad
	addq.w	#1,d1
	cmpi.w	#4,d1
	bne.b	.l
	move.w	$50F3DFF8,d0
	sub.w	d5,d0
	cmpi.w	#8,d0
	bne.b	.badn
	rts
.bad:	move.w	d6,$50F3DFF6
	move.w	d1,$50F3DFF6
	move.l	-4(a0),d2
	swap	d2
	move.w	d2,$50F3DFF6
	swap	d2
	move.w	d2,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	swap	d0
	move.w	d0,$50F3DFF6
	move.w	#$BAD0,d0
	or.w	d4,d0
	move.w	d0,$50F3DFF2
	bra.w	hang
.badn:	move.w	d6,$50F3DFF6
	move.w	#$00FF,$50F3DFF6
	move.w	d0,$50F3DFF6
	move.w	#$BAD0,d0
	or.w	d4,d0
	move.w	d0,$50F3DFF2
	bra.w	hang
badc:	move.w	d6,$50F3DFF6
	move.w	#$00FE,$50F3DFF6
	move.w	d1,$50F3DFF6
	move.w	d5,$50F3DFF6
	move.w	#$BAD0,d0
	or.w	d4,d0
	move.w	d0,$50F3DFF2
	bra.w	hang

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
