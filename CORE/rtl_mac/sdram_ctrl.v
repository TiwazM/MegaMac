//////////////////////////////////////////////////////////////////////////////
//////////////////////////////////////////////////////////////////////////////
//                                                                          //
// Copyright (c) 2009/2011 Tobias Gubener                                   //
// Subdesign fAMpIGA by TobiFlex                                            //
//                                                                          //
// This source file is free software: you can redistribute it and/or modify //
// it under the terms of the GNU General Public License as published        //
// by the Free Software Foundation, either version 3 of the License, or     //
// (at your option) any later version.                                      //
//                                                                          //
// This source file is distributed in the hope that it will be useful,      //
// but WITHOUT ANY WARRANTY; without even the implied warranty of           //
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the            //
// GNU General Public License for more details.                             //
//                                                                          //
// You should have received a copy of the GNU General Public License        //
// along with this program.  If not, see <http://www.gnu.org/licenses/>.    //
//                                                                          //
//////////////////////////////////////////////////////////////////////////////
//////////////////////////////////////////////////////////////////////////////
//
// Code re-work:
// - Shrink 16 to 12 cycles to work at quarter lower frequency with the same performance.
// - Support for 64MB SDRAM
//
// (C)2019 Alexey Melnikov
//


module sdram_ctrl
(
	// system
	input             sysclk,
	input             c_7m,
	input             reset_n,
	input             cache_rst,
	input             cache_inhibit,
	input       [3:0] cpu_cache_ctrl,
	// sdram
	output reg [12:0] sd_addr,
	output reg  [1:0] sd_ba,
	output            sd_cs,
	output reg        sd_we,
	output reg        sd_ras,
	output reg        sd_cas,
	output reg  [1:0] sd_dqm,
	// MiSTer2MEGA65 (Megamiga, fork of AExp), October 2026: a procedurally driven
	// "inout reg" is a Quartus extension (Icarus rejects it, Vivado may infer it
	// badly): the data bus is now an output register plus an output-enable
	// register and a continuous tri-state assignment - same timing, and the shape
	// Vivado packs into the IOB (OFF + TFF + IFF).
	//inout  reg [15:0] sd_data,
	inout      [15:0] sd_data,
	output reg        sd_clk,
	output            sd_cke,
	// chip
	//input      [24:1] chipAddr,
	input      [25:1] chipAddr,     // MegaMac 2026-11-06: bit 25 = column bit 9, like cpuAddr (the firmware's read window: all 64 MB)
	input             chipL,
	input             chipU,
	input             chipRW,
	input             chipDMA,
	input      [15:0] chipWR,
	output reg [15:0] chipRD,
	output     [47:0] chip48,
	// cpu
	// Megamiga 0.7: + bit 25 = column bit 9, the upper half of every row (the 32 MB Zorro III
	// board, all four banks); the chipset port stays in the lower halves
	//input      [24:1] cpuAddr,
	input      [25:1] cpuAddr,
	input             cpuCS,
	input       [1:0] cpustate,
	input             cpuL,
	input             cpuU,
	input      [15:0] cpuWR,
	output     [15:0] cpuRD,
	output            ramready,
	// MiSTer2MEGA65 (Megamiga), October 2026: a third port for the core's floppy and IDE
	// boot ROM buffers (formerly in HyperRAM). It addresses the UPPER HALF of every row of
	// bank 0 (column bit 9 = 1), which the Amiga ports never use - their 24-bit address
	// only reaches columns 0..511 - so the area is disjoint from Chip/Slow/Kick RAM by
	// construction. One word per request: flpReq toggles to request, flpAck toggles back
	// when the access is done (read data in flpRD). Priority: chipset first, then this
	// port - but never twice in a row while the CPU waits, and never while a refresh is
	// due - then the CPU, then refresh.
	// Megamiga 0.7: UNUSED (tied off by amiga_sdram since floppy-direct) and its slot removed:
	// the upper halves of the rows now hold the 32 MB Zorro III board (cpuAddr[25]).
	input             flpReq,
	input      [22:1] flpAddr,
	input             flpWE,
	input             flpL,
	input             flpU,
	input      [15:0] flpWR,
	output reg [15:0] flpRD,
	output reg        flpAck,
	// Megamiga, October 2026 (branch cpu040): the 68040's Fast RAM port, 32 bits wide,
	// without the 16-bit CPU bus and its handshake. fpReq toggles to request, fpAck toggles
	// back when the access is done. A write is one slot: one WRITE per 16-bit half that has
	// a byte enable (fpBE[3] = the byte at the long's address, bits 31:24), the second one
	// into the row the first left open. A read is one burst of
	// four words per slot: the aligned 8 bytes holding the long, or with fpLine the whole
	// 16-byte line in two slots; fpRD holds the line as the 68040's fill channel wants it
	// (the word at line offset 0 in bits 127:112), a single read in its half of it. It does
	// not go through cpu_cache_new: the 68040 has its own caches (and cpu_wrapper keeps
	// that cache off while this port is in use). Priority: after a CPU write, before a CPU
	// read, and never while a refresh is due.
	input             fpReq,
	input             fpWE,
	input             fpLine,
	//input      [24:2] fpAddr,
	input      [25:2] fpAddr,       // Megamiga 0.7: bit 25 = column bit 9, like cpuAddr
	input       [3:0] fpBE,
	input      [31:0] fpWR,
	input      [95:0] fpWL,         // MegaMac 2026-12-24 (lat3): a line write's longwords 1..3 (fpLine with fpWE)
	output reg [127:0] fpRD,
	output reg        fpAck,
	// Megamiga 0.7: the IDE board's DMA (ide_board.vhd) - a second client of the fp_* slots,
	// same protocol and timing (dmRD = fpRD, the line of the last read slot of either client).
	// A one-sysclk front end (p_*) picks the client and registers its request with its
	// address and data, so both clients pass through one register stage; with both waiting
	// they take turns. Writes snoop cpu_cache_new (the TG68K's cache) like chipset writes.
	input             dmReq,
	input             dmWE,
	input             dmLine,
	//input      [24:2] dmAddr,
	input      [25:2] dmAddr,       // Megamiga 0.7: bit 25 = column bit 9, like cpuAddr
	input       [3:0] dmBE,
	input      [31:0] dmWR,
	output reg        dmAck,
	// MegaMac 2026-11-16 (ram-copy): the DMA port's own copy of the line, taken as dmAck toggles -
	// fpRD is overwritten by the 68040 port's next read slot, which can come within a few bus
	// clocks of the ack while a frame copy's reader is still sampling (the SONIC had the same
	// exposure, a longword at a time)
	output reg [127:0] dmRD
);

