// MegaMac 2026-12-24 (lat3): a behavioural SDRAM chip for benches of sdram_ctrl.v - a 16-bit,
// four-bank part (the IS42S16320F-7 of the MEGA65) that decodes the command bus at its clock,
// keeps the data, and checks the timing rules the controller must keep: tRCD, tRP, tRAS, tRC,
// tWR, tRFC, a READ or WRITE only on an open row, an ACTIVE only on a precharged bank, a
// REFRESH only with every bank precharged, CL 2, a sequential burst of four, the DQM
// latencies (reads 2, writes 0), auto precharge, and the mode register's write burst length
// (single or four: what lat3 changes). Every violation prints "SDRAM: ..." and counts in
// `errors`. The memory: all four banks, rows 0..2^ROWB-1 (higher rows alias), every column.
//
// Timing in SDRAM clocks (sd_clk = 56.75 MHz, 17.6 ns): tRCD 15 ns = 1, tRP 15 ns = 1,
// tRAS 42 ns = 3, tRC 60 ns = 4, tWR (tDPL) = 2, tRFC 60 ns = 4.
`timescale 1ns/1ps
module sdram_chip #(
	parameter ROWB = 12                  // row bits kept (12 = 16M words: the island benches' 4 MB in bank 0 and more)
) (
	input             clk,
	input             cke,
	input             cs_n,
	input             ras_n,
	input             cas_n,
	input             we_n,
	input       [1:0] ba,
	input      [12:0] addr,
	input       [1:0] dqm,
	inout      [15:0] dq
);
	localparam T_RCD = 1, T_RP = 1, T_RAS = 3, T_RC = 4, T_WR = 2, T_RFC = 4;

	reg [15:0] mem [0:(1 << (2 + ROWB + 10)) - 1];
	integer errors = 0;
	integer reads = 0, writes = 0, acts = 0, refs = 0;

	// the mode register
	reg [2:0] mr_bl = 3'd2;       // burst length code (2 = 4)
	reg       mr_wbl = 1'b1;      // write burst single
	reg [2:0] mr_cl = 3'd2;

	// per bank
	reg        b_open [0:3];
	reg [12:0] b_row  [0:3];
	integer    b_act_t [0:3];     // the clock of the last ACTIVE
	integer    b_free_t [0:3];    // the bank may be activated from this clock on
	integer    b_wr_t [0:3];      // the clock of the last write data (tWR)
	integer    b_rd_t [0:3];      // the clock of the last read data
	integer    ref_free_t = 0;    // no command before this clock (tRFC)
	integer    t = 0;             // the clock count

	// the burst in flight (one at a time: the controller's slots never overlap)
	reg        bst_v = 0, bst_we, bst_ap;
	reg  [1:0] bst_ba;
	reg [12:0] bst_row;
	reg  [9:0] bst_col;
	integer    bst_n;             // words done
	integer    bst_len;
	integer    bst_start;         // the clock of the command

	// the read pipeline: data CL clocks after the command, DQM two clocks ahead
	reg [15:0] rd_q [0:3];
	reg        rd_v [0:3];
	reg  [1:0] dqm_q [0:3];
	reg [15:0] dq_out = 16'hzzzz;
	reg        dq_oe = 0;
	assign dq = dq_oe ? dq_out : 16'hzzzz;

	function [2 + ROWB + 10 - 1:0] idx(input [1:0] b, input [12:0] r, input [9:0] c);
		idx = {b, r[ROWB-1:0], c};
	endfunction

	integer i;
	initial begin
		for (i = 0; i < 4; i = i + 1) begin b_open[i] = 0; b_row[i] = 0; b_act_t[i] = -100; b_free_t[i] = 0; b_wr_t[i] = -100; b_rd_t[i] = -100; end
		for (i = 0; i < 4; i = i + 1) begin rd_v[i] = 0; rd_q[i] = 0; dqm_q[i] = 0; end
		for (i = 0; i < (1 << (2 + ROWB + 10)); i = i + 1) mem[i] = 16'h0000;
	end

	task err(input [8*96-1:0] what);
		begin errors = errors + 1; if (errors <= 20) $display("SDRAM: %0s at clock %0d", what, t); end
	endtask

	wire [3:0] cmd = {cs_n, ras_n, cas_n, we_n};
	localparam CMD_NOP = 4'b0111, CMD_ACT = 4'b0011, CMD_RD = 4'b0101, CMD_WR = 4'b0100,
	           CMD_PRE = 4'b0010, CMD_REF = 4'b0001, CMD_LMR = 4'b0000;

	always @(posedge clk) begin
		t = t + 1;
		// the read pipeline moves (data of the previous command), DQM masks two clocks later
		dqm_q[0] <= dqm; dqm_q[1] <= dqm_q[0];
		// a burst word this clock
		if (bst_v) begin
			if (bst_we) begin
				// the data for word bst_n is on dq now (write latency 0), masked by this clock's dqm
				if (!dqm[1]) mem[idx(bst_ba, bst_row, (bst_col & 10'h3FC) | ((bst_col + bst_n) & 10'h003))][15:8] = dq[15:8];
				if (!dqm[0]) mem[idx(bst_ba, bst_row, (bst_col & 10'h3FC) | ((bst_col + bst_n) & 10'h003))][7:0]  = dq[7:0];
				if (!(&dqm)) b_wr_t[bst_ba] = t;
				writes = writes + 1;
			end
			else begin
				// read data: into the pipeline, out CL clocks after the command
				rd_q[0] <= mem[idx(bst_ba, bst_row, (bst_col & 10'h3FC) | ((bst_col + bst_n) & 10'h003))];
				rd_v[0] <= 1;
				b_rd_t[bst_ba] = t;
				reads = reads + 1;
			end
			bst_n = bst_n + 1;
			if (bst_n == bst_len) begin
				bst_v = 0;
				if (bst_ap) begin
					// auto precharge: after the burst (reads) or after tWR (writes), then tRP
					b_open[bst_ba]   = 0;
					b_free_t[bst_ba] = (bst_we ? t + T_WR : t) + T_RP;
					if (t - b_act_t[bst_ba] < T_RAS - 1) err("auto precharge before tRAS");
				end
			end
		end
		else rd_v[0] <= 0;
		// CL 2: a word read at edge e is driven after e+1 and sampled at e+2; DQM read latency 2:
		// the word driven after this edge is masked by the DQM sampled at the edge before
		if (rd_v[0] && !(&dqm_q[0])) begin
			dq_out <= rd_q[0]; dq_oe <= 1;
		end
		else dq_oe <= 0;

		if (cke && cmd != CMD_NOP && cs_n == 0) begin
			if (t < ref_free_t) err("a command inside tRFC");
			case (cmd)
				CMD_ACT: begin
					if (b_open[ba]) err("ACTIVE on an open bank");
					if (t < b_free_t[ba]) err("ACTIVE before tRP");
					if (t - b_act_t[ba] < T_RC) err("ACTIVE before tRC");
					b_open[ba]  = 1;
					b_row[ba]   = addr;
					b_act_t[ba] = t;
					acts = acts + 1;
				end
				CMD_RD, CMD_WR: begin
					if (!b_open[ba]) err("READ/WRITE on a closed bank");
					if (t - b_act_t[ba] < T_RCD) err("READ/WRITE before tRCD");
					if (bst_v) err("READ/WRITE inside a burst");
					if (cmd == CMD_RD && t - b_wr_t[ba] < T_WR) ; // a read after a write needs no gap here
					bst_v     = 1;
					bst_we    = (cmd == CMD_WR);
					bst_ap    = addr[10];
					bst_ba    = ba;
					bst_row   = b_row[ba];
					bst_col   = addr[9:0];               // A9..A0 = the column (A10 = auto precharge; A12:11 carry the controller's dqm copy, ignored)
					bst_n     = 0;
					bst_len   = (cmd == CMD_WR && mr_wbl) ? 1 : (mr_bl == 3'd2 ? 4 : (mr_bl == 3'd1 ? 2 : (mr_bl == 3'd0 ? 1 : 8)));
					bst_start = t;
					// the first word of a write is on dq with the command
					if (cmd == CMD_WR) begin
						if (!dqm[1]) mem[idx(ba, b_row[ba], bst_col)][15:8] = dq[15:8];
						if (!dqm[0]) mem[idx(ba, b_row[ba], bst_col)][7:0]  = dq[7:0];
						if (!(&dqm)) b_wr_t[ba] = t;
						writes = writes + 1;
						bst_n = 1;
						if (bst_n == bst_len) begin
							bst_v = 0;
							if (bst_ap) begin b_open[ba] = 0; b_free_t[ba] = t + T_WR + T_RP; end
						end
					end
					else begin
						rd_q[0] <= mem[idx(ba, b_row[ba], bst_col)];
						rd_v[0] <= 1;
						b_rd_t[ba] = t;
						reads = reads + 1;
						bst_n = 1;
						if (bst_n == bst_len) begin
							bst_v = 0;
							if (bst_ap) begin b_open[ba] = 0; b_free_t[ba] = t + T_RP; end
						end
					end
				end
				CMD_PRE: begin
					// (lat3 5b/5c) a PRECHARGE while that bank's READ burst is still being issued truncates it
					if (bst_v && !bst_we && (addr[10] || bst_ba == ba)) err("PRECHARGE during a read burst");
					if (bst_v && bst_we && (addr[10] || bst_ba == ba)) err("PRECHARGE during a write burst");
					if (addr[10]) begin
						for (i = 0; i < 4; i = i + 1) if (b_open[i]) begin
							if (t - b_act_t[i] < T_RAS) err("PRECHARGE ALL before tRAS");
							if (t - b_wr_t[i] < T_WR) err("PRECHARGE ALL before tWR");
							b_open[i] = 0; b_free_t[i] = t + T_RP;
						end
					end
					else begin
						if (b_open[ba]) begin
							if (t - b_act_t[ba] < T_RAS) err("PRECHARGE before tRAS");
							if (t - b_wr_t[ba] < T_WR) err("PRECHARGE before tWR");
							b_open[ba] = 0; b_free_t[ba] = t + T_RP;
						end
					end
				end
				CMD_REF: begin
					for (i = 0; i < 4; i = i + 1) begin
						if (b_open[i]) err("REFRESH with an open bank");
						if (t < b_free_t[i]) err("REFRESH before tRP");
					end
					ref_free_t = t + T_RFC;
					refs = refs + 1;
				end
				CMD_LMR: begin
					for (i = 0; i < 4; i = i + 1) if (b_open[i]) err("LOAD MODE with an open bank");
					mr_bl  = addr[2:0];
					mr_cl  = addr[6:4];
					mr_wbl = addr[9];
					if (addr[3]) err("interleaved burst programmed");
					if (addr[6:4] != 3'd2) err("CAS latency other than 2 programmed");
					if (addr[2:0] != 3'd2) err("burst length other than 4 programmed");
				end
				default: ;
			endcase
		end
	end
endmodule
