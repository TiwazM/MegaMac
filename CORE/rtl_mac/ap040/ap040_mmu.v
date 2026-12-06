//--------------------------------------------------------------------------//
// AP040 - MC68040 compatible CPU                                           //
//                                                                          //
// ap040_mmu.v - MC68040 memory management unit (milestone E)               //
//                                                                          //
// Sits between the core memory port and the 16-bit bus adapter:            //
//  - ITT0/1 and DTT0/1 transparent translation matching                    //
//  - split instruction/data ATCs, 16 sets x 4 ways each                    //
//  - three-level table walk with indirect page descriptors, U/M history    //
//    bit updates and accumulated write protection                          //
//  - 4K (TC.P=0) and 8K (TC.P=1) page sizes                                //
//  - protection/translation faults reported with a one-cycle c_flt pulse;  //
//    the faulted request is consumed and the core builds the format $7     //
//    access error frame                                                    //
//  - PTEST performs a real table search and returns MMUSR contents;        //
//    PFLUSH implements the page/global variants over both ATCs             //
//                                                                          //
// The whole unit advances only when ce (clkena) is high. Table searches    //
// are plain read/write cycles (not bus locked): this fabric has a single   //
// CPU master. Invalid translations are not cached, so a descriptor fixed   //
// by a handler takes effect even without a PFLUSH.                         //
//--------------------------------------------------------------------------//

