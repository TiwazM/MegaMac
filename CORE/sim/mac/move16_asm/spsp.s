; MegaMac (2026-12-26, hlt-dbg): movea.l (a7)+,a7 - the loaded value must win over the
; post-increment (the 68000 family's rule; Mac OS's stack-switch restore at the VM Manager's
; $0048B8FA uses it). Also (a0)+ into a0, and the full restore pattern. +nodma +noirq.
	org	0
	dc.l	$0003F000
	dc.l	$40800400

	org	$400
start:	move.l	#$00000000,d0
	movec	d0,cacr
	lea	$3E000,a1
	move.l	#$12345678,-(a1)	; a marker at $3DFFC
	lea	$3F000,a7
	move.l	a1,-(a7)		; push the other stack's pointer
	movea.l	(a7)+,a7		; a7 must be $3DFFC
	move.l	a7,d0
	move.l	d0,$50F3DFF8
	cmp.l	#$0003DFFC,d0
	bne	fail1
	move.l	(a7),d1
	move.l	d1,$50F3DFFC
	cmp.l	#$12345678,d1
	bne	fail1
	move.w	#1,$50F3DFF0

	lea	$3E800,a0
	move.l	#$0003E900,(a0)
	movea.l	(a0)+,a0
	move.l	a0,$50F3DFF8
	cmp.l	#$0003E900,a0
	bne	fail2
	move.w	#2,$50F3DFF0

	lea	$3F000,a7		; the restore pattern of $0048B8EA
	move.l	#$0003E000,-(a7)	; the old a7
	move.l	#$BAE0BAE0,-(a7)	; $BAE
	move.l	#$11001100,-(a7)	; StkLowPt
	pea	ret4(pc)		; the return address
	movea.l	(a7)+,a0
	move.l	(a7)+,d0
	move.l	(a7)+,d2
	movea.l	(a7)+,a7
	move.l	a7,$50F3DFF8
	cmp.l	#$0003E000,a7
	bne	fail3
	cmp.l	#$11001100,d0
	bne	fail3
	cmp.l	#$BAE0BAE0,d2
	bne	fail3
	move.w	#3,$50F3DFF0

	; with the caches on (copyback) too
	move.l	#$80008000,d0
	movec	d0,cacr
	lea	$3F000,a7
	move.l	#$0003E000,-(a7)
	pea	ret4(pc)
	movea.l	(a7)+,a0
	movea.l	(a7)+,a7
	move.l	a7,$50F3DFF8
	cmp.l	#$0003E000,a7
	bne	fail4
	move.w	#4,$50F3DFF0
	move.w	#$600D,$50F3DFF2
stop:	bra	stop
fail1:	move.w	#$BAD1,$50F3DFF2
	bra	stop
fail2:	move.w	#$BAD2,$50F3DFF2
	bra	stop
fail3:	move.w	#$BAD3,$50F3DFF2
	bra	stop
fail4:	move.w	#$BAD4,$50F3DFF2
	bra	stop
ret4:	nop
	bra	stop