initial flpAck = 1'b0;   // Megamiga: no initialiser on an output port in SystemVerilog mode
initial fpAck  = 1'b0;
initial dmAck  = 1'b0;
initial dmRD   = 128'd0;

// Megamiga 0.7: the fp_* / dm* front end. p_sel picks the client whose request p_req and
// the p_* data hold one clock later (p_selq says whose they are). The acknowledge is used
// live (an access acknowledged in a slot's last state is not pending in the next RAS).
reg        p_sel = 0, p_selq = 0, p_last = 0;
reg        p_req = 0, p_we = 0, p_line = 0;
reg [25:2] p_addr;
reg  [3:0] p_be;
reg [31:0] p_wr;
reg [95:0] p_wl;        // (lat3) the fp client's line write: longwords 1..3 (the dm port writes no lines)
wire       p_pend = p_req ^ (p_selq ? dmAck : fpAck);
always @(posedge sysclk) begin
	p_selq <= p_sel;
	p_req  <= p_sel ? dmReq  : fpReq;
	p_we   <= p_sel ? dmWE   : fpWE;
	p_line <= p_sel ? dmLine : fpLine;
	p_addr <= p_sel ? dmAddr : fpAddr;
	p_be   <= p_sel ? dmBE   : fpBE;
	p_wr   <= p_sel ? dmWR   : fpWR;
	p_wl   <= fpWL;
	// switch only while the selected client has nothing pending (and no switch is on its way),
	// judged by its LIVE request: p_req takes the same sample at this edge, so a request that
	// arrives now is either seen here (no switch) or not in p_req either (no slot starts for it
	// while the p_* change over to the other client)
	if(p_sel == p_selq && !(p_sel ? (dmReq ^ dmAck) : (fpReq ^ fpAck))) begin
		if((dmReq ^ dmAck) && (!(fpReq ^ fpAck) || !p_last)) p_sel <= 1;
		else if(fpReq ^ fpAck)                               p_sel <= 0;
	end
end


reg [15:0] sd_data_out;
reg        sd_data_oe = 0;
assign sd_data = sd_data_oe ? sd_data_out : 16'hZZZZ;

assign sd_cs = 0;
assign sd_cke = 1;

//// parameters ////
localparam [2:0]
	IDLE = 0,
	CHIP = 1,
	CPU_READCACHE = 2,
	CPU_WRITECACHE = 3,
	FLOPPY = 4,           // Megamiga: the floppy/IDE ROM port
	FP_READ = 5,          // Megamiga: the 68040's Fast RAM port
	FP_WRITE = 6;

