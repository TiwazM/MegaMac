//--------------------------------------------------------------------------//
// AP040_PIPE - MC68040-style pipelined core                                //
//                                                                          //
// ap040_inst_fetch.v - IF stage with a prefetch queue (Minimig plan M1)    //
//                                                                          //
// Fetches two 16-bit words per clock (one 32-bit read of L1 port A) into  //
// a six-word queue; ID takes 0, 1 or 2 words from its head per clock.     //
// Two words a clock is what lets an instruction with one extension word   //
// (MOVE.L (d16,An),Dn) pass ID in one clock, as on the 68040 (M68040UM     //
// 10.4, p. 10-9: <ea> calculate 1, execute 1) -- the M0.5 cycle checker   //
// measured 3 clocks with the one-word IF.                                  //
//                                                                          //
// A redirect (EX's flush, or ID's guessed-taken branch) empties the queue, //
// drops the fetch in flight, and fetches at the target in the same clock. //
//                                                                          //
// Fetch port (plan M5): f_req/f_addr/f_long held until f_gnt; the answer   //
// f_ack/f_data (the two words, or the one in f_data[31:16]) comes one or  //
// more clocks later.  One fetch outstanding; a new one may issue in the   //
// clock the previous answers.  A redirect while a fetch is outstanding    //
// marks its answer for dropping.  LONG_ANY = 1: always two words (the L1  //
// test substrate reads any word pair); 0: one word at a word address that //
// is not longword aligned (the bus).                                      //
//                                                                          //
// FETCH_AT_RESET = 0: idle after reset until the first redirect (the reset //
// vector fetch in EA-fetch supplies it).  PROG_WORDS bounds how many words //
// are fetched (the milestone benches' drain checks rely on it).           //
//                                                                          //
// Debug view (dbg_if_*): valid/pc of the queue head, i.e. the word ID sees. //
//--------------------------------------------------------------------------//

