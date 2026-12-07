//--------------------------------------------------------------------------//
// AP040_PIPE - MC68040-style pipelined core                                //
//                                                                          //
// ap040_pipe_bcu.v - bus controller: one memory port for IF, EA-fetch and  //
// the stores WB commits (Minimig plan M5)                                  //
//                                                                          //
// Memory side: the reference core's request port (lib/AP68040 ap040_core.v //
// mem_*): mem_req with {write, instr, size, addr, wdata, fc} held stable   //
// until mem_ack (a one-clock pulse, mem_rdata valid with it); mem_req is   //
// dropped in the ack clock, so it is low at the next enabled edge before  //
// a new request ("Changing an address while req remains asserted can make  //
// a completed request look like a duplicate transaction", ap040_core.v    //
// S_EPF_GAP).  Everything runs on the core's clock enable (the Minimig    //
// kernel is gated by clkena, ap040_tg68k_compat.v).                        //
//                                                                          //
// Clients:                                                                 //
//   stores  WB's committed store enters a posted-store FIFO (SB_N deep);   //
//           sb_full makes WB hold the store.  Stores go first: they are    //
//           older than any read outstanding.                               //
//   data    EA-fetch's read (rd_req a one-clock pulse, one outstanding),   //
//           answered by rd_ack.  It waits until every older store is in   //
//           memory: none in the FIFO, none committing in WB, none in EX    //
//           (older_st) -- so a read never needs store forwarding here.     //
//   fetch   IF's request (f_req held until f_gnt), answered by f_ack.      //
//           Lowest priority.                                               //
//                                                                          //
// mem_flt (an access error, M6) ends the transfer like an ack; rd_err /    //
// f_err flag the answer.  A store's error is fatal (st_err: nothing can be //
// restarted -- the reference's post_err).                                  //
//                                                                          //
// With translation on (tc_e), a data transfer that crosses a page boundary //
// is issued one byte at a time, most significant first, so each byte is   //
// translated through its own page (the reference's S_MRD_B/S_MWR_B,        //
// ap040_core.v; M68040UM 3.5 -- a misaligned operand's pieces are separate //
// accesses).  A fault on any byte ends the transfer with the error; the   //
// requester reports the transfer's first byte as FA, as the reference.    //
//--------------------------------------------------------------------------//

