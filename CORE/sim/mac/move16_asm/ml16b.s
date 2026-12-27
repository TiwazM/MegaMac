 ; MegaMac (2026-12-27, icoh): the coherent instruction cache on the island - code written by
; stores, by MOVE16 and by DMA into lines the instruction bank holds, executed after the 68040's
; maintenance (cpusha bc, cinva ic, cinvl ic: under ICOH none of them drops a line, and the
; cinva/cinvl-only variants leave the code DIRTY in the data cache, which a real 040's fetch
; would read stale from memory - the island pushes it first); fresh lines; the instruction
; cache disabled; a burst of stores into eight cached stubs; and cpusha dc still pushing (raw
; memory read by the bench). No variant omits the maintenance: a posted store can still sit in
; the bus unit's FIFO when the jump's fetch hits the instruction bank - the case CINV is for.
; The machine setup of auxbf.s (copyback pages, $3C000 write-through, $38000 non-cacheable).
; Runs on tb_dmastress (+nodma +noirq, and under the storm); reports $BAD1 with d0/d2 = got/k.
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
	cpusha	bc
	move.w	#1,$50F3DFF0
	moveq	#0,d7

	; ml16b: stale p1's scenario 249 - a misaligned longword store (2 mod 4) into the SECOND source
	; line, then MOVE16 x 2 (both source lines to the destination), a store into the destination's
	; second line, the check of its longword 2 (the merged bytes). The source lines: resident and
	; clean (cpusha dc, kept valid under ICOH), resident and dirty, or absent (the lifted way: cpusha
	; then cinva; under ICOH that is "clean" again). Every longword of both destination lines checked.
	moveq	#1,d2
.loop:	bsr	next
	lea	$3A100,a4		; source lines $3A100 / $3A110
	move.l	#$11112222,(a4)
	move.l	#$33334444,4(a4)
	move.l	#$55556666,8(a4)
	move.l	#$77778888,12(a4)
	move.l	#$9999AAAA,16(a4)
	move.l	#$BBBBCCCC,20(a4)
	move.l	#$DDDD4F39,24(a4)
	move.l	#$EEEEFFFF,28(a4)
	move.l	d2,d4
	and.w	#3,d4
	beq	.dirty			; 0: both source lines dirty
	cmp.w	#1,d4
	beq	.clean
	cmp.w	#2,d4
	beq	.cleanrd
	cpusha	dc			; 3: pushed, then dropped the lifted way (cinva dc = a push under ICOH too)
	cinva	dc
	bra	.go
.clean:	cpusha	dc			; 1: pushed, resident (ICOH) - the misaligned store hits
	bra	.go
.cleanrd:
	cpusha	dc			; 2: pushed, and re-read into the cache
	move.l	(a4),d0
	move.l	16(a4),d0
	bra	.go
.dirty:
.go:	lea	$3A100,a4
	lea	$3A200,a5
	move16	(a4)+,(a5)+
	move.l	#$FC4BB3FA,$3A116	; 2 mod 4 into the second source line: bytes 6..9
	move16	(a4)+,(a5)+
	move.l	#$5200CDB6,$3A210
	; the destination: $3A200: 11112222 33334444 55556666 77778888
	;                  $3A210: 5200CDB6 BBBBFC4B B3FA4F39 EEEEFFFF
	lea	$3A200,a3
	move.l	(a3),d0
	cmp.l	#$11112222,d0
	bne	fail
	move.l	4(a3),d0
	cmp.l	#$33334444,d0
	bne	fail
	move.l	8(a3),d0
	cmp.l	#$55556666,d0
	bne	fail
	move.l	12(a3),d0
	cmp.l	#$77778888,d0
	bne	fail
	move.l	16(a3),d0
	cmp.l	#$5200CDB6,d0
	bne	fail
	move.l	20(a3),d0
	cmp.l	#$BBBBFC4B,d0
	bne	fail
	move.l	24(a3),d0
	cmp.l	#$B3FA4F39,d0
	bne	fail
	move.l	28(a3),d0
	cmp.l	#$EEEEFFFF,d0
	bne	fail
	; the source's second line itself
	move.l	$3A118,d0
	cmp.l	#$B3FA4F39,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#17,d2
	bne	.loop
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

next:	addq.w	#1,d7
	move.w	d7,$50F3DFF0
	rts

fail:	move.l	d2,$50F3DFFC
	move.l	d0,$50F3DFF8
	move.w	#$BAD1,$50F3DFF2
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