// MiSTer2MEGA65 (Megamiga), October 2026: these registers were declared below
// their first use (in the cpu_cache_new port map and in early always blocks).
// Quartus resolves that; Vivado creates IMPLICIT 1-BIT NETS at such port
// connections ("already implicitly declared"), which would cut e.g. sdata_reg to
// one bit inside the cache. All are declared here now; the original declarations
// below are kept as comments.
reg        cache_fill;
reg  [3:0] initstate;
reg        init_done;
reg  [3:0] sdram_state = 4'd0;   // (lat3: no c_7m re-sync any more - the initial value is the reset)
reg  [2:0] slot_type = IDLE;
reg [15:0] sdata_reg;
reg        chipWE;
// Megamiga 0.7: the snoop's own copy of the chipset write (see the RAS state)
reg [25:1] snoopAddr;   // (bit 25: the 32 MB Zorro III board)
reg [15:0] snoopWR;
reg  [1:0] snoopBS;


////////////////////////////////////////
// reset
////////////////////////////////////////

reg reset;
always @(posedge sysclk) begin
	reg [7:0] reset_cnt;

	if(!reset_n) begin
		reset_cnt     <= 0;
		reset         <= 0;
	end else begin
		if(reset_cnt == 170) begin
			if(sdram_state == 15) reset <= 1;
		end
		else begin
			reset_cnt <= reset_cnt + 8'd1;
		end
	end
end

wire ramsel = cpuCS & (~&cpustate | ~cpuU | ~cpuL);

// cpu cache
wire cache_rd_ack;
wire cache_wr_ack;
wire cache_req;
cpu_cache_new cpu_cache
(
	.clk              (sysclk),                // clock
	.rst              (!reset || !cache_rst),  // cache reset
	.cpu_cache_ctrl   (cpu_cache_ctrl),        // CPU cache control
	.cache_inhibit    (cache_inhibit),         // cache inhibit
	.cpu_cs           (ramsel),                // cpu activity
	.cpu_adr          (cpuAddr),               // cpu address
	.cpu_bs           ({!cpuU, !cpuL}),        // cpu byte selects
	.cpu_we           (cpustate == 3),         // cpu write
	.cpu_ir           (cpustate == 0),         // cpu instruction read
	.cpu_dr           (cpustate == 2),         // cpu data read
	.cpu_dat_w        (cpuWR),                 // cpu write data
	.cpu_dat_r        (cpuRD),                 // cpu read data
	.cpu_ack          (cache_rd_ack),          // cpu acknowledge
	.wb_en            (cache_wr_ack),          // write enable
	.sdr_dat_r        (sdata_reg),             // sdram read data
	.sdr_read_req     (cache_req),             // sdram read request from cache
	.sdr_read_ack     (cache_fill),            // sdram read acknowledge to cache
	.snoop_act        (chipWE),                // snoop act (write only - just update existing data in cache)
	// Megamiga 0.7: the address, data and byte selects of the chipset WRITE, captured with
	// it - the live chip bus (and a chipWE left over from an earlier write slot) made the
	// snoop "update" whatever the CPU was fetching through the cache with bus junk, which
	// turbo Kickstart exposed (the chip address lines carry the CPU's ROM address then)
	//.snoop_adr        (chipAddr),              // snoop address
	//.snoop_dat_w      (chipWR),                // snoop write data
	//.snoop_bs         ({!chipU, !chipL})       // snoop byte selects
	.snoop_adr        (snoopAddr),             // snoop address
	.snoop_dat_w      (snoopWR),               // snoop write data
	.snoop_bs         (snoopBS)                // snoop byte selects
);

// (cache_fill: driven by the scheduler below since lat3's free-running slots, 2026-12-24)

// write buffer, enables CPU to continue while a write is in progress
reg        write_ena;
reg        write_req;
reg        write_ack;
reg  [1:0] write_dqm;
reg [25:1] writeAddr;   // Megamiga 0.7: bit 25 = column bit 9
reg [15:0] writeDat;

always @ (posedge sysclk) begin
	reg  [1:0] write_state;

	if(~reset_n) begin
		write_req   <= 0;
		write_ena   <= 0;
		write_state <= 0;
	end else begin
		case(write_state)
			default:
				if(~write_ena && ramsel && cpustate == 3) begin
					writeAddr <= cpuAddr;
					writeDat  <= cpuWR;
					write_dqm <= {cpuU, cpuL};
					write_req <= 1;
					if(cache_wr_ack) begin
						write_ena   <= 1;
						write_state <= 1;
					end
				end

			1: if(write_ack) begin
					write_req   <= 0;
					write_state <= 2;
				end

			2: if(!write_ack) begin
					write_state <= 0;
				end
		endcase

		if(~ramsel) write_ena <= 0;
	end