`include "ap040_pipe_defs.svh"

module ap040_pipe_bcu
	import ap040_pipe_pkg::*;
#(
	parameter SB_N = 4,
	// 0: synchronous stores -- WB holds a store until memory has taken it, so
	//    an access error on it is precise (M6; the reference core's stores are
	//    synchronous at the core too).  1: posted through the SB_N FIFO; an
	//    error on a posted store is fatal (st_err, the reference's post_err).
	parameter POST = 0,
	// (POST = 0) 1: WB's synchronous store completes the clock AFTER memory
	// acknowledges it (st_done & co. are registered).  The acknowledge is a
	// clk_114 signal registered on the edge right before the core's clk_38
	// edge (TG68K.vhd x_ack_r), and through st_done it reached WB's hold, EX's
	// stall and the whole stall chain back to IF's request -- 8.8 ns, the
	// design's one structural timing family (PLAN M11.1).  Registering it
	// ends that family at this module's flip-flops, for one clock per store.
	parameter DONE_REG = 0,
	// (POST = 0) 1: mixed stores (findings/storebuf/plan.md).  A store WB
	// hands over with sp_v is POSTED: it enters the SB_N FIFO and WB is
	// released while there is room (sb_full).  A store on st_v is SYNC, as
	// with MIX = 0, and goes out only once the FIFO is empty (the posted ones
	// are older).  The core posts only stores that cannot fault (RAM window,
	// translation off); a bus error on one is fatal (st_err).  0: the FIFO
	// is never used and everything is as before, clock for clock.
	parameter MIX = 0,
	// MegaMac M8 round 5 (st-acc, 2026-12-06; with POST): the memory side says in the SAME clock
	// that it took the store on the port (mem_acc, the data cache's c_acc), and the FIFO's next
	// store is presented at the next edge - the issue pointer sb_ip runs ahead of the pop (sb_rp,
	// on the ack), st_out counts the stores taken and not yet acknowledged. A store a clock on
	// hits. A split store (pieces) waits until nothing is outstanding and runs the old way, with
	// the request dropped for the clock after each piece's accept (the cache would take a piece
	// still on the port twice). 0: the two-clock chain of round 4 (the next store on the ack).
	parameter ACC = 0,
	// MegaMac M8 round 5, item C (xst, 2026-12-06; with ACC): a FIFO entry that must be split (a
	// longword crossing a 16-byte line at 2 mod 4 -> two words; an odd word crossing a line or a
	// page crossing -> bytes) is presented as its PIECES in the stream, back to back, each an
	// ordinary stream store (the data cache takes an aligned word or byte like any store), and the
	// entry pops on its last piece's ack: st_out counts pieces, st_pres entries presented whole.
	// Before, such an entry waited until nothing was outstanding and ran its pieces level-held
	// (sp_on, ~10 clocks a crossing push on a 2-mod-4 stack). A posted store's fault is fatal
	// (st_err) either way, so no frame changes. WB's level-held stores (st_v) and reads keep the
	// old split. 0: the old way.
	parameter XST = 1,
	// findings/catchup/plan.md step 1: store-to-load forwarding.  1: at the
	// data read path's lookup, the read is compared with WB's store and the
	// FIFO's, youngest first; if the youngest one it overlaps covers it
	// whole (same FC, not a locked write), fw_ok says so the next clock
	// with the read's value in fw_data, and the core may answer the slot
	// from it (rd_fwd) instead of waiting for the store to reach memory.
	parameter FWD = 0,
	// (findings/catchup/plan.md) 1: a misaligned data transfer is split
	// into aligned pieces -- a longword at 2 mod 4 into two words, any other
	// misaligned word or longword into bytes -- so each piece fits one
	// longword: the cache serves it (a misaligned read bypassed it) and a
	// store updates the line (a misaligned store cleared its row).  The
	// 68040 splits a misaligned operand into several accesses too (M68040UM
	// 7.x).  0: only a page-crossing transfer with translation on is split.
	parameter MISPLIT = 0,
	// MegaMac M8 round 5, item B (rdq2, 2026-12-06): a two-entry read slot - EA-fetch keeps two
	// reads in flight, the answers go back in order.  The data read path's verdict (fast,
	// forwarded) is taken only for a read that is ALONE in the slot (then it is the one looked
	// up last clock); the younger one waits behind the older and goes on the port after it
	// (a lookup is not repeated).  Never a slot answer while a port read is in progress.
	// 0: one entry, as before.
	parameter RDQ = 0
)
(
	input             clk,
	input             nreset,
	input             ce,

	// stores (WB commit)
	input             st_v,       // commits this clock
	input      [31:0] st_addr,
	input       [1:0] st_size,
	input      [31:0] st_data,
	input       [2:0] st_fc,
	input             st_rb,      // (a CAS/CAS2 locked write-back: carried to mem_rb for the benches)
	// MegaMac 2026-10-30 (move16line): the store is a LINE store (MOVE16's destination:
	// 16 bytes at st_addr, aligned; st_data = longword 0, st_dline = longwords 1..3)
	input             st_line,
	input      [95:0] st_dline,
	input             sp_v,       // (MIX) WB posts its store this enabled clock (st_* as for st_v)
	input             sp_wait,    // (MIX) WB holds a store it will post (in the FIFO from the next clock)
	output            sb_full,    // WB must hold a store (POST = 1)
	output            st_done,    // (POST = 0) WB's store completes this clock ...
	output            st_ferr,    // ... with an access error
	output            st_fatc,    // ... from the MMU
	output            sb_busy,    // a posted store is not in memory yet
	input             older_st,   // EX or WB holds a store not yet committed
	// (MIX, findings/storebuf/plan.md stage 2) the data read path's lookup
	// (lk_v: launched this enabled clock, at lk_addr/lk_size): sb_ovl, the
	// next clock, says a store in the FIFO touches one of its longwords
	// (page offset only, addr[11:2]: an alias only costs the fast answer)
	input             lk_v,
	input      [31:0] lk_addr,
	input       [1:0] lk_size,
	input             lk_line,    // (move16line) the lookup is a line read
	output reg        sb_ovl,
	output            k_fifo_o,   // (MIX) the store on the port is the FIFO's
	output            st_sync_ok, // a synchronous store completed whole this clock (no fault, not split)
	output     [31:0] dq_a_o,     // the data read slot's address and size (the core's
	output      [1:0] dq_s_o,     // answer-clock overlap check, PRECISE)
	output            dq_l_o,     // (move16line) ... and it is a line read
	// (FWD) forwarding: the lookup's function code, WB's store as it stands
	// (wbs_ok: one a read may take its bytes from), the verdict, the answer
	input       [2:0] lk_fc,
	// EX's BSR/JSR push (the youngest store; its address and data are EX's
	// input register, not ALU output): a return address the RTS reads
	input             exs_v,
	input      [31:0] exs_addr,
	input      [31:0] exs_data,
	input       [2:0] exs_fc,
	input             wbs_v,
	input             wbs_ok,
	input      [31:0] wbs_addr,
	input       [1:0] wbs_size,
	input             wbs_line,   // (move16line) WB's store is a line store
	input      [31:0] wbs_data,
	input       [2:0] wbs_fc,
	output reg        fw_ok,
	output reg [31:0] fw_data,
	input             rd_fwd,
	// MegaMac M8 round 2 (2026-12-04, fwd2): WB's store against the read WAITING IN THE SLOT,
	// combinational - the store that was in EX when the read issued (its data unknown then,
	// so fw_ok could not take it) is WB's store in the answer clock; if it covers the slot's
	// read whole, the core answers the slot from it (rd_fwd2) instead of waiting for it to
	// reach memory (~12 clocks for a push followed by a load from the same address: the
	// virtual call's `move.l a3,-(a7) / movea.l (a7),a0`, every StuffIt inner loop).
	output            fw2_ok,
	output     [31:0] fw2_data,
	input             rd_fwd2,

	// data reads (EA-fetch)
	input             rd_req,
	input      [31:0] rd_addr,
	input       [1:0] rd_size,
	input       [2:0] rd_fc,
	input             rd_lk,      // a locked RMW's read (the MMU checks W on it)
	// (move16line) a LINE read: 16 bytes at rd_addr (aligned, rd_size SZ_L), answered
	// with rd_data = longword 0 and rd_dline = longwords 1..3; never fast, never split
	input             rd_line,
	output reg        rd_ack,
	output reg [31:0] rd_data,
	output reg [95:0] rd_dline,
	output reg        rd_err,
	// plan M14 step 3: the data read path serves the read in the slot this
	// clock (rd_fast, with its data): it is answered like a completed read
	// and never goes on the port.  Tie low without the path.
	input             rd_fast,
	input      [31:0] rd_fast_data,
	// (findings/loadstore/plan.md step 1, LDX) the answer the slot read gets
	// THIS clock if it is answered without the port -- the value rd_data
	// takes at this edge -- and whether it is (combinational, for EA-fetch's
	// late-operand dispatch: data path only, never a stall condition)
	output            rd_fast_now,
	output     [31:0] rd_data_c,
	// (RDQ) RE-LOOKUP: the head's lookup verdict could not be used (it arrived while an older
	// read was in front of it or on the port, or its request met a re-lookup), so the core is
	// asked to look it up again - this clock, at relk_a/relk_s/relk_fc, in place of a new
	// request's lookup (which then gets its own re-lookup later); the verdict comes next clock
	output            relk,
	output     [31:0] relk_a,
	output      [1:0] relk_s,
	output      [2:0] relk_fc,
	// (RDQ) the lookup's RAM verdict (the core's dfp_ram, valid in the verdict clock) is kept
	// per entry, so WB's store may answer the head (fwd2) while a younger read sits behind it
	// - the core's one held verdict is the last lookup's, the younger's then
	input             lk_ram,
	output            head_ram,

	// instruction fetch (IF)
	input             f_req,
	input      [31:0] f_addr,
	input             f_long,
	input       [2:0] f_fc,
	output            f_gnt,
	output reg        f_ack,
	output reg [31:0] f_data,
	output reg        f_err,

	output reg        st_err,

	// memory port
	output reg        mem_req,
	output reg        mem_write,
	output reg        mem_instr,
	output reg  [1:0] mem_size,
	output reg [31:0] mem_addr,
	output reg [31:0] mem_wdata,
	output reg        mem_line,   // (move16line) the transfer is a line (16 bytes at mem_addr; size SZ_L)
	output reg [95:0] mem_wline,  // ... a line store's longwords 1..3
	output reg  [2:0] mem_fc,
	output reg        mem_lock,   // the read in progress is a locked RMW's read
	output reg        mem_rb,     // the store in progress is a locked write-back (debug)
	input             mem_ack,
	input             mem_acc,     // (ACC) the store on the port is taken this clock
	output            mem_stream,  // (ACC) the store on the port is the stream's: the requester moves on at mem_acc
	input      [31:0] mem_rdata,
	input      [95:0] mem_rline,  // (move16line) a line read's longwords 1..3
	input             mem_flt,
	input             mem_atc,    // (with mem_flt) the MMU's fault, not the bus's (M7)
	output reg        rd_atc,
	output reg        f_atc,
	output reg        rd_ma,      // (with rd_err) the fault hit a split read's second page
	output            st_fma,     // (with st_ferr) ... a split store's
	input             tc_e,       // TC.E: translation on (M7)
	input             tc_p        // TC.P: 8K pages
);

//--------------------------------------------------------------- store FIFO
localparam PW = (SB_N <= 2) ? 1 : (SB_N <= 4) ? 2 : 3;
reg [31:0] sb_a [0:SB_N-1];
reg [31:0] sb_d [0:SB_N-1];
reg  [1:0] sb_s [0:SB_N-1];
reg  [2:0] sb_f [0:SB_N-1];
reg        sb_b [0:SB_N-1];
reg        sb_vld [0:SB_N-1];   // (MIX) the entry holds a store not yet in memory
reg  [9:0] sb_i0 [0:SB_N-1];    // (fwd-mask) its longword index in the page, the one after, the one before,
reg  [9:0] sb_i1 [0:SB_N-1];    // and its bytes in the first and the next longword (bm0/bm1 below); before:
reg  [9:0] sb_im [0:SB_N-1];    // the first and last byte in the page (ovl-byte, M8 round 2: bytes, not
reg  [3:0] sb_m0 [0:SB_N-1];    // longwords - a store to the neighbour byte of a read's
reg  [3:0] sb_m1 [0:SB_N-1];
                                // longword no longer costs the fast answer: the byte loops)
reg        sb_ln [0:SB_N-1];    // (move16line) a line store, longwords 1..3 in sb_dx
reg [95:0] sb_dx [0:SB_N-1];
reg [PW-1:0] sb_rp, sb_wp;
reg [PW:0]   sb_cnt;
reg [PW-1:0] sb_ip;          // (ACC) the next entry to present
reg [PW:0]   st_out;         // (ACC) stores taken by the memory side, ack pending
reg          spw_ack;        // (ACC) a split piece was taken: the request is down, its ack is awaited
reg  [1:0]   sb_np [0:SB_N-1]; // (XST) the entry's pieces - 1 (0: goes out whole)
reg  [1:0]   sb_ih;          // (XST) the piece of entry sb_ip to present next
reg  [1:0]   sb_ah;          // (XST) the pieces of entry sb_rp acknowledged so far
reg  [PW:0]  st_pres;        // (XST) entries presented whole, not yet popped (st_out counts the pieces)
reg  [1:0]   mem_h;          // (XST) the piece on the port ...
reg          mem_hl;         // ... is its entry's last (1 for a whole store)

assign sb_full = (POST || MIX) ? (sb_cnt == SB_N[PW:0]) : 1'b0;
assign sb_busy = (sb_cnt != 0) || (mem_req && mem_write);

//--------------------------------------------------------------- data read slot
reg        dq_v;
reg [31:0] dq_a;
reg  [1:0] dq_s;
reg  [2:0] dq_f;
reg        dq_l;
reg        dq_ln;          // (move16line) a line read
assign dq_l_o = dq_ln;
// (RDQ) the younger read behind it
reg        dq2_v;
reg [31:0] dq2_a;
reg  [1:0] dq2_s;
reg  [2:0] dq2_f;
reg        dq2_l;
reg        dq2_ln;
// (RDQ) per entry: its lookup verdict arrives this clock (flk); it needs a lookup (nlk);
// its location is RAM (ram, known once a verdict has come: ramv)
reg        dq_flk, dq_nlk, dq2_flk, dq2_nlk;
reg        dq_ram, dq_ramv, dq2_ram, dq2_ramv;
assign head_ram = dq_flk ? lk_ram : (dq_ram && dq_ramv);

//--------------------------------------------------------------- the port
localparam [1:0] K_ST = 2'd0, K_RD = 2'd1, K_IF = 2'd2;
reg  [1:0] kind;           // what the transfer in progress is
reg        k_fifo;         // (kind K_ST) the store came from the FIFO, not from WB
assign k_fifo_o = k_fifo;
assign dq_a_o = dq_a;
assign st_sync_ok = done && (kind == K_ST) && !k_fifo && !sp_on && !mem_flt;
assign dq_s_o = dq_s;

// page-crossing split state (see below)
reg        sp_on;          // the transfer in progress is split into bytes
reg        sp_w;           // ... into two words (a longword at 2 mod 4, MISPLIT)
reg  [1:0] sp_i;           // the byte on the bus
reg  [1:0] sp_s;           // the whole transfer's size
reg [31:0] sp_a;           // ... its address
reg [31:0] sp_d;           // ... its store data
reg [23:0] sp_acc;         // the bytes read so far
wire idle    = !mem_req;         // (a new request never starts in the ack clock: one low enabled edge)
// the FIFO's oldest store (always first: it is older than WB's), or WB's
// synchronous store once the FIFO is empty
// MegaMac M8 round 4 (2026-12-05, st-chain): the FIFO's next store goes out in the ACK
// clock of the one before it (sb_more: the completing store is the FIFO's, not split, no
// fault, and the next entry is already in the array - sb_cnt >= 2, so an entry WB posts
// this very clock waits a clock). The request stays high with the new address; the MMU's
// lookup pipe judges the new address in that clock (pass_hold has let go) and the data
// cache is back in C_IDLE with ack_r clear when the MMU hands it over, so a store takes
// two clocks instead of four (MMU, accept, ack, idle): pipe4.s four pushes 19 -> 11 clocks.
// A read or a fetch still waits for the low clock (idle), as does a store after a fault
// or a split transfer (the contract in the header holds for everything but this chain).
wire sb_more = (ACC == 0) && (POST || MIX) && done && (kind == K_ST) && k_fifo && !sp_on && !mem_flt && (sb_cnt >= 3'd2);
// (st-acc) the stream on the accept: acc_st = the whole store on the port is taken this clock,
// acc_sp = a split piece is; the entry to present next is sb_ip, or the one after it in the
// accept clock; a split entry goes out only with nothing outstanding (its pieces run the old way)
wire acc_st = (ACC != 0) && mem_req && mem_write && (kind == K_ST) && k_fifo && !sp_on && mem_acc;
wire acc_sp = (ACC != 0) && mem_req && mem_write && (kind == K_ST) && k_fifo &&  sp_on && mem_acc;
// only such a store may be taken by the cache in the PASS clock of the one before it: a
// level-held store (MIX's synchronous ones, a split piece, any requester without ACC) would be
// taken twice - the first st-acc run lost the exception frame's words that way
assign mem_stream = (ACC != 0) && mem_req && mem_write && (kind == K_ST) && k_fifo && !sp_on;
wire [PW:0]   st_unis = sb_cnt - ((XST != 0) ? st_pres : st_out);        // entries not yet presented (whole)
wire [PW-1:0] sb_nx   = sb_ip + 1'b1;
wire          acc_last = (XST == 0) || mem_hl;                            // (XST) the accept completes its entry
wire [PW-1:0] sb_ixa  = (acc_st && acc_last) ? sb_nx : sb_ip;
wire  [1:0]   wb_np   = npm1(tc_e, tc_p, st_addr, st_size, st_line);      // (XST) WB's store's pieces - 1
// WB posts a store a clock and the stream issues one a clock, one step behind: the next entry is
// being written into the array in the very clock it is wanted. So the store WB hands over THIS
// clock (st_v) is presented straight from its port when the array has nothing else to offer
// (nx_wb); it is in the array from the next clock, as every forwarding test expects
wire          nx_wb    = ((POST && st_v) || (MIX && sp_v)) && ((acc_st && acc_last) ? (st_unis == 1) : (st_unis == 0)) &&
                         !((XST != 0) && (wb_np != 2'd0));   // (XST: a split store waits for the array - its pieces take clocks)
wire          nx_avail = ((acc_st && acc_last) ? (st_unis >= 2) : (st_unis != 0)) || nx_wb;
wire [31:0]   nx_a = nx_wb ? st_addr : sb_a[sb_ixa];
wire  [1:0]   nx_s = nx_wb ? st_size : sb_s[sb_ixa];
wire          nx_l = nx_wb ? st_line : sb_ln[sb_ixa];
wire  [1:0]   nx_np    = nx_wb ? wb_np : sb_np[sb_ixa];                     // (XST) the next entry's pieces - 1
wire          nx_split = (XST != 0) ? (nx_np != 2'd0) : (!nx_l && (crosses(tc_e, tc_p, nx_a, nx_s) || misal(nx_a, nx_s, 1'b1)));
wire  [1:0]   nx_h     = (XST == 0) ? 2'd0 : (acc_st ? (mem_hl ? 2'd0 : mem_h + 2'd1) : sb_ih);   // (XST) the piece to present
wire          go_acc   = (ACC != 0) && (POST || MIX) && !sp_on && !spw_ack && nx_avail && (idle || acc_st) &&
                         ((XST != 0) || !(nx_split && ((st_out != 0) || acc_st)));
wire [PW-1:0] sb_ix = (ACC != 0) ? sb_ixa : (sb_more ? sb_rp + 1'b1 : sb_rp);
wire go_fifo = (ACC != 0) ? go_acc : ((POST || MIX) && ((idle && !sp_on && (sb_cnt != 0)) || sb_more));
wire go_sync = !POST && idle && !sp_on && st_v && !((DONE_REG != 0) && st_done_q) && (sb_cnt == 0);
wire go_st   = go_fifo || go_sync;
// A read goes from the slot, never in the clock it is requested: EA-fetch
// may be sending the older instruction's store to EX in that same clock
// (an early read), and older_st sees it only once it is there.
// (RDQ) the slot answers the head from its OWN verdict (flk: the lookup was the head's), or
// from WB's store (fwd2: the core's held RAM verdict is the head's only while nothing was
// looked up after it), never while a port read is in progress; a head whose verdict was
// lost is looked up again as soon as the port is quiet
wire rd_busy = (RDQ != 0) && (kind == K_RD) && (mem_req || sp_on);
wire dq_ans  = (RDQ != 0) ? (dq_v && !rd_busy && ((dq_flk && (rd_fast || rd_fwd)) || rd_fwd2))   // (rd_fwd2: the core gates it with head_ram)
                          : ((rd_fast || rd_fwd || rd_fwd2) && dq_v);
assign relk    = (RDQ != 0) && dq_v && !rd_busy && dq_nlk;
assign relk_a  = dq_a;
assign relk_s  = dq_s;
assign relk_fc = dq_f;
wire go_rd   = idle && !sp_on && (sb_cnt == 0) && !st_v && !older_st && dq_v && !dq_ans && !((RDQ != 0) && dq_nlk);
assign rd_fast_now = dq_ans;
wire lkable  = !rd_lk && !rd_line;   // (a locked or line read is never looked up)
assign rd_data_c   = rd_fwd2 ? fw2_data : rd_fwd ? fw_data : rd_fast_data;   // (fwd2: WB's store is the youngest)
// (MIX) nor while WB holds a store it posts: it is older than any fetch,
// and a refetch after self-modifying code (WB's wb_smc, in that very
// clock) must not read the code before the store lands (smc.s)
wire go_if   = idle && !sp_on && !go_st && !go_rd && f_req && !(MIX && sp_wait) &&
               !((ACC != 0) && ((st_out != 0) || spw_ack));   // (st-acc) a store's ack still to come: it would be taken as the fetch's
assign f_gnt = go_if;

// (st-acc) the ack of a taken store arrives a clock after its accept, when the port is down (no next
// store) or shows a later store (st_pend: the count of acks still to come); a split piece's with the
// request dropped (spw_ack). The first misalign.s run on the stream hung on exactly that: the last
// store's ack, with the port down, was never seen as done and st_out never returned to 0.
wire st_pend = (ACC != 0) && (st_out != 0);
wire done    = (mem_req || spw_ack || st_pend) && (mem_ack || mem_flt);

//--------------------------------------------------------------- page-crossing split
// (sp_on .. sp_acc: declared with the port logic above)
function automatic logic crosses(input logic e, input logic p, input logic [31:0] a, input logic [1:0] sz);
	logic [13:0] off;
	off = {1'b0, p & a[12], a[11:0]} + ((sz == SZ_L) ? 14'd4 : (sz == SZ_W) ? 14'd2 : 14'd1);
	return e && (sz != SZ_B) && (p ? (off > 14'h2000) : (off > 14'h1000));
endfunction
function automatic logic [7:0] sp_byte(input logic [31:0] d, input logic [1:0] sz, input logic [1:0] i);
	if (sz == SZ_W) return i[0] ? d[7:0] : d[15:8];
	case (i)
		2'd0: return d[31:24];
		2'd1: return d[23:16];
		2'd2: return d[15:8];
		default: return d[7:0];
	endcase
endfunction
// (MISPLIT) misaligned: split; a longword at 2 mod 4 into words. MegaMac
// 2026-10-26: MISPLIT = 2 splits reads only (a store goes out whole, as with 0).
// MegaMac 2026-10-30 (MISLINE): only an access that CROSSES a 16-byte line is split;
// one that stays inside its line goes out whole and the data cache serves it from the
// line's two words (ap040_cache.v C_LOOK2/C_MERGE2) - one access, as a real 68040
function automatic logic lcross(input logic [31:0] a, input logic [1:0] sz);
	return ({1'b0, a[3:0]} + ((sz == SZ_L) ? 5'd3 : (sz == SZ_W) ? 5'd1 : 5'd0)) > 5'd15;
endfunction
function automatic logic misal(input logic [31:0] a, input logic [1:0] sz, input logic st);
	return (MISPLIT == 1 || (MISPLIT == 2 && !st)) && ((sz == SZ_L && a[1:0] != 2'b00) || (sz == SZ_W && a[0])) &&
	       lcross(a, sz);
endfunction
function automatic logic wsplit(input logic [31:0] a, input logic [1:0] sz);
	return (MISPLIT != 0) && sz == SZ_L && a[1:0] == 2'b10;
endfunction
// (XST) a store's pieces - 1: two words (a longword at 2 mod 4), else bytes; 0 = whole
function automatic logic [1:0] npm1(input logic e, input logic p, input logic [31:0] a, input logic [1:0] sz, input logic ln);
	if (ln || !(crosses(e, p, a, sz) || misal(a, sz, 1'b1))) return 2'd0;
	if (wsplit(a, sz)) return 2'd1;
	return (sz == SZ_L) ? 2'd3 : 2'd1;
endfunction
wire last_ack = (XST == 0) || (sb_ah == sb_np[sb_rp]);   // (XST) the ack completing the head entry
wire [1:0] sp_nm1 = (sp_w || sp_s != SZ_L) ? 2'd1 : 2'd3;    // the last piece's index
wire       sp_fin = !sp_on || mem_flt || (sp_i == sp_nm1);   // the transfer ends with this answer
// (st-chain) the next piece of a split transfer goes out in the ack clock of the one before
// it, as the FIFO's next store does (sp_more; a fault ends the transfer: sp_fin): a line-crossing
// longword on a 2-mod-4 stack is two word pieces at two clocks each instead of four
wire       sp_more = done && !sp_fin;
wire       go_sp  = (idle && sp_on && !spw_ack) || sp_more;  // the next byte (first priority; st-acc: not the taken one again)
wire [1:0] sp_n   = sp_more ? sp_i + 2'd1 : sp_i;            // ... its index
wire [31:0] sp_rd = sp_w ? {sp_acc[15:0], mem_rdata[15:0]} :
                   (sp_s == SZ_L) ? {sp_acc, mem_rdata[7:0]} : {16'd0, sp_acc[7:0], mem_rdata[7:0]};

wire   st_done_c = !POST && done && (kind == K_ST) && sp_fin && !k_fifo;
wire   st_fma_c, st_ferr_c, st_fatc_c;
reg    st_done_q, st_ferr_q, st_fatc_q, st_fma_q;
assign st_done = (DONE_REG != 0) ? st_done_q : st_done_c;
// SSW.MA: the fault is on the far side of the page boundary (the reference's aer_ma)
wire   sp_ma   = sp_on && (tc_p ? (mem_addr[31:13] != sp_a[31:13]) : (mem_addr[31:12] != sp_a[31:12]));
assign st_fma_c  = sp_ma;
assign st_ferr_c = st_done_c && mem_flt;
assign st_fatc_c = st_ferr_c && mem_atc;
assign st_fma  = (DONE_REG != 0) ? st_fma_q  : st_fma_c;
assign st_ferr = (DONE_REG != 0) ? st_ferr_q : st_ferr_c;
assign st_fatc = (DONE_REG != 0) ? st_fatc_q : st_fatc_c;
always @(posedge clk)
	if (!nreset) begin st_done_q <= 1'b0; st_ferr_q <= 1'b0; st_fatc_q <= 1'b0; st_fma_q <= 1'b0; end
	else if (ce) begin
		st_done_q <= st_done_c; st_ferr_q <= st_ferr_c; st_fatc_q <= st_fatc_c; st_fma_q <= st_fma_c;
	end

// the page offset (addr[11:0]) of an access's last byte (move16line: a line's is +15;
// ovl-byte: bytes, where this was the longword addr[11:2])
function automatic logic [11:0] lw_last(input logic [31:0] a, input logic [1:0] sz, input logic ln);
	logic [31:0] e;
	e = a + (ln ? 32'd15 : (sz == SZ_L) ? 32'd3 : (sz == SZ_W) ? 32'd1 : 32'd0);
	return e[11:0];
endfunction
// MegaMac M8 round 5 (fwd-mask, 2026-12-07): the overlap and cover tests without arithmetic on the
// lookup side. An access is its longword index in the page (addr[11:2]), the index after it and
// before it (registered per FIFO entry at the push, computed from WB's and EX's registers live),
// and its BYTES in its first longword (bm0, bit 3 = the byte at 0 mod 4) and in the next (bm1, 0
// when it does not cross a longword). Two accesses meet when an index pair is equal and the masks
// there share a bit; one covers the other when the masks there contain the other's. A line
// (16 bytes, aligned) is four indices: its line number is index[9:2]. The lookup address does no
// add and no magnitude compare: fwd-byte's 12-bit interval compares (seven carry chains) sat on
// the island's critical path, decode -> EA-fetch's address -> this search -> fw_data.
function automatic logic [3:0] bm0(input logic [1:0] off, input logic [1:0] sz, input logic ln);
	if (ln) return 4'b1111;
	case (sz)
		SZ_L:    return 4'b1111 >> off;
		SZ_W:    return 4'b1100 >> off;
		default: return 4'b1000 >> off;
	endcase
endfunction
function automatic logic [3:0] bm1(input logic [1:0] off, input logic [1:0] sz, input logic ln);
	if (ln) return 4'b0000;
	case (sz)
		SZ_L:    return (off == 2'd0) ? 4'b0000 : (off == 2'd1) ? 4'b1000 : (off == 2'd2) ? 4'b1100 : 4'b1110;
		SZ_W:    return (off == 2'd3) ? 4'b1000 : 4'b0000;
		default: return 4'b0000;
	endcase
endfunction
// do access a (la: a line; ia, ia1 = ia + 1, iam = ia - 1; ma0/ma1) and access r (lr; ir; mr0/mr1) meet
function automatic logic ovl_m(input logic la, input logic [9:0] ia, input logic [9:0] ia1, input logic [9:0] iam,
                               input logic [3:0] ma0, input logic [3:0] ma1,
                               input logic lr, input logic [9:0] ir, input logic [3:0] mr0, input logic [3:0] mr1);
	if (la && lr) return ia[9:2] == ir[9:2];
	if (la) return (ir[9:2] == ia[9:2]) || ((mr1 != 4'd0) && (ir[1:0] == 2'b11) && (ir[9:2] == iam[9:2]));
	if (lr) return (ia[9:2] == ir[9:2]) || ((ma1 != 4'd0) && (ia1[9:2] == ir[9:2]));
	return ((ia == ir) && ((ma0 & mr0) != 4'd0)) || ((ia1 == ir) && ((ma1 & mr0) != 4'd0)) ||
	       ((iam == ir) && ((ma0 & mr1) != 4'd0)) || ((ia == ir) && ((ma1 & mr1) != 4'd0));
endfunction
// does access a (not a line) hold every byte of access r (not a line); the page is compared outside
function automatic logic cov_m(input logic [9:0] ia, input logic [9:0] ia1, input logic [3:0] ma0, input logic [3:0] ma1,
                               input logic [9:0] ir, input logic [3:0] mr0, input logic [3:0] mr1);
	return ((ia == ir) && ((mr0 & ~ma0) == 4'd0) && ((mr1 & ~ma1) == 4'd0)) ||
	       ((ia1 == ir) && ((mr0 & ~ma1) == 4'd0) && (mr1 == 4'd0));
endfunction
wire [9:0] lk_i0 = lk_addr[11:2];
wire [3:0] lk_m0 = bm0(lk_addr[1:0], lk_size, lk_line);
wire [3:0] lk_m1 = bm1(lk_addr[1:0], lk_size, lk_line);
reg        lk_hit;
integer    q;
// (move16line) the FIFO's stores against the lookup, byte-exact (ovl-byte; fwd-mask: by index and mask)
always @* begin
	lk_hit = 1'b0;
	for (q = 0; q < SB_N; q = q + 1)
		if (sb_vld[q] && ovl_m(sb_ln[q], sb_i0[q], sb_i1[q], sb_im[q], sb_m0[q], sb_m1[q], lk_line, lk_i0, lk_m0, lk_m1))
			lk_hit = 1'b1;
end
// WB's store and EX's push, the same way (the increments on their registered side)
wire [9:0] exs_i0 = exs_addr[11:2];
wire [9:0] exs_i1 = exs_i0 + 10'd1;
wire [9:0] exs_im = exs_i0 - 10'd1;
wire [3:0] exs_m0 = bm0(exs_addr[1:0], SZ_L, 1'b0);
wire [3:0] exs_m1 = bm1(exs_addr[1:0], SZ_L, 1'b0);
wire [9:0] wbs_i0 = wbs_addr[11:2];
wire [9:0] wbs_i1 = wbs_i0 + 10'd1;
wire [9:0] wbs_im = wbs_i0 - 10'd1;
wire [3:0] wbs_m0 = bm0(wbs_addr[1:0], wbs_size, wbs_line);
wire [3:0] wbs_m1 = bm1(wbs_addr[1:0], wbs_size, wbs_line);

// (FWD) byte ranges: does [a2, a2+n2) meet [a1, a1+n1), does it lie inside
// it, and the read's value taken out of the store's bytes (right-aligned)
function automatic logic [2:0] nby(input logic [1:0] sz);
	return (sz == SZ_L) ? 3'd4 : (sz == SZ_W) ? 3'd2 : 3'd1;
endfunction
// (timing: 12-bit arithmetic on the page offset, never a 33-bit add)
// f_ovl: may the two meet -- a longword index (addr[11:2]) of one equals one
// of the other's; conservative (an alias in another page counts)
function automatic logic [11:0] f_end(input logic [31:0] a, input logic [1:0] sz);
	return a[11:0] + ((sz == SZ_L) ? 12'd3 : (sz == SZ_W) ? 12'd1 : 12'd0);
endfunction
function automatic logic f_ovl(input logic [31:0] a1, input logic [1:0] s1, input logic [31:0] a2, input logic [1:0] s2);
	logic [11:0] e1, e2;
	e1 = f_end(a1, s1); e2 = f_end(a2, s2);
	return (a1[11:2] == a2[11:2]) || (a1[11:2] == e2[11:2]) || (e1[11:2] == a2[11:2]) || (e1[11:2] == e2[11:2]);
endfunction
// (move16line) a line store against the lookup: do their longword intervals meet
function automatic logic f_ovl_ln(input logic [31:0] a1, input logic [31:0] a2, input logic [1:0] s2);
	logic [11:0] e1, e2;
	e1 = a1[11:0] + 12'd15; e2 = f_end(a2, s2);
	return (e1[11:2] < a1[11:2]) || (e2[11:2] < a2[11:2]) ||
	       ((a1[11:2] <= e2[11:2]) && (a2[11:2] <= e1[11:2]));
endfunction
// MegaMac M8 round 5 (fwd-byte, 2026-12-06): f_ovl's longword-index test ALIASED on a 2-mod-4
// stack - the pop of a longword at eff6 "met" the younger push at eff2 (both touch longword
// eff4, no byte in common), the search stopped at it (fw_done) and the covering push at eff6
// behind it was never looked at: the pop went to the port after the FIFO drained (~6 clocks).
// b_ovl: do the byte intervals of the page offset meet (the FIFO's sb_lo/sb_hi and the
// lookup's lk_lo/lk_hi exist for lk_hit already; an interval that wrapped the page counts as
// meeting everything, as there). Exact for one page, conservative across pages like f_ovl.
function automatic logic b_ovl(input logic [11:0] lo1, input logic [11:0] hi1, input logic [11:0] lo2, input logic [11:0] hi2);
	return (hi1 < lo1) || (hi2 < lo2) || ((lo1 <= hi2) && (lo2 <= hi1));
endfunction
// f_cov: does [a2, a2+n2) lie inside [a1, a1+n1) -- exact: the same page,
// neither crossing it, and the byte range inside
function automatic logic f_cov(input logic [31:0] a1, input logic [1:0] s1, input logic [31:0] a2, input logic [1:0] s2);
	logic [11:0] e1, e2;
	e1 = f_end(a1, s1); e2 = f_end(a2, s2);
	return (a1[31:12] == a2[31:12]) && (e1 >= a1[11:0]) && (e2 >= a2[11:0]) &&
	       (a2[11:0] >= a1[11:0]) && (e2 <= e1);
endfunction
function automatic logic [31:0] f_ext(input logic [31:0] d, input logic [31:0] a1, input logic [1:0] s1,
                                      input logic [31:0] a2, input logic [1:0] s2);
	logic [31:0] r; logic [2:0] n1, n2; logic [1:0] off; integer j;
	n1 = nby(s1); n2 = nby(s2); off = a2[1:0] - a1[1:0]; r = 32'd0;
	// (a byte outside the store reads 0: never used when the store covers
	// the read, and no X in simulation when it does not)
	for (j = 0; j < 4; j = j + 1)
		if (j < n2 && off + j < n1) r[8 * (n2 - 1 - j) +: 8] = d[8 * (n1 - 1 - (off + j)) +: 8];
	return r;
endfunction
reg        fw_hit;
reg [31:0] fw_d;
reg        fw_done;
reg [PW-1:0] fw_i;
integer    qq;
always @* begin
	fw_hit = 1'b0; fw_d = 32'd0; fw_done = 1'b0; fw_i = '0;
	// (move16line) a line read takes nothing from a store: it waits for the port
	if (lk_line) fw_done = 1'b1;
	// EX's push is the youngest
	if (!fw_done && exs_v && ovl_m(1'b0, exs_i0, exs_i1, exs_im, exs_m0, exs_m1, lk_line, lk_i0, lk_m0, lk_m1)) begin   // (fwd-mask)
		fw_done = 1'b1;
		if (exs_fc == lk_fc && (exs_addr[31:12] == lk_addr[31:12]) && cov_m(exs_i0, exs_i1, exs_m0, exs_m1, lk_i0, lk_m0, lk_m1)) begin
			fw_hit = 1'b1; fw_d = f_ext(exs_data, exs_addr, SZ_L, lk_addr, lk_size);
		end
	end
	// then WB's store (move16line: a line store there or in the FIFO forwards nothing -
	// the read that meets it waits for it to reach memory)
	if (!fw_done && wbs_v && ovl_m(wbs_line, wbs_i0, wbs_i1, wbs_im, wbs_m0, wbs_m1, lk_line, lk_i0, lk_m0, lk_m1)) begin   // (fwd-mask)
		fw_done = 1'b1;
		if (!wbs_line && wbs_ok && wbs_fc == lk_fc && (wbs_addr[31:12] == lk_addr[31:12]) && cov_m(wbs_i0, wbs_i1, wbs_m0, wbs_m1, lk_i0, lk_m0, lk_m1)) begin
			fw_hit = 1'b1; fw_d = f_ext(wbs_data, wbs_addr, wbs_size, lk_addr, lk_size);
		end
	end
	// then the FIFO, newest entry first
	for (qq = 1; qq <= SB_N; qq = qq + 1) begin
		fw_i = sb_wp - qq[PW-1:0];
		if (!fw_done && sb_vld[fw_i] && ovl_m(sb_ln[fw_i], sb_i0[fw_i], sb_i1[fw_i], sb_im[fw_i], sb_m0[fw_i], sb_m1[fw_i], lk_line, lk_i0, lk_m0, lk_m1)) begin   // (fwd-mask)
			fw_done = 1'b1;
			if (!sb_ln[fw_i] && sb_f[fw_i] == lk_fc && (sb_a[fw_i][31:12] == lk_addr[31:12]) && cov_m(sb_i0[fw_i], sb_i1[fw_i], sb_m0[fw_i], sb_m1[fw_i], lk_i0, lk_m0, lk_m1)) begin
				fw_hit = 1'b1; fw_d = f_ext(sb_d[fw_i], sb_a[fw_i], sb_s[fw_i], lk_addr, lk_size);
			end
		end
	end
end

// (fwd2) WB's store now against the slot's read now: a plain store (not a line, not
// locked), the same function code, the read's bytes inside it
// (fwd-mask: the cover by index and masks here too - this was the next path, exe_o -> fw_data)
assign fw2_ok   = (FWD != 0) && dq_v && !dq_ln && !dq_l && wbs_v && wbs_ok && !wbs_line &&
                  (wbs_fc == dq_f) && (wbs_addr[31:12] == dq_a[31:12]) &&
                  cov_m(wbs_i0, wbs_i1, wbs_m0, wbs_m1, dq_a[11:2], bm0(dq_a[1:0], dq_s, 1'b0), bm1(dq_a[1:0], dq_s, 1'b0));
assign fw2_data = f_ext(wbs_data, wbs_addr, wbs_size, dq_a, dq_s);

integer k;
always @(posedge clk) begin
	if (!nreset) begin
		mem_req <= 1'b0; mem_write <= 1'b0; mem_instr <= 1'b0; mem_size <= SZ_L;
		mem_addr <= 32'd0; mem_wdata <= 32'd0; mem_fc <= 3'd5;
		mem_line <= 1'b0; mem_wline <= 96'd0; rd_dline <= 96'd0; dq_ln <= 1'b0;
		kind <= K_ST; k_fifo <= 1'b0;
		sb_rp <= '0; sb_wp <= '0; sb_cnt <= '0;
		sb_ip <= '0; st_out <= '0; spw_ack <= 1'b0;
		sb_ih <= 2'd0; sb_ah <= 2'd0; st_pres <= '0; mem_h <= 2'd0; mem_hl <= 1'b1;
		dq_v <= 1'b0; dq_a <= 32'd0; dq_s <= SZ_L; dq_f <= 3'd5; dq_l <= 1'b0; mem_lock <= 1'b0;
		dq2_v <= 1'b0; dq2_a <= 32'd0; dq2_s <= SZ_L; dq2_f <= 3'd5; dq2_l <= 1'b0; dq2_ln <= 1'b0;
		dq_flk <= 1'b0; dq_nlk <= 1'b0; dq2_flk <= 1'b0; dq2_nlk <= 1'b0;
		dq_ram <= 1'b0; dq_ramv <= 1'b0; dq2_ram <= 1'b0; dq2_ramv <= 1'b0;
		rd_ack <= 1'b0; rd_data <= 32'd0; rd_err <= 1'b0; rd_atc <= 1'b0; f_atc <= 1'b0; rd_ma <= 1'b0;
		f_ack <= 1'b0; f_data <= 32'd0; f_err <= 1'b0;
		st_err <= 1'b0;
		for (k = 0; k < SB_N; k = k + 1) begin
			sb_a[k] <= 32'd0; sb_d[k] <= 32'd0; sb_s[k] <= SZ_L; sb_f[k] <= 3'd5; sb_b[k] <= 1'b0;
			sb_vld[k] <= 1'b0; sb_i0[k] <= 10'd0; sb_i1[k] <= 10'd0; sb_im[k] <= 10'd0; sb_m0[k] <= 4'd0; sb_m1[k] <= 4'd0;
			sb_ln[k] <= 1'b0; sb_dx[k] <= 96'd0; sb_np[k] <= 2'd0;
		end
		sb_ovl <= 1'b0; fw_ok <= 1'b0; fw_data <= 32'd0;
		mem_rb <= 1'b0;
		sp_on <= 1'b0; sp_w <= 1'b0; sp_i <= 2'd0; sp_s <= SZ_L; sp_a <= 32'd0; sp_d <= 32'd0; sp_acc <= 24'd0;
	end else if (ce) begin
		rd_ack <= 1'b0; f_ack <= 1'b0;
		// the lookup's overlap verdict, against the FIFO before this edge (a
		// store WB posts at this edge is older than the read, but it was in
		// WB in this clock, and the core's st_quiet refuses the fast answer
		// for that)
		if (lk_v) sb_ovl <= MIX && lk_hit;
		if (lk_v) begin fw_ok <= (FWD != 0) && fw_hit; fw_data <= fw_d; end
		// a store committed by WB (posted)
		if ((POST && st_v) || (MIX && sp_v)) begin
			sb_vld[sb_wp] <= 1'b1;
			sb_i0[sb_wp] <= st_addr[11:2]; sb_i1[sb_wp] <= st_addr[11:2] + 10'd1; sb_im[sb_wp] <= st_addr[11:2] - 10'd1;   // (fwd-mask)
			sb_m0[sb_wp] <= bm0(st_addr[1:0], st_size, st_line); sb_m1[sb_wp] <= bm1(st_addr[1:0], st_size, st_line);
			sb_a[sb_wp] <= st_addr; sb_d[sb_wp] <= st_data; sb_s[sb_wp] <= st_size; sb_f[sb_wp] <= st_fc;
			sb_ln[sb_wp] <= st_line; sb_dx[sb_wp] <= st_dline;
			sb_b[sb_wp] <= st_rb;
			sb_np[sb_wp] <= wb_np;
			sb_wp <= sb_wp + 1'b1;
		end
		if (POST || MIX)
			sb_cnt <= sb_cnt + (((POST && st_v) || (MIX && sp_v)) ? 1'b1 : 1'b0)
			                 - ((done && kind == K_ST && sp_fin && k_fifo && last_ack) ? 1'b1 : 1'b0);
		// a data read request waits in the slot
		// ... unless the data read path answers it (M14 step 3)
		// (RDQ) the head leaves at its answer or when it goes on the port (go_rd, below): the
		// younger moves up; a new request lands behind an occupied head, else in the head
		// (RDQ) the lookup flags: the younger's verdict is dropped (it is looked up again as the
		// head); the head's is lost while a port read runs; a re-lookup's verdict comes next clock
		if (RDQ != 0) begin
			if (dq_flk)  begin dq_flk <= 1'b0; if (rd_busy) dq_nlk <= 1'b1; dq_ram <= lk_ram; dq_ramv <= 1'b1; end
			if (dq2_flk) begin dq2_flk <= 1'b0; dq2_nlk <= 1'b1; dq2_ram <= lk_ram; dq2_ramv <= 1'b1; end
			if (relk)    begin dq_nlk <= 1'b0; dq_flk <= 1'b1; end
		end
		if (dq_ans || go_rd) begin
			if (dq2_v) begin
				dq_v <= 1'b1; dq_a <= dq2_a; dq_s <= dq2_s; dq_f <= dq2_f; dq_l <= dq2_l; dq_ln <= dq2_ln; dq2_v <= 1'b0;
				dq_nlk <= dq2_nlk || dq2_flk; dq_flk <= 1'b0;   // (a verdict arriving in the shift clock is dropped ...)
				dq_ram <= dq2_flk ? lk_ram : dq2_ram; dq_ramv <= dq2_ramv || dq2_flk;   // (... its RAM verdict is kept)
			end else dq_v <= 1'b0;
		end
		if (rd_req) begin
			if ((RDQ != 0) && dq_v && !((dq_ans || go_rd) && !dq2_v)) begin
				dq2_v <= 1'b1; dq2_a <= rd_addr; dq2_s <= rd_size; dq2_f <= rd_fc; dq2_l <= rd_lk; dq2_ln <= rd_line;
				dq2_flk <= lkable && !relk; dq2_nlk <= lkable && relk;   // (its lookup, unless a re-lookup took the clock)
				dq2_ramv <= 1'b0;
			end else begin
				dq_v <= 1'b1; dq_a <= rd_addr; dq_s <= rd_size; dq_f <= rd_fc; dq_l <= rd_lk; dq_ln <= rd_line;
				dq_flk <= lkable && !relk; dq_nlk <= lkable && relk;
				dq_ramv <= 1'b0;
			end
		end
		if (dq_ans) begin
			rd_ack <= 1'b1; rd_data <= rd_data_c;
			rd_err <= 1'b0; rd_atc <= 1'b0; rd_ma <= 1'b0;
		end
`ifndef SYNTHESIS
		if ((RDQ != 0) && nreset && ce && rd_req && dq_v && dq2_v && !(dq_ans || go_rd))
			$display("ERROR: ap040_pipe_bcu: a third read request with the slot full at %0t", $time);
		if ((RDQ == 0) && nreset && ce && rd_req && dq_v && !dq_ans)
			$display("ERROR: ap040_pipe_bcu: a read request with the slot occupied at %0t", $time);
