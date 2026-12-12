//--------------------------------------------------------------------------//
// ap040_l2.v - MegaMac, October 2026: a second-level cache for the AP68040  //
// island, in block RAM, in the CPU's own clock domain.                      //
//                                                                          //
// Why: a line fill from the SDRAM costs the 42 MHz CPU 25..35 clocks (the  //
// request crosses into the 28 MHz bus domain, waits for sdram_ctrl's       //
// 16-cycle slots, two per line, and the answer crosses back) against ~7 on //
// a real Quadra 800; MacBench 4.0 measured the CPU at a fifth of a Quadra  //
// with 0.6..1.8 M fills a second. This cache answers a fill in 3 clocks.    //
//                                                                          //
// What: direct-mapped, 2^IDX lines of 16 bytes (IDX = 15: 512 KB), tagged   //
// by the physical address (the fills are physical: the core's L1 is        //
// physically tagged). Write-through, no write-allocate: every store still   //
// goes to the SDRAM through the island's queue; a store that hits a line   //
// updates the line's bytes, so the SDRAM stays the truth and the cache     //
// never holds data the memory does not. Nothing but the CPU writes the     //
// Macintosh's RAM (the SCSI model is PIO, the VRAM is elsewhere), so no   //
// snooping is needed (the SONIC DMA since 2026-10-28: the island drops its  //
// lines here, i_we/i_addr); the ROM is loaded while the core is in reset, and //
// the reset sweeps every tag (2^IDX clocks, ready = 0 meanwhile).          //
//                                                                          //
// The island keeps the two races out of the cache: a store to the line of  //
// a fill that is on its way poisons the fill (no allocation: the answer    //
// may predate the store), and the ROM overlay blocks lookups and           //
// allocations (lines fetched at $0000xxxx then would be ROM, not RAM).     //
//                                                                          //
// Byte order: bits 127..120 of a line are its first byte (the lowest       //
// address), as sdram_ctrl's fp port delivers it; a store's bytes are       //
// right-aligned by size in s_wdata, the first byte the most significant.   //
// A store that crosses a line (a long at offset 13..15, a word at 15)      //
// updates both lines, one after the other; s_rdy holds the island back    //
// while a store is in work (2 clocks, 4 when it crosses).                  //
//                                                                          //
// Ports: tag and data RAMs are ap040_dpram (true dual port). Port A:       //
// lookups and allocations (the island never raises both in one clock);    //
// port B: stores and the reset sweep.                                      //
//--------------------------------------------------------------------------//
`include "ap040_defs.svh"

module ap040_l2 #(
	parameter IDX = 15                          // log2 of the lines: 15 = 512 KB
)(
	input              clk,
	input              nreset,
	// a lookup: l_req one clock with the line address; l_done two clocks later
	input              l_req,
	input      [31:4]  l_addr,
	output             l_done,     // (lat2, 2026-12-12: in the clock after l_req - the RAM's output clock)
	output             l_hit,
	output     [127:0] l_data,
	// an allocation: the whole line, one clock
	input              a_we,
	input      [31:4]  a_addr,
	input     [127:0]  a_data,
	// a store (write-through: update the line if it is here)
	input              s_we,
	input      [31:0]  s_addr,
	input       [1:0]  s_size,                  // AP040_SZ_B/W/L
	input      [31:0]  s_wdata,                 // right-aligned by size
	output             s_rdy,
	// MegaMac 2026-10-28 (sonic): an invalidation - a DMA write hit this line (the tag at
	// its index is cleared, no compare); taken through port B between stores, s_rdy is
	// low while one waits, so no lookup starts on a line about to go
	input              i_we,
	input      [31:4]  i_addr,
	// the tags are swept after a reset: no hits, no allocations until then
	output             ready
);

localparam TW = 28 - IDX;                       // tag bits: addr[31:4+IDX]

// ---------------------------------------------------------------- the tags
wire [IDX-1:0] ta_addr = a_we ? a_addr[4+IDX-1:4] : l_addr[4+IDX-1:4];
wire [TW:0]    ta_q, tb_q;                      // {valid, tag}
reg  [IDX-1:0] tb_addr;
reg            tb_we;
reg  [TW:0]    tb_d;

ap040_dpram #(.AW(IDX), .DW(TW + 1)) tags (
	.clock(clk),
	.address_a(ta_addr), .data_a({1'b1, a_addr[31:4+IDX]}), .wren_a(a_we), .q_a(ta_q),
	.address_b(tb_addr), .data_b(tb_d),                     .wren_b(tb_we), .q_b(tb_q)
);

// ---------------------------------------------------------------- the data: 16 byte lanes
wire [127:0]   da_q;
reg  [IDX-1:0] db_addr;
reg   [15:0]   db_we;
reg  [127:0]   db_d;

genvar k;
generate for (k = 0; k < 16; k = k + 1) begin : lane
	wire [7:0] unused_q;
	ap040_dpram #(.AW(IDX), .DW(8)) d (
		.clock(clk),
		.address_a(ta_addr), .data_a(a_data[127 - 8*k -: 8]), .wren_a(a_we),     .q_a(da_q[127 - 8*k -: 8]),
		.address_b(db_addr), .data_b(db_d[127 - 8*k -: 8]),   .wren_b(db_we[k]), .q_b(unused_q)
	);
end endgenerate

// ---------------------------------------------------------------- the reset sweep
reg            sw_run;
reg  [IDX:0]   sw_cnt;
reg            sweep_done;
assign ready = sweep_done;

// ---------------------------------------------------------------- lookups (port A)
reg            l_p1;
reg  [TW-1:0]  l_tag1;

// MegaMac 2026-12-12 (lat2): the verdict in the clock the RAM answers (one clock after l_req)
// instead of registered once more - an L2 hit was 15 CPU clocks request-to-answer, three of them
// this lookup (the go clock, the RAM read, the registered compare)
always @(posedge clk) begin
	l_p1   <= l_req;
	l_tag1 <= l_addr[31:4+IDX];
	if (!nreset) l_p1 <= 1'b0;
end
assign l_done = l_p1;
assign l_hit  = l_p1 && sweep_done && ta_q[TW] && (ta_q[TW-1:0] == l_tag1);
assign l_data = da_q;

// ---------------------------------------------------------------- stores (port B) and the sweep
reg   [2:0]  s_st;                              // 0 idle, 1 tag read, 2 line 1, 3 tag read, 4 line 2
reg  [31:0]  sa;
reg  [31:0]  sd;
reg   [2:0]  sn;                                // bytes
wire  [2:0]  s_bytes = (s_size == `AP040_SZ_B) ? 3'd1 : (s_size == `AP040_SZ_W) ? 3'd2 : 3'd4;
wire         s_cross = ({1'b0, sa[3:0]} + {2'b0, sn}) > 5'd16;
reg          i_pend;                            // an invalidation waits for port B
reg  [IDX-1:0] i_idx;
// (sonic-coh, 2026-10-28) The island decides on a store with s_rdy of one clock and
// presents it (s_we) in the next, so a store on s_we is always taken, and an invalidation
// that arrived in between (i_we the clock before, i_pend now) waits for it: before the
// fix s_rdy fell with i_pend only, and a store decided in the i_we clock was dropped
// here while the island believed it taken - a stale line, seen as a wrong return
// address popped from a stack line the L2 held (tb_dmacoh).
// (MegaMac 2026-11-05 (l2-alloc-race, second half): ... and not in the clock of an allocation
// through port A (!a_we). An invalidation that reached the island one clock before a fill's
// answer was written here in the clock of that fill's allocation; on one index (another line
// of it: the fill's own line is poisoned by the island) that is a write/write on the tag RAM,
// which a real block RAM leaves undefined - a valid entry with a mixed tag would answer for
// an address nobody ever filled. A simulator hides it (the last write wins). The invalidation
// now waits a clock and then clears the index: the new line is lost, which is always safe.)
wire         i_go = i_pend && (s_st == 3'd0) && !sw_run && !s_we && !a_we;
assign s_rdy = (s_st == 3'd0) && sweep_done && !i_pend && !i_we;

// the lanes a store writes, and their bytes: byte j (0 = the first) of the operand to
// lane sa[3:0] + j; the lanes past 15 belong to the next line (second = 1)
integer j;
reg  [15:0]  m_lanes;
reg [127:0]  m_bytes;
reg   [4:0]  m_lane;
reg   [7:0]  m_byte;
always @(*) begin
	m_lanes = 16'd0;
	m_bytes = 128'd0;
	for (j = 0; j < 4; j = j + 1) begin
		if (j < sn) begin
			m_lane = {1'b0, sa[3:0]} + j[4:0];
			m_byte = sd[8*(sn - 1 - j) +: 8];
			if (s_st == 3'd4) m_lane = m_lane - 5'd16;    // the second line's lanes
			if (m_lane < 5'd16) begin
				m_lanes[m_lane[3:0]] = 1'b1;
				m_bytes[127 - 8*m_lane[3:0] -: 8] = m_byte;
			end
		end
	end
end

wire [31:4]    sa2       = sa[31:4] + 1'b1;         // the next line (a crossing store)
wire [IDX-1:0] s_idx2    = sa2[4+IDX-1:4];
wire           s_tag_hit = tb_q[TW] && (tb_q[TW-1:0] == (s_st == 3'd4 ? sa2[31:4+IDX] : sa[31:4+IDX]));

always @(*) begin
	db_addr = (s_st == 3'd4) ? s_idx2 : sa[4+IDX-1:4];
	db_d    = m_bytes;
	db_we   = ((s_st == 3'd2 || s_st == 3'd4) && s_tag_hit) ? m_lanes : 16'd0;
	if (sw_run) begin
		tb_addr = sw_cnt[IDX-1:0];
		tb_we   = 1'b1;
		tb_d    = {(TW+1){1'b0}};
	end else if (i_go) begin
		tb_addr = i_idx;
		tb_we   = 1'b1;
		tb_d    = {(TW+1){1'b0}};
	end else begin
		tb_addr = (s_st == 3'd3 || s_st == 3'd4) ? s_idx2 : sa[4+IDX-1:4];
		tb_we   = 1'b0;
		tb_d    = {(TW+1){1'b0}};
	end
end

always @(posedge clk) begin
	if (!nreset) begin
		sw_run     <= 1'b1;
		sw_cnt     <= {(IDX+1){1'b0}};
		sweep_done <= 1'b0;
		s_st       <= 3'd0;
		i_pend     <= 1'b0;
	end else begin
		if (i_we) begin                         // (at most one in flight: the island spaces them)
			i_pend <= 1'b1;
			i_idx  <= i_addr[4+IDX-1:4];
		end else if (i_go) i_pend <= 1'b0;
		if (sw_run) begin
			sw_cnt <= sw_cnt + 1'b1;
			if (sw_cnt[IDX]) begin                  // 2^IDX lines done
				sw_run     <= 1'b0;
				sweep_done <= 1'b1;
			end
		end
		case (s_st)
			3'd0: if (s_we) begin                  // (decided on s_rdy a clock ago: always taken)
				sa   <= s_addr;
				sd   <= s_wdata;
				sn   <= s_bytes;
				s_st <= 3'd1;
			end
			3'd1: s_st <= 3'd2;                    // the tag of line 1 is read
			3'd2: s_st <= s_cross ? 3'd3 : 3'd0;   // line 1 updated (if here)
			3'd3: s_st <= 3'd4;                    // the tag of line 2
			3'd4: s_st <= 3'd0;                    // line 2 updated
			default: s_st <= 3'd0;
		endcase
	end
end

// MegaMac 2026-11-05: the rules the island has to keep, checked in every simulation (a line that
// starts with FAIL fails the benches). Port A and port B must never meet on one index in a way a
// block RAM does not define or this cache does not expect.
// synthesis translate_off
integer chk_n = 0;
always @(posedge clk) if (nreset && sweep_done && a_we && chk_n < 8) begin
	if (tb_we && ta_addr == tb_addr) begin
		chk_n = chk_n + 1;
		$display("FAIL: ap040_l2 - an allocation (%h0) and an invalidation write the tag of index %h in one clock", a_addr[31:4], ta_addr);
	end
	if (s_st != 3'd0 && ta_addr == ((s_st == 3'd3 || s_st == 3'd4) ? s_idx2 : sa[4+IDX-1:4])) begin
		chk_n = chk_n + 1;
		$display("FAIL: ap040_l2 - an allocation (%h0) while a store to %h is between its tag read and its write (s_st %0d) on that index", a_addr[31:4], sa, s_st);
	end
end
// synthesis translate_on

endmodule
