//--------------------------------------------------------------------------//
// AP040 - MC68040 compatible CPU                                           //
//                                                                          //
// ap040_cache.v - internal instruction and data caches (milestone G)       //
//                                                                          //
// 4KB per side: 64 sets x 4 ways x 16 byte lines, physically tagged        //
// (sits between the MMU and the 16-bit bus adapter). Write-through, no    //
// MegaMac 2026-12-11 (l1-size): L1_KB = 8 / 16 give 128 / 256 sets a side //
// (the index stays inside the 4 KB page offset; the tags stay [31:10]), and //
// the per-row state - valid, round-robin, dirty - lives in block RAM for   //
// every size (see "storage"), with one flop a set for the dirty summary.   //
// write-allocate: every store goes to memory, so no dirty state ever      //
// exists and CPUSH degenerates to CINV -- unless COPYBACK is set: then a  //
// store hit on a copyback page stays in the line (dirty) until the line  //
// is pushed (findings/copyback/plan.md, see C_PUSH).  A store that fits one aligned //
// longword and hits a resident data line updates that line in place, as  //
// the 68040 does in write-through mode (plan X3.2); a store that cannot   //
// be merged (misaligned, line-crossing, cache-inhibited, or with the data //
// cache disabled) clears the row it touches instead.  Cacheable reads     //
// must fit inside one aligned longword; misaligned and line-crossing      //
// accesses, walker cycles and cache-inhibited pages bypass the cache.     //
//                                                                          //
// The instruction cache is not snooped by CPU writes (as on the real       //
// 68040): self-modifying code must execute CINV, which invalidates the     //
// whole selected cache (over-invalidation is architecturally safe).        //
// MegaMac (icoh, ICOH = 1): it IS snooped - by stores and DMA - and CINV    //
// drops nothing; see the parameter.                                        //
//                                                                          //
// Storage: line data in one synchronous RAM (2 banks x 1024 longwords),    //
// tags in one wide synchronous RAM row per {bank, set} (4 ways of 22       //
// bits), valid bits in flip-flops for single-cycle invalidation (MegaMac   //
// l1-size: in block RAM since 2026-12-11, see "storage" below).            //
//--------------------------------------------------------------------------//