`endif
		// (st-acc) the accept: the pointer and the count move, the port drops unless the next
		// store goes out below (go_acc's g_st then raises it again); a piece's request drops
		// for its ack
		if (acc_st) begin if (acc_last) sb_ip <= sb_nx; sb_ih <= acc_last ? 2'd0 : mem_h + 2'd1; mem_req <= 1'b0; end
		if (acc_sp) begin mem_req <= 1'b0; spw_ack <= 1'b1; end
		if ((ACC != 0) && (POST || MIX))
			st_out <= st_out + ((acc_st || ((XST == 0) && go_acc && nx_split)) ? 1'b1 : 1'b0)
			                 - ((done && kind == K_ST && sp_fin && k_fifo) ? 1'b1 : 1'b0);
		if ((XST != 0) && (ACC != 0) && (POST || MIX))
			st_pres <= st_pres + ((acc_st && mem_hl) ? 1'b1 : 1'b0)
			                   - ((done && kind == K_ST && sp_fin && k_fifo && last_ack) ? 1'b1 : 1'b0);
		if ((XST == 0) && go_acc && nx_split) sb_ip <= sb_ixa + 1'b1;   // a split entry is issued whole (its pieces follow the old way)
		// (a store presented from WB's hand-over, nx_wb, IS entry sb_ip resp. sb_nx: the pointer moves
		// at its accept like any other - a second advance here skipped an entry, the first st-acc bug)
		// completion
		if (done && !sp_fin) begin
			// a byte of a split transfer: on to the next
			mem_req <= 1'b0;
			spw_ack <= 1'b0;
			sp_i <= sp_i + 2'd1;
			sp_acc <= sp_w ? {8'd0, mem_rdata[15:0]} : {sp_acc[15:0], mem_rdata[7:0]};
		end else if (done) begin
			if (!((ACC != 0) && (kind == K_ST) && k_fifo && !sp_on)) mem_req <= 1'b0;   // (st-acc: the port shows a later store)
			sp_on <= 1'b0;
			spw_ack <= 1'b0;
			case (kind)
				K_ST: begin
					if (k_fifo) begin
						if (mem_flt) st_err <= 1'b1;
						if (last_ack) begin      // (sp_fin: the whole store; XST: its last piece)
							sb_rp <= sb_rp + 1'b1;
							sb_vld[sb_rp] <= 1'b0;
							sb_ah <= 2'd0;
						end else sb_ah <= sb_ah + 2'd1;
					end
				end
				K_RD: begin rd_ack <= 1'b1; rd_data <= sp_on ? sp_rd : mem_rdata; rd_dline <= mem_rline; rd_err <= mem_flt; rd_atc <= mem_flt && mem_atc; rd_ma <= mem_flt && sp_ma; end
				default: begin                // a word fetch answers right-aligned: IF wants it on top
					f_ack <= 1'b1; f_err <= mem_flt; f_atc <= mem_flt && mem_atc;
					f_data <= (mem_size == SZ_W) ? {mem_rdata[15:0], 16'h4E71} : mem_rdata;
				end
			endcase
		end
		// a new transfer
		if (go_sp) begin
			// the next piece of a split transfer (write/fc/kind stand)
			mem_req <= 1'b1; mem_size <= sp_w ? SZ_W : SZ_B; mem_line <= 1'b0;
			mem_addr <= sp_w ? sp_a + {29'd0, sp_n, 1'b0} : sp_a + {30'd0, sp_n};
			mem_wdata <= sp_w ? {16'd0, sp_n[0] ? sp_d[15:0] : sp_d[31:16]} : {24'd0, sp_byte(sp_d, sp_s, sp_n)};
		end else if (go_st) begin : g_st
			// the store WB holds (stable until st_done), or the FIFO's oldest
			logic [31:0] a, d; logic [1:0] z; logic ln;
			// (st-acc: a FIFO store from the array, or WB's own hand-over of this clock, nx_wb)
			a = (go_fifo && !nx_wb) ? sb_a[sb_ix] : st_addr; d = (go_fifo && !nx_wb) ? sb_d[sb_ix] : st_data; z = (go_fifo && !nx_wb) ? sb_s[sb_ix] : st_size;
			ln = (go_fifo && !nx_wb) ? sb_ln[sb_ix] : st_line;   // (st-chain: sb_ix = the next entry in the ack clock)
			mem_req <= 1'b1; kind <= K_ST; k_fifo <= go_fifo; mem_write <= 1'b1; mem_instr <= 1'b0; mem_lock <= 1'b0;
			mem_fc <= (go_fifo && !nx_wb) ? sb_f[sb_ix] : st_fc; mem_rb <= (go_fifo && !nx_wb) ? sb_b[sb_ix] : st_rb;
			mem_line <= ln; mem_wline <= (go_fifo && !nx_wb) ? sb_dx[sb_ix] : st_dline;   // (move16line: a line never splits)
			mem_h <= 2'd0; mem_hl <= 1'b1;
			if ((XST != 0) && (ACC != 0) && go_fifo && (nx_np != 2'd0)) begin
				// (xst) piece nx_h of the split entry, an aligned word or byte in the stream
				mem_h <= nx_h; mem_hl <= (nx_h == nx_np);
				if (wsplit(a, z)) begin
					mem_size <= SZ_W; mem_addr <= a + {29'd0, nx_h, 1'b0};
					mem_wdata <= {16'd0, nx_h[0] ? d[15:0] : d[31:16]};
				end else begin
					mem_size <= SZ_B; mem_addr <= a + {30'd0, nx_h};
					mem_wdata <= {24'd0, sp_byte(d, z, nx_h)};
				end
`ifndef SYNTHESIS
				if (nreset && nx_wb) $display("ERROR: ap040_pipe_bcu: a split store presented from WB's port at %0t", $time);
				if (nreset && (nx_h != 2'd0) && !(acc_st ? (!mem_hl && (sb_ixa == sb_ip)) : 1'b1))
					$display("ERROR: ap040_pipe_bcu: the pieces of a split entry are not consecutive at %0t", $time);