module ap040_inst_fetch
#(
	parameter [31:0] PC_RESET       = 32'h0000_0400,
	parameter         PROG_WORDS     = 10,
	parameter         L1_AW          = 12,
	parameter         FETCH_AT_RESET = 1,
	parameter         LONG_ANY       = 1,
	// findings/btb/plan.md: a 16-entry branch target buffer.  A sequential
	// fetch whose address IF learned (from ID's taken-branch redirects) is
	// followed by a fetch at the branch's target; the fetch's words after the
	// branch are dropped and the branch's last word is marked for ID, which
	// confirms or recovers.  0: no prediction, exactly as before.
	parameter         BTB            = 0,
	// MegaMac M8 (if-room, 2026-12-07): the fetch request judges the queue's room from the
	// registered count alone, not from the words ID takes THIS clock (consume_nf, which comes
	// through ID's stall from the data cache's verdict of the clock: r5h's ten worst paths ran
	// from the data ATC's RAM into f_fa/fpc/m_* through it). The words being taken count as
	// still there, so a fetch waits a clock when the queue is within two words of full; the
	// queue runs ahead by six words, so ID sees no bubble. The pop and the append (nq, ncnt)
	// keep this clock's consume. 0: as before.
	parameter         IF_ROOMQ       = 1,
	// MegaMac M9 bp (2026-12-12): the branch DIRECTION predictor. A table of 2-bit counters in
	// block RAM (two 2^BP_AW x 2 arrays, one per word slot of a longword) says for every
	// conditional Bcc whether it AGREES with the static guess (backward taken, forward not:
	// 0/1) or goes against it (2/3); a fresh table (all 0) is the static guess. It is read
	// with the fetch PC REGISTER (fpc, hashed with BP_GH bits of global history) in the
	// issue clock, so the answer is there the clock the words can arrive, and the counters
	// ride in the queue with their words (as the BTB's marks do) into ID, which guesses
	// a predicted-not-taken Bcc NOT taken (decode's bnt: no redirect; EA-fetch corrects it
	// when it is taken). A redirect's fetch has no lookup (its address never reaches the
	// table: redirect_pc is on the critical band) and its words carry the static guess.
	// The update comes from EA-fetch's resolution (bp_* below), registered twice.
	// 0: no table, every output 0, ID guesses as before.
	parameter         BP             = 0,
	parameter         BP_AW          = 13,   // log2 of the longword entries (8K = 32 KB of code before aliasing)
	parameter         BP_GH          = 0     // global history bits hashed into the index (0 = bimodal), at most 8
)
(
	input             clk,
	input             nreset,
	input             ce,

	input             redirect_valid,
	input      [31:0] redirect_pc,
	input             redirect_s,   // (with redirect_valid) the S bit the new stream runs under (M7)
	input             redirect_hold, // (with redirect_valid) take it, but fetch one clock later:
	                                 // a store into the code is still on its way to memory

	input             fetch_hold,   // no new fetch (a PTEST/PFLUSH owns the MMU, M7)
	input       [1:0] consume,      // words ID takes from the head this clock
	input       [3:0] dropped,      // (idgather) words ID took earlier and drops this clock (PROG_WORDS)
	input       [1:0] consume_nf,   // the same without ID's flush term: equal whenever
	                                // redirect_valid is low, which is the only time
	                                // after_c and qpc look at it (timing)

	output            f_req,
	output     [31:0] f_addr,
	output            f_long,       // two words (else one)
	input             f_gnt,        // the request is taken this clock
	output            f_s,          // the request's S bit: its FC is 6 or 2
	input             f_ack,        // the answer
	input      [31:0] f_data,       // {word at addr, word at addr+2}
	input             f_err,        // ... is an access error (M6): its words are poisoned
	input             f_atc,        // ... from the MMU

	output            q_v0,         // head word valid
	output            q_v1,         // second word valid
	output     [31:0] q_pc0,        // address of the head word
	output     [15:0] q_w0,
	output     [15:0] q_w1,
	output            q_e0,         // the head word is poisoned (its fetch faulted)
	output            q_e1,
	output reg [31:0] pf_addr,      // the faulted fetch: address, two words, ATC
	output reg        pf_long,
	output reg        pf_atc,
	// the code held here: every word queued or in flight lies in [q_lo, q_hi)
	output     [31:0] q_lo,
	output     [31:0] q_hi,
	// (BTB) with a prediction queued or in flight, the code lies in two
	// ranges: [q_lo, q_hi) before the jump and [q_lo2, q_hi2) after it
	output     [31:0] q_lo2,
	output     [31:0] q_hi2,
	output            q_m0,         // (BTB) the head word is a predicted branch's last word
	output            q_m1,
	output            q_s0,         // (BTB) the head word was the second word of its fetch
	output            q_s1,
	output     [31:1] m_tgt,        // (BTB) the prediction's target
	output     [31:1] m_fa,         // (BTB) ... and the fetch it was learned for
	// (BTB) the buffer's port, from ID: write (btb_val = 1) or invalidate
	// the entry for the fetch at btb_fa, the S bit being the stream's
	input             btb_wr,
	input             btb_val,
	input      [31:1] btb_fa,
	input             btb_slot,
	input      [31:1] btb_tgt,
	input             btb_clear,    // forget every entry
	// (BP) the head words' direction counters, their lookup flag and the history hashed in
	output      [1:0] q_bc0,
	output      [1:0] q_bc1,
	output            q_bv0,
	output            q_bv1,
	output      [7:0] q_bh0,
	output      [7:0] q_bh1,
	// (BP) a conditional Bcc resolved (EA-fetch): the table learns
	input             bp_wr,
	input             bp_taken,
	input      [31:0] bp_npc,        // the branch's next_pc: its last word is at npc - 2
	input             bp_fw,         // a forward branch (the static guess is not taken)
	input             bp_cv,         // the word's lookup was valid ...
	input       [1:0] bp_ctr,        // ... and gave this counter
	input       [7:0] bp_gh          // ... with this history
);

localparam QN = 6;

