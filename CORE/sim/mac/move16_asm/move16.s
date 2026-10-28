; MegaMac (2026-10-28): the Speedometer copy loop on the island bench (tb_move16.sv).
; Mac OS's 040 QuickDraw patch copies a row with 8 x MOVE16 (a4)+,(a5)+ per iteration
; (the PC profile of Speedometer's 8/16-bit tests, 2026-10-28: $9E32..$9E4E). This
; program sets the machine up as Mac OS does - caches on, the transparent translations
; (DTT0 $F9 serialized, which the compat overrides to write-through for the VRAM;
; DTT1 $80000000+), the MMU on with 8 KB pages, RAM copyback, the ROM write-through -
; copies the loop to RAM at $9D00 and runs it over the source/destination the bench
; puts in the parameter block at ROM offset $800: src, dst, iterations, passes.
; A word write to $50F3DFF0 opens (1) and closes (0) the bench's measured window;
; $600D to $50F3DFF2 ends the run. vasmm68k_mot -Fbin -m68040 -no-opt
	org	0
	dc.l	$0003F000		; SSP: RAM, copyback
	dc.l	$40800400		; PC: the ROM at its own address (clears the overlay)

	org	$400
start:	move.l	#$80008000,d0		; IE + DE
	movec	d0,cacr
	move.l	#$F900C060,d0		; the VRAM: serialized, noncacheable (Mac OS)
	movec	d0,itt0
	movec	d0,dtt0
	move.l	#$807FC040,d0		; $80000000-$FFFFFFFF: noncacheable (Mac OS)
	movec	d0,itt1
	movec	d0,dtt1
	; page tables at physical $100000 (above the mapped 256 KB; 8 KB pages: root A31..25,
	; pointer A24..18, page A17..13). UDT=10 resident, U set; PDT=01 resident, U, M set
	lea	$100000,a0		; root
	move.l	#$10020A,(a0)		; 0: $00000000 -> pointer table A
	move.l	#$10040A,128(a0)	; 32: $40000000 -> pointer table B
	move.l	#$10060A,160(a0)	; 40: $50000000 -> pointer table C
	lea	$100200,a0		; pointer A
	move.l	#$10080A,(a0)		; 0: $00000000-$0003FFFF -> page table
	lea	$100400,a0		; pointer B
	move.l	#$100A0A,128(a0)	; 32: $40800000-$4083FFFF -> page table
	lea	$100600,a0		; pointer C
	move.l	#$100C0A,240(a0)	; 60: $50F00000-$50F3FFFF -> page table
	lea	$100800,a0		; RAM: CM=01 copyback
	move.l	#$00000039,d0
	bsr	ptab
	lea	$100A00,a0		; ROM: CM=00 write-through cacheable
	move.l	#$40800019,d0
	bsr	ptab
	lea	$100C00,a0		; I/O: CM=10 serialized noncacheable
	move.l	#$50F00059,d0
	bsr	ptab
	move.l	#$100000,d0
	movec	d0,srp
	movec	d0,urp
	pflusha
	move.l	#$C000,d0		; E, 8 KB pages
	movec	d0,tc
	; the loop code to RAM at $9D00 (Mac OS's Enhanced QuickDraw patch lives there)
	lea	loop(pc),a0
	lea	$9D00,a1
	moveq	#31,d1
.cp:	move.l	(a0)+,(a1)+
	dbra	d1,.cp
	cpusha	bc			; the code to memory, both caches clean
	lea	$40800800,a6		; the parameter block
	move.l	12(a6),d7		; passes
.pass:	movea.l	(a6),a4			; source
	movea.l	4(a6),a5		; destination
	move.l	8(a6),d0		; iterations of 128 bytes
	move.w	#1,$50F3DFF0		; window open
	jsr	$9D00
	move.w	#0,$50F3DFF0		; window closed
	subq.l	#1,d7
	bne	.pass
	move.w	#$600D,$50F3DFF2	; done
stop:	bra	stop

ptab:	moveq	#31,d1			; 32 pages of 8 KB from d0 at (a0)
.pt:	move.l	d0,(a0)+
	add.l	#$2000,d0
	dbra	d1,.pt
	rts

	; the copy loop: 8 x MOVE16 a line each, 128 bytes an iteration
loop:	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	move16	(a4)+,(a5)+
	subq.l	#1,d0
	bne	loop
	rts

	org	$800
params:	dc.l	$00020000		; src
	dc.l	$F9000000		; dst
	dc.l	256			; iterations (x 128 bytes = 32 KB)
	dc.l	3			; passes
