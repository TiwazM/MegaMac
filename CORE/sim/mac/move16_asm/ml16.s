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
	moveq	#0,d4			; directed requests made

	; ml16: a MOVE16 line store into a data line that is ABSENT / CLEAN (resident) / DIRTY, then a
	; longword store into the same line, then every longword of the line read back; the source line
	; resident or not. Under ICOH a cpusha bc leaves the lines valid and clean (it used to drop them).
	lea	$3A000,a4		; the source line
	lea	$3A100,a5		; the destination line
	moveq	#1,d2
	bsr	next			; marker 2 for the whole loop (a marker of 13/14 would be read as a request)
.loop:
	; the source line's contents: d2, d2+1, d2+2, d2+3
	move.l	d2,d3
	move.l	d3,(a4)
	addq.l	#1,d3
	move.l	d3,4(a4)
	addq.l	#1,d3
	move.l	d3,8(a4)
	addq.l	#1,d3
	move.l	d3,12(a4)
	; the destination's state before the MOVE16: case = d2 mod 4
	move.l	d2,d6
	and.w	#3,d6
	beq	.absent			; 0: pushed and dropped (the lifted way: cinva after cpusha... here: cpusha dc then
	cmp.w	#1,d6			;    cinva dc - under ICOH both keep it, so "absent" is only absent on the old cache)
	beq	.clean
	cmp.w	#2,d6
	beq	.dirty
	; 3: resident and clean, the source NOT resident (cpusha dc, then the source line read bypassed
	;    through a MOVE16 of another line... simplest: cpusha bc then read the destination only)
	cpusha	bc
	move.l	(a5),d0
	bra	.go
.absent:
	move.l	#$11111111,(a5)
	cpusha	dc
	cinva	dc
	bra	.go
.clean:	move.l	#$22222222,(a5)		; dirty, then pushed: resident and clean
	move.l	#$22222222,8(a5)
	cpusha	dc
	move.l	(a4),d0			; the source resident too
	bra	.go
.dirty:	move.l	#$33333333,(a5)		; dirty and resident
	move.l	#$33333333,12(a5)
	move.l	(a4),d0
.go:	lea	$3A000,a0
	lea	$3A100,a1
	move16	(a0)+,(a1)+
	move.l	#$5200CDB6,(a5)
	; the line now: $5200CDB6, d2+1, d2+2, d2+3
	move.l	(a5),d0
	cmp.l	#$5200CDB6,d0
	bne	fail
	move.l	4(a5),d0
	move.l	d2,d3
	addq.l	#1,d3
	cmp.l	d3,d0
	bne	fail
	move.l	8(a5),d0
	addq.l	#1,d3
	cmp.l	d3,d0
	bne	fail
	move.l	12(a5),d0
	addq.l	#1,d3
	cmp.l	d3,d0
	bne	fail
	; and from memory after a push + drop (the old way) / a push (ICOH): the bench reads it raw
	cpusha	dc
	lea	8(a5),a0
	move.l	a0,$50F3DFE8
	move.w	#14,$50F3DFF0
	addq.w	#1,d4
.w:	move.w	$50F3DFF4,d0
	cmp.w	d4,d0
	bne	.w
	move.w	d7,$50F3DFF0
	move.l	$50F3DFE4,d0
	subq.l	#1,d3
	cmp.l	d3,d0
	bne	fail
	addq.w	#1,d2
	cmp.w	#41,d2
	bne	.loop
	move.w	#$600D,$50F3DFF2
stop:	bra	stop

; the next test's marker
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