reg [15:0] q [0:QN-1];
reg  [2:0] qcnt;
reg [31:0] qpc;           // address of q[0]
reg [31:0] fpc;           // next fetch address
reg        infl;          // a fetch is outstanding
reg        fdrop;         // ... and its answer is to be dropped (a redirect came after it)
reg [31:0] f_fa;          // ... and its address
reg  [1:0] infl_n;        // how many words it carries
reg [31:0] issued;        // words handed to ID so far
reg        running;
reg        hold;          // no fetch this clock (after an SMC redirect)
reg        qerr [0:QN-1]; // poisoned words (M6: a fault is raised only if the word is used)
reg        pstop;         // a fetch faulted: no more fetches until a redirect
reg        qm [0:QN-1];   // (BTB) the predicted branch's last word
reg        qs [0:QN-1];   // (BTB) the second word of its fetch
reg  [1:0] qc [0:QN-1];   // (BP) the word's direction counter
reg        qv [0:QN-1];   // (BP) ... looked up
reg  [7:0] qh [0:QN-1];   // (BP) ... with this history

// (BTB) the buffer: direct mapped on fa[4:1], the full fetch address and
// the stream's S bit as the key, in flops
reg        bv   [0:15];
reg [31:1] bkey [0:15];
reg        bs   [0:15];
reg        bslot[0:15];
reg [31:1] btgt [0:15];
// (BTB) the predictions outstanding: from a fetch's issue until ID takes the marked
// word (or a redirect). TWO since MegaMac 2026-12-24 (bp2): m0 the older, m1 the newer.
// With one, a loop whose fetch ran a whole turn ahead of ID (the body fits the queue)
// had its backward bne predicted only every other turn: the next turn's fetch of the
// bne issued while ID had not yet taken this turn's marked word. ID takes the marked
// words in fetch order, so the older prediction is always the one ending; its target
// and fetch address are what ID sees (m_tgt, m_fa). The code ranges for the store-
// into-code check: [q_lo, m0_end), then a superset of the two streams behind it.
// Known cost (2026-12-24): a data-dependent conditional branch inside such a loop can
// now use its BTB entry too, and the BTB (taken last time) fights the direction table
// on the not-taken turns (ID's fix path: a redirect, the entry dropped); the alternating
// and period-32 windows pay half a clock a turn for it - a BTB hit qualified by the
// direction table at the fetch needs the table read a clock earlier (a later round).
reg        m0_v, m1_v;
reg [31:1] m0_tg, m1_tg;
reg [31:1] m0_f, m1_f;
reg [31:0] m0_end, m1_end; // the end of the code before each jump
reg        infl_p;        // the fetch in flight is predicted ...
reg        infl_slot;     // ... and keeps its words up to this one

