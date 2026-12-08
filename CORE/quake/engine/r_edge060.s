;
; r_edge060.s -- the edge-list scan core for the 68060
;
; R_GenerateSpans (with R_TrailingEdge and R_LeadingEdge's common case
; inline), R_StepActiveU, R_InsertNewEdges and R_RemoveEdges, replacing the C
; in r_edge.c (built with WQ_ASM=1).  Together they were ~11% of the frame on
; the 68060 (hardware profile, 2026-10-04): per scan line they walk the
; active edge list, keep it sorted in u, and turn the edges into spans of
; whichever surface is in front.
;
; Pure integer and pointer work, so the result is exactly the C's; -crc
; checks it.  The one float path - two brush-model surfaces with the same
; key, ordered by 1/z - is left to the C R_LeadingEdge; every other
; brush-model edge (doors, lifts, ammo and health boxes) is done here.
;
; Calling convention: vbcc's, arguments on the stack, d0-d1/a0-a1 scratch.
;

	machine	68060

	xref	_surfaces			; surf_t *: surfaces[1] is the background
	xref	_span_p				; espan_t *: next free span
	xref	_current_iv			; int: the scan line
	xref	_edge_head			; edge_t
	xref	_edge_tail			; edge_t
	xref	_edge_aftertail		; edge_t
	xref	_edge_head_u_shift20	; int
	xref	_r_bmodelactive		; int
	xref	_R_LeadingEdge		; void (edge_t *): the C, for brush models
	xref	_R_CleanupSpan		; void (void)

	xdef	_R_GenerateSpans
	xdef	_R_StepActiveU
	xdef	_R_InsertNewEdges
	xdef	_R_RemoveEdges

; edge_t (r_shared.h)
E_U		equ	0
E_USTEP		equ	4
E_PREV		equ	16
E_NEXT		equ	8
E_SURF0		equ	12			; unsigned short: surface on the left
E_SURF1		equ	14			; unsigned short: surface on the right
E_NEXTREMOVE	equ	20

; surf_t (r_shared.h), 80 bytes
S_NEXT		equ	0
S_PREV		equ	4
S_SPANS		equ	14			; word: offset from r_spanbase
S_KEY		equ	8			; word
S_LAST_U	equ	10			; word
S_SPANSTATE	equ	12			; byte
S_INSUBMODEL	equ	13			; byte
S_SIZE		equ	80			; (E_SURF0, E_SURF1 are offsets in bytes)

; espan_t (r_shared.h), 8 bytes: u, v, count, next
	xref	_r_spanbase

	section	CODE,code

;------------------------------------------------------------------------------
; MegaMac (2026-12-08): on its 68040 a conditional branch that falls through costs ~5
; clocks and a taken one 1..2 (every one is guessed taken), so the usual way is the taken
; one here; spanstate and insubmodel are tested as one longword.
;
; EmitSpan surf: a span for surf from its last_u up to iu (d1), if it is not
; empty: u = last_u, count = iu - last_u, v = the scan line, pushed on the
; surface's span list.  Uses d2, d3.
;
;   a3 = span_p (kept in a register for the whole scan, stored at the end), d4 = its offset
;   d7 = current_iv
;------------------------------------------------------------------------------

EmitSpan	macro
	move.w	S_LAST_U(\1),d3
	move.w	d1,d2
	sub.w	d3,d2
	bgt.s	.span\@
	bra.s	.nospan\@
.span\@
	swap	d3
	move.w	d7,d3
	swap	d2
	move.l	d3,(a3)+			; u, v
	move.w	S_SPANS(\1),d2
	move.l	d2,(a3)+			; count, the one before
	move.w	d4,S_SPANS(\1)
	addq.l	#8,d4
.nospan\@
	endm

;------------------------------------------------------------------------------
; void R_GenerateSpans (void)
;
; One scan line: walk the u-sorted edges.  An edge with a left surface ends
; that surface (trailing); one with a right surface starts it (leading),
; inserted into the active surface stack by key; whenever the top surface
; changes, the old top gets a span up to here.
;
;   a2 = edge   d6 = the next one   a4 = &surfaces[1] (the background, head of the stack)
;   a5 = surfaces   a3 = span_p, d4 = its offset   d7 = current_iv
;   d5 = $0100: spanstate 1, insubmodel 0
;   a0 = surf   a1 = surf2   d1 = iu = edge->u >> 20   d2 = key
;------------------------------------------------------------------------------

	cnop	0,4