`endif
			end else if (!ln && (crosses(tc_e, tc_p, a, z) || misal(a, z, 1'b1))) begin
				sp_on <= 1'b1; sp_w <= wsplit(a, z); sp_i <= 2'd0; sp_s <= z; sp_a <= a; sp_d <= d;
				mem_addr <= a;
				if (wsplit(a, z)) begin mem_size <= SZ_W; mem_wdata <= {16'd0, d[31:16]}; end
				else begin mem_size <= SZ_B; mem_wdata <= {24'd0, sp_byte(d, z, 2'd0)}; end
			end else begin
				mem_addr <= a; mem_size <= z; mem_wdata <= d;
			end
		end else if (go_rd) begin
			mem_req <= 1'b1; kind <= K_RD; mem_write <= 1'b0; mem_instr <= 1'b0;
			mem_addr <= dq_a; mem_fc <= dq_f; mem_lock <= dq_l; mem_line <= dq_ln;
			if (!dq_ln && (crosses(tc_e, tc_p, dq_a, dq_s) || misal(dq_a, dq_s, 1'b0))) begin
				sp_on <= 1'b1; sp_w <= wsplit(dq_a, dq_s); sp_i <= 2'd0; sp_s <= dq_s; sp_a <= dq_a; sp_acc <= 24'd0;
				mem_size <= wsplit(dq_a, dq_s) ? SZ_W : SZ_B;
			end else mem_size <= dq_s;
			// (the slot's pop, with RDQ's shift, is above with the request)
		end else if (go_if) begin
			mem_req <= 1'b1; kind <= K_IF; mem_write <= 1'b0; mem_instr <= 1'b1; mem_lock <= 1'b0; mem_line <= 1'b0;
			mem_addr <= f_addr; mem_size <= f_long ? SZ_L : SZ_W; mem_fc <= f_fc;
		end
	end
end

endmodule