`include "ap040_defs.svh"

module ap040_cache
#(
	// A store to a cacheable page is acknowledged to the core one cycle
	// after acceptance and drains to memory from a latched copy (plan
	// X3.3, A2b-1).  0 keeps every store synchronous, which is the A/B
	// reference: with it the logs must be bit-identical to the tree
	// before the buffer.
	parameter POST_STORES = 1,
	// A miss whose line the wrapper can serve over the line-fill
	// channel (fill_ok) takes the whole line as one payload instead of
	// four longword transactions through the adapter (plan X3.4, A1).
	// 0 keeps every fill on the adapter path: the A/B reference.
	parameter FILL_CHANNEL = 1,
	// Plan M14 (AP68040-pipelined): a second, pipelined READ port into the
	// instruction bank -- see "instruction read path" below.  0 leaves the
	// module exactly as lifted.
	parameter IFP = 0,
	// findings/copyback/plan.md S2: a store that hits a line of a copyback
	// page (c_cb) updates the line and marks it dirty instead of writing
	// memory; a dirty line is written back ("pushed") before it is evicted,
	// before any access that bypasses the cache touches its set, and by
	// every CINV/CPUSH of the data cache.  Needs POST_STORES = 1.  0: the
	// cache is write-through, exactly as before.
	parameter COPYBACK = 0,
	// MegaMac M8 round 5 (st-acc, 2026-12-06): 1 = the requester moves on to its next store in
	// the clock after c_acc (the bus unit's issue pointer), so a store that merges into a
	// copyback line lets the NEXT store be accepted in its own C_PASS clock: a store a clock.
	// 0 = a requester that holds a store level-wise until the ack (it must never see the
	// PASS-accept: the same store would be taken twice); c_acc is still driven.
	parameter ST_ACC = 0,
	// MegaMac M8 round 5 (walloc, 2026-12-06; with COPYBACK and the fill channel): WRITE-ALLOCATE.
	// A posted store that misses a line of a copyback page fetches the line over the fill
	// channel (as a read miss does), merges its bytes into the line as it arrives and marks the
	// way dirty - the 68040's copyback rule - instead of draining to the island, which cost ~5
	// clocks a store and left every push of a never-read line a miss (pipe4 window 14: four
	// pushes a turn, 19 clocks; a stack line that forwarding serves to the pops was never
	// filled by a read either, so with fwd-byte every push missed). A dirty victim is pushed
	// first (C_PUSH, P_WAL). The drain stays for: write-through pages, line stores, a snooped
	// window, a dirty victim while a table walk owns the master, a fill the snoop spoiled
	// (C_TAGW does not validate: the store drains then), a fill error. 0: every miss drains.
	// 2 (2026-12-07, SECOND TOUCH): only a store that misses a line a drained store missed recently
	// allocates (wm_*: the last four such lines). On the board, 1 cost Speedometer's Sieve a third
	// (2.25 -> 1.45): its marking loop stores one byte per line at large strides over 8 KB, and every
	// such store fetched a line and evicted a dirty one where the drain took ~5 clocks. The second
	// push into a frame line allocates (the frames stay cached as with 1); a stride that touches a
	// line once drains as it always did.
	parameter WALLOC = 0,
	// MegaMac 2026-12-11 (l1-size): the size of EACH side (instruction and data) in KB: 4 (64
	// sets, as lifted), 8 (128 sets) or 16 (256 sets = 4 KB a way, the largest index that stays
	// inside the 4 KB page offset, so the caches stay virtually indexed without aliasing).
	// Everything keyed on the set index follows SB below; the tags stay address bits [31:10]
	// (a 16 KB cache carries bits 11:10 in the index and the tag both), so the fast paths'
	// ptag ports and the push address are unchanged.
	parameter L1_KB = 4,
	// MegaMac 2026-12-27 (icoh): a COHERENT instruction bank. Every write to memory - a store the
	// cache takes, a DMA snoop - checks the instruction row of its set through the tag RAM's port B
	// (the I-checker, ic_*) and clears the row on a match; an instruction miss over a set with dirty
	// data ways looks the line up in the data bank first and pushes it (C_WLOOK in I mode); and the
	// cache maintenance instructions no longer drop anything: CINV/CPUSH of the instruction cache
	// is done once the checker is idle, CINV/CPUSH of the data cache pushes the dirty rows and
	// keeps them valid. Mac OS's 68040 _HLock flushes both caches (cpusha bc) ~5000 times a second
	// at idle; the refill of the working set after each was 60-70 % of the idle clocks (history
	// 2026-12-27). 0 = the lifted behaviour, clock for clock.
	parameter ICOH = 0
)
(
	input             clk,
	input             nreset,
	input             ce,

	input             ie,          // CACR instruction cache enable
	input             de,          // CACR data cache enable

	input             cinv_req,
	input             cinv_ic,
	input             cinv_dc,
	output reg        cinv_done,
	// MegaMac 2026-11-14 (blit-sweep): drop every data-bank line of the VRAM window
	// ($F9000000-$F91FFFFF; write-through there, so never dirty) - the blitter wrote
	// behind them. vinv_req is a level; vinv_done pulses for one clock when the sweep
	// (two clocks a row, 64 rows) is over. Every other access waits for it.
	input             vinv_req,
	output reg        vinv_done,

	// slave side (from the MMU)
	input             c_req,
	input             c_write,
	input             c_instr,
	input       [1:0] c_size,
	input      [31:0] c_addr,
	input      [31:0] c_wdata,
	// MegaMac 2026-10-30 (move16line): a LINE transfer (16 bytes at c_addr, aligned, c_size
	// SZ_L) - MOVE16's source and destination lines.  A line READ (c_line, !c_write): a hit
	// is read out of the hit way over four clocks (C_LRD), a miss is answered straight from
	// the fill channel's payload (or four adapter beats) WITHOUT allocating - a copy's
	// source is streamed once and would only evict useful lines; c_rline carries longwords
	// 1..3 with the ack (c_rdata = longword 0).  A line STORE (c_line, c_write: c_wdata =
	// longword 0, c_wline = 1..3) takes the update path: a hit updates the line in place
	// over four clocks (C_MERGEL; dirty under copyback, so memory is not written), a
	// write-through hit or any miss goes to the master as ONE line transfer (m_line,
	// m_wline) - no allocation, as for a longword store.  A line read on a bypassed page
	// takes the four-beat adapter loop without allocating.
	input             c_line,
	input      [95:0] c_wline,
	output     [95:0] c_rline,
	input       [2:0] c_fc,
	input             c_nocache,
	input             c_cb,        // (COPYBACK) a copyback page in the copyback window
	// (COPYBACK) the MMU's table walk is in progress.  The walker and this
	// cache share the master port (rtl/soc/TG68K.vhd's mux: wk_go takes it
	// over and takes the next acknowledge as its descriptor).  A write-back
	// starts only with no walk in progress; a pending write-back holds new
	// walks off (post_busy, the MMU's walk_hold).  Found on the board:
	// copyback hung AmigaOS at program load and exit (CacheClearU),
	// 2026-10-01.  A CINV/CPUSH sweep and a walk never overlap at all: the
	// sweep starts with no walk running, and sweep_busy holds walks off
	// while it runs (the instruction fetch past a CPUSH can miss the ATC).
	input             walk_busy,
	// (COPYBACK) the walker's next descriptor transaction is waiting
	// (wk_pend, physical address wk_addr) and may not go out while its set
	// holds a dirty way (wk_wait): M68040UM 3.2.5, a table search sees the
	// data cache's copy and its read-modify-write pushes the line first.
	// From C_IDLE (before a pending CINV/CPUSH, whose sweep waits for the
	// walk) the cache looks the line up (C_WLOOK) and pushes it if it is
	// dirty here -- only that line -- then lets the walker go.
	// The walker has no transaction on the master port while it waits.
	input             wk_pend,
	input      [31:0] wk_addr,
	output            wk_wait,
	output            sweep_busy,   // (COPYBACK) a CINV/CPUSH sweep: no walk may start
	output            c_ack,
	output            c_acc,       // (st-acc) the store on the port is taken this clock
	input             c_stream,    // (st-acc) the store on the port moves on at c_acc (never a level-held one)
	output     [31:0] c_rdata,

	// master side (to the bus adapter)
	output            m_req,
	output            m_write,
	output            m_instr,
	output      [1:0] m_size,
	output     [31:0] m_addr,
	output     [31:0] m_wdata,
	output            m_line,      // (move16line) a line store: m_wdata = longword 0, m_wline = 1..3
	output     [95:0] m_wline,
	output      [2:0] m_fc,
	input             m_ack,
	input      [31:0] m_rdata,
	// A physical bus error on the transfer this cache issued.  The core
	// samples the same signal and builds its format-$7 frame; the cache
	// must abandon the transfer rather than re-issue it forever.
	input             m_err,

	// instruction read path (IFP = 1): ifp_en at an enabled edge launches a
	// lookup of the set and longword ifp_addr[9:2] names -- inside the page
	// offset, so the LOGICAL address will do (virtually indexed, physically
	// tagged, as the 68040's caches are); the clock after it ifp_thit says
	// whether the instruction bank holds the line whose physical tag is
	// ifp_ptag, and ifp_rdata is that longword.  The requester supplies the
	// tag (its translation) and qualifies the answer (CACR.IE, cacheability).
	input             ifp_en,
	input      [31:0] ifp_addr,
	input      [21:0] ifp_ptag,    // (answer clock) the PHYSICAL tag, [31:10]
	output            ifp_thit,
	output     [31:0] ifp_rdata,

	// data read path (IFP = 1, plan M14 step 3): the same for the DATA
	// bank.  dfp_en launches a lookup of dfp_addr[9:2] (logical: inside the
	// page offset); the clock after it dfp_thit says the data bank holds the
	// line with physical tag dfp_ptag and no write touched that set in the
	// launch edge or touches it now (a fill, a store's merge or invalidate,
	// a snoop), and dfp_rdata is the operand, extracted by dfp_size and the
	// address's low bits as a completed read is.
	input             dfp_en,
	input      [31:0] dfp_addr,
	input       [1:0] dfp_size,
	input      [21:0] dfp_ptag,
	output            dfp_thit,
	output     [31:0] dfp_rdata,

	// Posted store (A2b-1).  post_busy: a store already acknowledged to
	// the core is still draining to memory; the core's serializing
	// instructions (MOVEC to the MMU, PTEST, PFLUSH) wait for it, and
	// every other access waits by construction because the cache is not
	// idle.  post_err: that drain took a bus error after the core moved
	// on.  The restart model cannot report it -- there is no instruction
	// to restart -- so the core halts; on the configured RAM the buffer
	// posts to, the only bus error is the dead-fabric watchdog anyway.
	output            post_busy,
	output reg        post_err,

	// Line-fill channel (A1).  When fill_ok says the line's physical
	// address is served by a controller with a fill port, a miss raises
	// fill_req with the line address and takes the whole line as one
	// 128-bit payload -- longword at line offset 0 in [127:96], offset
	// 12 in [31:0] -- under fill_ack, a LEVEL held until fill_req drops
	// (the walker bridge's discipline: one toggle each way, payload
	// stable until observed).  fill_err, held the same way, abandons the
	// fill as m_err abandons an adapter fill.  fill_ok = 0 (the wrapper's
	// value until A1-2 wires the channel) keeps every fill on the adapter
	// path, bit for bit as before.
	input             fill_ok,
	output reg        fill_req,
	output     [31:4] fill_addr,
	input     [127:0] fill_data,
	input             fill_ack,
	input             fill_err,

	// Snoop: an external master (chipset DMA, or the MMU table walker)
	// wrote memory behind the CPU's back.  s_stb is a single CLOCK
	// pulse in THIS clock domain, ce-independent, with s_addr held
	// alongside it; the matching data-cache set is invalidated on that
	// clock.  (A ce-gated snoop port was the 5.1 loss: chipset writes
	// landing while clkena is frozen simply vanished.)
	input             s_stb,
	input      [31:0] s_addr
);

//---------------------------------------------------------------------------
// storage
//---------------------------------------------------------------------------

// The tag row holds everything the lookup needs: the four way tags, their
// valid bits and the round-robin victim pointer.  Keeping validity and LRU
// here rather than in flop arrays puts them in M10K with the tags instead
// of in LABs.  The row is carried by the project's true-dual-port dpram
// (rtl/bram.vhd -> altsyncram), so port B can invalidate on a store while
// port A serves lookups and fills; inferring a second write port from a
// bare array does NOT map to M10K and costs ~3000 ALMs instead.
//
//   row = { rr[1:0], valid[3:0], tag3, tag2, tag1, tag0 }   (94 bits)
//
// (findings/copyback/plan.md S1) The lookups no longer read the row's valid
// field: the valid bits are in flip-flops (vb, below), so that a row clear
// can spare the ways that must survive it.
localparam TAGW = 22;
localparam ROWW = 2 + 4 + 4*TAGW;
// MegaMac (l1-size): the set index width, the row index {bank, set} width, the sets a side
localparam SB    = (L1_KB >= 16) ? 8 : (L1_KB >= 8) ? 7 : 6;
localparam RB    = SB + 1;
localparam NSETS = 1 << SB;

// One data RAM per way, each {bank, set, word}: reading all four at once
// lets the hit be served in the same cycle the tag compare resolves, so a
// hit costs two cycles instead of three.  Same total bits as the single
// {bank, set, way, word} array it replaces.
// MegaMac M8 round 4 (2026-12-05, mis-one): each way in two halves, the EVEN longwords of a
// line (0, 2) and the ODD ones (1, 3), both indexed {bank, set, word[1]}, so a lookup reads
// the longword an access starts in AND the next one in the same clock (data_q* and data_h*):
// a misaligned access inside one line is served in the hit clock (C_LOOK) and a misaligned
// store merges both longwords in its first C_PASS clock, two writes, one into each half -
// the second-word states C_LOOK2 / C_MERGE2 of MISLINE are gone (one clock each, and the
// store behind a misaligned one waited for it). Same total bits.
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata0e [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata0o [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata1e [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata1o [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata2e [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata2o [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata3e [0:(1<<(SB+2))-1];
(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] cdata3o [0:(1<<(SB+2))-1];

wire [ROWW-1:0] tag_q;
reg  [31:0] cq0e, cq0o, cq1e, cq1o, cq2e, cq2o, cq3e, cq3o;
reg         rd_odd;        // the longword read starts in the odd half
// the longword asked for (data_q*) and the one after it in the line (data_h*)
wire [31:0] data_q0 = rd_odd ? cq0o : cq0e, data_h0 = rd_odd ? cq0e : cq0o;
wire [31:0] data_q1 = rd_odd ? cq1o : cq1e, data_h1 = rd_odd ? cq1e : cq1o;
wire [31:0] data_q2 = rd_odd ? cq2o : cq2e, data_h2 = rd_odd ? cq2e : cq2o;
wire [31:0] data_q3 = rd_odd ? cq3o : cq3e, data_h3 = rd_odd ? cq3e : cq3o;

// RAM control (driven combinationally from the FSM state so the arrays
// infer as block RAM: no resets, enable-gated synchronous reads)
wire        tag_we;
wire [SB:0] tag_ridx, tag_widx;
wire [ROWW-1:0] tag_wdat;
wire        inv_we;              // port B: store invalidation
wire        inv_wren;            // port B write strobe (snoops free-run)
wire [SB:0] inv_idx;
wire [SB:0] icb_addr;            // (icoh) port B of the tag RAM READS the I-checker's row
wire [ROWW-1:0] tag_qb;          // ... its row, a clock later
wire        cd_rd_en;
wire [SB+2:0] cd_ridx, cd_widx;  // {bank, set, word[1:0]}
wire  [3:0] cd_we;               // one per way
wire [31:0] cd_wdat;
wire  [3:0] cd_we2;              // (mis-one) the misaligned store's second longword, the other half
wire [31:0] cd_wdat2;
wire        cd_pair;             // (mis-one) the read wants words k and k + 1 (a lookup)
// the halves' indices: the odd one of the pair sits at {.., word[1]}, the even one at
// {.., word[1] | word[0]} when a pair is wanted (k = 1 -> word 2), else at {.., word[1]}
wire [SB+1:0] cd_rie = {cd_ridx[SB+2:2], cd_ridx[1] | (cd_ridx[0] & cd_pair)};
wire [SB+1:0] cd_rio = cd_ridx[SB+2:1];
wire [SB+1:0] cd_wi  = cd_widx[SB+2:1];
wire [SB+1:0] cd_wi2 = {cd_widx[SB+2:2], cd_widx[1] | cd_widx[0]};   // word k + 1, in the other half
// ONE write port per half (two write statements, even to different halves, made Vivado build
// the arrays out of LUTs: 345k of them, build M8-r4 of 2026-12-05 17:39): the even half takes
// the first word when it is even, else the second; the odd half the other way round
wire  [3:0] cd_wee = cd_widx[0] ? cd_we2 : cd_we;
wire  [3:0] cd_weo = cd_widx[0] ? cd_we  : cd_we2;
wire [SB+1:0] cd_wie = cd_widx[0] ? cd_wi2 : cd_wi;
wire [SB+1:0] cd_wio = cd_widx[0] ? cd_wi  : cd_wi2;
wire [31:0] cd_wde = cd_widx[0] ? cd_wdat2 : cd_wdat;
wire [31:0] cd_wdo = cd_widx[0] ? cd_wdat  : cd_wdat2;

// Reads free-run: the address is held for the whole request, so a stalled
// ce simply re-reads the same row.  Only the writes are ce-gated.
wire [SB:0] ta_addr = tag_we ? tag_widx : tag_ridx;   // (l1-size) port A's address: the tag row and the dirty row read together
ap040_dpram #(RB, ROWW) ctag_ram
(
	.clock     (clk),
	.address_a (ta_addr),
	.data_a    (tag_wdat),
	.wren_a    (ce & tag_we),
	.q_a       (tag_q),
	// (findings/copyback/plan.md S1b) port B no longer writes: a row
	// clear is a clear of the valid bits in flops (vb), and the tags stay,
	// so a dirty line's tag survives a clear that spares it
	// MegaMac (icoh): port B reads the instruction row the I-checker names (a store's set, a
	// snoop's set); it never writes
	.address_b (icb_addr),
	.data_b    ({ROWW{1'b0}}),
	.wren_b    (1'b0),
	.q_b       (tag_qb)
);

always @(posedge clk) begin
	if (ce & cd_wee[0]) cdata0e[cd_wie] <= cd_wde;
	if (ce & cd_weo[0]) cdata0o[cd_wio] <= cd_wdo;
	if (ce & cd_wee[1]) cdata1e[cd_wie] <= cd_wde;
	if (ce & cd_weo[1]) cdata1o[cd_wio] <= cd_wdo;
	if (ce & cd_wee[2]) cdata2e[cd_wie] <= cd_wde;
	if (ce & cd_weo[2]) cdata2o[cd_wio] <= cd_wdo;
	if (ce & cd_wee[3]) cdata3e[cd_wie] <= cd_wde;
	if (ce & cd_weo[3]) cdata3o[cd_wio] <= cd_wdo;
	if (ce & cd_rd_en) begin
		cq0e <= cdata0e[cd_rie]; cq0o <= cdata0o[cd_rio];
		cq1e <= cdata1e[cd_rie]; cq1o <= cdata1o[cd_rio];
		cq2e <= cdata2e[cd_rie]; cq2o <= cdata2o[cd_rio];
		cq3e <= cdata3e[cd_rie]; cq3o <= cdata3o[cd_rio];
		rd_odd <= cd_ridx[0];
	end
end

//---------------------------------------------------------------------------
// request classification
//---------------------------------------------------------------------------

wire        ena       = c_instr ? ie : de;
// the access must sit inside one aligned longword to be served
// (MISLINE: a word at 1 mod 4 sits inside one longword too - lw_merge / lw_extract take it
// by its lanes; before, the bus unit split every odd word into bytes, so the cache never saw one)
wire        fits_long = (c_size == `AP040_SZ_B) ||
                        (c_size == `AP040_SZ_W && c_addr[1:0] != 2'b11) ||
                        (c_size == `AP040_SZ_L && c_addr[1:0] == 2'b00);
// MegaMac 2026-10-30 (MISLINE): a misaligned access that stays inside one line - a long at
// 2 mod 4 (or 1, 3), a word at 3 mod 4 (the one odd word spanning two longwords) - is served as ONE
// access from the line's two words (C_LOOK2 / C_MERGE2), as a real 68040 does; only a
// line crossing is left to the bus unit's split (ap040_pipe_bcu MISPLIT). Mac OS keeps its
// stack at 2 mod 4: every push, pop, call and exception frame is such an access.
wire        acc_tail  = (c_size == `AP040_SZ_B) ? 3'd0 : (c_size == `AP040_SZ_W) ? 3'd1 : 3'd3;
wire        acc_cross = ({1'b0, c_addr[3:0]} + {2'd0, acc_tail}) > 5'd15;
wire        acc_mis   = ((c_size == `AP040_SZ_L) && (c_addr[1:0] != 2'b00)) ||
                        ((c_size == `AP040_SZ_W) && c_addr[0]);
wire        in_line_mis = acc_mis && !fits_long && !acc_cross;
wire        fits      = fits_long || in_line_mis || c_line;   // (move16line) a line is aligned
wire        bypass    = c_nocache || !ena || c_write || !fits;
// A store that fits one aligned longword, with the data cache enabled and
// the page cacheable, UPDATES a resident line instead of clearing its row
// (plan X3.2).  Everything else keeps the row invalidate: misaligned and
// line-crossing stores (the second-row machinery exists for them),
// cache-inhibited stores (they may not touch the cache), and stores with
// DE clear (a disabled cache must not be left holding a line memory has
// moved past).  The instruction bank is never touched by a store: the
// 68040 does not snoop its I-cache on CPU writes, CINV covers it.
wire        st_upd_ok = c_write && fits && de && !c_nocache && !c_instr;

// Number of bytes following the first byte.  Use a five-bit sum so a
// transfer ending beyond offset 15 cannot wrap before the comparison.
wire  [2:0] write_tail = (c_size == `AP040_SZ_B) ? 3'd0 :
                          (c_size == `AP040_SZ_W) ? 3'd1 : 3'd3;
wire        write_cross_line = ({1'b0, c_addr[3:0]} +
                                 {2'd0, write_tail}) > 5'd15;

wire [SB-1:0] a_set = c_addr[SB+3:4];
wire [21:0] a_tag  = c_addr[31:10];
wire [SB:0] a_row  = {c_instr, a_set};

// cacheable read acceptance out of idle (shared with the tag RAM read)
wire rd_accept;

//---------------------------------------------------------------------------
// FSM
//---------------------------------------------------------------------------

localparam C_IDLE  = 4'd0;
localparam C_LOOK  = 4'd1;
localparam C_FERR  = 4'd2;   // aborted fill: invalidate the corrupted row
localparam C_WINV  = 4'd3;   // second-line invalidate owed by a store
localparam C_FILL  = 4'd4;
localparam C_TAGW  = 4'd5;
localparam C_PASS  = 4'd6;
localparam C_SWEEP = 4'd7;   // reset / CINV: walk the rows clearing them
localparam C_FILLC = 4'd8;   // A1: line requested over the fill channel
localparam C_FILLW = 4'd9;   // A1: the delivered line goes into the way
localparam C_PUSH  = 4'd10;  // (COPYBACK) write dirty ways of a data-bank set back
localparam C_WLOOK = 4'd11;  // (COPYBACK) the walker's set: is its line dirty here?
// 4'd12 / 4'd13 were MISLINE's C_LOOK2 / C_MERGE2 (the second word of a misaligned access),
// gone with mis-one (M8 round 4): both words come with the lookup
localparam C_LRD   = 4'd14;  // (move16line) a line read hit: longwords 1..3 are being read
localparam C_MERGEL = 4'd15; // (move16line) a line store hit: longwords 1..3 merge
localparam C_WALGO  = 4'd12; // (walloc) after the victim's push: start the store's line fill

// (COPYBACK) Dirty bits, one per data-bank line (MegaMac l1-size: in the dirty RAM below, dq_eff;
// a row clear leaves the dirty ways EFFECTIVELY valid - the lookup takes valid | dirty - so a dirty
// line is only ever dropped after it has been pushed).  Only the DDR3 board's lines can be dirty
// (the wrapper's window), and nothing but the CPU writes that memory, so a snoop never names one.
// The push sequence (C_PUSH): the ways in p_mask of data-bank set p_set,
// lowest first.  For each: four longwords read from the data RAM into
// pbuf (p_ph 0), then written to memory one at a time on the master side
// (p_ph 1), a clock with m_req low between them so each write carries the
// buffer's settled word.  p_ret: where the FSM goes when the mask is empty.
localparam P_IDLE  = 2'd0;   // back to C_IDLE (the held request is re-examined)
localparam P_LOOK  = 2'd1;   // back to C_LOOK (a miss whose victim was dirty)
localparam P_SWEEP = 2'd2;   // back to C_SWEEP (CINV/CPUSH, the same row)
localparam P_WAL   = 2'd3;   // (walloc) on to the store's line fill (C_WALGO)
reg [SB-1:0] p_set;
reg   [3:0] p_mask;
reg   [1:0] p_way;
reg         p_mload;    // (l1-size) p_mask/p_way are loaded from the set's dirty row in the push's first clock
reg         p_ph;
reg   [2:0] p_rb;
reg   [1:0] p_wb;
reg         p_req;
reg  [21:0] p_tag;
reg  [31:0] pbuf0, pbuf1, pbuf2, pbuf3;
reg   [1:0] p_ret;
function [1:0] low_way;
	input [3:0] m;
	low_way = m[0] ? 2'd0 : m[1] ? 2'd1 : m[2] ? 2'd2 : 2'd3;
endfunction

reg   [3:0] cst;
reg [127:0] fill_line;       // the channel's payload, drained by C_FILLW
reg         r_cwf;           // (cwf) this fill's request was answered in C_FILLC
// Decoupled drain (plan X3.4, A1-3a).  A posted store leaves C_PASS the
// cycle after its merge and drains to memory from these registers while
// the FSM goes on serving hits; the master side is driven from them for
// as long as dr_active.  Everything that needs memory or the port --
// misses, bypassed accesses, further stores -- waits for the drain, so
// memory order is the program's order and a single slot suffices.
reg         dr_active;
reg  [31:0] dr_addr;
reg  [31:0] dr_wdata;
reg   [1:0] dr_size;
reg   [2:0] dr_fc;
reg  [SB:0] sweep_cnt;
reg         sweep_all;   // reset sweep clears both banks
reg         sweep_vram;  // MegaMac (blit-sweep): this sweep drops the VRAM lines only
reg         sweep_isel;  // (icoh) this sweep judges the instruction rows ...
reg         sweep_dsel;  // ... the data rows (the cinv_ic/cinv_dc selects, latched at the start)
reg         cinv_dsw;    // (icoh) the CINV's data sweep is done, the I-checker was still busy
reg         ic_escsw;    // (icoh) this sweep is the I-checker's escalation (the I rows, no cinv_done)
reg         ic_esc_clr;  // (icoh) ... and it ended (a pulse to the checker)
reg         wl_imode;    // (icoh) C_WLOOK judges an instruction miss's line (r_tag), not the walker's
reg         il_chk;      // (icoh) the held instruction miss has been judged against the data bank
// (icoh) the I-checker's state (see "the I-checker" below; declared here so nothing is used before
// its declaration - Icarus makes an implicit net of such a name, and the hoisting wrapper's copy
// of this file failed the stale suite's p1 with a duplicate ic_esc)
reg         ic1_v, ic1_vok, icr_v, ic_esc;
reg [SB-1:0] ic1_set, icr_set;
reg  [21:0] ic1_tag, icr_tag;
reg         ic_inv_pend;
reg [SB-1:0] ic_inv_row;
reg         vs_rdy;      // ... (l1-size) the row sweep_cnt's state stands at the RAM outputs: clear it this clock
reg         winv_pend;   // a store still owes its second-line invalidate
reg [SB-1:0] winv_set2;
reg         store_inv_lost;  // a store invalidate that a snoop displaced
reg [SB-1:0] store_inv_set;
reg  [SB:0] r_row;
reg  [21:0] r_tag;
reg   [3:0] r_word;              // {word[1:0]} of the request, plus bank/way
reg   [1:0] r_way;
reg         r_bank;
reg   [1:0] r_beat;
reg         r_issued;
reg  [31:0] r_addr;
reg   [1:0] r_size;
reg   [1:0] r_off;
reg  [31:0] fill_hold;           // requested longword captured during fill
reg  [31:0] fill_hold2;          // (MISLINE) ... and the next one
reg         r_mis;               // (MISLINE) the request spans two words of its line
reg   [1:0] r_hway;              // (MISLINE) the way hit, for the second cycle
reg         ack_r;
reg  [31:0] rdata_r;
reg         r_line;              // (move16line) the request is a line transfer
reg         r_noalloc;           // ... a line read: the fill is answered, not allocated
reg         r_wal;               // (walloc) the fill in flight allocates a store's line: merge r_wdata, dirty, no answer
reg  [95:0] r_wline;             // ... a line store's longwords 1..3
reg  [95:0] rline_r;             // ... a line read's answer, longwords 1..3 (c_rline)
reg         lrd_snooped;         // ... a snoop hit the row while the hit's line was read out
reg         dr_line;             // (move16line) the drain's store is a line
reg  [95:0] dr_wline;
assign c_rline = rline_r;

// Valid bits (findings/copyback/plan.md S1).  The row's valid field is
// still written, but nothing reads it: the lookup takes the valid bits
// from a state RAM of its own (vst_ram: {rr, valid} a row), which takes
// exactly the row's writes -- port A's tag write, and port B's row clear,
// which wins in the same edge -- and is read like the row, registered on
// port A's address and old data on a collision (dpram's rdw_mixed OLD_DATA).
// MegaMac 2026-12-11 (l1-size): the valid bits, the round-robin pointer and the dirty bits were
// flop arrays indexed by the row (vb/rrb 128 x 6, db 64 x 4) with read muxes at every site that
// needs them; at 256 sets that is 4,000 flops behind 512:1 muxes next to the hot lookups - what
// broke M8-r3's timing (atc-64, history 2026-12-05), hence the atc-rows rule: no flop arrays
// indexed by the set. Now:
//   * vst_ram {rr[1:0], valid[3:0]}: port A reads the row the tag RAM reads (ta_addr) and writes
//     with the tag write (C_TAGW, the sweep's clear) and the VRAM sweep's clear; port B is the row
//     clear (inv). Both ports writing one row in one edge would be undefined on silicon: the
//     clear wins as before - port A writes the zero row and port B is held off (vst_coll).
//   * dst_ram {dirty[3:0]} a data-bank set: port A reads along with the tag row (dq_raw), port B
//     takes the FSM's ONE dirty write a clock (a merge, a push's clear, C_TAGW, the sweep's zero).
//     The RAM shows a write a clock after the edge, so dq_eff bypasses the write of the edge
//     before when it was to the row read (the push's clear in the clock C_LOOK re-judges the
//     victim; the merge of the store before in the st-acc chain).
//   * dsum: ONE flop a set, "the set has a dirty way" (|dirty), for the sites that need the dirty
//     bits in the request's own clock (need_push on the request's set and the next, the walker's
//     wk_push, sweep_push): the one flop array indexed by the set, a bit wide, read where the
//     old db read four bits - the same depth. The push loads its mask from the row (p_mload).
//   * A row clear used to SPARE the dirty ways (vb_keep). Now it clears the raw valid bits, and
//     the lookup takes valid | dirty (vq_eff): a dirty way stays effectively valid until it is
//     pushed, and the next tag write of its row re-raises its raw bit (val_next). The fast paths
//     (g_ifp / g_dfp) read copies of the raw valid bits and so miss such a way: the slow path
//     serves it. A dirty neighbour in a snooped row is dropped at its push instead of staying
//     valid and clean - the one behavioural difference, and a rare one.
//   * The fast paths' copies (ivc, dvc1, dvc2: one write port, one read port each) take the main
//     RAM's writes in order through one stream (cw_*): a row clear at once, a port-A write at
//     once when no clear lands in the same clock, else from a two-entry hold in the clock(s)
//     after (a held fill validation is a safe miss meanwhile; the CINV sweep stalls while a
//     write is held, the VRAM sweep's writes pause by themselves behind a clear). A clear
//     zeroes a held write of its row, as it wins in the main RAM.
//   * The reset sweep zeroes the RAMs (the FPGA starts them zeroed; a warm reset leaves old
//     rows); the fast paths answer nothing while it runs (sweep_all).
reg  [SB:0] dq_rowb;   // the row port A read in the edge before: what tag_q, vq and dq_raw show
wire  [3:0] vq, dq_raw, dq_eff, vq_eff;
wire  [1:0] rq;
wire        dw_we;                 // the FSM's dirty write (port B of dst_ram)
wire [SB-1:0] dw_row;
wire  [3:0] dw_val;
reg         dwq_v;                 // ... the one of the edge before, for the bypass
reg [SB-1:0] dwq_row;
reg   [3:0] dwq_val;
wire  [5:0] vst_a_q, vst_b_q;
wire [SB:0] vst_a_addr, vst_b_addr;
wire        vst_a_we, vst_b_we;
wire  [5:0] vst_a_data;
wire  [3:0] vqB = vst_b_q[3:0];    // (the VRAM sweep's read of the next row, port B)
wire  [1:0] rqB = vst_b_q[5:4];
wire  [3:0] val_next;              // declared ahead: the tag write's valid field (defined with tags_next)
// the VRAM sweep (sweep_vram): one row a clock, pipelined - the tag RAM and the dirty RAM read row
// vs_next on port A, the valid RAM reads it on port B (when no clear takes the port), and the row
// whose state stands at the outputs (vs_rdy: sweep_cnt) is written on port A with its VRAM ways
// cleared; 2^SB + 1 clocks in all (two clocks a row before: 3 us at 64 sets, 12 us at 256)
wire        vs_act   = (cst == C_SWEEP) && sweep_vram;
wire [SB:0] vs_next  = vs_rdy ? (sweep_cnt + 1'b1) : sweep_cnt;
wire        vs_wr    = ce && vs_act && vs_rdy;
// the ways of row sweep_cnt whose tag lies in the VRAM window (address bits 31:21 = $7C8 = tag bits
// 21:11) and that are not dirty
wire  [3:0] vs_match = {tag_q[87:77] == 11'h7C8, tag_q[65:55] == 11'h7C8,
                        tag_q[43:33] == 11'h7C8, tag_q[21:11] == 11'h7C8} &
                       ~((COPYBACK != 0) ? dq_eff : 4'd0);
assign vst_a_addr = vs_act ? sweep_cnt : ta_addr;
wire        vst_coll = inv_wren && (inv_idx == vst_a_addr);   // the clear wins the row
assign vst_a_we   = (ce & tag_we) | vs_wr;
assign vst_a_data = vst_coll ? 6'd0 :
                    vs_wr ? {rqB, vqB & ~vs_match} :
                    (cst == C_SWEEP) ? 6'd0 : {rq + 2'd1, val_next};
assign vst_b_addr = inv_wren ? inv_idx : vs_act ? vs_next : icb_addr;   // (icoh: the I-checker's row when free)
assign vst_b_we   = inv_wren && !(vst_a_we && vst_coll);
ap040_dpram #(RB, 6) vst_ram
(
	.clock     (clk),
	.address_a (vst_a_addr),
	.data_a    (vst_a_data),
	.wren_a    (vst_a_we),
	.q_a       (vst_a_q),
	.address_b (vst_b_addr),
	.data_b    (6'd0),
	.wren_b    (vst_b_we),
	.q_b       (vst_b_q)
);
assign vq = vst_a_q[3:0];
assign rq = vst_a_q[5:4];
ap040_dpram #(SB, 4) dst_ram
(
	.clock     (clk),
	.address_a (ta_addr[SB-1:0]),
	.data_a    (4'd0),
	.wren_a    (1'b0),
	.q_a       (dq_raw),
	.address_b (dw_row),
	.data_b    (dw_val),
	.wren_b    (dw_we),
	.q_b       ()
);
always @(posedge clk) begin
	if (!nreset) begin
		dq_rowb <= 0; dwq_v <= 1'b0; dwq_row <= 0; dwq_val <= 4'd0; vs_rdy <= 1'b0;
	end else begin
		dq_rowb <= ta_addr;
		dwq_v   <= dw_we; dwq_row <= dw_row; dwq_val <= dw_val;
		// the VRAM sweep's read of row vs_next landed (port B was free) and still names sweep_cnt
		// (a clock without ce leaves sweep_cnt where the read ran one on: read again)
		vs_rdy  <= vs_act && !inv_wren && (ce || !vs_rdy);
	end
end
assign dq_eff = (dwq_v && (dwq_row == dq_rowb[SB-1:0])) ? dwq_val : dq_raw;
wire  [3:0] dq_b = ((COPYBACK != 0) && !dq_rowb[SB]) ? dq_eff : 4'd0;   // the data bank's dirty ways of the row read
assign vq_eff = vq | dq_b;
// the dirty summary: one flop a set
reg [NSETS-1:0] dsum;
always @(posedge clk) begin
	if (!nreset) dsum <= {NSETS{1'b0}};
	else if (dw_we) dsum[dw_row] <= |dw_val;
end
// the fast paths' copies of the valid bits: the write stream (see above)
reg         ch0_v, ch1_v;
reg  [SB:0] ch0_row, ch1_row;
reg   [3:0] ch0_val, ch1_val;
wire        cw_inv   = vst_b_we;
wire        cw_pa    = vst_a_we;
wire        cw_stall = ch0_v;
wire        cw_we    = cw_inv | ch0_v | cw_pa;
wire [SB:0] cw_row   = cw_inv ? vst_b_addr : ch0_v ? ch0_row : vst_a_addr;
wire  [3:0] cw_val   = cw_inv ? 4'd0 : ch0_v ? ch0_val : vst_a_data[3:0];
wire  [3:0] pa_val   = (cw_inv && (vst_a_addr == vst_b_addr)) ? 4'd0 : vst_a_data[3:0];
always @(posedge clk) begin
	if (!nreset) begin
		ch0_v <= 1'b0; ch1_v <= 1'b0; ch0_row <= 0; ch1_row <= 0; ch0_val <= 4'd0; ch1_val <= 4'd0;
	end
	else if (cw_inv) begin
		// the clear went out: the held writes stay (zeroed if of its row), a port-A write queues behind them
		if (ch0_v && (ch0_row == vst_b_addr)) ch0_val <= 4'd0;
		if (ch1_v && (ch1_row == vst_b_addr)) ch1_val <= 4'd0;
		if (cw_pa) begin
			if (!ch0_v)      begin ch0_v <= 1'b1; ch0_row <= vst_a_addr; ch0_val <= pa_val; end
			else if (!ch1_v) begin ch1_v <= 1'b1; ch1_row <= vst_a_addr; ch1_val <= pa_val; end
			// (both held: this one is lost - a fill's validation the copies miss until the row is
			// written again, a slow-path hit meanwhile; the sweeps never get here, they stall on ch0_v)
`ifndef SYNTHESIS
			else $display("%0t ap040_cache: the fast paths' copy write for row %h is dropped (two held)", $time, vst_a_addr);
`endif
		end
	end
	else begin
		// the head (if any) went out, else the port-A write did
		ch0_v <= ch1_v; ch0_row <= ch1_row; ch0_val <= ch1_val;
		ch1_v <= 1'b0;
		if (ch0_v && cw_pa) begin
			if (ch1_v) begin ch1_v <= 1'b1; ch1_row <= vst_a_addr; ch1_val <= vst_a_data[3:0]; end
			else       begin ch0_v <= 1'b1; ch0_row <= vst_a_addr; ch0_val <= vst_a_data[3:0]; end
		end
	end
end
`ifndef SYNTHESIS
// the benches' probes (tb_dmastress, tb_stale, tb_move16, ...): shadows of the raw valid bits and
// the dirty bits as flop arrays, written with the RAMs
reg   [3:0] vb [0:(1<<RB)-1];
reg   [3:0] db [0:NSETS-1];
wire  [3:0] vb_keep = 4'd0;
integer shk;
initial begin
	for (shk = 0; shk < (1<<RB); shk = shk + 1) vb[shk] = 4'd0;
	for (shk = 0; shk < NSETS; shk = shk + 1) db[shk] = 4'd0;
end
always @(posedge clk) begin
	if (vst_a_we) vb[vst_a_addr] <= vst_a_data[3:0];
	if (vst_b_we) vb[vst_b_addr] <= 4'd0;
	if (dw_we) db[dw_row] <= dw_val;
end
`endif

wire [21:0] t_w0 = tag_q[21:0];
wire [21:0] t_w1 = tag_q[43:22];
wire [21:0] t_w2 = tag_q[65:44];
wire [21:0] t_w3 = tag_q[87:66];
wire v_w0 = vq_eff[0];   // (l1-size) valid | dirty
wire v_w1 = vq_eff[1];
wire v_w2 = vq_eff[2];
wire v_w3 = vq_eff[3];
wire h0 = v_w0 && (t_w0 == r_tag);
wire h1 = v_w1 && (t_w1 == r_tag);
wire h2 = v_w2 && (t_w2 == r_tag);
wire h3 = v_w3 && (t_w3 == r_tag);
wire      look_hit = h0 | h1 | h2 | h3;
wire [1:0] hit_way = h0 ? 2'd0 : h1 ? 2'd1 : h2 ? 2'd2 : 2'd3;

// store merge into a cached longword: the inverse of lw_extract, the
// store's right-aligned data dropped into its big-endian lane(s)
function [31:0] lw_merge;
	input [31:0] lw;
	input [31:0] wd;
	input [1:0] size;
	input [1:0] off;
	begin
		case (size)
			`AP040_SZ_B:
				case (off)
					2'd0: lw_merge = {wd[7:0], lw[23:0]};
					2'd1: lw_merge = {lw[31:24], wd[7:0], lw[15:0]};
					2'd2: lw_merge = {lw[31:16], wd[7:0], lw[7:0]};
					default: lw_merge = {lw[31:8], wd[7:0]};
				endcase
			`AP040_SZ_W:
				case (off)
					2'd0: lw_merge = {wd[15:0], lw[15:0]};
					2'd1: lw_merge = {lw[31:24], wd[15:0], lw[7:0]};   // (MISLINE) a word at 1 mod 4
					default: lw_merge = {lw[31:16], wd[15:0]};        // (3 mod 4 spans two words: mis_merge_*)
				endcase
			default: lw_merge = wd;
		endcase
	end
endfunction

// size extraction from a cached longword (big endian lanes)
function [31:0] lw_extract;
	input [31:0] lw;
	input [1:0] size;
	input [1:0] off;
	begin
		case (size)
			`AP040_SZ_B:
				case (off)
					2'd0: lw_extract = {24'd0, lw[31:24]};
					2'd1: lw_extract = {24'd0, lw[23:16]};
					2'd2: lw_extract = {24'd0, lw[15:8]};
					default: lw_extract = {24'd0, lw[7:0]};
				endcase
			`AP040_SZ_W:
				case (off)
					2'd0: lw_extract = {16'd0, lw[31:16]};
					2'd1: lw_extract = {16'd0, lw[23:8]};             // (MISLINE) a word at 1 mod 4
					default: lw_extract = {16'd0, lw[15:0]};
				endcase
			default: lw_extract = lw;
		endcase
	end
endfunction

// (MISLINE) the two-word forms: lw0 is the word the access starts in, lw1 the next
function [31:0] mis_extract;
	input [31:0] lw0;
	input [31:0] lw1;
	input [1:0] size;
	input [1:0] off;
	begin
		if (size == `AP040_SZ_W) mis_extract = {16'd0, lw0[7:0], lw1[31:24]};          // off 3
		else case (off)
			2'd1: mis_extract = {lw0[23:0], lw1[31:24]};
			2'd2: mis_extract = {lw0[15:0], lw1[31:16]};
			default: mis_extract = {lw0[7:0], lw1[31:8]};
		endcase
	end
endfunction
function [31:0] mis_merge_lo;                   // the store's bytes that fall into lw0
	input [31:0] lw;
	input [31:0] wd;
	input [1:0] size;
	input [1:0] off;
	begin
		if (size == `AP040_SZ_W) mis_merge_lo = {lw[31:8], wd[15:8]};
		else case (off)
			2'd1: mis_merge_lo = {lw[31:24], wd[31:8]};
			2'd2: mis_merge_lo = {lw[31:16], wd[31:16]};
			default: mis_merge_lo = {lw[31:8], wd[31:24]};
		endcase
	end
endfunction
function [31:0] mis_merge_hi;                   // ... and into lw1
	input [31:0] lw;
	input [31:0] wd;
	input [1:0] size;
	input [1:0] off;
	begin
		if (size == `AP040_SZ_W) mis_merge_hi = {wd[7:0], lw[23:0]};
		else case (off)
			2'd1: mis_merge_hi = {wd[7:0], lw[23:0]};
			2'd2: mis_merge_hi = {wd[15:0], lw[15:0]};
			default: mis_merge_hi = {wd[23:0], lw[7:0]};
		endcase
	end
endfunction
// (walloc) the store's bytes (right-aligned in wd, big-endian lanes) into the fetched line at
// byte offset off (a store never crosses its line: the bus unit splits those)
function [127:0] wal_merge;
	input [127:0] ln;
	input [31:0] wd;
	input [1:0] size;
	input [3:0] off;
	integer k;
	reg [4:0] n, j;
	begin
		// (every part-select has a constant base: Vivado elaborates all iterations, Synth 8-524)
		wal_merge = ln;
		n = (size == `AP040_SZ_L) ? 5'd4 : (size == `AP040_SZ_W) ? 5'd2 : 5'd1;
		for (k = 0; k < 16; k = k + 1) begin
			j = k[4:0] - {1'b0, off};
			if ((k[4:0] >= {1'b0, off}) && (j < n))
				wal_merge[127 - 8 * k -: 8] =
					(n == 5'd4) ? ((j == 5'd0) ? wd[31:24] : (j == 5'd1) ? wd[23:16] : (j == 5'd2) ? wd[15:8] : wd[7:0]) :
					(n == 5'd2) ? ((j == 5'd0) ? wd[15:8] : wd[7:0]) : wd[7:0];
		end
	end
endfunction

// Update-path store (X3.2).  st_chk marks the first C_PASS cycle, where
// the tag row read on the store's address has settled and the merge is
// decided; st_flow marks a store that took this path for as long as it
// is in C_PASS, so a bus error on it can drop the row it may have
// updated.  st_snooped is the store's look_snooped: a snoop writing the
// store's row through port B while port A reads it makes the compare
// DONT_CARE on silicon (5.2c), and a false hit would merge the store into
// the WRONG way.  It is armed free-running by any snoop to the row from
// acceptance to the merge cycle and turns the merge into the fallback --
// the row invalidate through the recorded slot (store_inv_lost), which
// already stalls the next store until port B has served it.
// Declared ahead of the collision block below, which reads them: Icarus
// and Quartus bind names in order (hoist_decls.py exists for that).
reg        st_chk;
reg        st_flow;
reg        st_snooped;
wire       wr_accept_upd;
wire       snoop_st_row_acc  = s_stb && (s_addr[SB+3:4] == a_set);
wire       snoop_st_row_pass = s_stb && (s_addr[SB+3:4] == r_row[SB-1:0]);
// Posted store: the store's operands are latched at acceptance (every
// store latches them; the merge reads r_wdata too), st_posted marks a
// C_PASS whose store has already been acknowledged, and the master
// side is driven from the latched copy for as long as it is set.  A
// store is postable when its page is cacheable: that is configured RAM
// behind a snooped path, where the only bus error is the watchdog.
// Cache-inhibited stores (IO, serialized pages) stay synchronous, so an
// IO write still completes before the next instruction.
reg        st_posted;
reg        st_lat;     // (st-acc) a store is latched in r_*: the pass uses them, the port may have moved on
// (st-acc) the merge of the clock before: bypassed into the next store's read of the same longword
// (the next store's data read and this merge's write meet at one edge of the arrays)
reg        mw_v, mw2_v;
reg  [1:0] mw_way;
reg [SB+1:0] mw_a, mw2_a;   // {set, word}
reg [31:0] mw_d, mw2_d;
reg        r_cb;       // (COPYBACK) the update-path store is to a copyback page
reg [31:0] r_wdata;
reg  [2:0] r_fc;
wire       st_post_ok = (POST_STORES != 0) && c_write && !c_nocache &&
                        !c_instr;
wire       sweep_push;   // (COPYBACK) declared here, assigned with need_push below
assign post_busy = st_posted | dr_active | (cst == C_PUSH) | sweep_push;

// Snoop-vs-fill and snoop-vs-lookup collisions (5.2).  A snoop hitting
// the row of an in-flight fill poisons it: the fill's data may predate
// the snooped write, and the tag writeback would compose valid bits
// from a row image the snoop is concurrently changing.  The fill still
// delivers its data to the CPU (read from memory) but the line is not
// validated.  A snoop hitting the row of a lookup in its acceptance or
// compare cycle forces a miss: the row image under the compare is
// mid-change (mixed-port read-during-write is DONT_CARE on silicon),
// and the refill is always safe.  Both flags are set free-running --
// the snoop is -- and consumed/cleared in the ce domain.
wire snoop_fill_row = s_stb && (!r_bank || ICOH != 0) && (s_addr[SB+3:4] == r_row[SB-1:0]);   // (icoh: an instruction fill too)
wire snoop_look_row = s_stb && (!c_instr || ICOH != 0) && (s_addr[SB+3:4] == a_set);
reg  fill_snooped, look_snooped;
always @(posedge clk) begin
	if (!nreset) begin
		fill_snooped <= 0;
		look_snooped <= 0;
		st_snooped <= 0;
	end
	else begin
		if (ce && ((cst == C_LOOK && !look_hit) || wal_start)) fill_snooped <= 0;   // (walloc: its window opens here)
		if ((cst == C_FILL || cst == C_TAGW ||
		     cst == C_FILLC || cst == C_FILLW) && snoop_fill_row)
			fill_snooped <= 1;
		if (ce && rd_accept) look_snooped <= 0;
		if ((rd_accept || cst == C_LOOK) && snoop_look_row)
			look_snooped <= 1;
		// the store's window runs from its acceptance to the merge
		// cycle; the set wins over the clear, as for look_snooped
		if (ce && wr_accept_upd) st_snooped <= 0;
		if ((wr_accept_upd && snoop_st_row_acc) ||
		    (st_chk && (cst == C_PASS) && snoop_st_row_pass && !pa_ok))   // (st-acc: judged live by snoop_st_row_now)
			st_snooped <= 1;
	end
end
//---------------------------------------------------------------------------
// forwarding
//---------------------------------------------------------------------------

// A passed access is forwarded from C_PASS ONLY.  Accepting and acking
// one in C_IDLE used to save a cycle, but it made c_ack combinational in
// c_req -- and c_req carries the ATC compare, so the core's mem_ack (and
// with it the whole 47-level exception-format mux it gates) hung off the
// ATC block RAM output in the same cycle.  That single path cost 5.9 ns
// and was the entire reason the internal caches could not be enabled.
// ap040_mmu already refuses the same shortcut for the same reason -- see
// its c_ack comment.  The cost is one cycle per BYPASSED access (I/O,
// misaligned, cache-inhibited); cacheable traffic goes through C_LOOK
// and is untouched.
wire pass_active = (cst == C_PASS);
wire fill_active = (cst == C_FILL);
// the channel's line, one longword per C_FILLW cycle, offset 0 first
wire [31:0] fill_beat = (r_beat == 2'd0) ? fill_line[127:96] :
                        (r_beat == 2'd1) ? fill_line[95:64]  :
                        (r_beat == 2'd2) ? fill_line[63:32]  : fill_line[31:0];
assign fill_addr = r_addr[31:4];

// Set when a transfer this cache issued took a bus error; cleared when
// the core withdraws the faulted request.  Without it the level-held
// request would be re-accepted on the very next cycle and re-issued to
// the address that just faulted.
reg  err_hold;
// A cache-inhibited READ that hits a resident line must invalidate it
// while it bypasses (WinUAE dcache040: a hit under CACHE_DISABLE_MMU is
// pushed and invalidated before the uncached access; the icache path
// invalidates likewise).  Leaving the line valid let stale data hit
// again when the mapping turned cacheable.  Stores need nothing extra:
// every accepted store already clears its row (store_inv).  The
// invalidate is recorded here and served through port B whenever the
// port is free; new cacheable reads are held off until it lands, so the
// stale line cannot be re-hit in the window.
reg        pass_ci_chk;   // first C_PASS cycle of a CI read: tags valid
reg        ci_inv_pend;   // a CI hit awaits its row invalidate
reg [SB:0] ci_inv_row;

// While a posted store drains, the master side is the latched store:
// the core has dropped its request and may already present the next
// one, which the cache does not look at until it is idle again.
// The drain owns the master side outright while it runs: nothing else can
// be in C_FILL or C_PASS then, because misses and bypassed accesses are
// held until it ends.  The handover is seamless -- dr_* holds the same
// address and data the first C_PASS cycle presented, so an adapter that
// already latched the request sees no change.
// (COPYBACK) A push owns the master side while it writes (push_out): it
// starts only with the drain idle, and no fill or pass runs meanwhile.  A
// copyback store is not issued in its first C_PASS clock -- that clock
// decides whether it hit (and stays in the cache) or drains to memory.
wire        push_out = (cst == C_PUSH) && p_ph && p_req;
wire [31:0] pbuf_w   = (p_wb == 2'd0) ? pbuf0 : (p_wb == 2'd1) ? pbuf1 :
                       (p_wb == 2'd2) ? pbuf2 : pbuf3;
// (st-acc) a store in C_PASS drives the master from its latched copy whether posted or not
// (st_lat): the requester may already show its next store
wire   st_held = st_posted | st_lat;
assign m_req   = dr_active   ? 1'b1 :
                 push_out    ? 1'b1 :
                 fill_active ? 1'b1 :
                 (pass_active ? ((st_lat & ~st_posted) | (c_req & ~st_posted & ~st_lat) | (st_posted & ~(st_chk & r_cb))) : 1'b0);
assign m_write = dr_active   ? 1'b1 :
                 push_out    ? 1'b1 :
                 fill_active ? 1'b0 : (st_held ? 1'b1 : c_write);
assign m_instr = (dr_active | st_held | push_out) ? 1'b0 : c_instr;
assign m_size  = dr_active   ? dr_size :
                 push_out    ? `AP040_SZ_L :
                 fill_active ? `AP040_SZ_L : (st_held ? r_size : c_size);
assign m_addr  = dr_active   ? dr_addr :
                 push_out    ? {p_tag, p_set[5:0], 4'b0000} :       // (l1-size: the tag carries the set's bits above 9) (lat3: the line's address)
                 fill_active ? {r_addr[31:4], r_beat, 2'b00}
                             : (st_held ? r_addr : c_addr);
assign m_wdata = dr_active ? dr_wdata : push_out ? pbuf0 : (st_held ? r_wdata : c_wdata);   // (lat3: longword 0 of the line)
assign m_fc    = dr_active ? dr_fc    : push_out ? 3'd5   : (st_held ? r_fc    : c_fc);
// (move16line) a line store on the master: the drain's, the posted one's, or the held request's
// (lat3, 2026-12-24) a push is ONE line store: its four longwords are in pbuf0..3 before it is
// presented, the island takes them as four pieces in consecutive clocks and acknowledges once
// (p_wb is 3 from the start: the ack ends the way). Before: four longword stores, a handshake each.
assign m_line  = dr_active ? dr_line  : push_out ? 1'b1 : fill_active ? 1'b0 : (st_held ? r_line : (pass_active & c_line & c_write));
assign m_wline = dr_active ? dr_wline : push_out ? {pbuf1, pbuf2, pbuf3} : (st_held ? r_wline : c_wline);

// A posted store was acknowledged from ack_r at acceptance; the memory
// acknowledge that ends its drain must NOT reach the core, which by then
// may be holding an unrelated request that would take it as its own.
assign c_ack   = (pass_active && !st_posted) ? m_ack : ack_r;
assign c_rdata = pass_active ? m_rdata : rdata_r;

// (COPYBACK) An access that bypasses the cache -- a read that cannot be
// served, a store that cannot merge -- would read or write memory under a
// dirty line of its set (or of the next set, crossing the line).  Before it
// is accepted, the dirty ways of that set are pushed; the request is still
// held, and C_IDLE looks at it again with the set clean.
wire [SB-1:0] c_set2 = a_set + 1'b1;
// (COPYBACK) the walker's descriptor in a set with dirty ways: C_WLOOK
// reads the set's tags, and only a dirty way holding the descriptor's own
// line is pushed (the 68040 looks the line up; a dirty neighbour stays).
// wk_chk: this transaction's set has been looked at; it clears when the
// walker's request goes out (wk_pend falls).
reg         wk_chk;
reg         wl_ph;
wire [SB-1:0] wk_set = wk_addr[SB+3:4];
// (l1-size) the dirty summary serves the sites that ask in the request's own clock (dsum)
wire        wk_push  = (COPYBACK != 0) && wk_pend && dsum[wk_set] && !wk_chk;
assign      wk_wait  = (COPYBACK != 0) && wk_pend &&
                       ((dsum[wk_set] && !wk_chk) || (cst == C_WLOOK) || (cst == C_PUSH));
// (C_WLOOK's second clock: the row read at p_set stands at the outputs - tags and dirty bits)
wire [21:0] wl_tag   = ((ICOH != 0) && wl_imode) ? r_tag : wk_addr[31:10];   // (icoh: the instruction miss's line)
wire  [3:0] wl_match = {dq_eff[3] && (t_w3 == wl_tag),
                        dq_eff[2] && (t_w2 == wl_tag),
                        dq_eff[1] && (t_w1 == wl_tag),
                        dq_eff[0] && (t_w0 == wl_tag)};
assign      sweep_busy = (COPYBACK != 0) && (cst == C_SWEEP);
wire        c_d1     = dsum[a_set];
wire        c_d2     = dsum[c_set2];
wire        bp_acc   = c_write ? !st_upd_ok : (bypass && (!c_instr || ICOH != 0));   // (icoh: a bypassing instruction read pushes too)
wire        need_push = (COPYBACK != 0) && (cst == C_IDLE) && !(cinv_req && !cinv_done) && !(vinv_req && !vinv_done) &&
                        c_req && !ack_r && !err_hold && !dr_active && !walk_busy && bp_acc &&
                        (c_d1 || (write_cross_line && c_d2));
wire [SB-1:0] np_set = c_d1 ? a_set : c_set2;
// (the push's mask is loaded from the set's row in its first clock: p_mload)
// CINV/CPUSH of the data cache: a row with dirty ways is pushed before the
// sweep clears it (findings/copyback/plan.md revision 3: CINV as well)
assign      sweep_push = (COPYBACK != 0) && (cst == C_SWEEP) && !sweep_all && !sweep_vram &&
                         !sweep_cnt[SB] && sweep_dsel &&
                         dsum[sweep_cnt[SB-1:0]];

// (icoh) the I-checker's escalation starts from C_IDLE in this clock: nothing else is accepted then
wire        ic_esc_go = (ICOH != 0) && ic_esc && !ic_esc_clr && !((COPYBACK != 0) && walk_busy);
assign rd_accept = (cst == C_IDLE) && !(cinv_req && !cinv_done) && !(vinv_req && !vinv_done) && !ic_esc_go &&
                   c_req && !ack_r && !c_write && !bypass && !ci_inv_pend;
// (st-acc) C_IDLE reaches its request branch: nothing of higher priority this clock
wire        idle_go = (cst == C_IDLE) && !(wk_push && !dr_active) && !ic_esc_go &&
                      !(cinv_req && !cinv_done && !((COPYBACK != 0) && walk_busy)) &&
                      !(vinv_req && !vinv_done) && !need_push;
// ... and takes the store on the port, by either write path (the branch's own terms)
wire        wr_take = idle_go && c_req && !ack_r && !err_hold && c_write && !store_inv_lost && !dr_active;
// (st-acc) the PASS-accept: this is the first C_PASS clock of a store that MERGES into a copyback
// line (no drain, the FSM is free next clock), it is not a line store (C_MERGEL follows one), its
// window was not snooped (a row invalidate is being recorded), and the port shows the NEXT store
// (the requester moved on at c_acc), on the update path, with nothing pending that C_IDLE would
// serve first. The tag row and the data pair are read for every store shown in a PASS clock
// (pa_rd, speculative: the current store's merge has its data_q* in this clock already).
wire        pa_rd = (ST_ACC != 0) && (cst == C_PASS) && st_chk && c_req && c_write && !c_instr && c_stream;
wire        pa_ok = pa_rd && st_posted && r_cb && st_merge && !r_line && !st_snooped &&
                    !err_hold && !store_inv_lost && st_upd_ok && !wk_push &&
                    !(cinv_req && !cinv_done) && !(vinv_req && !vinv_done);
assign      c_acc = wr_take || pa_ok;
// the FSM's acceptance of an update-path store, term for term: it must
// name exactly the cycle the C_IDLE write branch takes that path
assign wr_accept_upd = ((cst == C_IDLE) && !(cinv_req && !cinv_done) && !(vinv_req && !vinv_done) && !ic_esc_go &&
                        c_req && !ack_r && !err_hold && !store_inv_lost &&
                        !dr_active && st_upd_ok) || pa_ok;

// a push reads its set's tags (the way's address) through port A
assign tag_ridx  = ((cst == C_PUSH) || (cst == C_WLOOK)) ? {1'b0, p_set} :
                   (cst == C_SWEEP) ? (sweep_vram ? vs_next : sweep_cnt) :   // MegaMac (blit-sweep; l1-size: the row the sweep judges or pushes)
                   // (walloc) the slave port shows the NEXT store while the allocated store's
                   // line is filled: C_TAGW's row merge (tags_next, val_next, rq) reads ITS row.
                   // MegaMac 2026-12-12 (cwf): EVERY fill - the request is answered from C_FILLC
                   // now, so the slave port may show the core's next access while the beats are
                   // written and the tag merged (the first version merged the fill's tag into the
                   // next access's row: run_stale.sh p1, an illegal instruction after an interrupt)
                   ((cst == C_FILLC) || (cst == C_FILLW) || (cst == C_TAGW) || (cst == C_WALGO)) ? r_row :
                   a_row;
wire [87:0] tags_next = (r_way == 2'd0) ? {tag_q[87:22], r_tag} :
                        (r_way == 2'd1) ? {tag_q[87:44], r_tag, tag_q[21:0]} :
                        (r_way == 2'd2) ? {tag_q[87:66], r_tag, tag_q[43:0]} :
                                          {r_tag, tag_q[65:0]};
assign      val_next  = vq_eff | (4'd1 << r_way);   // (l1-size: a dirty way's raw bit is raised again here)
wire        sweep_hit = !sweep_vram && (sweep_all || (sweep_cnt[SB] ? sweep_isel : sweep_dsel));   // MegaMac (blit-sweep): no row clear
// (icoh) the rows the sweep CLEARS: under ICOH a data row is pushed (sweep_push) but stays valid
wire        sweep_clr = !sweep_vram && (sweep_all || (sweep_cnt[SB] ? sweep_isel : (sweep_dsel && (ICOH == 0))));
assign tag_we    = ((cst == C_TAGW) && !fill_snooped && !snoop_fill_row) ||
                   ((cst == C_SWEEP) && sweep_clr && !sweep_push && !cw_stall);   // (l1-size: the copies' hold must be free)
assign tag_widx  = (cst == C_SWEEP) ? sweep_cnt : r_row;
assign tag_wdat  = (cst == C_SWEEP) ? {ROWW{1'b0}}
                                    : {rq + 2'd1, val_next, tags_next};

// Port B: a store invalidates the data-bank set it touches, and the next
// set when the transfer crosses the line.  A cleared row needs no
// read-modify-write -- the tags left behind are never consulted without
// their valid bit.  The 68040 leaves the instruction cache alone here.
// Port B invalidates: a snoop takes priority over a store's own
// invalidate, because a missed snoop leaves stale data while a delayed
// store invalidate is picked up again from snoop_pend below.
// An update-path store (st_upd_ok) owes no row invalidate at all: it
// merges into the line on a hit and allocates nothing on a miss.
wire store_inv = ((cst == C_IDLE) && c_req && c_write && !ack_r && !ic_esc_go &&
                  !store_inv_lost && !st_upd_ok && !dr_active && !need_push) ||
                 ((cst == C_PASS) && winv_pend) ||
                 (cst == C_WINV);
// Snoop invalidates are FREE-RUNNING (5.1): a chipset write must land
// even while clkena is frozen.  The store-side invalidates stay in the
// ce domain with the FSM that generates them.  The only suppression is
// a sweep zeroing the same row in the same cycle (both write zero; the
// double write is avoided, the effect is identical).
wire snoop_wr  = s_stb && !((cst == C_SWEEP) && sweep_clr &&
                            (sweep_cnt == {1'b0, s_addr[SB+3:4]}));
// An aborted refill has already written its beats into the victim way's
// data RAM while that way still carries its PREVIOUS tag and valid bit.
// Only C_TAGW validates a line, so the incoming line stays unreachable --
// but the line it was evicting does NOT: it keeps hitting on its old tag
// over data the dead fill overwrote.  A user-side miss that bus-errors
// mid-fill therefore hands the next SUPERVISOR hit on that row a mixture
// of kernel tag and user data.  Clear the whole row through port B, which
// writes a constant zero and so cannot race the live tag read the way a
// port A read-modify-write would.  Over-invalidation is correctness-safe.
wire fill_err_inv = (cst == C_FERR) && !snoop_wr;
// lowest priority: the zero-row write is idempotent, so waiting is safe
wire ci_inv = ci_inv_pend && !snoop_wr && !store_inv && !store_inv_lost &&
              !fill_err_inv;
// (icoh) the I-checker's row clear: the lowest priority, idempotent as the others
wire ic_inv = (ICOH != 0) && ic_inv_pend && !snoop_wr && !store_inv && !store_inv_lost &&
              !fill_err_inv && !ci_inv;

assign inv_we   = snoop_wr || store_inv || store_inv_lost || fill_err_inv ||
                  ci_inv || ic_inv;
assign inv_wren = snoop_wr | (ce & (store_inv | store_inv_lost | fill_err_inv |
                                    ci_inv | ic_inv));
assign inv_idx  = snoop_wr        ? {1'b0, s_addr[SB+3:4]} :
                  fill_err_inv    ? r_row :   // the fill's own bank and row
                  ci_inv          ? ci_inv_row :
                  ic_inv          ? {1'b1, ic_inv_row} :   // (icoh) the instruction row a write hit
                  store_inv_lost ? {1'b0, store_inv_set} :
                  (cst == C_IDLE) ? {1'b0, a_set} : {1'b0, winv_set2};

//---------------------------------------------------------------------------
// (icoh) the I-checker: every write to memory against the instruction bank
//---------------------------------------------------------------------------
// Stage 0 (the write's clock): the tag RAM's port B reads the instruction row of the write's set
// (a snoop's s_addr first, else the redo slot's entry, else the store the cache takes this clock -
// c_acc), the valid RAM's port B the same row when no clear and no VRAM sweep take it (ic1_vok;
// without it every way counts as valid). Stage 1: the four tags against the write's tag; a match
// records the row clear (ic_inv_pend, served through inv_*). A snoop displaces a store's read into
// the one-entry redo slot (icr_*), which reads in the next clock without a snoop and wins over a
// new store's check (that one takes the slot in turn); a store crossing a line queues its second
// line there too. A match while a clear of ANOTHER row is pending, or a check with the slot full,
// escalates (ic_esc): the FSM sweeps the instruction rows clean from C_IDLE and pulses ic_esc_clr.
// ic_busy is what a CINV/CPUSH of the instruction cache waits for: once it is low, every write
// before the instruction has been judged and its clear has landed.
wire        ic_st    = (ICOH != 0) && ce && c_acc;
wire        ic_snp   = (ICOH != 0) && s_stb;
wire        ic_rd    = ic_snp || icr_v || ic_st;
wire [SB-1:0] ic0_set = ic_snp ? s_addr[SB+3:4] : icr_v ? icr_set : a_set;
wire [21:0] ic0_tag  = ic_snp ? s_addr[31:10] : icr_v ? icr_tag : a_tag;
assign      icb_addr = {1'b1, ic0_set};
wire        ic_vfree = !inv_wren && !vs_act;
wire  [3:0] ic_vq    = ic1_vok ? vst_b_q[3:0] : 4'hF;
wire  [3:0] ic_m     = {ic_vq[3] && (tag_qb[87:66] == ic1_tag), ic_vq[2] && (tag_qb[65:44] == ic1_tag),
                        ic_vq[1] && (tag_qb[43:22] == ic1_tag), ic_vq[0] && (tag_qb[21:0]  == ic1_tag)};
wire        ic_match = (ICOH != 0) && ic1_v && (ic_m != 4'd0);
wire        ic_inv_srv = ce && ic_inv;
// the store's second line when it crosses one (the bus unit splits those on the board; kept right)
wire        ic_st2   = ic_st && write_cross_line && !c_line;
wire [21:0] a_tag2   = a_tag + {21'd0, &c_addr[9:4]};
wire        ic_busy  = (ICOH != 0) && (ic1_v || ic_inv_pend || icr_v || ic_esc);
always @(posedge clk) begin
	if (!nreset) begin
		ic1_v <= 1'b0; ic1_vok <= 1'b0; ic1_set <= 0; ic1_tag <= 22'd0;
		icr_v <= 1'b0; icr_set <= 0; icr_tag <= 22'd0;
		ic_inv_pend <= 1'b0; ic_inv_row <= 0; ic_esc <= 1'b0;
	end
	else begin
		ic1_v <= ic_rd; ic1_set <= ic0_set; ic1_tag <= ic0_tag; ic1_vok <= ic_vfree;
		// the redo slot: what this clock could not read
		if (ic_snp) begin
			if (ic_st) begin
				if (icr_v) ic_esc <= 1'b1;                        // the slot is full: escalate
				else begin icr_v <= 1'b1; icr_set <= a_set; icr_tag <= a_tag; end
				if (ic_st2) ic_esc <= 1'b1;
			end
		end
		else if (icr_v) begin
			// the slot read; a store taken this clock takes the slot (its second line escalates)
			if (ic_st) begin icr_set <= a_set; icr_tag <= a_tag; if (ic_st2) ic_esc <= 1'b1; end
			else icr_v <= 1'b0;
		end
		else if (ic_st2) begin icr_v <= 1'b1; icr_set <= a_set + 1'b1; icr_tag <= a_tag2; end
		// the clear
		if (ic_inv_srv) ic_inv_pend <= 1'b0;
		if (ic_match) begin
			if (!ic_inv_pend || ic_inv_srv || (ic_inv_row == ic1_set)) begin
				ic_inv_pend <= 1'b1; ic_inv_row <= ic1_set;
			end
			else ic_esc <= 1'b1;
		end
		if (ic_esc_clr) ic_esc <= 1'b0;
	end
end
// the four ways arrive together; the tag compare picks one
wire [31:0] data_hit = (hit_way == 2'd0) ? data_q0 :
                       (hit_way == 2'd1) ? data_q1 :
                       (hit_way == 2'd2) ? data_q2 : data_q3;
wire [31:0] data_hit_h = (hit_way == 2'd0) ? data_h0 :   // (mis-one) the next longword of the hit way
                         (hit_way == 2'd1) ? data_h1 :
                         (hit_way == 2'd2) ? data_h2 : data_h3;
// (st-acc) a merge in the clock before this store's accept wrote the array at the edge its data
// was read: the kept merge data stands in for the pair's longwords it wrote (the same way)
wire [SB+1:0] st_lo = {r_row[SB-1:0], r_addr[3:2]};
wire [SB+1:0] st_hi = {r_row[SB-1:0], r_addr[3:2] + 2'd1};
wire [31:0] data_hit_b  = (mw_v  && mw_way == hit_way && mw_a  == st_lo) ? mw_d  :
                          (mw2_v && mw_way == hit_way && mw2_a == st_lo) ? mw2_d : data_hit;
wire [31:0] data_hit_hb = (mw_v  && mw_way == hit_way && mw_a  == st_hi) ? mw_d  :
                          (mw2_v && mw_way == hit_way && mw2_a == st_hi) ? mw2_d : data_hit_h;

// The merge lands in the first C_PASS cycle of an update-path store: the
// tag row and the four ways' words were read with the acceptance (the
// same reads a cacheable lookup issues), so a hit selects its way and
// the store's lanes drop into that word.  A snooped window (st_snooped)
// or a bus error already reported in this cycle suppresses it; the
// memory write itself is untouched either way.  A store that misses
// allocates nothing.
// (COPYBACK) A snoop spares a dirty way and no longer changes a tag, so a
// hit on a dirty way is trusted even in a snooped window: the store must
// merge there, or the dirty line would later overwrite it in memory.
wire hit_dirty = (COPYBACK != 0) && !r_row[SB] && dq_eff[hit_way];   // (l1-size: the row read with the acceptance)
// MegaMac 2026-10-30: a snoop that clears THIS row in the merge's own cycle (snoop_wr wins
// port B in the same edge) is not in st_snooped yet - that is registered from the
// acceptance window. The merge went ahead, marked the way dirty, and the same edge cleared
// its valid bit: an invalid, dirty way, whose stale words were pushed over the memory at
// the next miss of the row (the LAN-flood crashes of 2026-10-29: Mac OS's 2-mod-4 stack,
// the SONIC's interrupts and its DMA invalidations; tb_dmastress.sv). A clean way hit in
// that cycle is not merged: the store drains to memory, the row is gone anyway, and the
// registered st_snooped re-issues the row invalidate. A dirty way is spared by the clear
// (vb_keep) and keeps merging, as in the snooped window.
wire snoop_st_row_now = (COPYBACK != 0) && snoop_wr && !r_row[SB] && (s_addr[SB+3:4] == r_row[SB-1:0]);
wire st_merge = (cst == C_PASS) && st_chk && look_hit && (!st_snooped || hit_dirty) &&
                !(snoop_st_row_now && !hit_dirty) && !m_err;

// the data-array read runs with the acceptance of a cacheable read AND of
// an update-path store (a store carries c_instr = 0, so its row is the
// data bank's)
wire   push_rd   = (cst == C_PUSH) && !p_ph;
wire   look_take = look_hit && ((!look_snooped && !snoop_look_row) || look_dirty);
wire [31:0] data_hway = (r_hway == 2'd0) ? data_q0 : (r_hway == 2'd1) ? data_q1 :
                        (r_hway == 2'd2) ? data_q2 : data_q3;
// (move16line) a line read hit: longword r_beat + 1 of the hit way goes out in C_LOOK (the
// hit's clock, r_beat = 0) and the two C_LRD clocks after it
wire   line_rd   = r_line && (((cst == C_LOOK) && look_take) || ((cst == C_LRD) && (r_beat != 2'd3)));
assign cd_rd_en  = rd_accept | wr_accept_upd | pa_rd | push_rd | line_rd;
assign cd_pair   = rd_accept | wr_accept_upd | pa_rd;   // (mis-one) a lookup reads the pair
assign cd_ridx   = push_rd ? {1'b0, p_set, p_rb[1:0]} :
                   line_rd ? {r_bank, r_row[SB-1:0], r_beat + 2'd1} :
                             {c_instr, a_set, c_addr[3:2]};
// the pushed way's longword, one clock after its address
wire [31:0] p_dsel = (p_way == 2'd0) ? data_q0 : (p_way == 2'd1) ? data_q1 :
                     (p_way == 2'd2) ? data_q2 : data_q3;
wire [21:0] p_tsel = (p_way == 2'd0) ? t_w0 : (p_way == 2'd1) ? t_w1 :
                     (p_way == 2'd2) ? t_w2 : t_w3;
// C_LOOK trusts a hit on a dirty way in a snooped window, as st_merge does
wire look_dirty = (COPYBACK != 0) && !r_row[SB] && dq_eff[hit_way];
// (COPYBACK) a miss's round-robin victim is dirty: it is pushed before the fill (a line
// read allocates nothing: no victim)
wire look_victim_dirty = (COPYBACK != 0) && !r_noalloc && !r_row[SB] && dq_eff[rq];
// (walloc) the first C_PASS clock of a posted copyback store that MISSES: allocate instead of
// draining - with the channel, no drain in flight (the fill must not overtake a store it may
// read; the read path's rule), the window not snooped, and the victim (rq) clean or pushable
wire wal_vdirty = (COPYBACK != 0) && dq_eff[rq];
// (WALLOC 2) the lines of the last four drained copyback store misses
reg  [27:0] wm_a [0:3];
reg   [3:0] wm_v;
reg   [1:0] wm_p;
wire        wm_hit = (wm_v[0] && (wm_a[0] == r_addr[31:4])) || (wm_v[1] && (wm_a[1] == r_addr[31:4])) ||
                     (wm_v[2] && (wm_a[2] == r_addr[31:4])) || (wm_v[3] && (wm_a[3] == r_addr[31:4]));
wire wal_miss   = (COPYBACK != 0) && (cst == C_PASS) && st_chk && st_posted && r_cb && !r_line && !st_merge;
wire wal_start  = (WALLOC != 0) && (COPYBACK != 0) && (FILL_CHANNEL != 0) && wal_miss && !st_snooped &&
                  fill_ok && !dr_active && !(wal_vdirty && walk_busy) && ((WALLOC == 1) || wm_hit);
always @(posedge clk)
	if (!nreset) begin wm_v <= 4'd0; wm_p <= 2'd0; end
	else if (ce && (WALLOC == 2) && wal_miss && !wal_start) begin   // a copyback store miss that drains: its line
		wm_a[wm_p] <= r_addr[31:4]; wm_v[wm_p] <= 1'b1; wm_p <= wm_p + 2'd1;
	end

// dirty bits: set by a copyback store's merge, cleared when the way is
// pushed (or its push fails) and when a fill replaces the line
// (l1-size) ONE row write a clock into dst_ram's port B, the row's other bits from the row read
// (dq_eff: the merge's and C_TAGW's row is r_row, read with the acceptance / the fill; the push's
// is p_set, read on every push clock); the sweep's clear zeroes a data row it writes (the reset
// sweep: old rows of a warm reset; a CINV row was pushed clean first)
wire        dw_pass  = (COPYBACK != 0) && st_merge && r_cb;
wire        dw_perr  = (COPYBACK != 0) && (cst == C_PUSH) && push_out && m_err;
wire        dw_pack  = (COPYBACK != 0) && (cst == C_PUSH) && push_out && m_ack && (p_wb == 2'd3);
wire        dw_tagw  = (COPYBACK != 0) && (cst == C_TAGW) && !r_row[SB];
wire        dw_swp   = (cst == C_SWEEP) && tag_we && !sweep_cnt[SB];
assign dw_we  = ce && (dw_pass | dw_perr | dw_pack | dw_tagw | dw_swp);
assign dw_row = (cst == C_PUSH) ? p_set : (cst == C_SWEEP) ? sweep_cnt[SB-1:0] : r_row[SB-1:0];
assign dw_val = dw_pass ? (dq_eff | (4'd1 << hit_way)) :
                dw_perr ? (dq_eff & ~p_mask) :
                dw_pack ? (dq_eff & ~(4'd1 << p_way)) :
                dw_tagw ? ((dq_eff & ~(4'd1 << r_way)) |
                           ({3'd0, r_wal && !fill_snooped && !snoop_fill_row} << r_way)) :   // (walloc: dirty when validated)
                          4'd0;
wire   st_mergel = (cst == C_MERGEL);                                   // (move16line)
wire [31:0] wline_beat = (r_beat == 2'd1) ? r_wline[95:64] : (r_beat == 2'd2) ? r_wline[63:32] : r_wline[31:0];
assign cd_we     = ((cst == C_FILL) && r_issued && m_ack && !r_noalloc) ? (4'd1 << r_way) :
                   (cst == C_FILLW)                        ? (4'd1 << r_way) :
                   st_merge                                ? (4'd1 << hit_way) :
                   st_mergel                               ? (4'd1 << r_hway) :
                                                             4'd0;
assign cd_widx   = st_merge  ? {1'b0, r_row[SB-1:0], r_addr[3:2]} :
                   st_mergel ? {1'b0, r_row[SB-1:0], r_beat} :
                               {r_bank, r_row[SB-1:0], r_beat};
assign cd_wdat   = st_merge         ? (r_mis ? mis_merge_lo(data_hit_b, r_wdata, r_size, r_off)
                                             : lw_merge(data_hit_b, r_wdata, r_size, r_off)) :
                   st_mergel        ? wline_beat :
                   (cst == C_FILLW) ? fill_beat :
                                      m_rdata;
// (mis-one) a misaligned store's bytes in the next longword, written in the same clock
assign cd_we2    = (st_merge && r_mis) ? (4'd1 << hit_way) : 4'd0;
assign cd_wdat2  = mis_merge_hi(data_hit_hb, r_wdata, r_size, r_off);



always @(posedge clk) begin
	if (!nreset) begin
		// the tag RAM has no reset, so sweep it clear before serving
		// anything: a garbage row would otherwise read back as a hit
		cst <= C_SWEEP;
		sweep_cnt <= 0;
		sweep_all <= 1;
		sweep_vram <= 0; vinv_done <= 0;   // MegaMac (blit-sweep)
		sweep_isel <= 0; sweep_dsel <= 0; cinv_dsw <= 0; ic_escsw <= 0; ic_esc_clr <= 0; wl_imode <= 0; il_chk <= 0;   // (icoh)
		winv_pend <= 0;
		winv_set2 <= 0;
		err_hold <= 0;
		pass_ci_chk <= 0;
		ci_inv_pend <= 0;
		ci_inv_row <= 0;
		st_chk <= 0;
		st_flow <= 0;
		st_posted <= 0;
		st_lat <= 0; mw_v <= 0; mw2_v <= 0; mw_way <= 0; mw_a <= 0; mw2_a <= 0; mw_d <= 0; mw2_d <= 0;
		r_cb <= 0;
		p_set <= 0; p_mask <= 0; p_way <= 0; p_ph <= 0; p_rb <= 0; p_wb <= 0; p_mload <= 0;
		p_req <= 0; p_tag <= 0; p_ret <= P_IDLE;
		wk_chk <= 0; wl_ph <= 0;
		pbuf0 <= 0; pbuf1 <= 0; pbuf2 <= 0; pbuf3 <= 0;
		post_err <= 0;
		r_wdata <= 0;
		r_fc <= 0;
		fill_req <= 0;
		fill_line <= 0;
		dr_active <= 0;
		dr_addr <= 0; dr_wdata <= 0; dr_size <= 0; dr_fc <= 0;
		store_inv_lost <= 0;
		store_inv_set <= 0;
		cinv_done <= 0;
		r_row <= 0; r_tag <= 0; r_word <= 0; r_way <= 0; r_bank <= 0;
		r_beat <= 0; r_issued <= 0; r_addr <= 0; r_size <= 0; r_off <= 0;
		fill_hold <= 0; ack_r <= 0; rdata_r <= 0; r_cwf <= 0;
		fill_hold2 <= 0; r_mis <= 0; r_hway <= 0;
		r_line <= 0; r_noalloc <= 0; r_wline <= 0; rline_r <= 0; lrd_snooped <= 0; dr_line <= 0; dr_wline <= 0;
		r_wal <= 0;
	end
	else if (ce) begin
		ack_r <= 0;
		cinv_done <= 0;
		vinv_done <= 0;
		post_err <= 0;
		ic_esc_clr <= 0;                 // (icoh)
		if (ack_r) il_chk <= 1'b0;       // (icoh) the judged request is over
		// (st-acc) this clock's merge, for the next store's bypass
		mw_v  <= st_merge;           mw_way <= hit_way;
		mw_a  <= {r_row[SB-1:0], r_addr[3:2]};           mw_d  <= cd_wdat;
		mw2_v <= st_merge && r_mis;  mw2_a <= {r_row[SB-1:0], r_addr[3:2] + 2'd1}; mw2_d <= cd_wdat2;
		if (!wk_pend) wk_chk <= 1'b0;
		if (ci_inv) ci_inv_pend <= 0;

		// the decoupled drain completes, or fails, whatever the FSM is
		// doing; a failure is the late error the core cannot restart
		if (dr_active && m_err) begin
			dr_active <= 0;
			post_err  <= 1;
		end
		else if (dr_active && m_ack) dr_active <= 0;

		// A snoop displaced a store's first-set invalidate in its
		// acceptance cycle: remember it and issue it as soon as port B
		// is free.  The second-set (winv) invalidate needs no recording:
		// winv_pend persists until port B actually serves it.  A NEW
		// store is stalled one cycle while a recorded invalidate waits
		// (store_inv's !store_inv_lost term), so the single slot cannot
		// be overwritten.
		if (snoop_wr && (cst == C_IDLE) && c_req && c_write && !ack_r && !ic_esc_go &&
		    !store_inv_lost && !st_upd_ok && !dr_active && !need_push) begin
			store_inv_lost <= 1;
			store_inv_set  <= a_set;
		end
		else if (store_inv_lost && !s_stb)
			store_inv_lost <= 0;

		case (cst)
			C_IDLE: begin
				if (!c_req) err_hold <= 0;
				if (wk_push && !dr_active) begin
					// (COPYBACK) the walker waits on a set with dirty ways
					p_set <= wk_set;
					wl_ph <= 1'b0;
					wl_imode <= 1'b0;
					cst   <= C_WLOOK;
				end
				// (COPYBACK) a sweep and a table walk never overlap: the
				// sweep starts with no walk running (the walker may be
				// waiting for the push above), and no walk starts while
				// it runs (sweep_busy holds walks off)
				// (icoh) the I-checker's escalation: sweep the instruction rows clean (nothing is
				// pushed; the walk rule is kept all the same)
				else if (ic_esc_go) begin
					sweep_cnt <= {1'b1, {SB{1'b0}}};
					sweep_all <= 0; sweep_vram <= 0;
					sweep_isel <= 1'b1; sweep_dsel <= 1'b0;
					ic_escsw <= 1'b1;
					cst <= C_SWEEP;
				end
				else if (cinv_req && !cinv_done && !((COPYBACK != 0) && walk_busy)) begin
					if ((ICOH != 0) && (cinv_dsw || !cinv_dc)) begin
						// (icoh) only the instruction cache, or its data sweep is done: done once the
						// I-checker has judged every write before this instruction
						if (!ic_busy) begin cinv_done <= 1; cinv_dsw <= 0; end
					end
					else begin
					sweep_cnt <= 0;
					sweep_all <= 0;   // honour the cinv_ic/cinv_dc selects
					sweep_vram <= 0;
					sweep_isel <= cinv_ic && (ICOH == 0);   // (icoh: the instruction rows are never swept for a CINV)
					sweep_dsel <= cinv_dc;
					ic_escsw <= 0;
					cst <= C_SWEEP;
					end
				end
				// MegaMac (blit-sweep): the blitter is done - drop the VRAM lines (nothing is
				// pushed, so a walk in progress is no concern)
				else if (vinv_req && !vinv_done) begin
					sweep_cnt <= 0;
					sweep_all <= 0;
					sweep_vram <= 1;
					cst <= C_SWEEP;
				end
				// (COPYBACK) a bypassing access over a dirty set: push the
				// set's dirty ways first, then look at the request again
				else if (need_push) begin
					p_set  <= np_set;
					p_mload <= 1'b1;   // (l1-size) the mask from the set's row, in the push's first clock
					p_ph   <= 1'b0;
					p_rb   <= 3'd0;
					p_req  <= 1'b0;
					p_ret  <= P_IDLE;
					cst    <= C_PUSH;
				end
				// A cache-inhibited hit owes a row invalidate.  Accept
				// NOTHING until it lands.  rd_accept alone gated only the
				// data-RAM read enable, so on paper the FSM could still
				// enter C_LOOK and compare against the not-yet-invalidated
				// tag row using stale data_q.
				//
				// WRITES ARE EXEMPT, and must be.  store_inv asserts
				// combinationally while a store waits in C_IDLE and it
				// blocks ci_inv; holding the store as well made the two
				// block each other with no way out -- a hard wedge, the
				// worst possible failure for a cache.  A store needs no
				// exemption from the guarantee anyway: it never reads
				// data_q, and it clears its own row on acceptance.
				// Exempting it also lets ci_inv fire the moment the FSM
				// leaves C_IDLE.
				//
				// HONEST NOTE: that window could not be demonstrated.
				// ci_inv_pend is raised on the FIRST cycle of C_PASS while
				// the access itself runs to m_ack, so the invalidate lands
				// during the memory latency -- before the FSM can accept
				// anything.  A back-to-back request pair with a port-B
				// stealing snoop swept across the completion (T8) passes
				// with and without this guard.  It is kept as
				// defence-in-depth: it makes the module enforce its own
				// contract instead of depending on the caller inserting a
				// request-low cycle, and it keeps ci_inv_row single-slot
				// so a second CI hit cannot overwrite a pending row and
				// lose its invalidate.  The cost is nil in practice.
				else if (c_req && !ack_r && !err_hold &&
				         (c_write || !ci_inv_pend)) begin
					if (c_write) begin
						if (store_inv_lost) begin
							// port B owes a recorded invalidate: hold the
							// store one cycle so its own invalidate cannot
							// be skipped (the request is level-held)
						end
						else if (dr_active) begin
							// the one drain slot is taken: the next store
							// waits, so stores reach memory in order
						end
						else if (st_upd_ok) begin
							// update path (X3.2): no row invalidate.  The
							// tag row and the four ways' words are read
							// alongside this acceptance (wr_accept_upd);
							// the first C_PASS cycle decides the merge.
							r_row <= a_row;
							r_tag <= a_tag;
							r_addr <= c_addr;
							r_size <= c_size;
							r_off <= c_addr[1:0];
							r_mis <= in_line_mis;
							r_wdata <= c_wdata;
							r_line <= c_line; r_wline <= c_wline;   // (move16line)
							r_fc <= c_fc;
							r_cb <= (COPYBACK != 0) && c_cb && st_post_ok;
							st_chk <= 1;
							st_flow <= 1;
							st_lat <= 1;
							winv_pend <= 0;
							if (st_post_ok) begin
								// acknowledged next cycle; the drain
								// runs from the latched copy
								st_posted <= 1;
								ack_r <= 1;
							end
							cst <= C_PASS;
						end
						else begin
						// write-through.  Port B clears the set this store
						// touches in this acceptance cycle; a store crossing
						// the line owes a second one, taken during the pass
						// wait or in C_WINV.  The transfer itself is issued
						// from C_PASS (see pass_active); a posted store is
						// acknowledged from ack_r in the next cycle.
						winv_set2 <= a_set + 1'b1;
						winv_pend <= write_cross_line;
						r_mis <= 0;
						r_addr <= c_addr;
						r_size <= c_size;
						r_wdata <= c_wdata;
						r_line <= c_line; r_wline <= c_wline;   // (move16line)
						r_fc <= c_fc;
						st_lat <= 1;
						if (st_post_ok) begin
							st_posted <= 1;
							ack_r <= 1;
						end
						cst <= C_PASS;
						end
					end
					else if (bypass) begin
						// A bypassed read needs the port, and it is a
						// serializing access: it waits for a draining
						// store, as the 68040 completes pending writes
						// before a serialized access.
						if (dr_active) begin
						end
						else if (c_line) begin
						// (move16line) a line read that bypasses the cache: four
						// longword beats through the adapter loop, nothing allocated
						r_row <= a_row; r_tag <= a_tag; r_bank <= c_instr;
						r_addr <= c_addr; r_size <= c_size; r_off <= 2'd0; r_mis <= 0;
						r_line <= 1; r_noalloc <= 1; r_beat <= 0; r_issued <= 0;
						cst <= C_FILL;
						end
						else begin
						// the tag row read runs in parallel here too, so
						// a cache-inhibited read can detect and kill a
						// resident line while it bypasses
						r_row <= a_row;
						r_tag <= a_tag;
						pass_ci_chk <= c_nocache && !c_write;
						cst <= C_PASS;
						end
					end
					else begin
						// cacheable read: the tag row read runs in parallel
						r_row <= a_row;
						r_tag <= a_tag;
						r_bank <= c_instr;
						r_addr <= c_addr;
						r_size <= c_size;
						r_off <= c_addr[1:0];
						r_mis <= in_line_mis;
						r_word <= {2'd0, c_addr[3:2]};
						r_line <= c_line; r_noalloc <= c_line; r_beat <= 0; lrd_snooped <= 0;   // (move16line)
						cst <= C_LOOK;
					end
				end
			end

			C_PASS: begin
				// the second-set invalidate clears only when port B truly
				// served it; a snoop or a recorded first-set replay owns
				// the port this cycle and winv stays pending
				if (!s_stb && !store_inv_lost) winv_pend <= 0;
				if (pass_ci_chk) begin
					pass_ci_chk <= 0;
					if (look_hit) begin
						ci_inv_pend <= 1;
						ci_inv_row  <= r_row;
					end
				end
				if (st_chk) begin
					// the merge itself is st_merge (combinational, this
					// cycle).  A snooped window means the compare cannot
					// be trusted: fall back to the row invalidate through
					// the recorded slot -- free here, because a store is
					// accepted only while that slot is empty.
					st_chk <= 0;
					if (st_snooped) begin
						store_inv_lost <= 1;
						store_inv_set  <= r_row[SB-1:0];
					end
				end
				if (st_merge) r_hway <= hit_way;      // (move16line) for C_MERGEL
				if (st_posted && r_cb && st_merge) begin
					// (COPYBACK) the store hit a line of a copyback page:
					// it merged and the line is dirty; memory is not written
					st_posted <= 0;
					st_flow   <= 0;
					st_lat    <= 0;
					r_cb      <= 0;
					r_beat    <= 2'd1;
					cst <= r_line ? C_MERGEL : C_IDLE;   // (move16line: the line's other three longwords)
				end
				else if (wal_start) begin
					// (walloc) fetch the line, merge the store on arrival, dirty: a dirty
					// victim is pushed first (its push clears db; the fill overwrites it)
					r_cb <= 0; r_wal <= 1; r_noalloc <= 0; r_way <= rq; r_beat <= 0; r_issued <= 0; r_bank <= 1'b0;
					st_posted <= 0; st_flow <= 0; st_lat <= 0;
					if (wal_vdirty) begin
						p_set  <= r_row[SB-1:0];
						p_mask <= 4'd1 << rq;
						p_way  <= rq;
						p_mload <= 1'b0;
						p_ph   <= 1'b0;
						p_rb   <= 3'd0;
						p_req  <= 1'b0;
						p_ret  <= P_WAL;
						cst    <= C_PUSH;
					end
					else begin
						fill_req <= 1;
						cst <= C_FILLC;
					end
				end
				else if (st_posted) begin
					r_cb <= 0;
					// A1-3a: the posted store is handed to the drain in
					// this, its first C_PASS cycle -- the merge above has
					// just landed -- and the FSM is free again.  A
					// line-crossing store's second-row invalidate, if port
					// B has not served it yet, is finished in C_WINV.
					dr_active <= 1;
					dr_addr   <= r_addr;
					dr_wdata  <= r_wdata;
					dr_size   <= r_size;
					dr_fc     <= r_fc;
					dr_line   <= r_line;                     // (move16line)
					dr_wline  <= r_wline;
					st_posted <= 0;
					st_flow   <= 0;
					st_lat    <= 0;
					r_beat    <= 2'd1;
					cst <= (winv_pend && (s_stb || store_inv_lost)) ? C_WINV :
					       (r_line && st_merge) ? C_MERGEL : C_IDLE;
				end
				else if (m_err) begin
					// a passed access faulted: release the bus, but a
					// still-owed invalidate is honoured (invalidating
					// more is always safe under write-through)
					err_hold <= 1;
					if (st_flow) begin
						// the line may hold a store memory never took:
						// drop the row, the store restarts and re-merges
						store_inv_lost <= 1;
						store_inv_set  <= r_row[SB-1:0];
					end
					// a posted store cannot restart: the core has already
					// been acknowledged and has moved on.  Report it as
					// the late error it is (the core halts).
					if (st_posted) post_err <= 1;
					st_posted <= 0;
					st_flow <= 0;
					st_lat <= 0;
					cst <= (winv_pend && (s_stb || store_inv_lost))
					       ? C_WINV : C_IDLE;
				end
				else if (m_ack) begin
					st_posted <= 0;
					st_flow <= 0;
					st_lat <= 0;
					cst <= (winv_pend && (s_stb || store_inv_lost))
					       ? C_WINV : C_IDLE;
				end
				// (st-acc) the next store, taken in this clock: the update-path acceptance of C_IDLE,
				// written after the branches above so its latches win over the merged store's exit
				if (pa_ok) begin
					r_row <= a_row;
					r_tag <= a_tag;
					r_addr <= c_addr;
					r_size <= c_size;
					r_off <= c_addr[1:0];
					r_mis <= in_line_mis;
					r_wdata <= c_wdata;
					r_line <= c_line; r_wline <= c_wline;
					r_fc <= c_fc;
					r_cb <= (COPYBACK != 0) && c_cb && st_post_ok;
					st_chk <= 1;
					st_flow <= 1;
					st_lat <= 1;
					winv_pend <= 0;
					st_posted <= 1;
					ack_r <= 1;
					r_beat <= 2'd0;
					cst <= C_PASS;
				end
			end

			C_FERR: begin
				// The core withdraws the faulting request while this
				// state runs, and only C_IDLE used to watch for that.
				// Release the hold here too, or a request raised again
				// before C_IDLE is reached is blocked forever.
				if (!c_req) err_hold <= 0;
				// a free-running snoop owns port B when it fires; retry
				// until this row's invalidate is the one that lands
				if (!snoop_wr) cst <= C_IDLE;
			end

			C_WINV: begin
				if (!s_stb && !store_inv_lost) begin
					winv_pend <= 0;
					cst <= C_IDLE;
				end
			end

			C_SWEEP: begin
				if (sweep_vram) begin
					// MegaMac (blit-sweep; l1-size): one row a clock - row sweep_cnt's tags, dirty
					// and valid bits stand at the RAM outputs (vs_rdy) and its VRAM ways are
					// cleared (vs_wr, port A) while the next row is read; a clock whose port B a
					// clear took reads the row again (vs_rdy falls)
					if (vs_rdy) begin
						sweep_cnt <= sweep_cnt + 1'b1;
						if (sweep_cnt == {1'b0, {SB{1'b1}}}) begin
							sweep_vram <= 0;
							vinv_done <= 1;
							cst <= C_IDLE;
						end
					end
				end
				else if (sweep_push) begin
					// (COPYBACK) the row has dirty ways: push them (once the
					// drain is idle), then clear the row on the way back
					if (!dr_active && !walk_busy) begin
						p_set  <= sweep_cnt[SB-1:0];
						p_mload <= 1'b1;   // (l1-size) the mask from the row (read at sweep_cnt here)
						p_ph   <= 1'b0;
						p_rb   <= 3'd0;
						p_req  <= 1'b0;
						p_ret  <= P_SWEEP;
						cst    <= C_PUSH;
					end
				end
				else if (!cw_stall) begin
				// one row per cycle; port A writes it (see sweep_hit); (l1-size) not while the
				// fast paths' copies hold a displaced write
				sweep_cnt <= sweep_cnt + 1'b1;
				// (icoh) a sweep of the data rows alone ends after them
				if (sweep_cnt == {(SB+1){1'b1}} ||
				    ((ICOH != 0) && !sweep_all && !sweep_isel && (sweep_cnt == {1'b0, {SB{1'b1}}}))) begin
					if (ic_escsw) begin
						ic_escsw <= 0; ic_esc_clr <= 1'b1;             // (icoh) the escalation's sweep: no CINV ends here
					end
					else if (!sweep_all) begin
						if ((ICOH != 0) && ic_busy) cinv_dsw <= 1;    // (icoh) C_IDLE finishes it once the checker is idle
						else cinv_done <= 1;
					end
					sweep_all <= 0;
					cst <= C_IDLE;
				end
				end
			end

			C_WLOOK: begin
				// the set's tags arrive the clock after p_set (wl_ph)
				if (!wl_ph)
					wl_ph <= 1'b1;
				else begin
					if ((ICOH != 0) && wl_imode) begin
						il_chk <= 1'b1; wl_imode <= 1'b0;   // (icoh) judged: the held miss comes round with il_chk set
					end
					else wk_chk <= 1'b1;
					if (wl_match != 4'd0) begin
						p_mask <= wl_match;
						p_way  <= low_way(wl_match);
						p_mload <= 1'b0;
						p_ph   <= 1'b0;
						p_rb   <= 3'd0;
						p_req  <= 1'b0;
						p_ret  <= P_IDLE;
						cst    <= C_PUSH;
					end
					else
						cst <= C_IDLE;
				end
			end

			C_PUSH: begin
				if (p_mload) begin
					// (l1-size) the set's dirty ways come with the row read at p_set (the clock
					// before read it - C_IDLE's request row, the sweep's row - or this one does);
					// the first longword's address goes out meanwhile, as without the load
					if (dq_rowb == {1'b0, p_set}) begin
						p_mload <= 1'b0;
						p_mask  <= dq_eff;
						p_way   <= low_way(dq_eff);
						if (dq_eff == 4'd0)   // (cannot happen: dsum said so and only a push clears; be safe)
							cst <= (p_ret == P_LOOK) ? C_LOOK : (p_ret == P_SWEEP) ? C_SWEEP : (p_ret == P_WAL) ? C_WALGO : C_IDLE;
						else p_rb <= p_rb + 3'd1;
					end
				end
				else if (!p_ph) begin
					// read the way's four longwords: the address of
					// longword p_rb goes out, the one before arrives
					p_rb <= p_rb + 3'd1;
					case (p_rb)
						3'd1: pbuf0 <= p_dsel;
						3'd2: pbuf1 <= p_dsel;
						3'd3: pbuf2 <= p_dsel;
						3'd4: pbuf3 <= p_dsel;
						default: ;
					endcase
					if (p_rb == 3'd4) begin
						p_tag <= p_tsel;
						p_ph  <= 1'b1;
						p_wb  <= 2'd3;                // (lat3) the line goes out whole: one ack ends the way
						p_req <= 1'b1;
					end
				end
				else if (p_req && m_err) begin
					// a write-back cannot be restarted: the late error
					// the core halts on (post_err), and the push is over
					p_req    <= 1'b0;
					post_err <= 1'b1;
					p_mask   <= 4'd0;
					cst <= (p_ret == P_LOOK) ? C_LOOK : (p_ret == P_SWEEP) ? C_SWEEP : (p_ret == P_WAL) ? C_WALGO : C_IDLE;
				end
				else if (p_req && m_ack) begin
					p_req <= 1'b0;
					if (p_wb == 2'd3) begin
						// the way is clean (db): the next dirty way, or back
						if ((p_mask & ~(4'd1 << p_way)) == 4'd0) begin
							p_mask <= 4'd0;
							cst <= (p_ret == P_LOOK) ? C_LOOK : (p_ret == P_SWEEP) ? C_SWEEP : (p_ret == P_WAL) ? C_WALGO : C_IDLE;
						end
						else begin
							p_mask <= p_mask & ~(4'd1 << p_way);
							p_way  <= low_way(p_mask & ~(4'd1 << p_way));
							p_ph   <= 1'b0;
							p_rb   <= 3'd0;
						end
					end
					else p_wb <= p_wb + 2'd1;
				end
				else if (!p_req) p_req <= 1'b1;   // after the gap clock
			end

			C_LOOK: begin
				if (look_take && r_line) begin
					// (move16line) a line read hit: longword 0 is here, 1..3 follow
					// one a clock (line_rd issues the next read; C_LRD takes them)
					rdata_r <= data_hit;
					r_hway  <= hit_way;
					r_beat  <= 2'd1;
					lrd_snooped <= snoop_look_row;
					cst <= C_LRD;
				end
				else if (look_take) begin
					// all four ways were read alongside the tags, so the
					// hit completes here: two cycles request-to-ack
					// (mis-one: the next longword came with it)
					rdata_r <= r_mis ? mis_extract(data_hit, data_hit_h, r_size, r_off)
					                 : lw_extract(data_hit, r_size, r_off);
					ack_r <= 1;
					cst <= C_IDLE;
				end
				else begin
					r_way <= rq;   // round-robin victim
					r_beat <= 0;
					r_issued <= 0;
					if ((ICOH != 0) && r_bank && !r_noalloc && dsum[r_row[SB-1:0]] && !il_chk) begin
						// (icoh) an instruction miss over a set with dirty data ways: is the line one of
						// them? C_WLOOK in I mode reads the data row and pushes it if so; either way the
						// held request comes round through C_IDLE with il_chk set (the row re-read)
						if (!dr_active && !walk_busy) begin
							p_set <= r_row[SB-1:0]; wl_ph <= 1'b0; wl_imode <= 1'b1;
							cst <= C_WLOOK;
						end
					end
					else if (dr_active && !(FILL_CHANNEL != 0 && fill_ok && !look_victim_dirty &&
					                   (dr_addr[31:4] != r_addr[31:4]))) begin
						// a miss waits here for the draining store: the
						// tag row keeps being read at the held address, a
						// snoop meanwhile forces the miss it would have
						// forced anyway, and memory order is preserved
						// (the fill cannot overtake the store it may be
						// reading)
						// MegaMac 2026-10-30 (move16line): unless the fill takes the
						// channel (the drain owns the master; a channel fill does not
						// touch it) and reads ANOTHER line - it cannot overtake what it
						// reads then, and a MOVE16's source miss no longer waits for
						// its predecessor's destination line to leave the island
					end
					else if (look_victim_dirty) begin
						// (COPYBACK) the victim is dirty: push it, then
						// come back here (still a miss, now a clean victim);
						// not while a table walk owns the master port
						// (move16line: a line read allocates nothing - no victim)
						if (!walk_busy) begin
						p_set  <= r_row[SB-1:0];
						p_mask <= 4'd1 << rq;
						p_way  <= rq;
						p_mload <= 1'b0;
						p_ph   <= 1'b0;
						p_rb   <= 3'd0;
						p_req  <= 1'b0;
						p_ret  <= P_LOOK;
						cst    <= C_PUSH;
						end
					end
					else if (FILL_CHANNEL != 0 && fill_ok) begin
						// A1: the whole line over the fill channel
						fill_req <= 1;
						cst <= C_FILLC;
					end
					else cst <= C_FILL;
				end
			end

			C_FILLC: begin
				// The channel answers with the whole line, or with an
				// error.  Nothing has touched the victim way yet, so an
				// error leaves nothing to clean up; C_FERR is taken
				// anyway so the abandoned request is released on the
				// one path that already knows how (err_hold, the row
				// invalidate is idempotent).
				if (fill_err && r_wal) begin
					// (walloc) nothing written yet, nothing to answer: the store drains instead
					fill_req <= 0; r_wal <= 0;
					dr_active <= 1; dr_addr <= r_addr; dr_wdata <= r_wdata; dr_size <= r_size; dr_fc <= r_fc;
					dr_line <= 1'b0; dr_wline <= r_wline;
					cst <= C_IDLE;
				end
				else if (fill_err) begin
					fill_req <= 0;
					err_hold <= 1;
					cst <= C_FERR;
				end
				else if (fill_ack && r_noalloc) begin
					// (move16line) a line read: the payload is the answer, nothing
					// is allocated, the FSM is free at once
					fill_req <= 0;
					rdata_r  <= fill_data[127:96];
					rline_r  <= fill_data[95:0];
					ack_r <= 1;
					cst <= C_IDLE;
				end
				else if (fill_ack) begin
					fill_req <= 0;
					fill_line <= r_wal ? wal_merge(fill_data, r_wdata, r_size, r_addr[3:0]) : fill_data;   // (walloc: the store's bytes in)
					r_beat <= 0;
					cst <= C_FILLW;
					// MegaMac 2026-12-12 (cwf, L2/SDRAM latency round 2): CRITICAL WORD FIRST - the
					// whole line is here, so the request is answered NOW from the channel's payload;
					// the four beats into the way and the tag write (C_FILLW, C_TAGW) follow as before
					// and the next request waits for C_IDLE as before. A walloc fill answers nothing.
					if (!r_wal) begin
						rdata_r <= r_mis ? mis_extract(fill_data[127 - 32 * r_addr[3:2] -: 32], fill_data[127 - 32 * (r_addr[3:2] + 2'd1) -: 32], r_size, r_off)
						                 : lw_extract(fill_data[127 - 32 * r_addr[3:2] -: 32], r_size, r_off);
						ack_r <= 1;
						r_cwf <= 1;
					end
				end
			end

			C_WALGO: begin
				// (walloc) the victim is pushed (or the push failed: the core halts on post_err
				// anyway): the store's line fill, if the channel still serves, else the drain
				if (fill_ok && !post_err) begin
					fill_req <= 1;
					cst <= C_FILLC;
				end
				else begin
					r_wal <= 0;
					dr_active <= 1; dr_addr <= r_addr; dr_wdata <= r_wdata; dr_size <= r_size; dr_fc <= r_fc;
					dr_line <= 1'b0; dr_wline <= r_wline;
					cst <= C_IDLE;
				end
			end

			C_FILLW: begin
				// one longword per cycle into the victim way (cd_we);
				// the tag write in C_TAGW validates the line, or not, by
				// the same fill_snooped rule as the adapter path
				if (r_beat == r_addr[3:2]) fill_hold <= fill_beat;
				if (r_beat == r_addr[3:2] + 2'd1) fill_hold2 <= fill_beat;
				if (r_beat == 2'd3) cst <= C_TAGW;
				else r_beat <= r_beat + 2'd1;
			end

			C_FILL: begin
				if (m_err) begin
					// 5.4: abandon the fill.  The incoming line is
					// never validated (only C_TAGW validates it), but
					// the beats already written landed in the VICTIM
					// way, whose old tag and valid bit are still live
					// -- so the evicted line would keep hitting over
					// corrupted data.  C_FERR invalidates the row
					// before anything can look at it.  err_hold keeps
					// the still-asserted request from being
					// re-accepted before the core withdraws it.
					r_issued <= 0;
					err_hold <= 1;
					cst <= C_FERR;
				end
				else if (!r_issued) r_issued <= 1;
				else if (m_ack && r_noalloc) begin
					// (move16line) a line read's beats into the answer, not the way
					case (r_beat)
						2'd0: rdata_r <= m_rdata;
						2'd1: rline_r[95:64] <= m_rdata;
						2'd2: rline_r[63:32] <= m_rdata;
						default: rline_r[31:0] <= m_rdata;
					endcase
					r_issued <= 0;
					if (r_beat == 2'd3) begin ack_r <= 1; cst <= C_IDLE; end
					else r_beat <= r_beat + 2'd1;
				end
				else if (m_ack) begin
					// the data RAM write runs in parallel (cd_we)
					if (r_beat == r_addr[3:2]) fill_hold <= m_rdata;
					if (r_beat == r_addr[3:2] + 2'd1) fill_hold2 <= m_rdata;
					r_issued <= 0;
					if (r_beat == 2'd3) cst <= C_TAGW;
					else r_beat <= r_beat + 2'd1;
				end
			end

			C_LRD: begin
				// (move16line) longword r_beat of the hit way arrives (read a clock ago)
				case (r_beat)
					2'd1: rline_r[95:64] <= data_hway;
					2'd2: rline_r[63:32] <= data_hway;
					default: rline_r[31:0] <= data_hway;
				endcase
				if (snoop_fill_row) lrd_snooped <= 1;
				if (r_beat != 2'd3) r_beat <= r_beat + 2'd1;
				else if ((lrd_snooped || snoop_fill_row) && !((COPYBACK != 0) && !r_row[SB] && dq_eff[r_hway])) begin
					// a snoop (a DMA write) hit the row meanwhile: the line as read may
					// predate it - take it from memory instead (no allocation).
					// MegaMac 2026-12-07 (lrd-dirty): NOT when the hit way is DIRTY - its copy is the
					// newest there is (a DMA write to the line itself pushes and invalidates it through
					// the coherency handshake first; the snoop was to another line of the row), and
					// memory's copy predates it: pfstress nopush +dma+irq copied a stale line into
					// buffer B that way (found with second-touch walloc, which shifted the timing into
					// the window; the hole is move16line's, on the board since 2026-10-30)
					r_beat <= 0; r_issued <= 0;
					if (FILL_CHANNEL != 0 && fill_ok) begin fill_req <= 1; cst <= C_FILLC; end
					else cst <= C_FILL;
				end
				else begin
					ack_r <= 1;
					cst <= C_IDLE;
				end
			end

			C_MERGEL: begin
				// (move16line) longwords 1..3 of a line store merge into the hit way (cd_we);
				// a posted drain, if any, runs on meanwhile
				if (r_beat == 2'd3) cst <= C_IDLE;
				else r_beat <= r_beat + 2'd1;
			end

			C_TAGW: begin
				// the tag row write runs in parallel (tag_we): new tag,
				// its valid bit, and the advanced round robin
				rdata_r <= r_mis ? mis_extract(fill_hold, fill_hold2, r_size, r_off)
				                 : lw_extract(fill_hold, r_size, r_off);
				if (r_wal) begin
					// (walloc) the store was acknowledged at its acceptance; a fill the snoop
					// spoiled is not validated (tag_we) and holds the store's bytes nowhere
					// else: drain it then
					r_wal <= 0;
					if (fill_snooped || snoop_fill_row) begin
						dr_active <= 1; dr_addr <= r_addr; dr_wdata <= r_wdata; dr_size <= r_size; dr_fc <= r_fc;
						dr_line <= 1'b0; dr_wline <= r_wline;
					end
				end
				else if (!r_cwf) ack_r <= 1;   // (cwf: the channel fill was answered in C_FILLC)
				r_cwf <= 0;
				cst <= C_IDLE;
			end

			default: cst <= C_IDLE;
		endcase
	end
end

//---------------------------------------------------------------------------
// instruction read path (plan M14, IFP = 1)
//---------------------------------------------------------------------------
// The FSM above serves one request at a time and answers a hit two clocks
// after accepting it, behind a registered request and ahead of a
// request-low clock: four clocks a transfer, and the pipelined core's IF
// needs a longword every clock (PLAN M11.2).  This is a separate read-only
// copy of the INSTRUCTION bank -- its tags, its data and (in flops) its
// valid bits -- written by exactly the writes the main arrays take for
// instruction-bank rows, and read by its own port: the address is taken at
// the enabled edge the requester launches, the answer is decided on the
// block-RAM outputs in the following clock.  Nothing the FSM does changes:
// fills, invalidates, the CINV sweep, the snoop and every store rule are
// the verified machinery and remain the only writers.  The copy can answer
// "hit" only for a line the main arrays hold as well, with two exceptions
// handled here:
//   * a fill writes the victim way's DATA before its tag, so the way being
//     filled is masked for the whole fill (C_FILL/C_FILLC/C_FILLW/C_TAGW/
//     C_FERR) and for the clock after it (the tag copy's read in the edge
//     that writes it may return either tag);
//   * a row invalidate (port B) clears the copy's valid bits in the same
//     edge, and wins over a port-A write to the same row.
// The instruction bank is never snooped and never written by a store (the
// 68040 does not snoop its I-cache on CPU writes), so fills and invalidates
// are its only writers. (icoh: the I-checker's clears come through the same
// port-B path, cw_inv, and icol refuses the hit in the edge of its row's clear.)
generate
if (IFP != 0) begin : g_ifp
	(* ramstyle = "no_rw_check" *) reg [87:0] itag  [0:NSETS-1];
	(* ramstyle = "no_rw_check" *) reg [31:0] idat0 [0:(1<<(SB+2))-1];
	(* ramstyle = "no_rw_check" *) reg [31:0] idat1 [0:(1<<(SB+2))-1];
	(* ramstyle = "no_rw_check" *) reg [31:0] idat2 [0:(1<<(SB+2))-1];
	(* ramstyle = "no_rw_check" *) reg [31:0] idat3 [0:(1<<(SB+2))-1];
	// (l1-size) the copy of the instruction rows' valid bits: the main RAM's writes in order (cw_*)
	(* ramstyle = "no_rw_check" *) reg  [3:0] ivc   [0:NSETS-1];
	reg  [87:0] itag_q;
	reg  [31:0] idat_q0, idat_q1, idat_q2, idat_q3;
	reg   [3:0] ivc_q;
	reg [SB-1:0] f_set;
	reg         icol;      // a write of the copy's row in the launch edge (its read-during-write): no answer
	always @(posedge clk) begin
		if (ce & tag_we & tag_widx[SB]) itag[tag_widx[SB-1:0]] <= tag_wdat[87:0];
		if (ce & cd_we[0] & cd_widx[SB+2]) idat0[cd_widx[SB+1:0]] <= cd_wdat;
		if (ce & cd_we[1] & cd_widx[SB+2]) idat1[cd_widx[SB+1:0]] <= cd_wdat;
		if (ce & cd_we[2] & cd_widx[SB+2]) idat2[cd_widx[SB+1:0]] <= cd_wdat;
		if (ce & cd_we[3] & cd_widx[SB+2]) idat3[cd_widx[SB+1:0]] <= cd_wdat;
		if (cw_we & cw_row[SB]) ivc[cw_row[SB-1:0]] <= cw_val;
		if (ce & ifp_en) begin
			itag_q  <= itag[ifp_addr[SB+3:4]];
			idat_q0 <= idat0[ifp_addr[SB+3:2]];
			idat_q1 <= idat1[ifp_addr[SB+3:2]];
			idat_q2 <= idat2[ifp_addr[SB+3:2]];
			idat_q3 <= idat3[ifp_addr[SB+3:2]];
			ivc_q   <= ivc[ifp_addr[SB+3:4]];
			f_set   <= ifp_addr[SB+3:4];
			icol    <= cw_we && (cw_row == {1'b1, ifp_addr[SB+3:4]});
		end
	end
	// the valid bits are the main lookup's (vb): the same writes
	// the way a fill is overwriting, and the clock after the fill ends
	wire fill_st = (cst == C_FILL) || (cst == C_FILLC) || (cst == C_FILLW) ||
	               (cst == C_TAGW) || (cst == C_FERR);
	reg        fm_v;
	reg [SB-1:0] fm_set;
	reg  [1:0] fm_way;
	always @(posedge clk) begin
		if (!nreset) fm_v <= 1'b0;
		else begin
			fm_v   <= fill_st && r_row[SB];
			fm_set <= r_row[SB-1:0];
			fm_way <= r_way;
		end
	end
	wire [3:0] mask_now  = (fill_st && r_row[SB] && r_row[SB-1:0] == f_set) ? (4'd1 << r_way) : 4'd0;
	wire [3:0] mask_prev = (fm_v && fm_set == f_set) ? (4'd1 << fm_way) : 4'd0;
	// (l1-size) the copy as read with the lookup, raw valid bits: a way the copy has not yet seen
	// validated is a miss (the slow path serves it); not while the copy's row was written in the
	// launch edge, and nothing while the reset sweep still zeroes the rows (a warm reset's old bits)
	wire [3:0] vv = ivc_q & ~mask_now & ~mask_prev & {4{!icol && !sweep_all}};
	wire g0 = vv[0] && (itag_q[21:0]  == ifp_ptag);
	wire g1 = vv[1] && (itag_q[43:22] == ifp_ptag);
	wire g2 = vv[2] && (itag_q[65:44] == ifp_ptag);
	wire g3 = vv[3] && (itag_q[87:66] == ifp_ptag);
	assign ifp_thit  = g0 | g1 | g2 | g3;
	assign ifp_rdata = g0 ? idat_q0 : g1 ? idat_q1 : g2 ? idat_q2 : idat_q3;
end else begin : g_noifp
	assign ifp_thit  = 1'b0;
	assign ifp_rdata = 32'd0;
	wire unused_ifp = ifp_en | (|ifp_addr) | (|ifp_ptag);
end
endgenerate

//---------------------------------------------------------------------------
// data read path (plan M14 step 3, IFP = 1)
//---------------------------------------------------------------------------
// The instruction path's copy, for the DATA bank.  The data bank has more
// writers than the instruction bank -- stores merge into it (st_merge) or
// clear a row (port B), and chipset DMA snoops invalidate rows (port B, not
// clock-enabled) -- so besides mirroring every one of them, a lookup is
// refused when any write reaches its SET in the edge that launched it (the
// copy's read and write collide) or in the answer clock (a snoop landing
// while the answer is taken).  Store ORDER is the requester's business: the
// core takes an answer only with no older store in flight.
generate
if (IFP != 0) begin : g_dfp
	(* ramstyle = "no_rw_check" *) reg [87:0] dtag  [0:NSETS-1];
	// MegaMac M8 round 4 (2026-12-05, dfp-mis): each way's copy in two halves, the EVEN
	// longwords of a line (0, 2) and the ODD ones (1, 3), both indexed {set, word[1]}: an
	// access that spans two longwords of one line reads one from each half in the same
	// clock, so the path answers a longword at 1/2/3 mod 4 and a word at 3 mod 4 as well
	// (mis_extract, what C_LOOK2 does a clock later on the slow path). Mac OS keeps its
	// stack at 2 mod 4, and every such pop went through the slot and the FSM: six clocks
	// instead of two (pipe4.s window 17). dfp-cross: a LINE CROSSING (word 3 + word 0 of
	// the next line, inside the page) is served too - a second copy of the tags (dtag2)
	// reads the next set in the same clock, the even half reads that set's word 0, and
	// both lines must hit (in any ways); before, the bus unit split such a read into two
	// words through the FSM, ten clocks, one pop in four on a 2-mod-4 stack. ram_style:
	// Vivado would make a 128 x 32 array distributed RAM.
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat0e [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat0o [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat1e [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat1o [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat2e [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat2o [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat3e [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check", ram_style = "block" *) reg [31:0] ddat3o [0:(1<<(SB+1))-1];
	(* ramstyle = "no_rw_check" *) reg [87:0] dtag2 [0:NSETS-1];   // (dfp-cross) the same tags, read at the next set
	// (l1-size) two copies of the data rows' valid bits, read at the set and at the next one
	(* ramstyle = "no_rw_check" *) reg  [3:0] dvc1  [0:NSETS-1];
	(* ramstyle = "no_rw_check" *) reg  [3:0] dvc2  [0:NSETS-1];
	reg  [87:0] dtag_q, dtag2_q;
	reg  [31:0] dq0e, dq0o, dq1e, dq1o, dq2e, dq2o, dq3e, dq3o;
	reg   [3:0] dvc1_q, dvc2_q;
	reg [SB-1:0] g_set, g_set2;
	reg   [1:0] g_size, g_off;
	reg         g_col, g_col2;
	reg         g_odd;     // (dfp-mis) the access starts in an odd longword of its line
	reg         g_two;     // ... and spans two longwords
	reg         g_x;       // ... the second of which is word 0 of the next line (dfp-cross)
	wire [SB-1:0] l_set  = dfp_addr[SB+3:4];
	wire [SB-1:0] l_set2 = l_set + 1'b1;
	wire  [1:0] l_wd   = dfp_addr[3:2];
	wire        l_two  = ((dfp_size == `AP040_SZ_L) && (dfp_addr[1:0] != 2'b00)) ||
	                     ((dfp_size == `AP040_SZ_W) && (dfp_addr[1:0] == 2'b11));
	wire        l_x    = l_two && (l_wd == 2'd3);
	// longwords k and k + 1 of the set: the even half holds the even one of the pair at
	// {set, k[1] | k[0]} (k = 0 -> 0, k = 1 -> 2, k = 2 -> 2), the odd half the odd one at
	// {set, k[1]}; a crossing pairs word 3 with word 0 of the next set
	wire [SB:0] l_ie  = l_x ? {l_set2, 1'b0} : {l_set, l_wd[1] | l_wd[0]};
	wire [SB:0] l_io  = {l_set, l_wd[1]};
	// a write of the data bank's set l_set in this edge
	wire w_tag = ce & tag_we & !tag_widx[SB];
	// (l1-size) the valid copies' write this edge (the stream: a clear, a tag write, the VRAM sweep)
	wire w_vc  = cw_we & !cw_row[SB];
	// MegaMac M8 round 4 (dfp-col, 2026-12-05): a DATA write collides with a lookup only when it
	// writes the very index the lookup reads, in the launch edge (the copy's read-during-write
	// of one address); a write to another longword of the set leaves the captured data right, and
	// a write in the ANSWER clock is a store that was still in the FIFO when the lookup was
	// launched - the bus unit's overlap test has judged it (no overlap: the data stands; overlap:
	// the read was never fast). The set-wide test refused the read after a chained store's merge
	// (Speedometer's CPU test: cmpm.w / swap / cmpm.w, four clocks a swap, the board's 1.73 ->
	// 1.56). Tag writes, invalidates and the VRAM sweep stay set-wide: they change what hits.
	wire w_dat_e = ce & (|cd_wee) & !cd_widx[SB+2];   // the even half's write this edge (cd_wie) ...
	wire w_dat_o = ce & (|cd_weo) & !cd_widx[SB+2];   // ... and the odd half's (cd_wio)
	// MegaMac 2026-12-27 (icoh, found by the stale suite's p1 once lines survive a cpusha): a MOVE16
	// line store that HITS lands its longwords 1..3 over the three C_MERGEL clocks after the
	// posted store was acknowledged and popped from the bus unit's FIFO - nothing pends against a
	// read of that line any more, and a lookup launched or answered meanwhile read the copies'
	// OLD longwords (every other store's data is in the arrays a clock after it leaves the FIFO,
	// which the rules below assume). No answer while a line store's beats are landing.
	wire mergel_act = (st_merge && r_line) || (cst == C_MERGEL);
	always @(posedge clk) begin
		if (w_tag) begin dtag[tag_widx[SB-1:0]] <= tag_wdat[87:0]; dtag2[tag_widx[SB-1:0]] <= tag_wdat[87:0]; end
		if (w_vc)  begin dvc1[cw_row[SB-1:0]] <= cw_val; dvc2[cw_row[SB-1:0]] <= cw_val; end
		// the data bank's writes, the misaligned store's second longword included (mis-one: cd_wee/cd_weo
		// are the muxed single write ports; a store is the data bank's, cd_widx[SB+2] = 0)
		if (ce & cd_wee[0] & !cd_widx[SB+2]) ddat0e[cd_wie[SB:0]] <= cd_wde;
		if (ce & cd_weo[0] & !cd_widx[SB+2]) ddat0o[cd_wio[SB:0]] <= cd_wdo;
		if (ce & cd_wee[1] & !cd_widx[SB+2]) ddat1e[cd_wie[SB:0]] <= cd_wde;
		if (ce & cd_weo[1] & !cd_widx[SB+2]) ddat1o[cd_wio[SB:0]] <= cd_wdo;
		if (ce & cd_wee[2] & !cd_widx[SB+2]) ddat2e[cd_wie[SB:0]] <= cd_wde;
		if (ce & cd_weo[2] & !cd_widx[SB+2]) ddat2o[cd_wio[SB:0]] <= cd_wdo;
		if (ce & cd_wee[3] & !cd_widx[SB+2]) ddat3e[cd_wie[SB:0]] <= cd_wde;
		if (ce & cd_weo[3] & !cd_widx[SB+2]) ddat3o[cd_wio[SB:0]] <= cd_wdo;
		if (ce & dfp_en) begin
			dtag_q  <= dtag[l_set];
			dtag2_q <= dtag2[l_set2];
			dvc1_q  <= dvc1[l_set];
			dvc2_q  <= dvc2[l_set2];
			dq0e <= ddat0e[l_ie]; dq0o <= ddat0o[l_io];
			dq1e <= ddat1e[l_ie]; dq1o <= ddat1o[l_io];
			dq2e <= ddat2e[l_ie]; dq2o <= ddat2o[l_io];
			dq3e <= ddat3e[l_ie]; dq3o <= ddat3o[l_io];
			g_set   <= l_set;
			g_set2  <= l_set2;
			g_size  <= dfp_size;
			g_off   <= dfp_addr[1:0];
			g_odd   <= l_wd[0];
			g_two   <= l_two;
			g_x     <= l_x;
			g_col   <= (w_tag && tag_widx[SB-1:0] == l_set) ||
			           (w_vc && cw_row[SB-1:0] == l_set) ||        // (l1-size) a clear, a validation, the VRAM sweep
			           (w_dat_e && cd_wie[SB:0] == l_ie) ||        // (dfp-col) the lookup's own two indices
			           (w_dat_o && cd_wio[SB:0] == l_io) ||
			           mergel_act;                                  // (icoh) a line store's beats are landing
			g_col2  <= (w_tag && tag_widx[SB-1:0] == l_set2) ||
			           (w_vc && cw_row[SB-1:0] == l_set2);         // (the data indices are in g_col)
		end
	end
	// the valid bits are the main lookup's (vb): the same writes
	wire fill_d = ((cst == C_FILL) || (cst == C_FILLC) || (cst == C_FILLW) ||
	               (cst == C_TAGW) || (cst == C_FERR)) && !r_row[SB];
	reg        dm_v;
	reg [SB-1:0] dm_set;
	reg  [1:0] dm_way;
	always @(posedge clk) begin
		if (!nreset) dm_v <= 1'b0;
		else begin
			dm_v   <= fill_d;
			dm_set <= r_row[SB-1:0];
			dm_way <= r_way;
		end
	end
	wire [3:0] dmask_now  = (fill_d && r_row[SB-1:0] == g_set) ? (4'd1 << r_way) : 4'd0;
	wire [3:0] dmask_prev = (dm_v && dm_set == g_set) ? (4'd1 << dm_way) : 4'd0;
	wire       d_busy_now = (w_vc && cw_row[SB-1:0] == g_set) ||     // (l1-size) the copies' write; (dfp-col: no data term)
	                        (w_tag && tag_widx[SB-1:0] == g_set) ||
	                        mergel_act;                               // (icoh) a line store's beats are landing
	// (l1-size) the copy as read with the lookup, raw valid bits (a dirty way whose row a clear hit is
	// the slow path's until its row is written again); nothing while the reset sweep runs
	wire [3:0] dvv = dvc1_q & ~dmask_now & ~dmask_prev & {4{!sweep_all}};
	wire e0 = dvv[0] && (dtag_q[21:0]  == dfp_ptag);
	wire e1 = dvv[1] && (dtag_q[43:22] == dfp_ptag);
	wire e2 = dvv[2] && (dtag_q[65:44] == dfp_ptag);
	wire e3 = dvv[3] && (dtag_q[87:66] == dfp_ptag);
	// (dfp-cross) the next line, in the same page: its tag is the first's, plus one when
	// the set wrapped (address bit 10 is in the tag); the same masks and collisions for its set
	// (l1-size: the tag is [31:10] whatever the index width, so the carry into it is address bits 9:4 wrapping)
	wire [21:0] ptag2 = dfp_ptag + {21'd0, (g_set[5:0] == 6'd63)};
	wire [3:0] dmask_now2  = (fill_d && r_row[SB-1:0] == g_set2) ? (4'd1 << r_way) : 4'd0;
	wire [3:0] dmask_prev2 = (dm_v && dm_set == g_set2) ? (4'd1 << dm_way) : 4'd0;
	wire       d_busy_now2 = (w_vc && cw_row[SB-1:0] == g_set2) ||
	                         (w_tag && tag_widx[SB-1:0] == g_set2);
	wire [3:0] dvv2 = dvc2_q & ~dmask_now2 & ~dmask_prev2 & {4{!sweep_all}};
	wire f0 = dvv2[0] && (dtag2_q[21:0]  == ptag2);
	wire f1 = dvv2[1] && (dtag2_q[43:22] == ptag2);
	wire f2 = dvv2[2] && (dtag2_q[65:44] == ptag2);
	wire f3 = dvv2[3] && (dtag2_q[87:66] == ptag2);
	wire hit2 = (f0 | f1 | f2 | f3) && !g_col2 && !d_busy_now2;
	// (findings/storebuf/plan.md) not while a store still owes an
	// invalidate: its second line's (winv) or one a snoop displaced
	// (store_inv_lost).  The data bank may hold the line the store changed.
	assign dfp_thit  = (e0 | e1 | e2 | e3) && !g_col && !d_busy_now &&
	                   !store_inv_lost && !winv_pend && (cst != C_WINV) &&
	                   !(vinv_req && !vinv_done) &&   // MegaMac (blit-sweep): a VRAM line may be stale until the sweep
	                   (!g_x || hit2);                // (dfp-cross) a line crossing: the next line must hit too
	// (dfp-mis) the hit way's longword the access starts in (dw0) and the next one (dw1;
	// dfp-cross: word 0 of the next line, from ITS hit way, in the even half)
	wire [31:0] dw0 = e0 ? (g_odd ? dq0o : dq0e) : e1 ? (g_odd ? dq1o : dq1e) :
	                  e2 ? (g_odd ? dq2o : dq2e) : (g_odd ? dq3o : dq3e);
	wire [31:0] dw1 = g_x ? (f0 ? dq0e : f1 ? dq1e : f2 ? dq2e : dq3e) :
	                  e0 ? (g_odd ? dq0e : dq0o) : e1 ? (g_odd ? dq1e : dq1o) :
	                  e2 ? (g_odd ? dq2e : dq2o) : (g_odd ? dq3e : dq3o);
	assign dfp_rdata = g_two ? mis_extract(dw0, dw1, g_size, g_off) : lw_extract(dw0, g_size, g_off);
end else begin : g_nodfp
	assign dfp_thit  = 1'b0;
	assign dfp_rdata = 32'd0;
	wire unused_dfp = dfp_en | (|dfp_addr) | (|dfp_size) | (|dfp_ptag);
end
endgenerate

endmodule