_R_GenerateSpans
	movem.l	d2-d7/a2-a6,-(sp)
	clr.l	_r_bmodelactive
	move.l	_surfaces,a5
	lea	S_SIZE(a5),a4			; the background surface ...
	move.l	a4,S_NEXT(a4)			; ... alone in the stack
	move.l	a4,S_PREV(a4)
	move.w	_edge_head_u_shift20+2,S_LAST_U(a4)
	move.l	_span_p,a3
	move.l	a3,d4
	move.l	_current_iv,d7
	sub.l	_r_spanbase,d4
	move.w	#$100,d5
	move.l	_edge_head+E_NEXT,a2
	cmpa.l	#_edge_tail,a2
	beq	.done

	cnop	0,4
.edge
	moveq	#0,d0
	move.l	E_NEXT(a2),d6
	move.w	E_SURF0(a2),d0
	bne.s	.trailing
	move.w	E_SURF1(a2),d0			; (an edge has one of the two)
	bra	.lead_surf

.trailing
	; trailing edge: surf = surfaces + surfs[0]; it goes away once its
	; span state drops to 0 (an inverted span counts the other way)
	lea	(a5,d0.l),a0
	cmp.w	S_SPANSTATE(a0),d5
	beq.s	.t_gone				; the world's, and its one span ends
	subq.b	#1,S_SPANSTATE(a0)
	bne.s	.trailed
	tst.b	S_INSUBMODEL(a0)
	beq.s	.t_gone
	subq.l	#1,_r_bmodelactive
.t_gone
	move.l	S_PREV(a0),a1
	move.l	S_NEXT(a0),a6
	clr.b	S_SPANSTATE(a0)
	cmpa.l	a4,a1
	bne.s	.t_unlink
	; the top is going away: its span ends here, the one below starts
	move.w	E_U(a2),d1
	asr.w	#4,d1				; iu
	EmitSpan	a0
	move.w	d1,S_LAST_U(a6)
.t_unlink
	move.l	a6,S_NEXT(a1)
	move.l	a1,S_PREV(a6)
.trailed
	moveq	#0,d0
	move.w	E_SURF1(a2),d0
	beq	.next
.lead_surf
	; leading edge: surf = surfaces + surfs[1]
	lea	(a5,d0.l),a0
	move.w	S_KEY(a0),d2
	tst.w	S_SPANSTATE(a0)
	beq.s	.fresh
	tst.b	S_INSUBMODEL(a0)
	bne	.bmodel
	addq.b	#1,S_SPANSTATE(a0)
	bra	.lead_old
.fresh
	move.w	d5,S_SPANSTATE(a0)
.lead_start
	move.l	S_NEXT(a4),a1			; surf2 = the current top
	cmp.w	S_KEY(a1),d2
	blt.s	.newtop				; in front of the top
.search
	; find the first surface it is not behind (equal keys: the one
	; already active stays in front, for a world surface)
	move.l	S_NEXT(a1),a1
	cmp.w	S_KEY(a1),d2
	bge.s	.search
	bra.s	.insert

.newtop
	; it obscures the current top: the top's span ends here
	move.w	E_U(a2),d1
	asr.w	#4,d1				; iu
	EmitSpan	a1
	move.w	d1,S_LAST_U(a0)

.insert
	; insert surf before surf2
	move.l	S_PREV(a1),a6
	move.l	a1,S_NEXT(a0)
	move.l	a6,S_PREV(a0)
	move.l	a0,S_NEXT(a6)
	move.l	a0,S_PREV(a1)

.next
	move.l	d6,a2
	cmp.l	#_edge_tail,d6
	bne	.edge

.done
	move.l	a3,_span_p
	jsr	_R_CleanupSpan
	movem.l	(sp)+,d2-d7/a2-a6
	rts

.lead_old
	cmp.b	#1,S_SPANSTATE(a0)
	beq	.lead_start
	bra	.next				; not the start of a span (inverted)

.bmodel
	; A brush model's surface: as a world one, but it counts in
	; r_bmodelactive, and where it meets an active surface with the same key
	; (two brush models in one leaf) the order is decided by 1/z, in float -
	; that rare case goes to the C.  So first find the place without
	; changing anything: the C may still have to do it all.
	tst.b	S_SPANSTATE(a0)
	bne	.bm_inside			; not the start of a span: just count it
	move.l	S_NEXT(a4),a1
	cmp.w	S_KEY(a1),d2
	blt	.bm_newtop
	beq	.bm_c
.bm_search
	move.l	S_NEXT(a1),a1
	cmp.w	S_KEY(a1),d2
	bgt	.bm_search
	beq	.bm_c
	move.b	#1,S_SPANSTATE(a0)
	addq.l	#1,_r_bmodelactive
	bra	.insert
.bm_newtop
	move.b	#1,S_SPANSTATE(a0)
	addq.l	#1,_r_bmodelactive
	bra	.newtop
