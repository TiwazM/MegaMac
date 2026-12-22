; MegaMac (2026-12-22): an interrupt pending at level N (tb_dmastress +ipl=N) while the mask
; is 7, then the mask lowered - as A/UX's kernel does with the SONIC at level 3 (the island
; hung twice on the board at a `move.w #$2000,sr` of gdioctl with PKTRX pending). Every way
; the 68040 lowers the mask: move.w #imm,sr, andi.w #imm,sr, move.w dn,sr, rte, eori.w; each
; followed by A/UX's own instructions (a stack store and a jsr). The machine setup of
; dmastress.s (MMU on, RAM copyback). Autovectors 1..7 all count and acknowledge.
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
	move.l	#$3E000,sp
	lea	spur(pc),a0		; every autovector: spurious, then the two devices' handlers
	move.l	a0,$64
	move.l	a0,$68
	move.l	a0,$6C
	move.l	a0,$70
	move.l	a0,$74
	move.l	a0,$78
	move.l	a0,$7C
	move.w	$50F3DFEC,d0		; the bench: device 1's level (low nibble), device 2's (high)
	move.w	d0,d1
	and.w	#15,d0
	lsl.w	#2,d0
	lea	irq(pc),a0
	lea	$60.w,a1
	move.l	a0,(a1,d0.w)
	lsr.w	#4,d1
	and.w	#15,d1
	beq	.one
	lsl.w	#2,d1
	lea	irq2(pc),a0
	move.l	a0,(a1,d1.w)
.one:
	lea	spur(pc),a0
	move.l	a0,$60
	lea	fault8(pc),a0
	move.l	a0,$8
	lea	faultC(pc),a0
	move.l	a0,$C
	lea	fault10(pc),a0
	move.l	a0,$10
	lea	fault2C(pc),a0
	move.l	a0,$2C
	clr.l	$3C000			; interrupts taken
	clr.l	$3C004			; spurious
	cpusha	dc
	move.w	#$2000,sr
	move.w	#1,$50F3DFF0		; the device may start
	ifnd	TURNS
TURNS	equ	40
	endif
	move.l	#TURNS,d7
loop:	bsr	masked			; variant 1: move.w #imm,sr
	move.w	#$2000,sr
	moveq	#$24,d0
	move.l	d0,(sp)
	jsr	sub(pc)
	if (VARS&(1<<1))
	bsr	masked			; variant 2: andi.w
	andi.w	#$F8FF,sr
	moveq	#$24,d0
	move.l	d0,(sp)
	jsr	sub(pc)
	endif
	if (VARS&(1<<2))
	bsr	masked			; variant 3: move.w dn,sr
	move.w	#$2000,d1
	move.w	d1,sr
	move.l	d0,(sp)
	jsr	sub(pc)
	endif
	if (VARS&(1<<3))
	bsr	masked			; variant 4: rte with the frame's SR at $2000
	move.w	#0,-(sp)
	pea	.v4(pc)
	move.w	#$2000,-(sp)
	rte