end

assign ramready = cache_rd_ack || write_ena;

//// chip line read: the scheduler below routes the burst's words (the floppy port is gone) ////
reg [15:0] chip48_1, chip48_2, chip48_3;
assign chip48 = {chip48_1, chip48_2, chip48_3};
initial flpRD = 16'd0;


////////////////////////////////////////
// SDRAM control
////////////////////////////////////////


//// init counter ////
//reg [3:0] initstate;
//reg       init_done;
always @ (posedge sysclk) begin
	if(!reset) begin
		initstate <= 0;
		init_done <= 0;
	end else begin
		if (sdram_state == 15) begin
			if(~&initstate) initstate <= initstate + 1'd1;
			else init_done <= 1;
		end
	end
end


//// sdram state ////
//reg [3:0] sdram_state;
// MegaMac 2026-12-24 (lat3, free-running slots): the counter is no longer re-synchronised to
// c_7m - the 7 MHz grid was the Amiga chipset's; here it only clocks the SDRAM (sd_clk = bit 0)
// and paces the init sequence. The scheduler below issues commands in even cycles whenever
// the chip's timing allows, not at a slot's state 0.
always @ (posedge sysclk) begin
	sdram_state <= sdram_state + 1'd1;
end

//// sdram control: the scheduler ////
// MegaMac 2026-12-24 (lat3, items 5b + 5c): free-running slots and the open row. Commands and
// write data go out in EVEN cycles of sysclk (sampled by the chip at the end of the odd cycle
// after, as the 16-state slot machine did at its even states); read data is sampled at the end
// of odd cycles into sdata_reg (a READ issued in even cycle t has its words there at t+6, t+8,
// t+10, t+12). Every bank keeps its row open (no auto precharge); a row change is PRECHARGE,
// ACTIVE, CAS. Countdowns in SDRAM clocks (one per even cycle) keep tRCD 1, tRAS 3, tWR 2 after
// the burst's last word, tRP 1, the read burst out before a precharge, tRFC 4 (a countdown set to N-1
// in cycle t allows the action in cycle t+N), and the data bus:
// after a READ the next READ four clocks later and the next WRITE six (one clock of turnaround
// behind the read's last word), after a WRITE the next of either four. Reads in flight are a
// two-entry queue (rb0 receiving, rb1 issued); a write's words 1..3 ride a three-word pipeline
// behind its CAS. The init sequence above is untouched (its commands at sdram_state == 0).
localparam [2:0] CT_FP_RD = 3'd0, CT_FP_WR = 3'd1, CT_CHIP_RD = 3'd2, CT_CHIP_WR = 3'd3, CT_CPU_RD = 3'd4, CT_CPU_WR = 3'd5;

reg  [2:0] c_rcd [0:3];        // ACTIVE -> CAS
reg  [2:0] c_ras [0:3];        // ACTIVE -> PRECHARGE
reg  [2:0] c_wr  [0:3];        // WRITE -> PRECHARGE (the burst's last word + tWR)
reg  [2:0] c_rp  [0:3];        // PRECHARGE -> ACTIVE
reg  [2:0] c_rdp [0:3];        // READ -> PRECHARGE (the burst out)
reg        b_open [0:3];
reg [12:0] b_row  [0:3];
reg  [2:0] c_rdok, c_wrok, c_rfc, rd_dqm;
reg  [7:0] ref_cnt;
reg        ref_due;
reg        cur_v, cur_rd, cur_line, cur_half, cur_dm;
reg  [2:0] cur_t;
reg  [1:0] cur_ba;
reg [12:0] cur_row;
reg  [9:0] cur_col;
reg [15:0] cur_w0, cur_w1, cur_w2, cur_w3;
reg  [1:0] cur_m0, cur_m1, cur_m2, cur_m3;
reg [15:0] wd1, wd2, wd3;      // the write pipeline
reg  [1:0] wm1, wm2, wm3;
reg        wv1, wv2, wv3;
reg        wsn1;               // ... and the snoop of the single write's low half
reg        rb0_v, rb1_v, rb0_half, rb1_half, rb0_dm, rb1_dm, rb0_last, rb1_last;
reg  [2:0] rb0_t, rb1_t;
reg  [2:0] rb0_wait, rb1_wait;
reg  [1:0] rb0_n;
reg [47:0] fp_sh;
reg        chip_done;
reg        p_served;           // the fp/dm request at hand has been taken (until its ack)
integer    k;

