`timescale 1ps/1ps
// MegaMac 2026-10-28 (sonic-coh): the DMA coherency handshake (ap040_island.v dc_*) on the
// real island, as tb_move16.sv builds it (both clocks, the SDRAM slot model). The program
// (move16_asm/dmacoh.s) dirties lines in its copyback RAM and announces four tests on
// $50F3DFF0; the bench is the DMA agent: it asks the island through dc_req/dc_ack before it
// reads or writes the SDRAM model, drives the mailbox $50F3DFF4 the program polls, and
// checks what each side sees. PASS when all four agree.
module tb_dmacoh;
	reg sysclk = 0, clk = 0, clk_cpu = 0;
	always #4405  sysclk  = ~sysclk;
	always #17620 clk     = ~clk;
	always #11894 clk_cpu = ~clk_cpu;
	reg nreset = 0;

	wire [31:0] addr_out; wire [15:0] data_write; wire nwr, nuds, nlds, longword; wire [1:0] busstate;
	wire        fp_req, fp_we, fp_line, fp_walk; wire [25:2] fp_addr; wire [3:0] fp_be; wire [31:0] fp_wdata; wire [95:0] fp_wline;
	wire [127:0] fp_rdata; wire fp_ack;
	wire        fpv_req, fpv_wr; wire [31:0] l2_hits, cacr_out, vbr_out, dbg_pc;
	wire        nresetout, dbg_halted, cache_maint, ids_rdy, mac_overlay; wire [1:0] ids_cons;
	reg         dc_req = 0, dc_we = 0; reg [31:0] dc_addr = 0; wire dc_ack;
	reg  [15:0] mailbox = 0;
	wire [15:0] data_in = (busstate == 2'b10 && addr_out == 32'h50F3DFF4) ? mailbox : 16'd0;

	parameter P_L1_KB = 4;   // (l1-size) each first-level cache's size in KB: 4 = the lifted 64 sets, 16 = the board since 2026-12-11

	ap040_island #(
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(0), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(1),   // (M8 round 5 item B, rdq2: LDX on = the board's CPU040_OPTS 959)
		.COPYBACK(1), .MISPLIT(1), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(1), .L2_IDX(14),
		.L1_KB(P_L1_KB)   // (l1-size, 2026-12-11: -P tb_dmacoh.P_L1_KB=16 runs the 16 KB caches)
	) dut (
		.clk_cpu(clk_cpu), .clk(clk), .nreset(nreset), .clkena_in(1'b1), .berr(1'b0),
		.data_in(data_in), .addr_out(addr_out), .data_write(data_write), .nwr(nwr), .nuds(nuds), .nlds(nlds),
		.busstate(busstate), .longword(longword), .ipl(3'b111),
		.snoop_stb(1'b0), .snoop_addr(32'd0),
		.dc_req(dc_req), .dc_we(dc_we), .dc_addr(dc_addr), .dc_ack(dc_ack),
		.vinv_req(1'b0), .vinv_ack(),
		.cache_z2_ena(1'b0), .cache_z3_base0(8'd0), .cache_z3_ena0(1'b0), .cache_z3_base1(7'd0), .cache_z3_ena1(1'b0),
		.mac_bases(32'h0E0C0800), .cache_rom_ena(1'b0), .cache_slow_ena(1'b0), .mac_overlay(mac_overlay),
		.fp_req(fp_req), .fp_we(fp_we), .fp_line(fp_line), .fp_walk(fp_walk), .l2_hits(l2_hits),
		.fp_addr(fp_addr), .fp_be(fp_be), .fp_wdata(fp_wdata),
		.fpv_req(fpv_req), .fpv_ack(fpv_req), .fpv_rdata(32'd0), .fpv_rline(128'd0),
		.fpv_wr(fpv_wr), .fpv_wfull(1'b0),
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

	// the DMA agent: the bench's view of the handshake (bus clock)
	integer errors = 0, t_req, lat;
	reg [15:0] rep_hi, rep_lo; reg rep_v = 0;
	function [19:0] fpi(input [31:0] a); fpi = (a >> 2) + 20'h40000; endfunction
	task coh(input we, input [31:0] a);
		begin
			@(posedge clk); dc_we <= we; dc_addr <= a; dc_req <= ~dc_req; t_req = $time;
			@(posedge clk); while (dc_ack != dc_req) @(posedge clk);
			lat = ($time - t_req) / 35240;
			$display("  coherency %s of %h: %0d bus clocks", we ? "write" : "read", a, lat);
		end
	endtask
	task expect32(input [31:0] got, input [31:0] exp, input [255:0] what);
		begin
			if (got !== exp) begin errors = errors + 1; $display("FAIL: %0s: got %h, expected %h", what, got, exp); end
			else $display("  ok: %0s = %h", what, got);
		end
	endtask
	// the program's longword reports at $50F3DFF8 / DFFC: two word cycles
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FE) begin   // DFF8..DFFB
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FF) begin   // DFFC..DFFF
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	reg [15:0] marker = 0; reg marker_v = 0;
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF0) begin marker <= data_write; marker_v <= 1; end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write == 16'h600D) begin
		if (errors == 0) $display("PASS: tb_dmacoh"); else $display("FAIL: tb_dmacoh, %0d errors", errors);
		$finish;
	end

	integer i;
	initial begin
		for (i = 0; i < (1 << 20); i = i + 1) mem[i] = 32'h00000000;
		$readmemh("move16_asm/dmacoh.hex", mem);
		#200000 nreset = 1;
		// test 1: line A dirty in the L1 - the agent reads it
		wait (marker_v && marker == 1); marker_v = 0;
		coh(0, 32'h00020000);
		expect32(mem[fpi(32'h20000)], 32'h11223344, "test 1: the SDRAM holds the CPU's first word after the push");
		expect32(mem[fpi(32'h2000C)], 32'hDDEEFF00, "test 1: ... and its last");
		mailbox = 1;
		// test 2: line B dirty - the agent writes it
		wait (marker_v && marker == 2); marker_v = 0;
		coh(1, 32'h00020100);
		expect32(mem[fpi(32'h20100)], 32'h01010101, "test 2: the push reached the SDRAM before the DMA write");
		mem[fpi(32'h20100)] = 32'hDEADBEEF; mem[fpi(32'h20104)] = 32'hCAFEBABE;
		rep_v = 0; mailbox = 2;
		wait (rep_v); rep_v = 0; expect32({rep_hi, rep_lo}, 32'hDEADBEEF, "test 2: the CPU reads the DMA's first word");
		wait (rep_v); rep_v = 0; expect32({rep_hi, rep_lo}, 32'hCAFEBABE, "test 2: ... and the second");
		// test 3: line C in the L2 too, dirtied - the agent reads it
		wait (marker_v && marker == 3); marker_v = 0;
		coh(0, 32'h00020200);
		expect32(mem[fpi(32'h20200)], 32'hC0FFEE00, "test 3: the SDRAM holds the dirtied word of an L2 line");
		mailbox = 3;
		// test 4: line D clean in L1 and L2 - the agent writes it; the CPU must not read the L2's copy
		wait (marker_v && marker == 4); marker_v = 0;
		coh(1, 32'h00020300);
		mem[fpi(32'h20300)] = 32'hBEEF1234;
		rep_v = 0; mailbox = 4;
		wait (rep_v); rep_v = 0; expect32({rep_hi, rep_lo}, 32'hBEEF1234, "test 4: the CPU reads the DMA's word, not the L2's");
		#20000000000;
		$display("FAIL: timeout, marker %0d, pc %h", marker, dbg_pc);
		$finish;
	end
endmodule
