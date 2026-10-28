; MegaMac (2026-10-28, sonic-coh): the DMA coherency handshake on the island bench
; (tb_dmacoh.sv). The same machine setup as move16.s (MMU on, RAM copyback); then four
; tests, each announced with a word write to $50F3DFF0 (the bench plays the DMA agent)
; and waited for on the mailbox word $50F3DFF4 (the bench drives it):
;   1  line A read (filled) then written: dirty in the L1 - a DMA read must see the new words
;   2  line B dirty - a DMA write replaces it: the CPU must read the DMA's words (reported
;      as longword writes to $50F3DFF8 and $50F3DFFC)
;   3  line C in the L1 and the L2, then dirtied - a DMA read must see the new word
;   4  line D clean in the L1 and the L2 - a DMA write: the CPU must read the DMA's word,
;      not the L2's copy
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

	; test 1
	lea	$20000,a0
	move.l	(a0),d0			; the line into the L1 (and the L2)
	move.l	#$11223344,(a0)		; dirty
	move.l	#$55667788,4(a0)
	move.l	#$99AABBCC,8(a0)
	move.l	#$DDEEFF00,12(a0)
	move.w	#1,$50F3DFF0
	moveq	#1,d1
	bsr	waitmb
	; test 2
	lea	$20100,a1
	move.l	(a1),d0
	move.l	#$01010101,(a1)
	move.l	#$02020202,4(a1)
	move.w	#2,$50F3DFF0
	moveq	#2,d1
	bsr	waitmb
	move.l	(a1),d0
	move.l	d0,$50F3DFF8
	move.l	4(a1),d0
	move.l	d0,$50F3DFFC
	; test 3
	lea	$20200,a2
	move.l	(a2),d0
	move.l	#$C0FFEE00,(a2)
	move.w	#3,$50F3DFF0
	moveq	#3,d1
	bsr	waitmb
	; test 4
	lea	$20300,a3
	move.l	(a3),d0
	move.w	#4,$50F3DFF0
	moveq	#4,d1
	bsr	waitmb
	move.l	(a3),d0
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
