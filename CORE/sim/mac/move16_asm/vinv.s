; MegaMac (2026-11-14, blit-sweep): the VRAM sweep on the island bench (tb_vinv.sv). The
; same machine setup as dmacoh.s (MMU on, RAM copyback, the VRAM write-through through the
; compat); then five tests, each announced with a word write to $50F3DFF0 and waited for on
; the mailbox word $50F3DFF4; values read are reported as longword writes to $50F3DFF8.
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

	; test 1: VRAM line A into the L1, reported; the bench overwrites it and sweeps
	lea	$F9010000,a0
	move.l	(a0),d0
	move.l	d0,$50F3DFF8
	move.w	#1,$50F3DFF0
	moveq	#1,d1
	bsr	waitmb
	move.l	(a0),d0
	move.l	d0,$50F3DFF8
	; test 2: a dirty RAM line (copyback) survives the sweep
	lea	$20000,a1
	move.l	(a1),d0
	move.l	#$ABCD0001,(a1)
	move.l	#$ABCD0002,12(a1)
	move.w	#2,$50F3DFF0
	moveq	#2,d1
	bsr	waitmb
	move.l	(a1),d0
	move.l	d0,$50F3DFF8
	move.l	12(a1),d0
	move.l	d0,$50F3DFF8
	; test 3: RAM line C clean in the L1 (and the L2), line A cached again; the bench
	; sweeps and DMA-writes line C meanwhile
	lea	$20100,a2
	move.l	(a2),d0
	move.l	(a0),d0
	move.w	#3,$50F3DFF0
	moveq	#3,d1
	bsr	waitmb
	move.l	(a2),d0
	move.l	d0,$50F3DFF8
	move.l	(a0),d0
	move.l	d0,$50F3DFF8
	; test 4: two more VRAM lines
	lea	$F9100040,a3
	move.l	(a3),d0
	lea	$F9000FF0,a4
	move.l	(a4),d0
	move.w	#4,$50F3DFF0
	moveq	#4,d1
	bsr	waitmb
	move.l	(a3),d0
	move.l	d0,$50F3DFF8
	move.l	(a4),d0
	move.l	d0,$50F3DFF8
	; test 5: line A cached; the bench toggles and releases the mailbox at once
	move.l	(a0),d0
	move.w	#5,$50F3DFF0
	moveq	#5,d1
	bsr	waitmb
	move.l	(a0),d0
	move.l	d0,$50F3DFF8
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

waitmb:	move.w	$50F3DFF4,d0
	cmp.w	d1,d0
	bne	waitmb
	rts

ptab:	moveq	#31,d1
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts
