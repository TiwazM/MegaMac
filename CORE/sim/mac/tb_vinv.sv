`timescale 1ps/1ps
// MegaMac 2026-11-14 (blit-sweep): the VRAM sweep of the island's data cache (ap040_island.v
// vinv_req/vinv_ack -> ap040_cache.v C_SWEEP with sweep_vram) on the real island, as
// tb_dmacoh.sv builds it (both clocks, the SDRAM slot model, tb_move16.sv's VRAM adapter
// model). The program (move16_asm/vinv.s) caches VRAM lines (write-through through the
// compat's vramwt) and dirties RAM lines, announces each test on $50F3DFF0 and waits on the
// mailbox $50F3DFF4; the bench plays the blitter: it changes the VRAM behind the cache, toggles
// vinv_req and waits for vinv_ack, then the program reads again and reports on $50F3DFF8.
//   1  a cached VRAM line is fresh after the sweep
//   2  dirty RAM lines survive it (nothing but VRAM lines are dropped)
//   3  a DMA snoop of a RAM line (the dc_* handshake, as the SONIC) lands during the sweep:
//      both the snooped RAM line and the VRAM line are fresh afterwards
//   4  two more VRAM lines in other rows (the window's second MB, a row near the end)
//   5  a line read right after the toggle, without waiting: the sweep holds the read (the
//      fast path refuses VRAM hits while a sweep is pending), so it is fresh too
// PASS when every report matches; the sweep's length in bus clocks is printed.
module tb_vinv;
	reg sysclk = 0, clk = 0, clk_cpu = 0;
	always #4405  sysclk  = ~sysclk;
	always #17620 clk     = ~clk;
	always #11894 clk_cpu = ~clk_cpu;
	reg nreset = 0;

	wire [31:0] addr_out; wire [15:0] data_write; wire nwr, nuds, nlds, longword; wire [1:0] busstate;
	wire        fp_req, fp_we, fp_line, fp_walk; wire [25:2] fp_addr; wire [3:0] fp_be; wire [31:0] fp_wdata; wire [95:0] fp_wline;
	wire [127:0] fp_rdata; wire fp_ack;
	wire        fpv_req, fpv_ack, fpv_wr, fpv_wfull; wire [31:0] fpv_rdata; wire [127:0] fpv_rline;
	wire [31:0] l2_hits, cacr_out, vbr_out, dbg_pc;
	wire        nresetout, dbg_halted, cache_maint, ids_rdy, mac_overlay; wire [1:0] ids_cons;
	reg         dc_req = 0, dc_we = 0; reg [31:0] dc_addr = 0; wire dc_ack;
	reg         vinv_req = 0; wire vinv_ack;
	reg  [15:0] mailbox = 0;
	wire [15:0] data_in = (busstate == 2'b10 && addr_out == 32'h50F3DFF4) ? mailbox : 16'd0;
	parameter   LF_LAT = 24;

	parameter P_L1_KB = 4;   // (l1-size) each first-level cache's size in KB: 4 = the lifted 64 sets, 16 = the board since 2026-12-11

	ap040_island #(
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(0), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(1),   // (M8 round 5 item B, rdq2: LDX on = the board's CPU040_OPTS 959)
		.COPYBACK(1), .MISPLIT(1), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(1), .L2_IDX(14),
		.L1_KB(P_L1_KB)   // (l1-size, 2026-12-11: -P tb_vinv.P_L1_KB=16 runs the 16 KB caches)
	) dut (
		.clk_cpu(clk_cpu), .clk(clk), .nreset(nreset), .clkena_in(1'b1), .berr(1'b0),
		.data_in(data_in), .addr_out(addr_out), .data_write(data_write), .nwr(nwr), .nuds(nuds), .nlds(nlds),
		.busstate(busstate), .longword(longword), .ipl(3'b111),
		.snoop_stb(1'b0), .snoop_addr(32'd0),
		.dc_req(dc_req), .dc_we(dc_we), .dc_addr(dc_addr), .dc_ack(dc_ack),
		.vinv_req(vinv_req), .vinv_ack(vinv_ack),
		.cache_z2_ena(1'b0), .cache_z3_base0(8'd0), .cache_z3_ena0(1'b0), .cache_z3_base1(7'd0), .cache_z3_ena1(1'b0),
		.mac_bases(32'h0E0C0800), .cache_rom_ena(1'b0), .cache_slow_ena(1'b0), .mac_overlay(mac_overlay),
		.fp_req(fp_req), .fp_we(fp_we), .fp_line(fp_line), .fp_walk(fp_walk), .l2_hits(l2_hits),
		.fp_addr(fp_addr), .fp_be(fp_be), .fp_wdata(fp_wdata),
		.fpv_req(fpv_req), .fpv_ack(fpv_ack), .fpv_rdata(fpv_rdata), .fpv_rline(fpv_rline),
		.fpv_wr(fpv_wr), .fpv_wfull(fpv_wfull),
		.fp_rdata(fp_rdata), .fp_ack(fp_ack), .fp_wline(fp_wline),
		.ide_win(9'd0), .ids_rdy(ids_rdy), .ids_we(1'b0), .ids_data(16'd0), .ids_last(1'b0), .ids_cons(ids_cons),
		.nresetout(nresetout), .cacr_out(cacr_out), .vbr_out(vbr_out), .dbg_pc(dbg_pc), .dbg_halted(dbg_halted),
		.cache_maint(cache_maint)
	);

	// the SDRAM (as tb_move16.sv)
	reg [31:0] mem [0:(1 << 20) - 1];
	reg  [3:0] st = 0, rcnt = 0;
	reg        p_req = 0, p_we, p_line; reg [25:2] p_addr; reg [3:0] p_be; reg [31:0] p_wr; reg [95:0] p_wl;
	reg        ack_r = 0; assign fp_ack = ack_r;
	reg        slot = 0, slot_we, slot_two, second = 0;
	reg [127:0] rd_r; assign fp_rdata = rd_r;
	wire       p_pend = p_req ^ ack_r;
	always @(posedge sysclk) begin
		st <= st + 1'd1;
		p_req <= fp_req; p_we <= fp_we; p_line <= fp_line; p_addr <= fp_addr; p_be <= fp_be; p_wr <= fp_wdata; p_wl <= fp_wline;
		if (st == 0) begin
			if (!slot) begin
				if (&rcnt) rcnt <= 0;
				else begin
					rcnt <= rcnt + 1'd1;
					if (p_pend) begin slot <= 1; slot_we <= p_we; slot_two <= p_we && (|p_be[3:2]) && (|p_be[1:0]); end
				end
			end
			else if (second) slot <= 1;
		end
		// (lat3, 2026-12-24) sdram_ctrl's burst writes: a single write is acknowledged at its CAS (state 2),
		// a line write (p_line) is two slots - longwords 0, 1 in the first, 2, 3 in the second, acknowledged
		// at the second's CAS
		if (slot && slot_we && !p_line && st == 2) begin
			slot <= 0; ack_r <= ~ack_r;
			if (p_be[3]) mem[p_addr][31:24] <= p_wr[31:24];
			if (p_be[2]) mem[p_addr][23:16] <= p_wr[23:16];
			if (p_be[1]) mem[p_addr][15:8]  <= p_wr[15:8];
			if (p_be[0]) mem[p_addr][7:0]   <= p_wr[7:0];
		end
		if (slot && slot_we && p_line && st == 2) begin
			if (!second) begin
				second <= 1; slot <= 0;
				mem[{p_addr[25:4], 2'b00}] <= p_wr; mem[{p_addr[25:4], 2'b01}] <= p_wl[95:64];
			end
			else begin
				second <= 0; slot <= 0; ack_r <= ~ack_r;
				mem[{p_addr[25:4], 2'b10}] <= p_wl[63:32]; mem[{p_addr[25:4], 2'b11}] <= p_wl[31:0];
			end
		end
		if (slot && !slot_we && st == 15) begin
			if (p_line && !second) second <= 1;
			else begin
				second <= 0; slot <= 0; ack_r <= ~ack_r;
				rd_r <= {mem[{p_addr[25:4], 2'b00}], mem[{p_addr[25:4], 2'b01}], mem[{p_addr[25:4], 2'b10}], mem[{p_addr[25:4], 2'b11}]};
			end
		end
	end

	// ---------------------------------------------------------------------------------
	// the VRAM adapter (mac_vramfp.vhd): 256 KB of the 2 MB window
	// ---------------------------------------------------------------------------------
	reg [31:0] vram [0:65535];
	reg [55:0] q [0:15]; reg [4:0] q_wp = 0, q_rp = 0;
	wire [4:0] q_cnt = q_wp - q_rp; wire q_empty = (q_cnt == 0); wire q_full = (q_cnt == 16);
	reg        wfull_r = 0; assign fpv_wfull = wfull_r;
	reg        req_seen = 0, vack = 0; assign fpv_ack = vack;
	reg  [1:0] wst = 0;                    // 0 idle, 1 W0, 2 W1
	reg  [3:0] w_be;
	reg        rd_pend = 0, rd_isline; reg [21:2] rd_addr; reg [1:0] h_k; reg [2:0] rst = 0;  // 0 idle 1 wait 2 fill 3 hit
	reg [16:0] tags [0:15]; reg [15:0] valid = 0; integer f_cnt;
	wire [3:0] rd_line = rd_addr[8:5] ^ rd_addr[12:9];
	wire       rd_hit  = valid[rd_line] && (tags[rd_line] == rd_addr[21:5]);
	wire [3:0] w_line  = fp_addr[8:5] ^ fp_addr[12:9];
	reg [31:0] vrd; reg [127:0] vrl; assign fpv_rdata = vrd; assign fpv_rline = vrl;
	integer v_hits = 0, v_miss = 0, v_strobes = 0, v_toggled_wr = 0, v_lines = 0;
	reg v_push;
	always @(posedge clk) begin
		v_push = 0;
		wfull_r <= (q_cnt >= 14);
		if (fpv_wr) begin
			if (q_full) begin $display("FAIL: a fire-and-forget write into a full VRAM queue at %0t", $time); $finish; end
			v_push = 1; v_strobes <= v_strobes + 1;
		end
		else if (fpv_req != req_seen) begin
			if (fp_we) begin
				if (!q_full) begin v_push = 1; req_seen <= fpv_req; vack <= fpv_req; v_toggled_wr <= v_toggled_wr + 1; end
			end
			else if (!rd_pend) begin
				rd_pend <= 1; rd_addr <= fp_addr[21:2]; rd_isline <= fp_line; h_k <= 0; req_seen <= fpv_req;
			end
		end
		if (v_push) begin
			q[q_wp[3:0]] <= {fp_addr[21:2], fp_be, fp_wdata};
			q_wp <= q_wp + 1'd1;
		end
		// the drain: a longword two clocks (W0, W1), the next taken in W1's clock
		case (wst)
			0: if (!q_empty) begin
				q_rp <= q_rp + 1'd1; w_be = q[q_rp[3:0]][35:32];
				if (w_be[3]) vram[q[q_rp[3:0]][51:36]][31:24] <= q[q_rp[3:0]][31:24];
				if (w_be[2]) vram[q[q_rp[3:0]][51:36]][23:16] <= q[q_rp[3:0]][23:16];
				if (w_be[1]) vram[q[q_rp[3:0]][51:36]][15:8]  <= q[q_rp[3:0]][15:8];
				if (w_be[0]) vram[q[q_rp[3:0]][51:36]][7:0]   <= q[q_rp[3:0]][7:0];
				wst <= (w_be[3:2] != 0) ? 2'd1 : 2'd2;
			end
			1: wst <= (w_be[1:0] != 0) ? 2'd2 : 2'd0;    // (a word write: one clock, then the gap)
			2: begin                                       // W1: take the next
				if (!q_empty) begin
					q_rp <= q_rp + 1'd1; w_be = q[q_rp[3:0]][35:32];
					if (w_be[3]) vram[q[q_rp[3:0]][51:36]][31:24] <= q[q_rp[3:0]][31:24];
					if (w_be[2]) vram[q[q_rp[3:0]][51:36]][23:16] <= q[q_rp[3:0]][23:16];
					if (w_be[1]) vram[q[q_rp[3:0]][51:36]][15:8]  <= q[q_rp[3:0]][15:8];
					if (w_be[0]) vram[q[q_rp[3:0]][51:36]][7:0]   <= q[q_rp[3:0]][7:0];
					wst <= (w_be[3:2] != 0) ? 2'd1 : 2'd2;
				end
				else wst <= 0;
			end
		endcase
		// the read
		case (rst)
			0: if (rd_pend) begin
				if (rd_hit) begin rst <= 3; v_hits <= v_hits + 1; end
				else begin rst <= 1; v_miss <= v_miss + 1; end
			end
			1: if (q_empty && wst == 0) begin
				valid[rd_line] <= 0; tags[rd_line] <= rd_addr[21:5]; f_cnt <= 0; rst <= 2;
			end
			2: begin
				f_cnt <= f_cnt + 1;
				if (f_cnt == LF_LAT + 15) begin valid[rd_line] <= 1; rst <= 3; end
			end
			3: begin
				if (rd_isline) begin
					vrl[127 - 32 * h_k -: 32] <= vram[{rd_addr[17:4], h_k}];
					h_k <= h_k + 1'd1;
					if (h_k == 3) begin vack <= req_seen; rd_pend <= 0; rst <= 0; v_lines <= v_lines + 1; end
				end
				else begin
					vrd <= vram[rd_addr[17:2]];
					vack <= req_seen; rd_pend <= 0; rst <= 0;
				end
			end
		endcase
	end

	// ---------------------------------------------------------------------------------

	// the bench as the blitter and the DMA agent (bus clock)
	integer errors = 0, t_req, lat, n_sweep = 0, n_stall = 0, snoop_in_sweep = 0;
	reg [15:0] rep_hi, rep_lo; reg rep_v = 0;
	function [19:0] fpi(input [31:0] a); fpi = (a >> 2) + 20'h40000; endfunction
	function [15:0] vi(input [31:0] a); vi = a[17:2]; endfunction
	task sweep;
		begin
			@(posedge clk); vinv_req <= ~vinv_req; t_req = $time;
			@(posedge clk); while (vinv_ack != vinv_req) @(posedge clk);
			lat = ($time - t_req) / 35240; n_sweep = n_sweep + 1;
			$display("  sweep %0d: %0d bus clocks", n_sweep, lat);
		end
	endtask
	task coh(input we, input [31:0] a);
		begin
			@(posedge clk); dc_we <= we; dc_addr <= a; dc_req <= ~dc_req;
			@(posedge clk); while (dc_ack != dc_req) @(posedge clk);
		end
	endtask
	task expect32(input [31:0] got, input [31:0] exp, input [255:0] what);
		begin
			if (got !== exp) begin errors = errors + 1; $display("FAIL: %0s: got %h, expected %h", what, got, exp); end
			else $display("  ok: %0s = %h", what, got);
		end
	endtask
	task report(input [31:0] exp, input [255:0] what);
		begin wait (rep_v); rep_v = 0; expect32({rep_hi, rep_lo}, exp, what); end
	endtask
	// the sweep seen from inside: its clear stalled by a snoop, a snoop landing while it runs
	always @(posedge clk_cpu) begin
		// (l1-size, 2026-12-11: the sweep is one row a clock; a clear taking the valid RAM's port B stalls it a clock)
		if (dut.core.g_cache.cache.cst == 7 && dut.core.g_cache.cache.sweep_vram &&
		    dut.core.g_cache.cache.inv_wren) n_stall = n_stall + 1;
		if (dut.core.g_cache.cache.cst == 7 && dut.core.g_cache.cache.sweep_vram && dut.core.g_cache.cache.s_stb)
			snoop_in_sweep = snoop_in_sweep + 1;
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FE) begin   // DFF8..DFFB
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	reg [15:0] marker = 0; reg marker_v = 0;
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF0) begin marker <= data_write; marker_v <= 1; end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write == 16'h600D) begin
		$display("  %0d sweeps, %0d clear(s) stalled by a snoop, %0d snoop(s) landed during a sweep", n_sweep, n_stall, snoop_in_sweep);
		if (errors == 0) $display("PASS: tb_vinv"); else $display("FAIL: tb_vinv, %0d errors", errors);
		$finish;
	end

	integer i;
	initial begin
		for (i = 0; i < (1 << 20); i = i + 1) mem[i] = 32'h00000000;
		for (i = 0; i < 65536; i = i + 1) vram[i] = 32'h11111111;
		$readmemh("move16_asm/vinv.hex", mem);
		mem[fpi(32'h20100)] = 32'h33333333;
		#200000 nreset = 1;
		// test 1: the VRAM line A ($F9010000) is in the L1; the "blitter" overwrites it
		report(32'h11111111, "test 1: the program read line A");
		wait (marker_v && marker == 1); marker_v = 0;
		vram[vi(32'hF9010000)] = 32'h22222222;
		sweep;
		mailbox = 1;
		report(32'h22222222, "test 1: line A fresh after sweep");
		// test 2: dirty RAM lines survive the sweep
		wait (marker_v && marker == 2); marker_v = 0;
		sweep;
		mailbox = 2;
		report(32'hABCD0001, "test 2: dirty RAM line, word 0");
		report(32'hABCD0002, "test 2: ... and its last");
		// test 3: a DMA write's snoop of RAM line C during the sweep
		wait (marker_v && marker == 3); marker_v = 0;
		vram[vi(32'hF9010000)] = 32'h44444444;
		fork
			sweep;
			begin                                   // four DMA writes: one of them meets a clear phase
				repeat (6) @(posedge clk);
				coh(1, 32'h00020100);
				mem[fpi(32'h20100)] = 32'h55555555;
				coh(1, 32'h00020110); coh(1, 32'h00020120); coh(1, 32'h00020130);
			end
		join
		mailbox = 3;
		report(32'h55555555, "test 3: line C = the DMA's word");
		report(32'h44444444, "test 3: line A is fresh again");
		// test 4: lines in the window's second MB and near the end of the row space
		wait (marker_v && marker == 4); marker_v = 0;
		vram[vi(32'hF9100040)] = 32'h66666667;
		vram[vi(32'hF9000FF0)] = 32'h77777778;
		sweep;
		mailbox = 4;
		report(32'h66666667, "test 4: the line at $F9100040");
		report(32'h77777778, "test 4: the line at $F9000FF0");
		// test 5: the program reads line A right after the toggle, before the sweep is over
		wait (marker_v && marker == 5); marker_v = 0;
		vram[vi(32'hF9010000)] = 32'h88888888;
		@(posedge clk); vinv_req <= ~vinv_req;
		mailbox = 5;                                    // the program reads at once
		@(posedge clk); while (vinv_ack != vinv_req) @(posedge clk);
		report(32'h88888888, "test 5: read behind the toggle");
		#20000000000;
		$display("FAIL: timeout, marker %0d, pc %h", marker, dbg_pc);
		$finish;
	end
endmodule
