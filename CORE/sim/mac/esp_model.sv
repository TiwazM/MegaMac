`timescale 1ps/1ps
// MegaMac bp (2026-12-13): a SystemVerilog port of mac_esp.vhd's host-visible 53C96 model with a minimal
// SCSI target for ID 0 behind it (mac_scsi.vhd's byte-level bus protocol: a selection, the phase the
// target drives, bytes out as the target takes them, bytes in as the FIFO has room, MESSAGE ACCEPTED
// = bus free), so the REAL ROM's SCSI Manager can run on the island bench against it (tb_move16
// +esp). The target answers INQUIRY (36 bytes), TEST UNIT READY, READ CAPACITY, READ(6)/READ(10)
// (512-byte blocks of a known pattern: block n's longword k = {n[15:0], k[15:0]}), everything else
// with CHECK CONDITION. One 16-bit bus access a clock: stb with reg (address bits 7..4), pdma for the
// window at +$100, rw, the data strobes. wait_o = the FIFO cannot serve this PDMA access yet.
module esp_model (
	input             clk,
	input             rst,
	input             stb,
	input             pdma,
	input       [3:0] reg_i,
	input             rw,          // 1 = read
	input             uds_n,
	input             lds_n,
	input      [15:0] wdata,
	output     [15:0] rdata,
	output            wait_o,
	output            irq,
	output            drq,         // mac_esp.vhd p_drq: DMA commands, by the phase's direction (VIA2 IFR bit 0)
	output reg [31:0] cmds_seen,   // the commands the target decoded
	output reg  [7:0] last_cdb0
);
	reg esp_trace = 0; initial esp_trace = $test$plusargs("esptrace");
	integer pdma_n = 0;

	localparam [2:0] PH_DO = 3'd0, PH_DI = 3'd1, PH_CD = 3'd2, PH_ST = 3'd3, PH_MO = 3'd6, PH_MI = 3'd7;
	// ------------------------------------------------------------------ the chip
	reg [23:0] stc, tc; reg tchi_written;
	reg [7:0]  cmd, stat, intr, seq, cfg1, cfg2, cfg3, res3, res4, busid, seltimo, syncp, synco, clkconv, test;
	reg [7:0]  fifo [0:15]; reg [3:0] f_rd, f_wr; reg [4:0] f_cnt;
	localparam A_NONE = 0, A_SEL = 1, A_TI = 2, A_PAD = 3, A_ICCS = 4;
	reg [2:0]  act; reg dma, satns, nodma_byte; reg [1:0] iccs_n; reg [5:0] bs_grace; reg [2:0] phase_q; reg bsy_q;
	reg        sel_stb, tx_stb, rx_ack, msgacc, busrst; reg [7:0] tx_data;
	wire       wide = !uds_n && !lds_n;
	wire [7:0] b0 = fifo[f_rd], b1 = fifo[f_rd + 4'd1];
	assign irq = stat[7];
	// ------------------------------------------------------------------ the target (ID 0)
	localparam S_FREE = 0, S_MSGOUT = 1, S_CMD = 2, S_DECODE = 3, S_DIN = 4, S_STATUS = 5, S_MSGIN = 6, S_WAIT_ACC = 7;
	localparam S_PDELAY = 8;
	localparam S_CDELAY = 15;   // (2026-12-16) +cdelay
	integer pdelay = 64; reg [15:0] pdly = 0; initial if (!$value$plusargs("pdelay=%d", pdelay)) pdelay = 64;   // +pdelay=N clocks before the phase change after the last data byte
	integer cdelay = 0; reg [31:0] cdly = 0; initial if (!$value$plusargs("cdelay=%d", cdelay)) cdelay = 0;   // (2026-12-16) +cdelay=N clocks from a READ's CDB to its data phase (the board: ~1 ms = the engine's card read; the host polls the status meanwhile)
	reg [3:0]  tstate; reg bsy; reg [2:0] phase; reg tx_rdy, rx_valid; reg [7:0] rx_data;
	assign drq = dma && bsy && (((phase == PH_MO || phase == PH_CD || phase == PH_DO) && f_cnt <= 14) ||
	                            ((phase == PH_DI || phase == PH_ST || phase == PH_MI) && f_cnt >= 2));
	reg [7:0]  cdb [0:11]; reg [3:0] cdb_n, cdb_len; reg [7:0] status;
	reg [31:0] lba; reg [15:0] nblk; reg [9:0] bidx; reg [15:0] xfer_len; reg [1:0] kind;   // 0 none, 1 inquiry, 2 read data, 3 capacity
	reg [7:0]  inq [0:35];
	integer k;
	initial begin
		for (k = 0; k < 36; k = k + 1) inq[k] = 8'h20;
		inq[0] = 8'h00; inq[1] = 8'h00; inq[2] = 8'h02; inq[3] = 8'h02; inq[4] = 8'd31;
		{inq[8],inq[9],inq[10],inq[11],inq[12],inq[13],inq[14],inq[15]} = "MEGAMAC ";
		{inq[16],inq[17],inq[18],inq[19],inq[20],inq[21],inq[22],inq[23]} = "BENCH DI";
		{inq[24],inq[25],inq[26],inq[27],inq[28],inq[29],inq[30],inq[31]} = "SK      ";
	end
	wire       sel_ok = (busid[2:0] == 3'd0);
	// (2026-12-16) +image=<hex>: blocks 0..127 come from a word hex of a real disk image (disk_lo.hex = the first
	// 64 KB of disk.img: the DDM, the partition map, the Apple_Driver43 at 64..82, the HFS MDB at 98); the pattern
	// serves every block beyond
	reg [31:0] img [0:16383]; reg img_on = 0; reg [1023:0] imgfile;
	initial if ($value$plusargs("image=%s", imgfile)) begin $readmemh(imgfile, img); img_on = 1; end
	function [7:0] rdbyte(input [31:0] blk, input [9:0] idx);   // block blk's byte idx: longword k = {blk[15:0], k[15:0]}
		reg [31:0] lw; begin
			if (img_on && blk < 128) lw = img[{blk[6:0], idx[8:2]}]; else lw = {blk[15:0], 8'd0, idx[9:2]};
			rdbyte = lw[31 - 8*idx[1:0] -: 8];
		end
	endfunction
	wire [7:0] gen_byte = (kind == 2'd1) ? ((bidx < 36) ? inq[bidx[5:0]] : 8'h00) :
	                      (kind == 2'd3) ? ((bidx == 0) ? 8'h00 : (bidx == 1) ? 8'h7D : (bidx == 2) ? 8'h5F : (bidx == 3) ? 8'h7F :
	                                        (bidx == 6) ? 8'h02 : 8'h00) :
	                      rdbyte(lba, bidx);
	// ------------------------------------------------------------------ host read data (mac_esp p_rd)
	reg [7:0] rv;
	always @* begin
		case (reg_i)
			4'h0: rv = tc[7:0]; 4'h1: rv = tc[15:8]; 4'h2: rv = b0; 4'h3: rv = cmd; 4'h4: rv = stat; 4'h5: rv = intr;
			4'h6: rv = seq; 4'h7: rv = {3'b000, f_cnt}; 4'h8: rv = cfg1; 4'hB: rv = cfg2; 4'hC: rv = cfg3; 4'hD: rv = res3;
			4'hE: rv = tchi_written ? tc[23:16] : 8'h04; 4'hF: rv = res4; default: rv = 8'h00;
		endcase
	end
	assign rdata  = pdma ? (wide ? {b0, b1} : {b0, b0}) : {rv, rv};
	assign wait_o = pdma && (rw ? ((wide && f_cnt < 2) || f_cnt == 0) : ((wide && f_cnt > 14) || f_cnt == 16));
	// ------------------------------------------------------------------ the chip, a clock at a time (mac_esp p_esp)
	integer v_pop, v_push; reg [7:0] v_p0, v_p1; reg [6:0] v_c; reg v_to, v_from, v_send, v_take, v_sent, v_tcz;
	reg [4:0] v_cnt; reg [23:0] v_tc; reg [7:0] v_b;
	task raise_intr(input [7:0] bits); begin intr <= intr | bits; stat[7] <= 1'b1; end endtask
	always @(posedge clk) begin
		v_pop = 0; v_push = 0; v_tc = tc; v_tcz = 1'b0; v_sent = 1'b0; v_p0 = 8'h00; v_p1 = 8'h00;
		sel_stb <= 1'b0; tx_stb <= 1'b0; rx_ack <= 1'b0; msgacc <= 1'b0; busrst <= 1'b0;
		phase_q <= phase; bsy_q <= bsy;
		if (bsy) stat[2:0] <= phase;
		// ---- host accesses
		if (stb) begin
			if (rw) begin
				if (esp_trace && pdma && pdma_n < 40) begin pdma_n = pdma_n + 1; $display("  ESP %0t: pDMA read, fifo %0d, wide %b", $time, f_cnt, wide); end
				if (pdma) v_pop = wide ? 2 : 1;
				else if (reg_i == 4'h2) v_pop = 1;
				else if (reg_i == 4'h5) begin intr <= 8'h00; stat <= {3'b000, stat[4], 1'b0, stat[2:0]}; end
			end else begin
				if (pdma) begin
					if (wide) begin v_push = 2; v_p0 = wdata[15:8]; v_p1 = wdata[7:0]; end
					else if (!uds_n) begin v_push = 1; v_p0 = wdata[15:8]; end
					else begin v_push = 1; v_p0 = wdata[7:0]; end
					if (dma && v_tc != 0) begin v_tc = v_tc - v_push; if (v_tc == 0) v_tcz = 1'b1; end
				end else begin
					v_b = wdata[15:8];
					case (reg_i)
						4'h0: begin stc[7:0] <= v_b; stat[4] <= 1'b0; end
						4'h1: begin stc[15:8] <= v_b; stat[4] <= 1'b0; end
						4'h2: if (f_cnt != 16) begin v_push = 1; v_p0 = v_b; end
						4'h3: begin
							cmd <= v_b; dma <= v_b[7]; v_c = v_b[6:0];
							if (v_b[7]) begin v_tc = (stc == 0) ? 24'h010000 : stc; stat[4] <= 1'b0; end
							if (esp_trace) $display("  ESP %0t: command $%02X (phase %0d, act %0d, bsy %b, fifo %0d)", $time, v_b, phase, act, bsy, f_cnt);
							case (v_c)
								7'b0000000: ;
								7'b0000001: begin v_pop = 0; v_push = 0; end
								7'b0000010: begin stc <= 0; v_tc = 0; tchi_written <= 1'b0; stat <= 0; intr <= 0; seq <= 0; cfg1 <= 8'h07; cfg2 <= 0; cfg3 <= 0; res3 <= 0; res4 <= 0;
								                  busid <= 0; seltimo <= 0; syncp <= 0; synco <= 0; clkconv <= 0; test <= 0; act <= A_NONE; dma <= 1'b0; end
								7'b0000011: begin busrst <= 1'b1; act <= A_NONE; if (!cfg1[6]) raise_intr(8'h80); end
								7'b1000001, 7'b1000010, 7'b1000011: begin
									seq <= 8'h00; sel_stb <= 1'b1; satns <= v_b[0] & v_b[1]; act <= A_SEL;
									if (!sel_ok) begin stat <= 8'h80; intr <= 8'h20; act <= A_NONE; end
								end
								7'b1000100: intr <= 8'h00;
								7'b1000101: begin intr <= 8'h00; stat[7] <= 1'b1; end
								7'b0010000, 7'b0011000: begin if (bsy) begin act <= v_c[3] ? A_PAD : A_TI; nodma_byte <= 1'b0; end else raise_intr(8'h40); end
								7'b0010001: begin if (bsy) begin act <= A_ICCS; iccs_n <= 0; end else raise_intr(8'h40); end
								7'b0010010: begin if (bsy) begin msgacc <= 1'b1; act <= A_NONE; seq <= 8'h00; raise_intr(8'h20); end else raise_intr(8'h40); end
								7'b0011010, 7'b0011011: ;
								default: raise_intr(8'h40);
							endcase
						end
						4'h4: busid <= v_b; 4'h5: seltimo <= v_b; 4'h6: syncp <= v_b; 4'h7: synco <= v_b; 4'h8: cfg1 <= v_b;
						4'h9: clkconv <= v_b; 4'hA: test <= v_b; 4'hB: cfg2 <= v_b; 4'hC: cfg3 <= v_b; 4'hD: res3 <= v_b;
						4'hE: begin stc[23:16] <= v_b; tchi_written <= 1'b1; stat[4] <= 1'b0; end
						default: res4 <= v_b;
					endcase
				end
			end
		end
		// ---- the bus: bytes between the FIFO and the target
		v_to   = (phase == PH_MO) || (phase == PH_CD) || (phase == PH_DO);
		v_from = (phase == PH_DI) || (phase == PH_ST) || (phase == PH_MI);
		v_cnt  = f_cnt + v_push - v_pop;
		if (bsy) begin
			v_send = 1'b0;
			case (act)
				A_SEL: v_send = v_to && (phase != PH_DO);
				A_TI:  v_send = v_to;
				A_PAD: v_send = v_to && dma && (v_tc != 0);
				default: ;
			endcase
			if (v_send && tx_rdy && !tx_stb) begin
				if (act == A_PAD) begin
					tx_stb <= 1'b1; tx_data <= 8'h00; v_tc = v_tc - 1; if (v_tc == 0) v_tcz = 1'b1;
				end else if (f_cnt > v_pop) begin
					tx_stb <= 1'b1; tx_data <= fifo[f_rd + v_pop[3:0]]; v_pop = v_pop + 1; v_cnt = v_cnt - 1; v_sent = 1'b1;
					if (act == A_SEL && satns && phase == PH_MO) begin seq <= 8'h01; raise_intr(8'h18); act <= A_NONE; end
				end
			end
			v_take = 1'b0;
			case (act)
				A_TI:   v_take = (phase == PH_DI) && ((dma && v_tc != 0) || (!dma && !nodma_byte));
				A_PAD:  v_take = (phase == PH_DI) && dma && (v_tc != 0);
				A_ICCS: v_take = (phase == PH_ST && iccs_n == 0) || (phase == PH_MI && iccs_n == 1);
				default: ;
			endcase
			if (v_take && rx_valid && !rx_ack) begin
				if (act == A_PAD) begin rx_ack <= 1'b1; v_tc = v_tc - 1; if (v_tc == 0) v_tcz = 1'b1; end
				else if (v_cnt < 16 && v_push < 2) begin
					rx_ack <= 1'b1;
					if (v_push == 0) v_p0 = rx_data; else v_p1 = rx_data;
					v_push = v_push + 1; v_cnt = v_cnt + 1;
					if (dma && v_tc != 0) begin v_tc = v_tc - 1; if (v_tc == 0) v_tcz = 1'b1; end
					if (act == A_TI) begin nodma_byte <= 1'b1; if (!dma) raise_intr(8'h10); end
					else if (act == A_ICCS) begin iccs_n <= iccs_n + 1; if (iccs_n == 1) begin raise_intr(8'h08); act <= A_NONE; end end
				end
			end
			if (act == A_SEL && (phase == PH_MO || phase == PH_CD) && tx_rdy && f_cnt == 0 && v_push == 0 && !tx_stb && (!dma || v_tc == 0) && !satns) begin
				seq <= (phase == PH_MO) ? 8'h02 : 8'h03; raise_intr(8'h10); act <= A_NONE;
			end else if (phase != phase_q) begin
				case (act)
					A_SEL: if (phase_q == PH_CD) begin seq <= 8'h04; raise_intr(8'h18); act <= A_NONE; end
					A_TI, A_PAD: begin raise_intr(8'h10); act <= A_NONE; end
					default: ;
				endcase
			end else if (act == A_TI && !dma && phase == PH_DO && v_cnt == 0 && !tx_stb && !v_sent && v_push == 0 && tx_rdy) begin
				raise_intr(8'h10); act <= A_NONE;
			end else if ((act == A_TI || act == A_PAD) && dma && v_tc == 0 && v_cnt < 2 && (phase == PH_DI || phase == PH_DO) && !v_tcz) begin
				if (bs_grace == 63) begin raise_intr(8'h10); act <= A_NONE; end else bs_grace <= bs_grace + 1;
			end else bs_grace <= 0;
		end else if (bsy_q) act <= A_NONE;
		if (v_tcz) stat[4] <= 1'b1;
		tc <= v_tc;
		// ---- the FIFO
		if (stb && !rw && !pdma && reg_i == 4'h3 && (wdata[14:8] == 7'b0000001 || wdata[14:8] == 7'b0000010 || wdata[14:8] == 7'b0010010)) begin
			f_rd <= 0; f_wr <= 0; f_cnt <= 0;
		end else begin
			if (v_push >= 1) fifo[f_wr] <= v_p0;
			if (v_push == 2) fifo[f_wr + 4'd1] <= v_p1;
			f_wr <= f_wr + v_push[3:0]; f_rd <= f_rd + v_pop[3:0]; f_cnt <= f_cnt + v_push[4:0] - v_pop[4:0];
		end
		// ---- the target
		case (tstate)
			S_FREE: begin
				bsy <= 1'b0; tx_rdy <= 1'b0; rx_valid <= 1'b0;
				if (sel_stb && sel_ok) begin
					bsy <= 1'b1; cdb_n <= 0;
					if (cmd[6:0] == 7'b1000010 || cmd[6:0] == 7'b1000011) begin phase <= PH_MO; tx_rdy <= 1'b1; tstate <= S_MSGOUT; end
					else begin phase <= PH_CD; tx_rdy <= 1'b1; tstate <= S_CMD; end
				end
			end
			S_MSGOUT: if (tx_stb) begin phase <= PH_CD; tstate <= S_CMD; end
			S_CMD: if (tx_stb) begin
				cdb[cdb_n] <= tx_data;
				if (cdb_n == 0) cdb_len <= (tx_data[7:5] == 3'b000) ? 4'd6 : (tx_data[7:5] == 3'b001 || tx_data[7:5] == 3'b010) ? 4'd10 : (tx_data[7:5] == 3'b101) ? 4'd12 : 4'd6;
				if (cdb_n + 1 == ((cdb_n == 0) ? ((tx_data[7:5] == 3'b000) ? 4'd6 : 4'd10) : cdb_len)) begin tx_rdy <= 1'b0; tstate <= S_DECODE; end
				cdb_n <= cdb_n + 1;
			end
			S_DECODE: begin
				if (esp_trace) $display("  ESP %0t: CDB %02X %02X %02X %02X %02X %02X %02X %02X %02X %02X (len %0d)", $time, cdb[0], cdb[1], cdb[2], cdb[3], cdb[4], cdb[5], cdb[6], cdb[7], cdb[8], cdb[9], cdb_len);
				cmds_seen <= cmds_seen + 1; last_cdb0 <= cdb[0]; status <= 8'h00; bidx <= 0;
				case (cdb[0])
					8'h00: begin phase <= PH_ST; tstate <= S_STATUS; end                                              // TEST UNIT READY
					8'h12: begin kind <= 2'd1; xfer_len <= (cdb[4] < 36) ? cdb[4] : 16'd36; phase <= PH_DI; tstate <= S_DIN; end
					8'h25: begin kind <= 2'd3; xfer_len <= 16'd8; phase <= PH_DI; tstate <= S_DIN; end               // READ CAPACITY
					8'h08: begin kind <= 2'd2; lba <= {11'd0, cdb[1][4:0], cdb[2], cdb[3]}; nblk <= (cdb[4] == 0) ? 16'd256 : cdb[4]; xfer_len <= 16'd512; if (cdelay > 0) begin cdly <= cdelay; tstate <= S_CDELAY; end else begin phase <= PH_DI; tstate <= S_DIN; end end
					8'h28: begin kind <= 2'd2; lba <= {cdb[2], cdb[3], cdb[4], cdb[5]}; nblk <= {cdb[7], cdb[8]}; xfer_len <= 16'd512; if (cdelay > 0) begin cdly <= cdelay; tstate <= S_CDELAY; end else begin phase <= PH_DI; tstate <= S_DIN; end end
					default: begin status <= 8'h02; phase <= PH_ST; tstate <= S_STATUS; end                          // CHECK CONDITION
				endcase
			end
			S_DIN: begin
				if (!rx_valid) begin rx_data <= gen_byte; rx_valid <= 1'b1; end
				else if (rx_ack) begin
					rx_valid <= 1'b0;
					if (bidx + 1 >= xfer_len) begin
						if (kind == 2'd2 && nblk > 1) begin nblk <= nblk - 1; lba <= lba + 1; bidx <= 0; end
						else begin pdly <= pdelay; tstate <= S_PDELAY; end   // a real target changes the phase microseconds after the last byte
					end else bidx <= bidx + 1;
				end
			end
			S_PDELAY: begin
				if (pdly == 0) begin phase <= PH_ST; tstate <= S_STATUS; end else pdly <= pdly - 1;
			end
			S_CDELAY: begin   // (2026-12-16) the target "seeks": the command phase stays, the host polls
				if (cdly == 0) begin phase <= PH_DI; tstate <= S_DIN; end else cdly <= cdly - 1;
			end
			S_STATUS: begin
				tx_rdy <= 1'b0;
				if (!rx_valid) begin rx_data <= status; rx_valid <= 1'b1; end
				else if (rx_ack) begin rx_valid <= 1'b0; phase <= PH_MI; tstate <= S_MSGIN; end
			end
			S_MSGIN: begin
				if (!rx_valid) begin rx_data <= 8'h00; rx_valid <= 1'b1; end
				else if (rx_ack) begin rx_valid <= 1'b0; tstate <= S_WAIT_ACC; end
			end
			S_WAIT_ACC: if (msgacc) begin bsy <= 1'b0; tstate <= S_FREE; end
			default: tstate <= S_FREE;
		endcase
		if (busrst || rst) begin tstate <= S_FREE; bsy <= 1'b0; tx_rdy <= 1'b0; rx_valid <= 1'b0; phase <= PH_DO; end
		if (rst) begin
			stc <= 0; tc <= 0; tchi_written <= 1'b0; cmd <= 0; stat <= 0; intr <= 0; seq <= 0; cfg1 <= 8'h07; cfg2 <= 0; cfg3 <= 0; res3 <= 0; res4 <= 0;
			busid <= 0; seltimo <= 0; syncp <= 0; synco <= 0; clkconv <= 0; test <= 0;
			f_rd <= 0; f_wr <= 0; f_cnt <= 0; act <= A_NONE; dma <= 1'b0; satns <= 1'b0; nodma_byte <= 1'b0; iccs_n <= 0; bs_grace <= 0;
			sel_stb <= 1'b0; tx_stb <= 1'b0; rx_ack <= 1'b0; msgacc <= 1'b0; busrst <= 1'b0; phase_q <= PH_DO; bsy_q <= 1'b0;
			cmds_seen <= 0; last_cdb0 <= 0; kind <= 0;
		end
	end
endmodule