.v4:	move.l	d0,(sp)
	jsr	sub(pc)
	endif
	if (VARS&(1<<4))
	bsr	masked			; variant 5: eori.w
	eori.w	#$0700,sr
	move.l	d0,(sp)
	jsr	sub(pc)
	endif
	if (VARS&(1<<5))
	bsr	masked			; variant 6: lowered to 2 (A/UX's $2200), then to 0
	move.w	#$2200,sr
	move.l	d0,(sp)
	jsr	sub(pc)
	move.w	#$2000,sr
	jsr	sub(pc)
	endif
	if (VARS&(1<<6))
	bsr	masked			; variant 7: the store first, the SR write right after
	move.l	d0,(sp)
	move.w	#$2000,sr
	jsr	sub(pc)
	endif
	if (VARS&(1<<7))
	move.w	#$2200,sr		; variant 8: the kernel's window as it is (gdioctl, A/UX 3.1 at $5F35A): the mask
	lea	$3B100,a2		; at 2 (the level-3 device is NOT masked - it hits anywhere in here), two memory-
	move.l	#$3B200,$30(a2)		; indirect RMWs through a pointer, then the SR write, a stack store and a call
	move.l	#$12345672,$3B200
	bset.b	#3,([$30,a2],$3)
	andi.l	#$fffffffd,([$30,a2])
	move.w	#$2000,sr
	moveq	#$24,d0
	move.l	d0,(sp)
	jsr	sub(pc)
	move.l	d0,$1c(a2)
	move.l	#$40244714,$18(a2)
	moveq	#0,d0
	move.w	$e(a2),d0
	move.l	d0,(sp)
	move.l	a2,-(sp)
	jsr	sub(pc)
	addq.l	#4,sp
	move.w	#$2200,sr
	move.l	$3B200,d0
	cmp.l	#$12345678,d0		; the RMWs' result: bit 3 set, bit 1 cleared
	bne	fail8
	endif
	if (VARS&(1<<8))
	move.w	#$2200,sr		; variant 9 (the 2026-12-22 night hang, read with irq-dbg): the window at mask 2 with the
	lea	$3B100,a2		; devices BELOW the mask (A/UX 3.1 runs the classic levels: VIA1 1, the SONIC through VIA2 2,
	move.l	#$50F3DFE0,$30(a2)	; +ipl=2 +ipl2=1), the pointer to an I/O REGISTER on the Macintosh bus (the bench's scratch
	move.l	#$12345672,$50F3DFE0	; word = the SONIC's RWP), the RMWs, the mask to 0 (the pending devices come in right there),
	bset.b	#3,([$30,a2],$3)	; the kernel's call, stores, the second call, the mask back to 2, an I/O read through the
	andi.l	#$fffffffd,([$30,a2])	; pointer - the island stopped committing at the `move.w #$2000,sr` on the board
	move.w	#$2000,sr
	moveq	#$24,d0
	move.l	d0,(sp)
	jsr	sub(pc)
	move.l	d0,$1c(a2)
	move.l	#$40244714,$18(a2)
	moveq	#0,d0
	move.w	$e(a2),d0
	move.l	d0,(sp)
	move.l	a2,-(sp)
	jsr	sub(pc)
	addq.l	#4,sp
	move.l	$24(a2),-(sp)
	addq.l	#4,sp
	move.w	#$2200,sr
	btst.b	#6,([$30,a2])
	move.l	$50F3DFE0,d0
	cmp.l	#$12345678,d0		; the RMWs' result: bit 3 set, bit 1 cleared
	bne	fail8
	endif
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

masked:	move.w	#$2700,sr		; the mask up, a delay that varies with the turn (the device raises
	move.w	d7,d0			; its interrupt at random meanwhile and holds the line)
	and.w	#$FF,d0
	add.w	#200,d0
.dly:	nop
	dbra	d0,.dly
	rts
sub:	move.l	d0,-(sp)
	addq.l	#1,d0
	move.l	(sp)+,d0
	rts

irq:	move.l	d0,-(sp)
	move.w	$50F3DFF4,d0		; an I/O read, as a driver's status read
	move.l	$3C000,d0
	addq.l	#1,d0
	move.l	d0,$3C000
	move.w	#1,$50F3DFF6		; the device withdraws (the bench)
	move.l	(sp)+,d0
	rte
irq2:	move.l	d0,-(sp)		; the second device: acknowledged at $50F3DFEE
	move.w	$50F3DFF4,d0
	move.l	$3C000,d0
	addq.l	#1,d0
	move.l	d0,$3C000
	move.w	#1,$50F3DFEE
	move.l	(sp)+,d0
	rte
spur:	addq.l	#1,$3C004
	rte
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
fail8:	move.l	d0,$50F3DFF8
	move.w	#$BAD8,$50F3DFF2
	bra	stop
ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