// PROG_WORDS bounds the words handed to ID (as the milestone-4 IF counted
// the words it presented), not the words fetched
// PROG_WORDS >= 32'h7FFF_FFFF means NO bound (the compat wrapper, i.e. every
// real build): the count would otherwise run out after 2^31 words -- a few
// minutes of a running Amiga -- and IF would hand ID nothing ever again, a
// hard freeze with no fault and no halt.  It also kept a 32-bit counter and
// comparator on the path from IF's queue into ID, EA-calc and the fetch PC.
localparam PROG_BOUNDED = (PROG_WORDS < 32'h7FFF_FFFF);
assign q_v0  = (qcnt >= 3'd1) && (!PROG_BOUNDED || (issued < PROG_WORDS));
assign q_v1  = (qcnt >= 3'd2) && (!PROG_BOUNDED || (issued + 32'd1 < PROG_WORDS));
assign q_pc0 = qpc;
assign q_w0  = q[0];
assign q_w1  = q[1];
assign q_e0  = qerr[0];
assign q_e1  = qerr[1];

wire [31:0] fa        = redirect_valid ? redirect_pc : fpc;
// The fetch function code follows the stream, not WB's SR: a redirect that
// changes S (RTE, an exception, a MOVE to SR) brings the new S with it, and
// the fetch it starts may go out before WB commits the SR (the RTE to user
// in t_mmu.s "8K user-mode demand paging" fetched through the supervisor
// root otherwise).  Every SR write redirects, so fs is never stale.
reg         fs;
assign f_s = redirect_valid ? redirect_s : fs;
wire  [1:0] want      = (LONG_ANY != 0 || !fa[1]) ? 2'd2 : 2'd1;
wire        got       = infl && f_ack;                      // an answer this clock
wire        use_ans   = got && !fdrop && !redirect_valid;  // ... that goes into the queue
wire  [2:0] after_c   = redirect_valid ? 3'd0 : (qcnt - {1'b0, consume_nf});
wire  [2:0] room_c    = (IF_ROOMQ != 0) ? (redirect_valid ? 3'd0 : qcnt) : after_c;   // (if-room)
wire  [2:0] pend      = (!redirect_valid && infl && !fdrop) ? {1'b0, infl_n} : 3'd0;
assign q_lo  = qpc;
assign q_hi  = m0_v ? m0_end : fpc;
// (bp2) behind the first jump: one stream [m0_tg, fpc), or two - [m0_tg, m1_end) and
// [m1_tg, fpc) - given as one range from the lower target to the higher end (a superset:
// a store into the gap only costs an unneeded flush)
wire [31:0] m1_tg32 = {m1_tg, 1'b0};
wire [31:0] m0_tg32 = {m0_tg, 1'b0};
assign q_lo2 = !m0_v ? 32'd0 : (!m1_v ? m0_tg32 : ((m1_tg32 < m0_tg32) ? m1_tg32 : m0_tg32));
assign q_hi2 = !m0_v ? 32'd0 : (!m1_v ? fpc : ((fpc > m1_end) ? fpc : m1_end));
assign q_m0  = qm[0];
assign q_m1  = qm[1];
assign q_s0  = qs[0];
assign q_s1  = qs[1];
assign m_tgt = m0_tg;
assign m_fa  = m0_f;
assign q_bc0 = qc[0];
assign q_bc1 = qc[1];
assign q_bv0 = qv[0];
assign q_bv1 = qv[1];
assign q_bh0 = qh[0];
assign q_bh1 = qh[1];


// (BTB) the lookup, on the sequential fetch address only (a redirect's
// address does not reach the buffer: timing), one prediction at a time
wire [3:0] bix  = fpc[4:1];
wire       bhit = (BTB != 0) && !redirect_valid && !m1_v && bv[bix] &&          // (bp2: a second may be outstanding)
                  (bkey[bix] == fpc[31:1]) && (bs[bix] == fs) &&
                  (!bslot[bix] || (LONG_ANY != 0) || !fpc[1]);
// a request goes out when there is room for the answer and no other fetch
// is outstanding (or it answers now)
wire        want_req  = (running || redirect_valid) && !hold && !(redirect_valid && redirect_hold) &&
                        !(pstop && !redirect_valid) && !fetch_hold &&
                        (!infl || f_ack) && (room_c + pend + 3'd2 <= QN);   // (if-room)
assign f_req  = ce && want_req;
assign f_addr = fa;
assign f_long = (want == 2'd2);
wire        can_issue = f_req && f_gnt;

// (BP) the direction table: read every clock with the fetch PC register (the index is
// a flop output XOR flops: nothing of fa/redirect_pc reaches the RAM's address), so in
// the clock after a sequential issue the ports carry the counters of the fetch in
// flight; held (pdh*) while its answer takes longer; attached to its words when they
// arrive. The write is the registered resolution, two clocks behind EA-fetch.
wire  [7:0] gh_m;             // the history, masked to BP_GH bits
wire  [1:0] pd0, pd1;         // the in-flight fetch's counters (slot 0 / slot 1)
wire        pd_sv;            // ... looked up (the fetch was a sequential one)
wire  [7:0] gh_i;             // ... with this history
generate if (BP != 0) begin : g_bp
	reg  [7:0] gh;                // the last conditional branches, 1 = taken
	reg        iss_q;             // a fetch issued last clock
	reg        sv_q;              // ... a sequential one (fpc was its address)
	reg  [7:0] gh_iq;             // ... under this history
	reg  [1:0] pdh0, pdh1;        // the counters held past the clock after the issue
	wire [1:0] bp_q0, bp_q1;
	assign gh_m  = gh & ((9'd1 << BP_GH) - 9'd1);
	wire [BP_AW-1:0] ridx = fpc[BP_AW+1:2] ^ {{(BP_AW-8){1'b0}}, gh_m};
	// the update: registered inputs (stage 1), then the write (stage 2)
	reg        u_v, u_tk, u_fw, u_cv; reg [1:0] u_c; reg [7:0] u_h; reg [31:0] u_w;
	reg        w_v0, w_v1; reg [1:0] w_c; reg [BP_AW-1:0] w_ix;
	wire [BP_AW-1:0] u_ix = u_w[BP_AW+1:2] ^ {{(BP_AW-8){1'b0}}, u_h};
	// The counter a branch carries is the table's value at its FETCH; a write to the same
	// entry since (the previous turn of a short loop resolves after this turn's fetch) would
	// be lost, and the counter would then step twice on one outcome (the alternating window
	// oscillated 01 <-> 10, wrong every time). The last four writes are kept, the newest
	// matching one replaces the carried value.
	reg [BP_AW-1:0] rw_ix [0:3]; reg rw_sl [0:3]; reg [1:0] rw_c [0:3]; reg rw_v [0:3];
	reg  [1:0] rw_p;              // the oldest entry (written next)
	reg  [1:0] u_old; integer rj;
	always @* begin
		u_old = u_cv ? u_c : 2'b00;
		for (rj = 0; rj < 4; rj = rj + 1)          // oldest to newest: the newest wins
			if (rw_v[rw_p + rj[1:0]] && (rw_ix[rw_p + rj[1:0]] == u_ix) && (rw_sl[rw_p + rj[1:0]] == u_w[1]))
				u_old = rw_c[rw_p + rj[1:0]];
	end
	wire       u_agree = (u_tk == !u_fw);
	wire [1:0] u_new   = u_agree ? ((u_old == 2'b00) ? 2'b00 : u_old - 2'd1)
	                             : ((u_old == 2'b11) ? 2'b11 : u_old + 2'd1);
	ap040_dpram #(.AW(BP_AW), .DW(2)) t0 (
		.clock(clk), .address_a(ridx), .data_a(2'b00), .wren_a(1'b0), .q_a(bp_q0),
		.address_b(w_ix), .data_b(w_c), .wren_b(w_v0), .q_b());
	ap040_dpram #(.AW(BP_AW), .DW(2)) t1 (
		.clock(clk), .address_a(ridx), .data_a(2'b00), .wren_a(1'b0), .q_a(bp_q1),
		.address_b(w_ix), .data_b(w_c), .wren_b(w_v1), .q_b());
	assign pd0   = iss_q ? bp_q0 : pdh0;
	assign pd1   = iss_q ? bp_q1 : pdh1;
	assign pd_sv = sv_q;
	assign gh_i  = gh_iq;
	always @(posedge clk) begin
		if (!nreset) begin
			gh <= 8'd0; iss_q <= 1'b0; sv_q <= 1'b0; gh_iq <= 8'd0; pdh0 <= 2'b00; pdh1 <= 2'b00;
			u_v <= 1'b0; w_v0 <= 1'b0; w_v1 <= 1'b0; rw_p <= 2'd0;
			for (rj = 0; rj < 4; rj = rj + 1) rw_v[rj] <= 1'b0;
		end else if (ce) begin
			iss_q <= can_issue;
			if (can_issue) begin sv_q <= !redirect_valid; gh_iq <= gh_m; end
			if (iss_q) begin pdh0 <= bp_q0; pdh1 <= bp_q1; end
			// the update (a branch whose word had no lookup teaches nothing: it is
			// never looked up in that place)
			u_v <= bp_wr && bp_cv; u_tk <= bp_taken; u_fw <= bp_fw; u_cv <= bp_cv;
			u_c <= bp_ctr; u_h <= bp_gh; u_w <= bp_npc - 32'd2;
			w_v0 <= u_v && !u_w[1]; w_v1 <= u_v && u_w[1];
			w_c  <= u_new; w_ix <= u_ix;
			if (u_v) begin
				rw_ix[rw_p] <= u_ix; rw_sl[rw_p] <= u_w[1]; rw_c[rw_p] <= u_new; rw_v[rw_p] <= 1'b1;
				rw_p <= rw_p + 2'd1;
			end
			if (bp_wr) gh <= {gh[6:0], bp_taken};
		end
	end
end else begin : g_nobp
	assign gh_m = 8'd0; assign pd0 = 2'b00; assign pd1 = 2'b00; assign pd_sv = 1'b0; assign gh_i = 8'd0;
end endgenerate

integer k;
reg [15:0] nq [0:QN-1];
reg        ne [0:QN-1];
reg        nm [0:QN-1];
reg        ns [0:QN-1];
reg  [1:0] nc [0:QN-1];
reg        nv [0:QN-1];
reg  [7:0] nh [0:QN-1];
reg  [2:0] ncnt;

always @(posedge clk) begin
	if (!nreset) begin
		qcnt    <= 3'd0;
		qpc     <= PC_RESET;
		fpc     <= PC_RESET;
		infl    <= 1'b0;
		fdrop   <= 1'b0;
		infl_n  <= 2'd0;
		issued  <= 32'd0;
		running <= (FETCH_AT_RESET != 0);
		hold    <= 1'b0;
		pstop   <= 1'b0;
		fs      <= 1'b1;
		pf_addr <= 32'd0; pf_long <= 1'b0; pf_atc <= 1'b0;
		m0_v    <= 1'b0; m0_tg <= 31'd0; m0_f <= 31'd0; m0_end <= 32'd0;
		m1_v    <= 1'b0; m1_tg <= 31'd0; m1_f <= 31'd0; m1_end <= 32'd0;
		infl_p  <= 1'b0; infl_slot <= 1'b0;
		for (k = 0; k < QN; k = k + 1) begin
			q[k] <= 16'h4E71; qerr[k] <= 1'b0; qm[k] <= 1'b0; qs[k] <= 1'b0;
			qc[k] <= 2'b00; qv[k] <= 1'b0; qh[k] <= 8'd0;
		end
	end else if (ce) begin
		// pop what ID took, append what arrives (not after a redirect)
		for (k = 0; k < QN; k = k + 1) begin
			nq[k] = (k + consume < QN) ? q[k + consume] : 16'h4E71;
			ne[k] = (k + consume < QN) ? qerr[k + consume] : 1'b0;
			nm[k] = (k + consume < QN) ? qm[k + consume] : 1'b0;
			ns[k] = (k + consume < QN) ? qs[k + consume] : 1'b0;
			nc[k] = (k + consume < QN) ? qc[k + consume] : 2'b00;
			nv[k] = (k + consume < QN) ? qv[k + consume] : 1'b0;
			nh[k] = (k + consume < QN) ? qh[k + consume] : 8'd0;
		end
		// (idgather, 2026-12-25) a redirect empties the queue by its COUNT alone (after_c is 0 then):
		// the words, marks and counters left behind are never read with the count at 0 (ID's avail,
		// mk_in and consume_nf are 0, the first words to arrive are written at 0), so the redirect
		// need not reach every entry's D input - 83 of the band's paths ended there
		ncnt = after_c;
		if (use_ans) begin
			// (a poisoned word reads as NOP: ID sizes the instruction from
			// defined words, and the MMU's data on a fault is not defined)
			// (BTB) a predicted fetch keeps its words up to the branch's last
			// word, and marks it
			nq[ncnt] = f_err ? 16'h4E71 : f_data[31:16]; ne[ncnt] = f_err;
			nm[ncnt] = infl_p && !infl_slot; ns[ncnt] = 1'b0;
			// (BP) the words' counters: the first word is slot f_fa[1] of its longword, the
			// second slot 1 (a two-word fetch at an odd word address - LONG_ANY - spans two
			// longwords: its second word was not looked up)
			nc[ncnt] = f_fa[1] ? pd1 : pd0; nv[ncnt] = pd_sv; nh[ncnt] = gh_i;
			if ((infl_n == 2'd2) && !(infl_p && !infl_slot)) begin
				nq[ncnt + 1] = f_err ? 16'h4E71 : f_data[15:0]; ne[ncnt + 1] = f_err;
				nm[ncnt + 1] = infl_p; ns[ncnt + 1] = 1'b1;
				nc[ncnt + 1] = pd1; nv[ncnt + 1] = pd_sv && !f_fa[1]; nh[ncnt + 1] = gh_i;
			end
			ncnt = ncnt + ((infl_p && !infl_slot) ? 3'd1 : {1'b0, infl_n});
		end
		for (k = 0; k < QN; k = k + 1) begin
			q[k] <= nq[k]; qerr[k] <= ne[k]; qm[k] <= nm[k]; qs[k] <= ns[k];
			qc[k] <= nc[k]; qv[k] <= nv[k]; qh[k] <= nh[k];
		end
		// a faulted fetch: remember it, fetch no further until a redirect
		if (use_ans && f_err) begin
			pstop <= 1'b1; pf_addr <= f_fa; pf_long <= (infl_n == 2'd2); pf_atc <= f_atc;
		end
		if (redirect_valid) pstop <= 1'b0;
		if (redirect_valid) fs <= redirect_s;
		qcnt <= ncnt;
		if (redirect_valid) begin
			qpc     <= redirect_pc;
			running <= 1'b1;
		end else if ((BTB != 0) && qm[0] && (consume_nf != 2'd0)) begin
			// (BTB) ID took the predicted branch's last word: the next word
			// is the target's
			qpc <= {m0_tg, 1'b0} + ((consume_nf == 2'd2) ? 32'd2 : 32'd0);
		end else if ((BTB != 0) && qm[1] && (consume_nf == 2'd2)) begin
			qpc <= {m0_tg, 1'b0};
		end else begin
			qpc <= qpc + {29'd0, consume_nf, 1'b0};
		end
		// (BTB, bp2) the older prediction ends when ID takes its marked word (the newer moves
		// up), both end at a redirect; a new one starts with a predicted fetch, behind the
		// older one if that is still outstanding
		if (redirect_valid) begin
			m0_v <= 1'b0; m1_v <= 1'b0;
		end else begin
			if ((qm[0] && (consume_nf != 2'd0)) || (qm[1] && (consume_nf == 2'd2))) begin
				m0_v <= m1_v; m0_tg <= m1_tg; m0_f <= m1_f; m0_end <= m1_end;
				m1_v <= 1'b0;
				if (can_issue && bhit) begin
					if (m1_v) begin
						m1_v <= 1'b1; m1_tg <= btgt[bix]; m1_f <= fpc[31:1]; m1_end <= fpc + (bslot[bix] ? 32'd4 : 32'd2);
					end else begin
						m0_v <= 1'b1; m0_tg <= btgt[bix]; m0_f <= fpc[31:1]; m0_end <= fpc + (bslot[bix] ? 32'd4 : 32'd2);
					end
				end
			end else if (can_issue && bhit) begin
				if (m0_v) begin
					m1_v <= 1'b1; m1_tg <= btgt[bix]; m1_f <= fpc[31:1]; m1_end <= fpc + (bslot[bix] ? 32'd4 : 32'd2);
				end else begin
					m0_v <= 1'b1; m0_tg <= btgt[bix]; m0_f <= fpc[31:1]; m0_end <= fpc + (bslot[bix] ? 32'd4 : 32'd2);
				end
			end
		end
		hold   <= redirect_valid && redirect_hold;
		if (can_issue) begin
			infl <= 1'b1; infl_n <= want; fdrop <= 1'b0; f_fa <= fa;
			infl_p <= bhit; infl_slot <= bslot[bix];
		end else if (got) begin
			infl <= 1'b0; fdrop <= 1'b0;
		end
		// a redirect while a fetch is outstanding (and not answering now): drop its answer
		if (redirect_valid && infl && !f_ack && !can_issue) fdrop <= 1'b1;
		issued <= issued + {30'd0, consume} - {28'd0, dropped};
		if (can_issue) begin
			// (BTB) a predicted fetch is followed by the target's
			fpc    <= bhit ? {btgt[bix], 1'b0} : (fa + {29'd0, want, 1'b0});
		end else if (redirect_valid) begin
			fpc    <= redirect_pc;
		end
	end
end

// (BTB) the buffer's writes: ID's learning and repairs, and clears
integer bk;
always @(posedge clk) begin
	if (!nreset || (BTB == 0)) begin
		for (bk = 0; bk < 16; bk = bk + 1) bv[bk] <= 1'b0;
	end else if (ce) begin
		if (btb_clear) begin
			for (bk = 0; bk < 16; bk = bk + 1) bv[bk] <= 1'b0;
		end else if (btb_wr) begin
			bv[btb_fa[4:1]]    <= btb_val;
			bkey[btb_fa[4:1]]  <= btb_fa;
			bs[btb_fa[4:1]]    <= fs;
			bslot[btb_fa[4:1]] <= btb_slot;
			btgt[btb_fa[4:1]]  <= btb_tgt;
		end
	end
end

endmodule