wire       even = ~sdram_state[0];
wire       chip_req = (~chipDMA | ~chipRW) & ~chip_done;
wire       cpu_rd_busy = (rb0_v && rb0_t == CT_CPU_RD) || (rb1_v && rb1_t == CT_CPU_RD) || (cur_v && cur_t == CT_CPU_RD);
wire       all_closed = !(b_open[0] | b_open[1] | b_open[2] | b_open[3]);
wire       pre_all_ok = (c_ras[0] == 0) && (c_ras[1] == 0) && (c_ras[2] == 0) && (c_ras[3] == 0) &&
                        (c_wr[0]  == 0) && (c_wr[1]  == 0) && (c_wr[2]  == 0) && (c_wr[3]  == 0) &&
                        (c_rdp[0] == 0) && (c_rdp[1] == 0) && (c_rdp[2] == 0) && (c_rdp[3] == 0);
wire       all_rp0 = (c_rp[0] == 0) && (c_rp[1] == 0) && (c_rp[2] == 0) && (c_rp[3] == 0);

// the request chosen when none is in progress (priority: chipset, the write buffer, fp/dm, the cache)
reg        sel_v, sel_rd, sel_line, sel_dm, sel_half;
reg  [2:0] sel_t;
reg  [1:0] sel_ba;
reg [12:0] sel_row;
reg  [9:0] sel_col;
reg [15:0] sel_w0, sel_w1, sel_w2, sel_w3;
reg  [1:0] sel_m0, sel_m1, sel_m2, sel_m3;
always @(*) begin
	sel_v = 0; sel_rd = 0; sel_line = 0; sel_dm = 0; sel_half = 0; sel_t = CT_FP_RD;
	sel_ba = 0; sel_row = 0; sel_col = 0;
	sel_w0 = 0; sel_w1 = 0; sel_w2 = 0; sel_w3 = 0; sel_m0 = 2'b11; sel_m1 = 2'b11; sel_m2 = 2'b11; sel_m3 = 2'b11;
	if (chip_req) begin
		sel_v = 1; sel_rd = chipRW; sel_t = chipRW ? CT_CHIP_RD : CT_CHIP_WR;
		sel_ba = chipAddr[24:23]; sel_row = chipAddr[22:10]; sel_col = {chipAddr[25], chipAddr[9:1]};
		sel_w0 = chipWR; sel_m0 = {chipU, chipL};
	end
	else if (write_req) begin
		sel_v = 1; sel_rd = 0; sel_t = CT_CPU_WR;
		sel_ba = writeAddr[24:23]; sel_row = writeAddr[22:10]; sel_col = {writeAddr[25], writeAddr[9:1]};
		sel_w0 = writeDat; sel_m0 = write_dqm;
	end
	else if (p_pend && !p_served) begin
		sel_v = 1; sel_rd = ~p_we; sel_t = p_we ? CT_FP_WR : CT_FP_RD; sel_line = p_line; sel_dm = p_selq;
		sel_half = p_line ? 1'b0 : p_addr[3];                 // a single read: which half of the line register
		sel_ba = p_addr[24:23]; sel_row = p_addr[22:10];
		// a read bursts from its 8-byte half (the line register fills in natural order), a
		// single write from the longword's own column (its two halves = burst words 0, 1;
		// words 2, 3 wrap inside the four-word block, masked), a line write from the line
		sel_col = p_we ? (p_line ? {p_addr[25], p_addr[9:4], 3'b000} : {p_addr[25], p_addr[9:2], 1'b0})
		               : {p_addr[25], p_addr[9:4], p_line ? 1'b0 : p_addr[3], 2'b00};
		if (p_line) begin
			sel_w0 = p_wr[31:16]; sel_w1 = p_wr[15:0]; sel_w2 = p_wl[95:80]; sel_w3 = p_wl[79:64];
			sel_m0 = 2'b00; sel_m1 = 2'b00; sel_m2 = 2'b00; sel_m3 = 2'b00;
		end
		else begin
			sel_w0 = p_wr[31:16]; sel_w1 = p_wr[15:0];
			sel_m0 = ~p_be[3:2]; sel_m1 = ~p_be[1:0];
		end
	end
	else if (cache_req && !cpu_rd_busy) begin
		sel_v = 1; sel_rd = 1; sel_t = CT_CPU_RD;
		sel_ba = cpuAddr[24:23]; sel_row = cpuAddr[22:10]; sel_col = {cpuAddr[25], cpuAddr[9:1]};
	end
end