`include "ap040_defs.svh"

module ap040_mmu
#(
	// Plan M14 (AP68040-pipelined): a second, read-only translation port for
	// the pipelined instruction read path -- see "instruction-side
	// translation" below.  0 leaves the module exactly as lifted.
	parameter IFP = 0
)
(
	input             clk,
	input             nreset,
	input             ce,

	// control registers (from the core MOVEC set)
	input      [31:0] tc,          // bit15 E, bit14 P
	input      [31:0] urp,
	input      [31:0] srp,
	input      [31:0] itt0,
	input      [31:0] itt1,
	input      [31:0] dtt0,
	input      [31:0] dtt1,

	// core side
	input             c_req,
	input             c_write,
	input             c_instr,
	input       [1:0] c_size,
	input      [31:0] c_addr,
	input      [31:0] c_wdata,
	// MegaMac 2026-10-30 (move16line): a LINE transfer (16 bytes at c_addr, aligned, size
	// SZ_L - one page, translated as the longword is): the flag and a line store's
	// longwords 1..3 pass down, a line read's come back in c_rline
	input             c_line,
	input      [95:0] c_wline,
	output     [95:0] c_rline,
	input       [2:0] c_fc,
	// (audit 2026-09-27, finding 4) the read of a locked read-modify-write
	// (TAS, CAS, CAS2): write protection is checked on it as on a write
	// (M68040UM 3.2.2.3), so a protected operand faults on the READ.  The M
	// bit is still set only by the write.
	input             c_lock,
	// A posted store is still draining behind the cache (plan X3.3,
	// A2b-1).  A table search must not start until it has landed: the
	// descriptor it reads may be the very word that store is writing,
	// and the 68040 completes pending writes before a search.
	input             walk_hold,
	output            c_ack,
	output     [31:0] c_rdata,
	output reg        c_flt,       // one ce cycle; request is consumed

	// PTEST/PFLUSH sideband
	input             pt_req,
	input             pt_write,
	input      [31:0] pt_addr,
	input       [2:0] pt_fc,
	output reg        pt_done,
	output reg [31:0] pt_mmusr,

	input             pf_req,
	input       [1:0] pf_mode,     // 00 (An) nonglobal, 01 (An), 10 all nonglobal, 11 all
	input      [31:0] pf_addr,
	input       [2:0] pf_fc,
	output reg        pf_done,

	// bus adapter side
	output            m_req,
	output            m_write,
	output            m_instr,
	output      [1:0] m_size,
	output     [31:0] m_addr,
	output     [31:0] m_wdata,
	output            m_line,      // (move16line)
	output     [95:0] m_wline,
	input      [95:0] m_rline,
	output      [2:0] m_fc,
	input             m_ack,
	input      [31:0] m_rdata,

	// Dedicated physical longword port used only for table searches.  Keeping
	// descriptor traffic off m_* avoids serialising every descriptor through
	// the 16-bit CPU bus and prevents it from polluting either CPU cache.
	output            walker_req,
	output            walker_we,
	output     [31:0] walker_addr,
	output     [31:0] walker_wdat,
	input             walker_ack,
	input      [31:0] walker_data,
	input             walker_berr,

	output     [31:0] phys_addr,
	output            cache_inhibit,
	output            m_nocache,
	output            m_cb,          // (S2) the page is copyback (CM = 01)
	// (copyback) a table walk is in progress, from its first descriptor to
	// its last: the walker owns the master port then, and the cache must not
	// start a write-back on it (see the cache's walk_busy)
	output            walk_busy,
	// (copyback) M68040UM 3.2.5: a table search reads a descriptor through
	// the data cache (cachable, no allocate), and its read-modify-write
	// pushes the matching line first.  This walker reads and writes memory,
	// so before each descriptor transaction (walk_pend: its address is on
	// walker_addr, the request not yet out) the cache pushes any dirty way
	// of that set and holds the walker (walk_wait) until memory has it.
	output            walk_pend,
	input             walk_wait,
	// (store buffer stage 4, findings/storebuf/plan.md) the write forwarded
	// now could have been posted: a TTR hit that neither write-protects nor
	// inhibits, or an ATC hit that passed -- so writable, M already set, S
	// allowed -- and cacheable.  Latched at forwarding, with the physical
	// address; valid while the request is held (m_ack's clock included).
	output            m_postok,

	// instruction-side translation (IFP = 1): launched with the instruction
	// read path's lookup (ifp_en at an enabled edge, the LOGICAL fetch
	// address and its S bit); the clock after it ifp_ok says the fetch can be
	// answered without this module's request port -- translation off, an
	// ITT0/ITT1 hit, or an ATC hit the S bit may use -- and ifp_pa/ifp_ci are
	// its physical address and cache-inhibit.  Anything else (a miss that
	// needs a walk, a supervisor-only page for a user fetch) is ifp_ok = 0:
	// the fetch goes through c_* as before.
	input             ifp_en,
	input      [31:0] ifp_addr,
	input             ifp_s,
	output            ifp_ok,
	output     [31:0] ifp_pa,
	output            ifp_ci,

	// data-side translation (IFP = 1, plan M14 step 3): the same for the data
	// read path -- the DATA bank of the ATC, DTT0/DTT1, the read's function
	// code (only the data spaces 1 and 5 are served: MOVES may name others)
	input             dfp_en,
	input      [31:0] dfp_addr,
	input       [2:0] dfp_fc,
	output            dfp_ok,
	output     [31:0] dfp_pa,
	output            dfp_ci
);

wire tc_e = tc[15];
wire tc_p = tc[14];

//---------------------------------------------------------------------------
// helper functions
//---------------------------------------------------------------------------

function ttr_match;
	input [31:0] ttr;
	input [31:0] la;
	input        sup;
	begin
		ttr_match = ttr[15] &&
		            (&((la[31:24] ~^ ttr[31:24]) | ttr[23:16])) &&
		            (ttr[14] || (ttr[13] == sup));
	end
endfunction

function [31:0] pgtbl_addr;
	input [31:0] desc;
	begin
		pgtbl_addr = tc_p ? {desc[31:7], 7'd0} : {desc[31:8], 8'd0};
	end
endfunction

//---------------------------------------------------------------------------
// address translation cache: index {bank, set, way}, bank 0=data 1=instr
//---------------------------------------------------------------------------

// The entry payload (tag, PA, attributes) lives in ONE bram.vhd dpram:
// 32 rows of {bank, set}, 4 ways of 45 bits per row.  A flop array here
// costs ~5.7K registers plus the 4-way mux fabric (the single largest
// ALM sink in the design); the M10K row costs a one-clock lookup pipe
// on ENABLED translation only -- TC.E=0 and TTR hits stay combinational
// and pay nothing, which is the common Amiga configuration.
//
// MegaMac 2026-12-05 (atc-rows): the validity bits and the round-robin
// pointers live in the rows too (entry bit 45 = V, the row's top two bits =
// RR).  They were flop arrays read in the answer clock; at 512 entries
// (atc-64) that is 512 flops with sixteen 128:1 read muxes (four readers x
// four ways) and a 512-way write decode, all of it wanting to sit next to
// the hot lookups -- build M8-r3-R6 congested the island's region at 90 %
// and failed timing by 5.8 ns.  In the rows they cost nothing: the hit is
// "V and the tag matches" over the RAM's output register, a fill writes the
// composed row as before, and every PFLUSH variant (PFLUSHA included) and the
// PTEST pre-flush clear through the sweep, which writes the judged row back
// on port B (idle: the walker is stalled with the core).  The cold-start
// clear is the block RAM's zero initialisation (ap040_dpram's simulation
// init); entries survive a warm reset as before.
localparam EW   = 46;            // {v, tag[16:0], pa[19:0], attr[7:0]}
localparam ROWW = 4*EW + 2;      // four ways + the row's round-robin pointer
// MegaMac 2026-12-05 (M8 round 3, atc-64): SB set bits per bank - 6 = 64 sets x 4 ways x 2
// banks = 512 entries (the 68040's own ATCs are 16 sets: SB = 4, the value until today).
// StuffIt's unstuff made 250,000 table walks a second on the board, its working set aliasing
// in 16 sets; the tag keeps its 17 bits (redundant over the extra set bits, harmless), the
// row RAM grows to 2^(SB+1) rows, the read paths' copies (iatc/datc) to 2^SB rows.
localparam SB   = 6;
localparam NROW = 2 << SB;       // rows: {bank, set}

wire        a_super = c_fc[2];
wire [SB-1:0] a_set = tc_p ? c_addr[SB+12:13] : c_addr[SB+11:12];
wire [16:0] a_tag   = tc_p ? {a_super, c_addr[31:17], 1'b0}
                           : {a_super, c_addr[31:16]};
wire [SB:0] a_row   = {c_instr, a_set};

// port A: lookup reads, and the PFLUSH/PTEST sweep while the core is
// stalled behind pf_req/pt_req.  port B: the walker's fill row -- its
// address holds {f_bank, f_set} for the whole walk, so q_b carries the
// row to compose the read-modify-write fill from.
reg         sweep_on;
reg [SB+1:0] sweep_cnt;
wire        fill_we;             // assigned below the walker state decls
wire        pb_we;               // port B written (a fill or a sweep write-back)
wire [SB:0] sweep_row = sweep_cnt[SB:0];
wire [ROWW-1:0] row_q, frow_q;

// free-running one-clock lookup pipe: the request is level-held, so the
// piped row is judged fresh when it still describes the live request.
// Sweeps and fill writes poison the pipe for one clock.
reg  [SB:0] l_row;
reg  [16:0] l_tag;
reg         l_ld;
always @(posedge clk) begin
	l_row <= a_row;
	l_tag <= a_tag;
	l_ld  <= c_req && !sweep_on && !pb_we;
end
wire lk_fresh = l_ld && (l_row == a_row) && (l_tag == a_tag);

wire [EW-1:0] a_w0 = row_q[0*EW +: EW];
wire [EW-1:0] a_w1 = row_q[1*EW +: EW];
wire [EW-1:0] a_w2 = row_q[2*EW +: EW];
wire [EW-1:0] a_w3 = row_q[3*EW +: EW];

wire hit0 = lk_fresh && a_w0[45] && (a_w0[44:28] == l_tag);
wire hit1 = lk_fresh && a_w1[45] && (a_w1[44:28] == l_tag);
wire hit2 = lk_fresh && a_w2[45] && (a_w2[44:28] == l_tag);
wire hit3 = lk_fresh && a_w3[45] && (a_w3[44:28] == l_tag);
wire atc_hit = hit0 | hit1 | hit2 | hit3;

wire [EW-1:0] h_ent = hit0 ? a_w0 : hit1 ? a_w1 : hit2 ? a_w2 : a_w3;
wire [19:0] h_pa   = h_ent[27:8];
wire  [7:0] h_attr = h_ent[7:0];
wire        h_s    = h_attr[4];
wire  [1:0] h_cm   = h_attr[3:2];
wire        h_m    = h_attr[1];
wire        h_w    = h_attr[0];

//---------------------------------------------------------------------------
// transparent translation
//---------------------------------------------------------------------------

wire [31:0] ttra = c_instr ? itt0 : dtt0;
wire [31:0] ttrb = c_instr ? itt1 : dtt1;
wire ttr_hit_a = ttr_match(ttra, c_addr, a_super);
wire ttr_hit_b = ttr_match(ttrb, c_addr, a_super);
wire ttr_hit   = ttr_hit_a | ttr_hit_b;
wire ttr_w     = ttr_hit_a ? ttra[2]   : ttrb[2];
wire [1:0] ttr_cm = ttr_hit_a ? ttra[6:5] : ttrb[6:5];

// PTEST uses DFC to select supervisor/user and instruction/data space.
wire        pt_instr = (pt_fc[1:0] == 2'b10);
wire [31:0] pt_ttra  = pt_instr ? itt0 : dtt0;
wire [31:0] pt_ttrb  = pt_instr ? itt1 : dtt1;
wire        pt_ttr_a = ttr_match(pt_ttra, pt_addr, pt_fc[2]);
wire        pt_ttr_b = ttr_match(pt_ttrb, pt_addr, pt_fc[2]);
wire        pt_ttr_hit = pt_ttr_a | pt_ttr_b;
wire        pt_ttr_w = pt_ttr_a ? pt_ttra[2] : pt_ttrb[2];

//---------------------------------------------------------------------------
// translation decision
//---------------------------------------------------------------------------

wire c_wchk     = c_write || c_lock;        // accesses the W bit applies to
wire ttr_fault = ttr_hit && c_wchk && ttr_w;
wire atc_fault = tc_e && !ttr_hit && atc_hit &&
                 ((c_wchk && h_w) || (!a_super && h_s));
// write to a clean page runs a table search to set the M bit
wire atc_mmiss = atc_hit && c_write && !h_m && !h_w;

// lk_fresh gates atc_hit, so a walk is only started once the piped row
// has been judged against the live request
wire need_walk = tc_e && !ttr_hit && lk_fresh && (!atc_hit || atc_mmiss) &&
                 !atc_fault;

wire [31:0] pa_out =
	ttr_hit ? c_addr :
	(tc_e && atc_hit) ? (tc_p ? {h_pa[19:1], c_addr[12], c_addr[11:0]}
	                          : {h_pa, c_addr[11:0]})
	: c_addr;

//---------------------------------------------------------------------------
// walker state
//---------------------------------------------------------------------------

localparam W_IDLE = 4'd0;
localparam W_RA   = 4'd1;
localparam W_UA   = 4'd2;
localparam W_RB   = 4'd3;
localparam W_UB   = 4'd4;
localparam W_RC   = 4'd5;
localparam W_RI   = 4'd6;
localparam W_UC   = 4'd7;
localparam W_FILL = 4'd8;
localparam W_SWEEP = 4'd12;
localparam W_PTGO  = 4'd13;
localparam W_FLT  = 4'd9;
localparam W_DFLT = 4'd10;
localparam W_DROP = 4'd11;

reg  [3:0] wst;
reg        w_issued;
reg        w_pt;
reg [31:0] w_la;
reg        w_super, w_write, w_user;
reg        w_lock;      // the walk is for a locked RMW's read: W is checked, M is not set
reg [31:0] w_desc_addr;
reg [31:0] w_desc;
reg        w_wp;
reg [31:0] w_req_addr, w_req_wdat;
reg        w_req_wr;
reg        w_active;
reg        sw_pt;               // the running sweep is a PTEST pre-flush

wire  [6:0] w_pi  = w_la[24:18];
wire  [5:0] w_pgi = tc_p ? {1'b0, w_la[17:13]} : w_la[17:12];

wire walk_ack = w_active && w_issued && walker_ack && !walker_berr;
wire walk_err = w_active && w_issued && walker_berr;

// fill way selection: overwrite an existing mapping of the same page.
// q_b has been holding the fill row since the walk started (address_b is
// stable), so the compare and the read-modify-write composition are
// combinational over it.
wire [SB-1:0] f_set = tc_p ? w_la[SB+12:13] : w_la[SB+11:12];
wire [16:0] f_tag = tc_p ? {w_super, w_la[31:17], 1'b0}
                         : {w_super, w_la[31:16]};
reg         f_bank;
wire [SB:0] fill_row = {f_bank, f_set};
wire [EW-1:0] f_w0 = frow_q[0*EW +: EW];
wire [EW-1:0] f_w1 = frow_q[1*EW +: EW];
wire [EW-1:0] f_w2 = frow_q[2*EW +: EW];
wire [EW-1:0] f_w3 = frow_q[3*EW +: EW];
wire fhit0 = f_w0[45] && (f_w0[44:28] == f_tag);
wire fhit1 = f_w1[45] && (f_w1[44:28] == f_tag);
wire fhit2 = f_w2[45] && (f_w2[44:28] == f_tag);
wire fhit3 = f_w3[45] && (f_w3[44:28] == f_tag);
wire       f_way_hit = fhit0 | fhit1 | fhit2 | fhit3;
wire [1:0] f_rr  = frow_q[4*EW +: 2];   // the row's round-robin pointer
wire [1:0] f_way = fhit0 ? 2'd0 : fhit1 ? 2'd1 : fhit2 ? 2'd2 : fhit3 ? 2'd3
                 : f_rr;
// a fill into a fresh way advances the pointer; a fill over the page's own
// entry (f_way_hit) leaves it
wire [1:0] f_rr_new = f_way_hit ? f_rr : f_rr + 2'd1;

// the freshly walked entry and the composed fill row
wire [19:0] f_pa_new   = tc_p ? {w_desc[31:13], 1'b0} : w_desc[31:12];
wire  [7:0] f_attr_new = {w_desc[10], w_desc[9:8], w_desc[7], w_desc[6:5],
                          w_desc[4], (w_wp | w_desc[2])};
wire [EW-1:0] f_ent_new = {1'b1, f_tag, f_pa_new, f_attr_new};
wire [ROWW-1:0] fill_wrow = {
	f_rr_new,
	(f_way == 2'd3) ? f_ent_new : f_w3,
	(f_way == 2'd2) ? f_ent_new : f_w2,
	(f_way == 2'd1) ? f_ent_new : f_w1,
	(f_way == 2'd0) ? f_ent_new : f_w0 };
// the fill writes in the SAME cycle W_FILL commits the way choice:
// a registered strobe would land one cycle later, after the round
// robin pointer has already advanced under f_way's feet
assign fill_we = (wst == W_FILL) && !w_active && ce;

// The sweep's judgement of the row it addressed a clock ago (row sweep_cnt
// - 1, in row_q): the PFLUSH variants -- pf_mode[1] matches every entry
// (PFLUSHA/PFLUSHAN), pf_mode[0] ignores G (PFLUSHA/PFLUSH) -- and the PTEST
// pre-flush (sw_pt: the probed page in both banks) clear the matching ways'
// V bits, and the row goes back through port B when a bit changed.  The
// walker is idle in W_SWEEP, so port B is free; the core is stalled behind
// pf_req/pt_req, and a lookup launched in a write-back's clock is poisoned
// (lk_fresh, i_col, d_col) exactly as one in a fill's clock.
wire [16:0] sw_tag = sw_pt ? (tc_p ? {pt_fc[2], pt_addr[31:17], 1'b0}
                                   : {pt_fc[2], pt_addr[31:16]})
                           : (tc_p ? {pf_fc[2], pf_addr[31:17], 1'b0}
                                   : {pf_fc[2], pf_addr[31:16]});
wire [SB-1:0] sw_set = sw_pt ? (tc_p ? pt_addr[SB+12:13] : pt_addr[SB+11:12])
                             : (tc_p ? pf_addr[SB+12:13] : pf_addr[SB+11:12]);
wire [SB:0]   sw_row = sweep_cnt[SB:0] - 1'b1;
wire    [3:0] sw_clr;
genvar sw_w;
generate for (sw_w = 0; sw_w < 4; sw_w = sw_w + 1) begin : g_sw
	wire [EW-1:0] e = row_q[sw_w*EW +: EW];
	wire          m = (sw_row[SB-1:0] == sw_set) && (e[44:28] == sw_tag);
	assign sw_clr[sw_w] = e[45] &&
	                      (sw_pt ? m : ((pf_mode[1] || m) && (pf_mode[0] || !e[7])));
end endgenerate
wire [ROWW-1:0] sw_mask = {2'b00, sw_clr[3], {(EW-1){1'b0}}, sw_clr[2], {(EW-1){1'b0}},
                                  sw_clr[1], {(EW-1){1'b0}}, sw_clr[0], {(EW-1){1'b0}}};
wire [ROWW-1:0] sw_wrow = row_q & ~sw_mask;
wire            sw_we   = sweep_on && ce && (sweep_cnt != 0) && (|sw_clr);

// port B: the fill, or the sweep's write-back
assign pb_we = sweep_on ? sw_we : fill_we;
wire [SB:0]     pb_row  = sweep_on ? sw_row  : fill_row;
wire [ROWW-1:0] pb_wrow = sweep_on ? sw_wrow : fill_wrow;

ap040_dpram #(SB + 1, ROWW) atc_ram
(
	.clock     (clk),
	.address_a (sweep_on ? sweep_row : a_row),
	.data_a    ({ROWW{1'b0}}),
	.wren_a    (1'b0),
	.q_a       (row_q),
	.address_b (pb_row),
	.data_b    (pb_wrow),
	.wren_b    (pb_we),
	.q_b       (frow_q)
);


// PTESTW has ordinary table-search history side effects only when the
// probed write is permitted.  A failed probe still reports W/S in MMUSR.
wire w_hist_m = w_write &&
                  (!w_pt || (!(w_wp || w_desc[2]) &&
                             !(w_user && w_desc[7])));
wire w_denied = !w_pt && ((w_user && w_desc[7]) ||
                          ((w_write || w_lock) && (w_wp || w_desc[2])));

//---------------------------------------------------------------------------
// request forwarding
//---------------------------------------------------------------------------

// An enabled non-TTR translation may only forward once the lookup pipe
// is fresh: with a stale pipe need_walk/atc_fault are still low and the
// request would otherwise pass untranslated.
wire pass_ok = c_req && !c_flt && !need_walk && !ttr_fault && !atc_fault &&
               (!tc_e || ttr_hit || lk_fresh) &&
               (wst == W_IDLE) && !w_active && !pf_req && !pt_req;

// Once forwarded, a request stays forwarded -- to the same physical address --
// until its answer.  pass_ok and pa_out are re-evaluated every clock from TC,
// the TTRs and the ATC; a core whose clock enable does not stop during an
// external access (MinimigAGA_TC64 findings/unfreeze: TG68K ap040_free_core)
// can commit a MOVEC to TC or a TTR while its own fetch or read is in flight,
// and must not see that access withdrawn, moved, faulted or overtaken by a
// table walk.  With the core frozen for the access this latch never changes
// what m_* shows.  It lets go if the core drops its request.
reg        pass_hold;
reg [31:0] pass_pa;
reg        postok_q;
// MegaMac M8 round 5 (st-acc, 2026-12-06): the hold is keyed to the LOGICAL request it was taken
// for (pass_la / pass_w / pass_sz). The bus unit now presents the next store the clock after the
// cache took the last one, before that one's ack: a new request under a hold must get its own
// fresh lookup, not the previous request's translation (the hold's purpose, a MOVEC to TC or a
// TTR under a long-held request, is kept for an unchanged request).
reg [31:0] pass_la;
reg        pass_w;
reg  [1:0] pass_sz;
wire       pass_same = (c_addr == pass_la) && (c_write == pass_w) && (c_size == pass_sz);
wire       pass_held = pass_hold && pass_same;
wire       postok_now = c_write && !c_lock &&
                        (ttr_hit ? (!ttr_w && !ttr_cm[1]) : (tc_e && atc_hit && !h_cm[1]));
always @(posedge clk) begin
	if (!nreset) begin
		pass_hold <= 1'b0;
		postok_q  <= 1'b0;
		pass_la <= 32'd0; pass_w <= 1'b0; pass_sz <= 2'd0;
	end else if (ce) begin
		if (pass_held) begin
			if (m_ack || !c_req) pass_hold <= 1'b0;
		end else if (pass_ok && !m_ack) begin
			pass_hold <= 1'b1;
			pass_pa   <= pa_out;
			pass_la   <= c_addr; pass_w <= c_write; pass_sz <= c_size;
			postok_q  <= postok_now;
		end else pass_hold <= 1'b0;
	end
end
assign m_postok = pass_held && postok_q;

assign m_req   = pass_held ? c_req : pass_ok;
assign m_write = c_write;
assign m_instr = c_instr;
assign m_size  = c_size;
assign m_addr  = pass_held ? pass_pa : pa_out;
assign m_wdata = c_wdata;
assign m_line  = c_line;       // (move16line)
assign m_wline = c_wline;
assign c_rline = m_rline;
assign m_fc    = c_fc;

// w_issued inserts a request-low cycle before each descriptor transaction.
// Besides making the interface unambiguous for a level-handshake backend,
// this prevents a held ack from completing the following descriptor.
assign walker_req  = w_active && w_issued;
assign walk_pend   = w_active && !w_issued;
assign walker_we   = w_req_wr;
assign walker_addr = w_req_addr;
assign walker_wdat = w_req_wdat;

// A downstream ack can only be generated for a request which m_req already
// admitted.  Re-evaluating pass_ok on the response creates a needless
// mem_addr -> ATC lookup -> core-ack critical path (over 50 logic levels in
// TimeQuest) and cannot reject any legitimate stale response because the
// core holds the request stable until ack.
assign c_ack   = m_ack;
assign c_rdata = m_rdata;

assign phys_addr     = pa_out;
assign cache_inhibit = ttr_hit ? ttr_cm[1]
                     : (tc_e && atc_hit) ? h_cm[1] : 1'b0;
assign m_nocache     = cache_inhibit;
// (findings/copyback/plan.md S2) the page is copyback, CM = 01: from a
// matching TTR, or the ATC entry with translation on; like cache_inhibit it
// is combinational and valid while the request is held
assign walk_busy     = w_active;
assign m_cb          = ttr_hit ? (ttr_cm == 2'b01)
                     : (tc_e && atc_hit) ? (h_cm == 2'b01) : 1'b0;

//---------------------------------------------------------------------------
// walker FSM (single always block: owns atc arrays and w_* state)
//---------------------------------------------------------------------------

task wrd;
	input [31:0] a;
	begin
		w_req_addr <= a;
		w_req_wr   <= 0;
		w_active   <= 1;
		w_issued   <= 0;
	end
endtask

task wwr;
	input [31:0] a;
	input [31:0] d;
	begin
		w_req_addr <= a;
		w_req_wdat <= d;
		w_req_wr   <= 1;
		w_active   <= 1;
		w_issued   <= 0;
	end
endtask

always @(posedge clk) begin
	if (!nreset) begin
		wst <= W_IDLE;
		w_issued <= 0; w_pt <= 0;
		w_la <= 0; w_super <= 0; w_write <= 0; w_user <= 0; w_lock <= 0;
		w_desc_addr <= 0; w_desc <= 0; w_wp <= 0;
		w_req_addr <= 0; w_req_wdat <= 0; w_req_wr <= 0;
		w_active <= 0; f_bank <= 0;
		c_flt <= 0;
		pt_done <= 0; pt_mmusr <= 0;
		pf_done <= 0;
		sweep_on <= 0; sweep_cnt <= 0; sw_pt <= 0;
		// the ATC rows are not touched: entries survive a warm reset, and
		// the cold start finds the block RAM zeroed (V = 0 everywhere)
	end
	else if (ce) begin
		c_flt <= 0;
		pt_done <= 0;
		pf_done <= 0;
		if (w_active && !w_issued && !walk_wait) w_issued <= 1;

		if (walk_err) begin
			// A physical bus error while fetching or updating a descriptor is
			// reported as an unsuccessful table search.  Do not fill the ATC.
			// A probing PTEST reports it in the MMUSR B bit.
			w_active <= 0;
			if (w_pt) begin
				pt_mmusr <= 32'h0000_0800;
				pt_done <= 1;
				w_pt <= 0;
				wst <= W_IDLE;
			end
			else wst <= W_FLT;
		end
		else case (wst)
			W_IDLE: begin
				if (pf_req && !pf_done) begin
					// Every variant (PFLUSHA too, since atc-rows) sweeps
					// the rows (W_SWEEP): the core is stalled behind pf_req
					// the whole time and PFLUSH is rare, so the NROW + 2
					// clocks (~130) are free.
					sweep_on  <= 1;
					sweep_cnt <= 0;
					sw_pt     <= 0;
					wst       <= W_SWEEP;
				end
				else if (pt_req && !pt_done) begin
					// A PTEST first discards the matching entry in BOTH ATCs,
					// via the same sweep; the search itself starts from
					// W_SWEEP's completion.
					//
					// VERIFIED 2026-08-24 against an audit claiming Motorola
					// selects ONE ATC by DFC here.  It does not: PTEST calls
					// mmu_flush_atc(addr, super, true) (cpummu.cpp:1427) and
					// that walks both arrays --
					//   for (type=0; type<ATC_TYPE; type++)
					//     for (way=0; way<ATC_WAYS; way++) ...
					// (cpummu.cpp:1493).  DFC selects the array the probe
					// RESULT is installed in, which is pt_instr below, not
					// the array the pre-flush clears.
					sweep_on  <= 1;
					sweep_cnt <= 0;
					sw_pt     <= 1;
					wst       <= W_SWEEP;
				end
				else if (c_req && !c_flt && !pass_hold && (ttr_fault || atc_fault)) begin
					c_flt <= 1;
				end
				else if (c_req && !c_flt && need_walk && !walk_hold && !pass_hold) begin
					w_pt    <= 0;
					w_la    <= c_addr;
					w_super <= a_super;
					w_user  <= !a_super;
					w_write <= c_write;
					w_lock  <= c_lock && !c_write;
					w_wp    <= 0;
					f_bank  <= c_instr;
					wrd({(a_super ? srp[31:9] : urp[31:9]), 9'd0} +
					    {23'd0, c_addr[31:25], 2'b00});
					wst <= W_RA;
				end
			end

			// Tag sweep for every PFLUSH variant and the PTEST pre-flush.
			// Two-cycle pipeline over the NROW rows: the row addressed at
			// count N is judged at count N+1 from q_a (sw_clr, above the
			// RAM) and written back through port B in that same clock.
			W_SWEEP: begin
				if (sweep_cnt == NROW) begin
					sweep_on  <= 0;
					sweep_cnt <= 0;
					if (!sw_pt) begin
						pf_done <= 1;
						wst <= W_IDLE;
					end
					else wst <= W_PTGO;
				end
				else sweep_cnt <= sweep_cnt + 1'd1;
			end

			// PTEST proper, after its pre-flush sweep
			W_PTGO: begin
					w_pt    <= 1;
					w_la    <= pt_addr;
					w_super <= pt_fc[2];
					w_user  <= !pt_fc[2];
					w_write <= pt_write;
					w_lock  <= 1'b0;
					w_wp    <= 0;
					f_bank  <= pt_instr;
					if (pt_ttr_hit) begin
						// A TTR match reports T and R only -- the physical
						// address field stays clear -- and a write probe
						// against a write-protected TTR reports B.
						//
						// VERIFIED against the oracle 2026-08-24, because an
						// audit claimed Motorola returns T|R here and that
						// this is wrong.  cpummu.cpp:1429-1435 is explicit:
						//   if (ttr_match == TTR_NO_WRITE && write)
						//       regs.mmusr = MMU_MMUSR_B;
						//   else
						//       regs.mmusr = MMU_MMUSR_T | MMU_MMUSR_R;
						// with MMU_MMUSR_B = 1<<11 (include/cpummu.h:103),
						// T|R = 3, and mmu_match_ttr returning TTR_NO_WRITE
						// exactly on MMU_TTR_BIT_WRITE_PROTECT
						// (cpummu.cpp:573).  Manual-vs-reference goes to the
						// reference; t_mmu 38 pins it.
						pt_mmusr <= (pt_write && pt_ttr_w) ? 32'h0000_0800
						                                   : 32'h0000_0003;
						pt_done <= 1;
						w_pt <= 0;
						wst <= W_IDLE;
					end
					else begin
						// PTEST runs the table search even when translation
						// is disabled: TC.E gates ordinary accesses only,
						// the probe always walks URP/SRP (WinUAE has no
						// tc_e test in its PTEST path).
						wrd({(pt_fc[2] ? srp[31:9] : urp[31:9]), 9'd0} +
						    {23'd0, pt_addr[31:25], 2'b00});
						wst <= W_RA;
					end
			end

			W_RA: if (walk_ack) begin
				w_desc <= walker_data;
				w_desc_addr <= w_req_addr;
				w_active <= 0;
				if (!walker_data[1]) wst <= W_FLT;   // UDT invalid
				else begin
					w_wp <= w_wp | walker_data[2];
					if (!walker_data[3]) begin
						wwr(w_req_addr, walker_data | 32'h8);
						wst <= W_UA;
					end
					else begin
						wrd({walker_data[31:9], 9'd0} + {23'd0, w_pi, 2'b00});
						wst <= W_RB;
					end
				end
			end

			W_UA: if (walk_ack) begin
				w_active <= 0;
				wrd({w_desc[31:9], 9'd0} + {23'd0, w_pi, 2'b00});
				wst <= W_RB;
			end

			W_RB: if (walk_ack) begin
				w_desc <= walker_data;
				w_desc_addr <= w_req_addr;
				w_active <= 0;
				if (!walker_data[1]) wst <= W_FLT;
				else begin
					w_wp <= w_wp | walker_data[2];
					if (!walker_data[3]) begin
						wwr(w_req_addr, walker_data | 32'h8);
						wst <= W_UB;
					end
					else begin
						wrd(pgtbl_addr(walker_data) + {24'd0, w_pgi, 2'b00});
						wst <= W_RC;
					end
				end
			end

			W_UB: if (walk_ack) begin
				w_active <= 0;
				wrd(pgtbl_addr(w_desc) + {24'd0, w_pgi, 2'b00});
				wst <= W_RC;
			end

			W_RC: if (walk_ack) begin
				w_desc <= walker_data;
				w_desc_addr <= w_req_addr;
				w_active <= 0;
				case (walker_data[1:0])
					2'b00: wst <= W_FLT;
					2'b10: begin
						wrd(walker_data & 32'hFFFF_FFFC);
						wst <= W_RI;
					end
					default: wst <= W_UC;
				endcase
			end

			W_RI: if (walk_ack) begin
				w_desc <= walker_data;
				w_desc_addr <= w_req_addr;
				w_active <= 0;
				// an indirect descriptor must resolve to a resident page
				if (walker_data[1:0] == 2'b00 || walker_data[1:0] == 2'b10) wst <= W_FLT;
				else wst <= W_UC;
			end

			W_UC: begin
				// A valid page descriptor is used by the table search even when
				// its protection attributes deny the access.  The 68040 therefore
				// sets U before reporting the access error, but must not set M for
				// a denied write.  Defer c_flt until the descriptor writeback has
				// completed, then keep the walker quiescent until the core drops
				// the held request; otherwise it can immediately begin a second
				// walk before the access-error state has consumed the fault pulse.
				if (w_denied) begin
					if (!w_desc[3]) begin
						wwr(w_desc_addr, w_desc | 32'h8);
						w_desc <= w_desc | 32'h8;
					end
					wst <= W_DFLT;
				end
				else if (!w_desc[3] || (w_hist_m && !w_desc[4])) begin
					wwr(w_desc_addr, w_desc | 32'h8 |
					    (w_hist_m ? 32'h10 : 32'h0));
					w_desc <= w_desc | 32'h8 | (w_hist_m ? 32'h10 : 32'h0);
					wst <= W_FILL;
				end
				else wst <= W_FILL;
			end

			// Protection fault after the optional Used-bit writeback.
			W_DFLT: begin
				if (w_active) begin
					if (walk_ack) w_active <= 0;
				end
				else begin
					c_flt <= 1;
					wst <= W_DROP;
				end
			end

			// c_flt is sampled by the core one ce edge after it is registered.
			// Do not return to W_IDLE until that edge has made c_req fall.
			W_DROP: begin
				if (!c_req) wst <= W_IDLE;
			end

			W_FILL: begin
				if (w_active) begin
					if (walk_ack) w_active <= 0;
				end
				else if (w_pt) begin
					// fill_we writes fill_wrow at this same edge (V set,
					// the round-robin pointer advanced in the row)
					// PTEST reports the PAGE FRAME, not the translated
					// address of the probed LA.  In 8K mode that means
					// bit 12 is CLEAR: the frame is 8K-aligned, and the
					// LA's bit 12 belongs to the page offset.  This used
					// to substitute w_la[12] on the reasoning that the
					// "true PA" is what matters -- but WinUAE keeps the
					// two separate and so does the architecture:
					// mmu_translate returns the full PA while PTEST
					// returns `desc & mmu_pagemaski` (~0x1FFF at 8K), so
					// its MMUSR frame has bit 12 clear.  The differential
					// comparator had been masking this bit, which is the
					// only reason an "all seeds match" ever held here.
					pt_mmusr <= (tc_p ? {w_desc[31:13], 13'd0}
					                  : {w_desc[31:12], 12'd0}) |
					            {21'd0, w_desc[10], w_desc[9:8], w_desc[7],
					             w_desc[6:5], w_desc[4], 1'b0,
					             (w_wp | w_desc[2]), 1'b0, 1'b1};
					pt_done <= 1;
					w_pt <= 0;
					wst <= W_IDLE;
				end
				else begin
					// fill_we writes fill_wrow at this same edge
					wst <= W_IDLE;   // the held request now hits and forwards
				end
			end

			W_FLT: begin
				if (w_pt) begin
					pt_mmusr <= 32'd0;   // not resident
					pt_done <= 1;
					w_pt <= 0;
				end
				else c_flt <= 1;
				wst <= W_IDLE;
			end

			default: wst <= W_IDLE;
		endcase
	end
end

//---------------------------------------------------------------------------
// instruction-side translation (plan M14, IFP = 1)
//---------------------------------------------------------------------------
// A read-only copy of the ATC's INSTRUCTION bank rows (bank 1 of atc_ram),
// written by exactly the fill writes the ATC takes for those rows -- the
// walker's fill and the sweep's write-backs are the ATC's only writers --
// and read by its own port.  Validity is the entry's V bit in the row, so
// a PFLUSH or a fill's replacement is seen once its row is written; a write
// of the row in the launch edge poisons that lookup (the copy's read and
// write collide), exactly as the main lookup pipe does.  TTR matching and the
// translation-off case are the same functions the request port uses.
generate
if (IFP != 0) begin : g_ifp
	reg [ROWW-1:0] iatc [0:(1<<SB)-1];
	reg [ROWW-1:0] irow_q;
`ifndef SYNTHESIS
	// (atc-rows) the copy carries the V bits: zero at the start, as the block
	// RAM it becomes is at configuration (X here hung the first translated fetch)
	integer ii; initial for (ii = 0; ii < (1<<SB); ii = ii + 1) iatc[ii] = {ROWW{1'b0}};
`endif
	reg     [31:0] i_la;
	reg            i_sup, i_tce, i_tcp, i_ttr, i_tci, i_col;
	wire  [SB-1:0] ls_set = tc_p ? ifp_addr[SB+12:13] : ifp_addr[SB+11:12];
	wire           l_ta   = ttr_match(itt0, ifp_addr, ifp_s);
	wire           l_tb   = ttr_match(itt1, ifp_addr, ifp_s);
	always @(posedge clk) begin
		if (pb_we && pb_row[SB]) iatc[pb_row[SB-1:0]] <= pb_wrow;
		if (ce & ifp_en) begin
			irow_q <= iatc[ls_set];
			i_la   <= ifp_addr;
			i_sup  <= ifp_s;
			i_tce  <= tc_e;
			i_tcp  <= tc_p;
			i_ttr  <= l_ta | l_tb;
			i_tci  <= l_ta ? itt0[6] : itt1[6];
			i_col  <= pb_we && pb_row == {1'b1, ls_set};
		end
	end
	wire [16:0] i_tag = i_tcp ? {i_sup, i_la[31:17], 1'b0} : {i_sup, i_la[31:16]};
	wire [EW-1:0] iw0 = irow_q[0*EW +: EW];
	wire [EW-1:0] iw1 = irow_q[1*EW +: EW];
	wire [EW-1:0] iw2 = irow_q[2*EW +: EW];
	wire [EW-1:0] iw3 = irow_q[3*EW +: EW];
	wire ih0 = iw0[45] && (iw0[44:28] == i_tag);
	wire ih1 = iw1[45] && (iw1[44:28] == i_tag);
	wire ih2 = iw2[45] && (iw2[44:28] == i_tag);
	wire ih3 = iw3[45] && (iw3[44:28] == i_tag);
	wire ihit = !i_col && (ih0 | ih1 | ih2 | ih3);
	wire [EW-1:0] ient = ih0 ? iw0 : ih1 ? iw1 : ih2 ? iw2 : iw3;
	wire [19:0] ipa   = ient[27:8];
	wire        is_s  = ient[4];         // supervisor-only page
	wire        icm1  = ient[3];         // CM[1]: cache-inhibited
	assign ifp_ok = !i_tce || i_ttr || (ihit && !(!i_sup && is_s));
	assign ifp_pa = (!i_tce || i_ttr) ? i_la :
	                i_tcp ? {ipa[19:1], i_la[12], i_la[11:0]} : {ipa, i_la[11:0]};
	assign ifp_ci = i_ttr ? i_tci : (!i_tce) ? 1'b0 : icm1;
end else begin : g_noifp
	assign ifp_ok = 1'b0;
	assign ifp_pa = 32'd0;
	assign ifp_ci = 1'b0;
	wire unused_ifp = ifp_en | ifp_s | (|ifp_addr);
end
endgenerate

//---------------------------------------------------------------------------
// data-side translation (plan M14 step 3, IFP = 1)
//---------------------------------------------------------------------------
// The instruction side's copy, for the DATA bank rows (bank 0 of atc_ram).
// A read of a supervisor-only page by a user access is refused (it must
// fault through the request port), and so is anything that is not a data
// space.  Writes never use this port.
generate
if (IFP != 0) begin : g_dfp
	reg [ROWW-1:0] datc [0:(1<<SB)-1];
	reg [ROWW-1:0] drow_q;
`ifndef SYNTHESIS
	integer di; initial for (di = 0; di < (1<<SB); di = di + 1) datc[di] = {ROWW{1'b0}};
`endif
	reg     [31:0] d_la;
	reg            d_sup, d_tce, d_tcp, d_ttr, d_tci, d_col, d_dsp;
	wire  [SB-1:0] ld_set = tc_p ? dfp_addr[SB+12:13] : dfp_addr[SB+11:12];
	wire           ld_ta  = ttr_match(dtt0, dfp_addr, dfp_fc[2]);
	wire           ld_tb  = ttr_match(dtt1, dfp_addr, dfp_fc[2]);
	always @(posedge clk) begin
		if (pb_we && !pb_row[SB]) datc[pb_row[SB-1:0]] <= pb_wrow;
		if (ce & dfp_en) begin
			drow_q <= datc[ld_set];
			d_la   <= dfp_addr;
			d_sup  <= dfp_fc[2];
			d_dsp  <= (dfp_fc == 3'd1) || (dfp_fc == 3'd5);
			d_tce  <= tc_e;
			d_tcp  <= tc_p;
			d_ttr  <= ld_ta | ld_tb;
			d_tci  <= ld_ta ? dtt0[6] : dtt1[6];
			d_col  <= pb_we && pb_row == {1'b0, ld_set};
		end
	end
	wire [16:0] d_tag = d_tcp ? {d_sup, d_la[31:17], 1'b0} : {d_sup, d_la[31:16]};
	wire [EW-1:0] dw0 = drow_q[0*EW +: EW];
	wire [EW-1:0] dw1 = drow_q[1*EW +: EW];
	wire [EW-1:0] dw2 = drow_q[2*EW +: EW];
	wire [EW-1:0] dw3 = drow_q[3*EW +: EW];
	wire dh0 = dw0[45] && (dw0[44:28] == d_tag);
	wire dh1 = dw1[45] && (dw1[44:28] == d_tag);
	wire dh2 = dw2[45] && (dw2[44:28] == d_tag);
	wire dh3 = dw3[45] && (dw3[44:28] == d_tag);
	wire dhit = !d_col && (dh0 | dh1 | dh2 | dh3);
	wire [EW-1:0] dent = dh0 ? dw0 : dh1 ? dw1 : dh2 ? dw2 : dw3;
	wire [19:0] dpa  = dent[27:8];
	assign dfp_ok = d_dsp && (!d_tce || d_ttr || (dhit && !(!d_sup && dent[4])));
	assign dfp_pa = (!d_tce || d_ttr) ? d_la :
	                d_tcp ? {dpa[19:1], d_la[12], d_la[11:0]} : {dpa, d_la[11:0]};
	assign dfp_ci = d_ttr ? d_tci : (!d_tce) ? 1'b0 : dent[3];
end else begin : g_nodfp
	assign dfp_ok = 1'b0;
	assign dfp_pa = 32'd0;
	assign dfp_ci = 1'b0;
	wire unused_dfp = dfp_en | (|dfp_fc) | (|dfp_addr);
end
endgenerate

endmodule