.bm_inside
	addq.b	#1,S_SPANSTATE(a0)
	bra	.next
.bm_c
	move.l	a3,_span_p
	move.l	a2,-(sp)
	jsr	_R_LeadingEdge			; (Retro68: a C function may change d2)
	addq.l	#4,sp
	move.l	_span_p,a3
	move.l	a3,d4
	sub.l	_r_spanbase,d4
	bra	.next

;------------------------------------------------------------------------------
; void R_StepActiveU (edge_t *pedge)
;
; Step every active edge one scan line on (u += u_step) and keep the list
; sorted: an edge that passes the one before it is pulled out and walked
; back to its place.  The list ends in edge_tail, then edge_aftertail.
;
;   a0 = pedge   d0, d1 = its u and the u of the one before, in turn: only an edge out
;   of order needs its prev, which is in the edge's second cache line
;------------------------------------------------------------------------------

	cnop	0,4
_R_StepActiveU
	move.l	4(sp),a0
	move.l	a2,-(sp)
	move.l	a3,-(sp)
	move.l	E_PREV(a0),a1
	move.l	E_U(a1),d1
.step
	move.l	E_U(a0),d0
	add.l	E_USTEP(a0),d0
	move.l	d0,E_U(a0)
	cmp.l	d1,d0
	bge.s	.ok
	bra.s	.pushback
.ok
	move.l	E_NEXT(a0),a0
	move.l	E_U(a0),d1
	add.l	E_USTEP(a0),d1
	move.l	d1,E_U(a0)
	cmp.l	d0,d1
	bge.s	.ok2
	bra.s	.pushback2
.ok2
	move.l	E_NEXT(a0),a0
	bra.s	.step

.pushback2
	exg	d0,d1
.pushback
	cmpa.l	#_edge_aftertail,a0
	beq.s	.out
	; pull it out (prev is a1) ...
	move.l	E_PREV(a0),a1
	move.l	E_NEXT(a0),a2			; pnext_edge
	move.l	a1,E_PREV(a2)
	move.l	a2,E_NEXT(a1)
	; ... find the first edge back from prev->prev whose u is not greater ...
	move.l	E_PREV(a1),a1
.back
	cmp.l	E_U(a1),d0
	bge.s	.found
	move.l	E_PREV(a1),a1
	bra.s	.back
.found
	; ... and put it back after that one (a1 = pwedge)
	move.l	E_NEXT(a1),a3
	move.l	a3,E_NEXT(a0)
	move.l	a1,E_PREV(a0)
	move.l	a0,E_PREV(a3)
	move.l	a0,E_NEXT(a1)
	move.l	a2,a0				; continue with pnext_edge, whose prev is the
	cmpa.l	#_edge_tail,a0			; same as this one's was (d1 is its u)
	bne.s	.step
.out
	move.l	(sp)+,a3
	move.l	(sp)+,a2
	rts

;------------------------------------------------------------------------------
; void R_InsertNewEdges (edge_t *edgestoadd, edge_t *edgelist)
;
; Merge the u-sorted new edges of this scan line into the active list:
; each goes before the first active edge whose u is not less than its own.
; The search resumes where the last insertion was.
;------------------------------------------------------------------------------

	cnop	0,4
_R_InsertNewEdges
	move.l	4(sp),a0			; edgestoadd
	move.l	8(sp),a1			; edgelist
	move.l	a2,-(sp)
.add
	move.l	E_NEXT(a0),-(sp)		; next_edge
	move.l	E_U(a0),d0
	bra.s	.search_in
.adv
	move.l	E_NEXT(a1),a1
.search_in
	cmp.l	E_U(a1),d0
	bgt.s	.adv
	; insert edgestoadd before edgelist
	move.l	a1,E_NEXT(a0)
	move.l	E_PREV(a1),a2
	move.l	a2,E_PREV(a0)
	move.l	a0,E_NEXT(a2)
	move.l	a0,E_PREV(a1)
	move.l	(sp)+,a0
	move.l	a0,d0
	bne.s	.add
	move.l	(sp)+,a2
	rts

;------------------------------------------------------------------------------
; void R_RemoveEdges (edge_t *pedge)
;
; Unlink the edges that end on this scan line (chained by nextremove).
;------------------------------------------------------------------------------

	cnop	0,4
_R_RemoveEdges
	move.l	4(sp),a0
.remove
	move.l	E_NEXT(a0),a1
	move.l	E_PREV(a0),d0
	move.l	d0,E_PREV(a1)
	move.l	d0,a1
	move.l	E_NEXT(a0),E_NEXT(a1)
	move.l	E_NEXTREMOVE(a0),d0
	move.l	d0,a0
	bne.s	.remove
	rts

	end