// the access worked on this cycle: the one in progress (a chosen request is registered into
// cur_* one even cycle before its first command - the selection's priority chain and address
// decode are a cycle of their own; the first build with the selection and the step in one cycle
// failed timing by 1.6 ns on the 113.5 MHz clock: the cache's request to the command registers)
wire        nx_v    = cur_v;
wire        nx_rd   = cur_rd;
wire        nx_line = cur_line;
wire        nx_half = cur_half;
wire        nx_dm   = cur_dm;
wire  [2:0] nx_t    = cur_t;
wire  [1:0] nx_ba   = cur_ba;
wire [12:0] nx_row  = cur_row;
wire  [9:0] nx_col  = cur_col;
wire [15:0] nx_w0   = cur_w0;
wire [15:0] nx_w1   = cur_w1;
wire [15:0] nx_w2   = cur_w2;
wire [15:0] nx_w3   = cur_w3;
wire  [1:0] nx_m0   = cur_m0;
wire  [1:0] nx_m1   = cur_m1;
wire  [1:0] nx_m2   = cur_m2;
wire  [1:0] nx_m3   = cur_m3;
wire        nx_open  = b_open[nx_ba] && (b_row[nx_ba] == nx_row);
wire        nx_cas_ok = nx_open && (c_rcd[nx_ba] == 0) && (nx_rd ? (c_rdok == 0) : (c_wrok == 0)) && !wv1;
wire        nx_pre_ok = b_open[nx_ba] && !nx_open && (c_ras[nx_ba] == 0) && (c_wr[nx_ba] == 0) && (c_rdp[nx_ba] == 0);
wire        nx_act_ok = !b_open[nx_ba] && (c_rp[nx_ba] == 0);
wire        ref_hold = ref_due && !cur_v;         // a refresh due: no new access until it is done
wire        rb0_free = !rb0_v || (rb0_wait == 0 && rb0_n == 2'd3);   // (receiving its last word this cycle)

always @ (posedge sysclk) begin
	sd_clk <= sdram_state[0];
	if(sdram_state[0]) sdata_reg <= sd_data;

	if(!init_done) begin
		for (k = 0; k < 4; k = k + 1) begin
			c_rcd[k] <= 0; c_ras[k] <= 0; c_wr[k] <= 0; c_rp[k] <= 0; c_rdp[k] <= 0; b_open[k] <= 0; b_row[k] <= 0;
		end
		c_rdok <= 0; c_wrok <= 0; c_rfc <= 0; rd_dqm <= 0; ref_cnt <= 0; ref_due <= 0;
		cur_v <= 0; wv1 <= 0; wv2 <= 0; wv3 <= 0; wsn1 <= 0;
		rb0_v <= 0; rb1_v <= 0; rb0_n <= 0;
		chip_done <= 0; p_served <= 0;
		cache_fill <= 0; write_ack <= 0; chipWE <= 0;
		sd_dqm <= 3; sd_ba <= 0; sd_data_oe <= 0;
		if(~sdram_state[0]) begin
			sd_ras <= 1; sd_cas <= 1; sd_we <= 1;
		end
		if(sdram_state == 0) begin
			case(initstate)
				4 : begin // PRECHARGE
					sd_addr[10]  <= 1; // all banks
					sd_ras       <= 0;
					sd_cas       <= 1;
					sd_we        <= 0;
				end
				8,10 : begin // AUTOREFRESH
					sd_ras       <= 0;
					sd_cas       <= 0;
					sd_we        <= 1;
				end
				13 : begin // LOAD MODE REGISTER
					sd_ras       <= 0;
					sd_cas       <= 0;
					sd_we        <= 0;
					// MegaMac 2026-12-24 (lat3): bit 9 (write burst = single location) cleared - writes burst
					// four words like the reads: a 68040 port line is two bursts of four words, a single
					// write presents its two halves as burst words 0 and 1 and masks words 2 and 3 with DQM
					// (every other writer masks words 1..3). Was 13'b0001000100010.
					sd_addr      <= 13'b0000000100010; // CL=2, BURST=4, write burst 4
				end
			endcase
		end
	end
	else begin
		// the refresh timer (free-running sysclks: 256 = 2.25 us, as the 16-slot count was)
		ref_cnt <= ref_cnt + 1'd1;
		if (&ref_cnt) ref_due <= 1;
		// the chipset port is served once per presentation
		if (chipDMA & chipRW) chip_done <= 0;
		write_ack <= 0;
		chipWE    <= 0;

		if (!even) begin
			// the odd cycle: the fill pulse for the cache's word arriving in the next even cycle
			cache_fill <= rb0_v && (rb0_t == CT_CPU_RD) && (rb0_wait == 0);
		end
		else begin
			cache_fill <= 0;
			// ---- the countdowns
			for (k = 0; k < 4; k = k + 1) begin
				if (c_rcd[k] != 0) c_rcd[k] <= c_rcd[k] - 1'd1;
				if (c_ras[k] != 0) c_ras[k] <= c_ras[k] - 1'd1;
				if (c_wr[k]  != 0) c_wr[k]  <= c_wr[k]  - 1'd1;
				if (c_rp[k]  != 0) c_rp[k]  <= c_rp[k]  - 1'd1;
				if (c_rdp[k] != 0) c_rdp[k] <= c_rdp[k] - 1'd1;
			end
			if (c_rdok != 0) c_rdok <= c_rdok - 1'd1;
			if (c_wrok != 0) c_wrok <= c_wrok - 1'd1;
			if (c_rfc  != 0) c_rfc  <= c_rfc  - 1'd1;
			if (rd_dqm != 0) rd_dqm <= rd_dqm - 1'd1;
			if (rb0_v && rb0_wait != 0) rb0_wait <= rb0_wait - 1'd1;
			if (rb1_v && rb1_wait != 0) rb1_wait <= rb1_wait - 1'd1;

			// ---- the default command: NOP; the data bus: the write pipeline's next word
			sd_ras <= 1; sd_cas <= 1; sd_we <= 1;
			sd_data_oe <= 0;
			sd_dqm <= (rd_dqm != 0) ? 2'b00 : 2'b11;
			if (wv1) begin
				sd_data_out <= wd1; sd_data_oe <= 1; sd_dqm <= wm1;
				if (wsn1) begin                                  // the single write's low half: the snoop
					chipWE <= 1; snoopAddr <= {p_addr, 1'b1}; snoopWR <= wd1; snoopBS <= ~wm1;
				end
			end
			wd1 <= wd2; wm1 <= wm2; wv1 <= wv2;
			wd2 <= wd3; wm2 <= wm3; wv2 <= wv3;
			wv3 <= 0; wsn1 <= 0;

			// ---- a read word arrives (rb0): route it
			if (rb0_v && rb0_wait == 0) begin
				rb0_n <= rb0_n + 1'd1;
				case (rb0_t)
					CT_FP_RD: begin
						fp_sh <= {fp_sh[31:0], sdata_reg};
						if (rb0_n == 2'd3) begin
							if (rb0_half) fpRD[63:0]   <= {fp_sh, sdata_reg};
							else          fpRD[127:64] <= {fp_sh, sdata_reg};
							if (rb0_last) begin
								if (rb0_dm) begin
									dmAck <= ~dmAck;
									dmRD  <= rb0_half ? {fpRD[127:64], fp_sh, sdata_reg} : {fp_sh, sdata_reg, fpRD[63:0]};
								end
								else fpAck <= ~fpAck;
								p_last   <= rb0_dm;
								p_served <= 0;
							end
						end
					end
					CT_CHIP_RD: case (rb0_n)
						2'd0: chipRD   <= sdata_reg;
						2'd1: chip48_1 <= sdata_reg;
						2'd2: chip48_2 <= sdata_reg;
						2'd3: chip48_3 <= sdata_reg;
					endcase
					default: ;                                   // CT_CPU_RD: cache_fill pulsed, the cache takes sdata_reg
				endcase
				if (rb0_n == 2'd3) begin
					rb0_v <= rb1_v; rb0_t <= rb1_t; rb0_wait <= (rb1_wait != 0) ? rb1_wait - 1'd1 : 3'd0; rb0_n <= 0;
					rb0_half <= rb1_half; rb0_dm <= rb1_dm; rb0_last <= rb1_last;
					rb1_v <= 0;
				end
			end

			// ---- one command this cycle
			if (c_rfc != 0) begin
				// tRFC: nothing
			end
			else if (ref_hold) begin
				if (!all_closed) begin
					if (pre_all_ok) begin                        // PRECHARGE ALL
						sd_ras <= 0; sd_cas <= 1; sd_we <= 0; sd_addr[10] <= 1;
						for (k = 0; k < 4; k = k + 1) begin b_open[k] <= 0; c_rp[k] <= 0; end   // tRP 1: ACTIVE next cycle
					end
				end
				else if (all_rp0) begin                          // AUTO REFRESH
					sd_ras <= 0; sd_cas <= 0; sd_we <= 1;
					c_rfc   <= 3;                                    // tRFC 4
					ref_due <= 0;
				end
			end
			else if (!cur_v) begin
				if (sel_v) begin                                 // take the chosen request: its first command next cycle
					cur_v <= 1; cur_rd <= sel_rd; cur_line <= sel_line; cur_half <= sel_half; cur_dm <= sel_dm; cur_t <= sel_t;
					cur_ba <= sel_ba; cur_row <= sel_row; cur_col <= sel_col;
					cur_w0 <= sel_w0; cur_w1 <= sel_w1; cur_w2 <= sel_w2; cur_w3 <= sel_w3;
					cur_m0 <= sel_m0; cur_m1 <= sel_m1; cur_m2 <= sel_m2; cur_m3 <= sel_m3;
					if (sel_t == CT_FP_RD || sel_t == CT_FP_WR) p_served <= 1;
				end
			end
			else begin
				if (nx_cas_ok) begin
					// READ or WRITE: the row is open, the bus is free
					sd_ras <= 1; sd_cas <= 0; sd_we <= nx_rd;
					sd_ba  <= nx_ba;
					sd_addr <= {3'b000, nx_col};                 // A10 = 0: the row stays open
					if (nx_rd) begin
						sd_dqm <= 2'b00; rd_dqm <= 3;
						c_rdok <= 3; c_wrok <= 5; c_rdp[nx_ba] <= 4;    // READ -> READ 4, -> WRITE 6, -> PRECHARGE 5
						if (rb0_free) begin
							rb0_v <= 1; rb0_t <= nx_t; rb0_wait <= 2; rb0_n <= 0; rb0_half <= nx_half; rb0_dm <= nx_dm;
							rb0_last <= !nx_line || nx_half;
						end
						else begin
							rb1_v <= 1; rb1_t <= nx_t; rb1_wait <= 2; rb1_half <= nx_half; rb1_dm <= nx_dm;
							rb1_last <= !nx_line || nx_half;
						end
					end
					else begin
						sd_data_out <= nx_w0; sd_data_oe <= 1; sd_dqm <= nx_m0;
						wd1 <= nx_w1; wm1 <= nx_m1; wv1 <= 1;
						wd2 <= nx_w2; wm2 <= nx_m2; wv2 <= 1;
						wd3 <= nx_w3; wm3 <= nx_m3; wv3 <= 1;
						c_rdok <= 3; c_wrok <= 3; c_wr[nx_ba] <= 4;      // WRITE -> any 4, -> PRECHARGE 5 (the last word + tWR)
						case (nx_t)
							CT_CPU_WR: write_ack <= 1;
							CT_CHIP_WR: begin
								chip_done <= 1;
								chipWE <= 1; snoopAddr <= chipAddr; snoopWR <= chipWR; snoopBS <= {!chipU, !chipL};
							end
							CT_FP_WR: begin
								// the snoop of the high half here, the low half with word 1 (a single write)
								chipWE <= 1; snoopAddr <= {p_addr, 1'b0}; snoopWR <= nx_w0; snoopBS <= ~nx_m0;
								wsn1 <= !nx_line;
								if (!nx_line || nx_half) begin           // the (last) CAS acknowledges a write
									if (nx_dm) dmAck <= ~dmAck; else fpAck <= ~fpAck;
									p_last   <= nx_dm;
									p_served <= 0;
								end
							end
							default: ;
						endcase
					end
					if (nx_t == CT_CHIP_RD) chip_done <= 1;
					// the line's second half, or done
					if (nx_line && !nx_half) begin
						cur_half <= 1;
						cur_col  <= nx_col + 10'd4;
						if (!nx_rd) begin
							cur_w0 <= p_wl[63:48]; cur_w1 <= p_wl[47:32]; cur_w2 <= p_wl[31:16]; cur_w3 <= p_wl[15:0];
							cur_m0 <= 0; cur_m1 <= 0; cur_m2 <= 0; cur_m3 <= 0;
						end
					end
					else cur_v <= 0;
				end
				else if (nx_pre_ok) begin                        // PRECHARGE the bank (another row)
					sd_ras <= 0; sd_cas <= 1; sd_we <= 0; sd_ba <= nx_ba; sd_addr[10] <= 0;
					b_open[nx_ba] <= 0; c_rp[nx_ba] <= 0;            // tRP 1
				end
				else if (nx_act_ok) begin                        // ACTIVE
					sd_ras <= 0; sd_cas <= 1; sd_we <= 1; sd_ba <= nx_ba; sd_addr <= nx_row;
					b_open[nx_ba] <= 1; b_row[nx_ba] <= nx_row; c_rcd[nx_ba] <= 0; c_ras[nx_ba] <= 2;   // tRCD 1, tRAS 3
				end
			end
		end
	end
end

endmodule
