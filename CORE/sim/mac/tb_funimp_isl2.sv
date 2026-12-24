`timescale 1ps/1ps
// MegaMac 2026-11-04 (fline2, CORE/sim/mac/run_funimp_isl2.sh): tb_funimp_isl.sv for funimp_asm/
// funimp_isl2.s - the board's endless vector-11 recursion on 8af6aec. Additions: +irqon=1|2
// +irqafter=N raises the level-2 interrupt N cpu clocks after every unimp pulse (1) or every
// vector-11 entry (2) instead of at random, held until the handler acknowledges; the exception
// frame's words as EA-fetch dispatches them (x_sp, the data) for every non-interrupt entry; the
// hold register fp_unq/fp_usq (set, taken); the EXC line carries the instruction's PC; the
// program's log entries are 32 bytes (a6 = the handler's SP at entry - 4); report $FA2D = a
// vector 11 taken while the F-line handler was running (the program's nesting counter).
// The original header:
// MegaMac 2026-11-02 (CORE/sim/mac/run_funimp_isl.sh): tb_dmastress.sv (the real island, both
// clocks, the SDRAM slot model, the Macintosh bus, level-2 interrupts held until acknowledged,
// an optional DMA storm) running funimp_asm/funimp_isl.s - an unimplemented FP instruction in
// every position of the FP hand-over with a ROM-like F-line handler and an FP context switch
// in the interrupt handler. On top of tb_dmastress: probes on the unit's `unimp` pulse, every
// vector-11/14/55 entry EA-fetch decides on, every FSAVE's frame kind and every FRESTORE's,
// and the program's log dumped from the SDRAM at the end (+nolog=1 to skip it). The DMA
// storm is off unless +dma is given (the program keeps no DMA region).
module tb_funimp_isl2;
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
	reg [31:0] mem [0:(1 << 20) - 1];
	function [19:0] fpi(input [31:0] a); fpi = (a >> 2) + 20'h40000; endfunction
	reg  [15:0] mailbox = 0; reg [2:0] ipl = 3'b111; integer n_irq = 0; reg irq_ack = 0; reg [31:0] rep2 = 0;
	reg [15:0] marker = 0; reg marker_v = 0; reg dc_req_q = 0, dc_ack_q = 0;
	// the Macintosh bus: the mailbox, and the RAM for the accesses that take the 16-bit adapter
	// (MISLINE: a misaligned store that misses the cache drains this way, as on the board)
	// (fline2) +buswait=N: every 16-bit sub-cycle on the Macintosh bus takes N+1 bus clocks (the board's
	// clkena_in = ~cpu_req | bus_done: a VIA/SCC/video register answers after several bus clocks; the
	// original bench completed every sub-cycle in one). The tb's samplers take the completing clock only.
	integer buswait = 0; reg [7:0] bw_cnt = 0;
	initial if (!$value$plusargs("buswait=%d", buswait)) buswait = 0;
	wire        bus_ce = (busstate == 2'b01) || (bw_cnt >= buswait);
	always @(posedge clk) if (busstate == 2'b01 || bus_ce) bw_cnt <= 0; else bw_cnt <= bw_cnt + 1'd1;
	reg bustrace = 0; integer n_buswr = 0;
	initial bustrace = $test$plusargs("bustrace");
	// (rand3) the HIGH region $03C00000-$03CFFFFF: not in the fast port's map (bases $0E0C0800 = 60 MB), so
	// every access is a 16-bit Macintosh-bus cycle; backed by hmem (1 MB). +bustrace prints every completed
	// bus write there (address, data, uds/lds, order) for the HEAD/OLD comparison.
	reg [31:0] hmem [0:(1 << 18) - 1];
	wire        hi_ram  = (addr_out[31:20] == 12'h03C);
	wire [31:0] hi_word = hmem[addr_out[19:2]];
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && hi_ram && !nwr) begin
		n_buswr = n_buswr + 1;
		if (!nuds) begin if (addr_out[1]) hmem[addr_out[19:2]][15:8]  <= data_write[15:8]; else hmem[addr_out[19:2]][31:24] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) hmem[addr_out[19:2]][7:0]   <= data_write[7:0];  else hmem[addr_out[19:2]][23:16] <= data_write[7:0];  end
		if (bustrace) $display("  BUSWR %h %h uds=%b lds=%b pc=%h", addr_out, data_write, !nuds, !nlds, dbg_pc);
	end
	wire        mb_ram  = addr_out < 32'h08000000 && !hi_ram;
	wire [31:0] mb_word = mem[fpi(addr_out)];
	wire [15:0] data_in = (busstate == 2'b10 && addr_out == 32'h50F3DFF4) ? mailbox :
	                      (busstate == 2'b10 && hi_ram) ? (addr_out[1] ? hi_word[15:0] : hi_word[31:16]) :
	                      (busstate == 2'b10 && mb_ram) ? (addr_out[1] ? mb_word[15:0] : mb_word[31:16]) : 16'd0;
	integer n_mbwr = 0;
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && mb_ram && !nwr) begin
		n_mbwr = n_mbwr + 1;
		if (!nuds) begin if (addr_out[1]) mem[fpi(addr_out)][15:8]  <= data_write[15:8]; else mem[fpi(addr_out)][31:24] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) mem[fpi(addr_out)][7:0]   <= data_write[7:0];  else mem[fpi(addr_out)][23:16] <= data_write[7:0];  end
		if (bustrace) $display("  BUSWR %h %h uds=%b lds=%b pc=%h", addr_out, data_write, !nuds, !nlds, dbg_pc);   // (fline2) the low RAM's bus path too: misaligned misses
	end

	parameter P_L1_KB = 4;   // (l1-size) each first-level cache's size in KB: 4 = the lifted 64 sets, 16 = the board since 2026-12-11

	ap040_island #(
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(0), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(1),   // (M8 round 5 item B, rdq2: LDX on = the board's CPU040_OPTS 959)
		.COPYBACK(1), .MISPLIT(1), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(1), .L2_IDX(14),
		.L1_KB(P_L1_KB)   // (l1-size, 2026-12-11: -P tb_funimp_isl2.P_L1_KB=16 runs the 16 KB caches)
	) dut (
		.clk_cpu(clk_cpu), .clk(clk), .nreset(nreset), .clkena_in(bus_ce), .berr(1'b0),
		.data_in(data_in), .addr_out(addr_out), .data_write(data_write), .nwr(nwr), .nuds(nuds), .nlds(nlds),
		.busstate(busstate), .longword(longword), .ipl(ipl),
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
	// (t_req is 64 bits: as an `integer` it wrapped every 2^32 ps = 4.29 ms of simulated
	// time, and the "13 ms DMA starvation behind a busy walker" of 2026-10-29 was three
	// wraps - 3 x 2^32 / 35240 = 365,658 bus clocks. The real waits are a few clocks.)
	integer errors = 0, lat, max_lat = 0, n_wr = 0, n_rd = 0; time t_req;
	// +latlog=N: every request that waited N bus clocks or more, with where the handshake
	// spent the wait (sampled on the CPU clock while the request is open)
	integer latlog = 0; reg [31:0] pc_req; reg [1023:0] latwhy;
	integer w_cpu = 0, w_hold = 0, w_wait = 0, w_st2 = 0;
	always @(posedge clk_cpu) if (dc_req != dc_ack) begin
		if (dut.c_dc_st == 2'd0) w_cpu = w_cpu + 1;          // the toggle's sync in, and the bus side's queue drain at the end
		else if (dut.c_dc_st == 2'd1 && !dut.core.dma_hold) w_hold = w_hold + 1;
		else if (dut.c_dc_st == 2'd1) w_wait = w_wait + 1;
		else w_st2 = w_st2 + 1;
	end
	always @(posedge clk_cpu) if (dc_req == dc_ack) begin
		$sformat(latwhy, "cpu-clocks: sync + bus-side drain %0d, waiting for the port %0d (wk_pend %b walk_busy %b cst %0d dr_active %b), lookup %0d, invalidate %0d",
		         w_cpu, w_hold, dut.core.wk_pend, dut.core.mm_walk, dut.core.g_cache.cache.cst, dut.core.g_cache.cache.dr_active, w_wait, w_st2);
		w_cpu = 0; w_hold = 0; w_wait = 0; w_st2 = 0;
	end
	reg [15:0] rep_hi, rep_lo; reg rep_v = 0;
	task coh(input we, input [31:0] a);
		begin
			@(posedge clk); dc_we <= we; dc_addr <= a; dc_req <= ~dc_req; t_req = $time; pc_req = dbg_pc; latwhy = "";
			@(posedge clk); while (dc_ack != dc_req) @(posedge clk);
			lat = ($time - t_req) / 35240;
			if (lat > max_lat) max_lat = lat;
			if (latlog != 0 && lat >= latlog) $display("  dc %s %h waited %0d bus clocks: from %0t (pc %h) to %0t (pc %h), %0s", we ? "write" : "read ", a, lat, t_req, pc_req, $time, dbg_pc, latwhy);
		end
	endtask
	task expect32(input [31:0] got, input [31:0] exp, input [255:0] what);
		begin
			if (got !== exp) begin errors = errors + 1; $display("FAIL: %0s: got %h, expected %h", what, got, exp); end
			else $display("  ok: %0s = %h", what, got);
		end
	endtask
	// the program's longword reports at $50F3DFF8 / DFFC: two word cycles
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out[31:2] == 30'h143CF7FE) begin   // DFF8..DFFB
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out[31:2] == 30'h143CF7FF) begin   // DFFC..DFFF
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF6) irq_ack <= 1;
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF2 && data_write[15:8] == 8'hFA) begin
		if (data_write[7:0] == 8'h2D)
			$display("FAIL: tb_funimp_isl2 - RECURSION: a vector 11 was taken while the F-line handler was running: the nested frame's PC %h, its address field %h, marker %0d; last PCs:",
			         {rep_hi, rep_lo}, rep2, marker);
		else
		$display("FAIL: tb_funimp_isl2 - the program took exception vector %h (08 bus error, 0C address error, 10 illegal, 2C F-line) at PC %h, fault address %h, iteration marker %0d; last PCs:",
		         data_write[7:0], {rep_hi, rep_lo}, rep2, marker); pchist; evlog; dump_log; $finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF0) begin marker <= data_write; marker_v <= 1; end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF2 && data_write == 16'h600D) begin
		if (errors == 0) $display("PASS: tb_funimp_isl2 (%0d DMA writes, %0d reads, max latency %0d)", n_wr, n_rd, max_lat);
		else $display("FAIL: tb_funimp_isl2, %0d errors", errors);
		dump_log; $finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF2 && data_write[15:4] == 12'hBAD) begin
		$display("FAIL: tb_funimp_isl2 - the program found corrupted data: check %0d (1 table checksum, 2 work region, 3 stack), iteration marker %0d, report %h %h; last PCs:",
		         data_write[3:0], marker, {rep_hi, rep_lo}, rep2); pchist; evlog;
		$finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out[31:2] == 30'h143CF7FF) begin
		if (!addr_out[1]) rep2[31:16] <= data_write; else rep2[15:0] <= data_write;
	end
	always @(posedge clk) if (dbg_halted) begin
		$display("FAIL: tb_funimp_isl2 - the CPU halted (double fault), pc %h; last PCs:", dbg_pc); pchist;
		dump_log; $finish;
	end

	integer i, gap, sd; reg [31:0] a; reg [31:0] seed = 32'h1234567; reg [1023:0] hexfile; reg nodma = 0, noirq = 0; integer nirq_max, logirq;
	// the last 16 PCs, for the post-mortem
	reg [31:0] pch [0:63]; integer pcn = 0; reg [31:0] pc_q = 0;
	integer logpc = 0, logfp = 0; reg fpq = 0;
	reg [1023:0] ev [0:511]; integer evn = 0;
	task evput(input [1023:0] e); begin ev[evn % 512] = e; evn = evn + 1; end endtask
	task evlog; integer k; begin $display("  the last %0d events (time, what):", evn < 512 ? evn : 512);
		for (k = (evn < 512 ? 0 : evn - 512); k < evn; k = k + 1) $display("    %0s", ev[k % 512]); end endtask
	reg [1023:0] evs;
	always @(posedge sysclk) begin
		if (fp_req != fpq) begin
			$sformat(evs, "%0t fp %s %s Mac %h be %b data %h pc %h", $time, fp_we ? "WR" : "rd", fp_line ? "line" : "", {fp_addr, 2'b00} - 32'h00100000, fp_be, fp_wdata, dbg_pc);
			evput(evs);
		end
	end
	always @(posedge clk) if (dc_req != dc_req_q) begin $sformat(evs, "%0t dc %s %h", $time, dc_we ? "write" : "read", dc_addr); evput(evs); end
	always @(posedge clk) if (dc_ack != dc_ack_q) begin $sformat(evs, "%0t dc ack", $time); evput(evs); end
	always @(posedge clk) begin dc_req_q <= dc_req; dc_ack_q <= dc_ack; end
	reg [2:0] ipl_q = 3'b111; always @(posedge clk) if (ipl != ipl_q) begin ipl_q <= ipl; $sformat(evs, "%0t ipl %b pc %h", $time, ipl, dbg_pc); evput(evs); end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF6) begin $sformat(evs, "%0t handler ack", $time); evput(evs); end
	always @(posedge sysclk) begin
		if (fp_req != fpq && logfp > 0) begin logfp <= logfp - 1;
			$display("    fp %s %s addr %h (Mac %h) be %b data %h  pc %h", fp_we ? "WR" : "rd", fp_line ? "line" : "    ", fp_addr, {fp_addr, 2'b00} - 32'h00100000, fp_be, fp_wdata, dbg_pc); end
		fpq <= fp_req;
	end
	always @(posedge clk_cpu) if (dbg_pc != pc_q) begin pc_q <= dbg_pc; pch[pcn % 64] <= dbg_pc; pcn <= pcn + 1;
		if (logpc > 0) begin logpc <= logpc - 1; $display("    pc %h  sp? busstate %b addr %h data %h %s", dbg_pc, busstate, addr_out, data_write, nwr ? "rd" : "WR"); end
	end
	task pchist; integer k; begin for (k = 0; k < 64; k = k + 1) begin $write(" %h", pch[(pcn + k) % 64]); if (k % 16 == 15) $write("\n"); end end endtask
	initial begin
		for (i = 0; i < (1 << 20); i = i + 1) mem[i] = 32'h00000000;
		for (i = 0; i < (1 << 18); i = i + 1) hmem[i] = 32'h00000000;
		if (!$value$plusargs("hex=%s", hexfile)) hexfile = "move16_asm/dmastress.hex";
		$readmemh(hexfile, mem);
		nodma = !$test$plusargs("dma"); noirq = $test$plusargs("noirq");
		if (!$value$plusargs("latlog=%d", latlog)) latlog = 0;
		$display("  program %0s, DMA %0s, interrupts %0s, bus wait %0d", hexfile, nodma ? "off" : "on", noirq ? "off" : "on", buswait);
		#200000 nreset = 1;
		wait (marker_v && marker == 1); marker_v = 0;
		if ($value$plusargs("seed=%d", sd)) seed = seed ^ (sd * 32'h9E3779B9);
		$display("  the storm starts at %0t (seed %0d)", $time, sd);
		if (nodma) wait (0);
		forever begin
			seed = seed * 32'h41C64E6D + 32'h3039;
			a = 32'h00020000 | {seed[15:2], 2'b00};
			gap = 2 + (seed[23:19]);                   // 2..33 bus clocks between DMA accesses
			repeat (gap) @(posedge clk);
			if (seed[27:26] != 0) begin
				coh(1, a); mem[fpi(a)] = seed; n_wr = n_wr + 1;
			end else begin
				coh(0, a); n_rd = n_rd + 1;
			end
		end
	end

	// probes into the data cache for the stack line (row 63 = addr[9:4] of $3DFF0), in a time window
	`define CA tb_funimp_isl2.dut.core.g_cache.cache
	reg [63:0] t_lo = 64'd0, t_hi = 64'd0;   // (fline2) off unless +cachelog
	initial if ($test$plusargs("cachelog")) t_hi = 64'd99999999999999;
	reg [3:0] cst_q = 0; reg [3:0] vb_q = 0, db_q = 0;
	always @(posedge clk_cpu) if ($time > t_lo && $time < t_hi) begin
		if (`CA.cst != cst_q) begin cst_q <= `CA.cst; $display("%0t   cst %0d r_row %0d r_addr %h", $time, `CA.cst, `CA.r_row, `CA.r_addr); end
		if (`CA.vb[63] != vb_q) begin vb_q <= `CA.vb[63]; $display("%0t   row63 valid %b", $time, `CA.vb[63]); end
		if (`CA.db[63] != db_q) begin db_q <= `CA.db[63]; $display("%0t   row63 dirty %b", $time, `CA.db[63]); end
		if (`CA.c_req && `CA.c_addr[9:4] == 6'd63) $display("%0t   core req %s %h size %0d wdata %h ack %b", $time, `CA.c_write ? "WR" : "rd", `CA.c_addr, `CA.c_size, `CA.c_wdata, `CA.c_ack);
		if (`CA.s_stb && `CA.s_addr[9:4] == 6'd63) $display("%0t   SNOOP %h", $time, `CA.s_addr);
		if (`CA.inv_wren && `CA.inv_idx[5:0] == 6'd63) $display("%0t   row clear idx %0d keep %b (snoop_wr %b store_inv %b lost %b)", $time, `CA.inv_idx, `CA.vb_keep, `CA.snoop_wr, `CA.store_inv, `CA.store_inv_lost);
		if (`CA.ce && `CA.tag_we && `CA.tag_widx == 7'd63) $display("%0t   tag write row 63: valid %b", $time, `CA.tag_wdat[91:88]);
		if (`CA.st_merge && `CA.r_row[5:0] == 6'd63) $display("%0t   MERGE %h wdata %h way %0d posted %b cb %b snooped %b hit_dirty %b", $time, `CA.r_addr, `CA.r_wdata, `CA.hit_way, `CA.st_posted, `CA.r_cb, `CA.st_snooped, `CA.hit_dirty);
		if (`CA.ce && `CA.cd_we != 0 && `CA.cd_widx[7:2] == 6'd63 && !`CA.cd_widx[8]) $display("%0t   data write ways %b idx %0d word %0d = %h", $time, `CA.cd_we, `CA.cd_widx, `CA.cd_widx[1:0], `CA.cd_wdat);
		if (`CA.cst == 4'd10 && `CA.p_set == 6'd63 && `CA.p_req) $display("%0t   PUSH row 63 way %0d word %0d = %h", $time, `CA.p_way, `CA.p_wb, `CA.pbuf_w);
		if (`CA.store_inv_lost) $display("%0t   store_inv_lost set %0d", $time, `CA.store_inv_set);
	end
	// level 2 interrupts at random intervals (held 8 bus clocks: level, autovectored)
	reg [31:0] iseed = 32'h0BADF00D;
	integer irqon = 0, irqafter = 0, n_evt = 0; reg evt = 0;   // (fline2) +irqon=1 after the unimp pulse, 2 after the vector-11 entry
	initial begin
		wait (nreset); wait (marker == 1);
		if ($value$plusargs("seed=%d", sd)) iseed = iseed ^ (sd * 32'h7F4A7C15);
		if (!$value$plusargs("irqon=%d", irqon)) irqon = 0;
		if (!$value$plusargs("irqafter=%d", irqafter)) irqafter = 0;
		if (noirq) wait (0);
		if (irqon != 0) begin
			$display("  targeted interrupts: %0d cpu clocks after every %s", irqafter, irqon == 1 ? "unimp pulse" : "vector-11 entry");
			forever begin
				@(posedge clk_cpu);
				if (evt) begin   // (no `continue`: Icarus 12)
				evt = 0; n_evt = n_evt + 1;
				repeat (irqafter) @(posedge clk_cpu);
				ipl = 3'b101; n_irq = n_irq + 1; irq_ack = 0;
				i = 0;
				while (!irq_ack && i < 200000) begin @(posedge clk); i = i + 1; end
				if (!irq_ack) begin errors = errors + 1; $display("FAIL: targeted interrupt %0d not taken within 200000 bus clocks, pc %h", n_irq, dbg_pc); dump_log; $finish; end
				ipl = 3'b111; evt = 0;
				end
			end
		end
		if (!$value$plusargs("nirq=%d", nirq_max)) nirq_max = 1000000;
		if (!$value$plusargs("logirq=%d", logirq)) logirq = 0;
		forever begin
			iseed = iseed * 32'h41C64E6D + 32'h3039;
			repeat (20 + iseed[23:16]) @(posedge clk);
			if (n_irq >= nirq_max) wait (0);
			ipl = 3'b101; n_irq = n_irq + 1; irq_ack = 0;
			if (n_irq == logirq) begin logpc = 40; logfp = 40; $display("  irq %0d raised at %0t, pc %h", n_irq, $time, dbg_pc); end
			i = 0;
			while (!irq_ack && i < 200000) begin @(posedge clk); i = i + 1; end     // the device holds the line until served
			if (!irq_ack) begin errors = errors + 1; $display("FAIL: interrupt %0d not taken within 200000 bus clocks, pc %h", n_irq, dbg_pc); $finish; end
			ipl = 3'b111;
		end
	end
	always @(posedge clk) if (rep_v) begin
		rep_v <= 0;
		$display("  interrupts: %0d raised, %0d taken by the handler", n_irq, {rep_hi, rep_lo});
		if ({rep_hi, rep_lo} < n_irq / 2) begin errors = errors + 1; $display("FAIL: most interrupts were lost"); end
	end
	reg started = 0;
	always @(posedge clk_cpu) if (dbg_pc[31:20] == 12'h408) started <= 1;
	always @(posedge clk_cpu) if (started && !(dbg_pc[31:20] == 12'h408 || dbg_pc < 32'h00040000)) begin
		$display("FAIL: tb_funimp_isl2 - PC %h outside the code (marker %0d); last PCs:", dbg_pc, marker); pchist;
		$finish;
	end
	integer tmo_ms;
	initial begin
		if (!$value$plusargs("tmo=%d", tmo_ms)) tmo_ms = 60;   // simulated ms (misalign_nc: every access on the bus)
		#(tmo_ms * 64'd1000000000);
		$display("FAIL: tb_funimp_isl2 - timeout, marker %0d, pc %h; last PCs:", marker, dbg_pc); pchist;
		dump_log; $finish;
	end

	// ---- funimp: the FPU hand-over probes (the pipe core's clock enable, as EA-fetch sees it)
	`define EAF tb_funimp_isl2.dut.core.core.u_eaf
	`define CPC tb_funimp_isl2.dut.core.core
	`define CMP tb_funimp_isl2.dut.core
	`define FPU tb_funimp_isl2.dut.core.g_fpu.u_fpu
	integer n_unimp = 0, n_unimp_lost = 0, n_v11 = 0, n_v55 = 0, n_v14 = 0, n_vfp = 0, n_fsave = 0, n_frestore = 0, n_req_busy = 0, cyc = 0;
	reg in_fpu_q = 0; integer n_unq = 0, n_unq_take = 0, n_recur = 0, n_frames = 0; reg unq_q = 0; reg [31:0] hlo = 32'h40800B9E, hhi = 32'h40800C80;
	wire [3:0] e_ph = `EAF.ph;
`ifdef OLD_RTL
	wire e_unq = 1'b0, e_usq = 1'b0;
`else
	wire e_unq = `EAF.fp_unq, e_usq = `EAF.fp_usq;
`endif
	initial begin if (!$value$plusargs("hlo=%h", hlo)) hlo = 32'h40800B9E; if (!$value$plusargs("hhi=%h", hhi)) hhi = 32'h40800C80; end
	wire       e_live = `EAF.fp_live, e_go = `EAF.st.exc_go;
	wire [7:0] e_ev = `EAF.st.ev; wire [3:0] e_ef = `EAF.st.ef; wire [31:0] e_epc = `EAF.st.epc, e_eaddr = `EAF.st.eaddr;
	wire [15:0] e_case = `CPC.dbg_d6[15:0];
	// (fline2) the exception frame's words as EA-fetch dispatches them (not for interrupts)
	always @(posedge clk_cpu) if (nreset && `CPC.ce && e_ph == 4'd2 && `EAF.x_step == 3'd0 && `EAF.st.disp && !`EAF.stall_in && !`EAF.x_irq) begin
		if (`EAF.x_k == 4'd0) begin n_frames = n_frames + 1;
			$display("  cyc %0d FRAME vec=%0d fmt=%h x_sp=%h sr=%h pc=%h addr=%h (ipc=%h)", cyc, `EAF.x_vec, `EAF.x_fmt, `EAF.x_sp, `EAF.x_sr, `EAF.x_pc, `EAF.x_addr, `EAF.i.pc); end
		$display("  cyc %0d   frame word %0d: [%h] = %h", cyc, `EAF.x_k, `EAF.disp_x.st_addr, `EAF.disp_x.st_data);
	end
	always @(posedge clk_cpu) if (nreset && `CPC.ce) begin
		if ((e_unq || e_usq) && !unq_q) begin n_unq = n_unq + 1; $display("  cyc %0d HOLD set: fp_unq=%b fp_usq=%b ph=%0d stall=%b ipc=%h case=%0d", cyc, e_unq, e_usq, e_ph, `EAF.stall_in, `EAF.i.pc, e_case); end
		if ((e_unq || e_usq) && e_go && e_ph == 4'd11) begin n_unq_take = n_unq_take + 1; $display("  cyc %0d HOLD taken: vec=%0d fmt=%h ipc=%h", cyc, e_ev, e_ef, `EAF.i.pc); end
		if (!(e_unq || e_usq) && unq_q) $display("  cyc %0d HOLD cleared: ph=%0d flush=%b ipc=%h", cyc, e_ph, `EAF.flush, `EAF.i.pc);
		unq_q <= e_unq || e_usq;
	end
	always @(posedge clk_cpu) if (nreset && `CPC.ce) begin
		cyc = cyc + 1;
		if (`CMP.fp_req && `FPU.fst != 0) n_req_busy = n_req_busy + 1;
		if (`CMP.fp_unimp && irqon == 1) evt <= 1;
		if (e_go && e_ev == 8'd11 && irqon == 2) evt <= 1;
		if (`CMP.fp_unimp) begin
			n_unimp = n_unimp + 1;
			if (!(e_ph == 4'd11 && e_live && e_go && e_ev == 8'd11)) n_unimp_lost = n_unimp_lost + 1;
			$display("  cyc %0d unimp: ph=%0d fp_live=%b fp_sent=%b stall=%b taken=%b eaf_pc=%h case=%0d",
				cyc, e_ph, e_live, `EAF.fp_sent, `EAF.stall_in, (e_go && e_ev == 8'd11), `EAF.i.pc, e_case);
		end
		if (e_go && (e_ev == 8'd11 || e_ev == 8'd14 || e_ev == 8'd55 || (e_ev >= 8'd48 && e_ev <= 8'd54))) begin
			case (e_ev) 8'd11: n_v11 = n_v11 + 1; 8'd55: n_v55 = n_v55 + 1; 8'd14: n_v14 = n_v14 + 1; default: n_vfp = n_vfp + 1; endcase
			$display("  cyc %0d EXC vec=%0d fmt=%h epc=%h eaddr=%h ipc=%h ph=%0d fst=%0d st_unimp=%b used=%b unq=%b usq=%b live=%b sent=%b case=%0d",
				cyc, e_ev, e_ef, e_epc, e_eaddr, `EAF.i.pc, e_ph, `FPU.fst, `CMP.fp_st_unimp, `CMP.fp_used, e_unq, e_usq, e_live, `EAF.fp_sent, e_case);
			if (e_ev == 8'd11 && `EAF.i.pc >= hlo && `EAF.i.pc < hhi) begin
				n_recur = n_recur + 1;
				$display("  cyc %0d RECURSION: vector 11 for an instruction INSIDE the F-line handler (ipc=%h)", cyc, `EAF.i.pc);
			end
		end
		if (e_ph == 4'd11 && !in_fpu_q && `EAF.fp_sv) begin
			n_fsave = n_fsave + 1;
			$display("  cyc %0d FSAVE at %h: %s (st_unimp=%b busy=%b used=%b fst=%0d) case=%0d", cyc, `EAF.i.pc,
				!`CMP.fp_used ? "NULL" : `CMP.fp_st_unimp ? (`CMP.fp_st_busy ? "BUSY $4160" : "UNIMP $4130") : "IDLE $4100",
				`CMP.fp_st_unimp, `CMP.fp_st_busy, `CMP.fp_used, `FPU.fst, e_case);
		end
		if (`CMP.fp_frst || `CMP.fp_fridle || `CMP.fp_fr_unimp) begin
			n_frestore = n_frestore + 1;
			$display("  cyc %0d FRESTORE at %h: %s (cmd1=%h flags=%b) case=%0d", cyc, `EAF.i.pc,
				`CMP.fp_frst ? "NULL" : `CMP.fp_fridle ? "IDLE" : (`CMP.fp_fr_busy ? "BUSY" : "UNIMP"), `CMP.fp_fr_cmd1, `CMP.fp_fr_flags, e_case);
		end
		in_fpu_q <= (e_ph == 4'd11);
	end
	// +t0=N +t1=M: a per-clock trace of the hand-over between those cpu clocks (cyc)
	integer t0 = 0, t1 = 0;
	initial begin if (!$value$plusargs("t0=%d", t0)) t0 = 0; if (!$value$plusargs("t1=%d", t1)) t1 = 0; end
`ifdef OLD_RTL
	wire e_ol = 1'b0, e_ser = 1'b0;
`else
	wire e_ol = `CPC.older_live, e_ser = `EAF.ser_wait;
`endif
	always @(posedge clk_cpu) if (nreset && `CPC.ce && cyc >= t0 && cyc <= t1)
		$display("  cyc %0d ph=%0d pc=%h eaf=%h v=%b req=%b sent=%b live=%b acc=%b done=%b unimp=%b bg=%b stt=%0d fst=%0d stall=%b ex_stall=%b wb_hold=%b sb_busy=%b sb_full=%b eaf_v=%b eaf_cls=%0d exe_v=%b exe_st=%b ob=%b ol=%b ser=%b req_s=%b",
			cyc, e_ph, dbg_pc, `EAF.i.pc, `EAF.eac_v_use, `CMP.fp_req, `EAF.fp_sent, e_live, `CMP.fp_accepted, `CMP.fp_done, `CMP.fp_unimp, `EAF.fp_bg, `EAF.fp_stt, `FPU.fst,
			`EAF.stall_in, `CPC.ex_stall, `CPC.wb_hold, `CPC.sb_busy, `CPC.sb_full, `CPC.eaf_valid, `CPC.eaf_o.cls, `CPC.exe_valid, `CPC.exe_o.st_v, `CPC.older_busy, e_ol, e_ser,
`ifdef OLD_RTL
			1'b0);
`else
			`EAF.fp_req_s);
`endif
	// the program's log, from the SDRAM (logical = physical for the low RAM; fpi() is the
	// Macintosh-bus view, which is where the island keeps the Mac's RAM)
	function [31:0] ram32(input [31:0] a); ram32 = mem[fpi(a)]; endfunction
	integer k, n_log; reg [31:0] w0, w1, w2, w3, w4, w5, w6;
	task dump_log;
		begin
			$display("counts: vector11=%0d vector55=%0d vector14=%0d fparith=%0d unimp_pulses=%0d unimp_lost=%0d fsave=%0d frestore=%0d req_while_busy=%0d hold_set=%0d hold_taken=%0d recursion=%0d frames=%0d irqs=%0d hibus_writes=%0d lobus_writes=%0d",
				n_v11, n_v55, n_v14, n_vfp, n_unimp, n_unimp_lost, n_fsave, n_frestore, n_req_busy, n_unq, n_unq_take, n_recur, n_frames, n_irq, n_buswr, n_mbwr);
			$display("program: fline=%0d bad_frames=%0d cases=%0d irqs=%0d irq_idle=%0d irq_unimp=%0d irq_other=%0d irq_null=%0d nest=%0d noth2=%0d chk=%h ckpts=%0d",
				ram32(32'h7000), ram32(32'h7004), ram32(32'h7008), ram32(32'h700C), ram32(32'h7014), ram32(32'h7018), ram32(32'h701C), ram32(32'h7024), ram32(32'h7028), ram32(32'h702C), ram32(32'h7030), ram32(32'h7034));
			$display("inline frames: c12 after handler=%h c12 after fadd=%h c18 before switch=%h c18 other=%h c30 end=%h",
				ram32(32'h7E00), ram32(32'h7E04), ram32(32'h7E08), ram32(32'h7E0C), ram32(32'h7E10));
			n_log = (ram32(32'h7010) - 32'h7100) / 32;
			$display("log: %0d entries (case fmt/vec pc addr frame0 cmdreg1b fpiar sr a6)", n_log);
			if (!$test$plusargs("nolog"))
			for (k = 0; k < n_log && k < 400; k = k + 1) begin
				w0 = ram32(32'h7100 + k * 32); w1 = ram32(32'h7104 + k * 32); w2 = ram32(32'h7108 + k * 32);
				w3 = ram32(32'h710C + k * 32); w4 = ram32(32'h7110 + k * 32); w5 = ram32(32'h7114 + k * 32); w6 = ram32(32'h7118 + k * 32);
				$display("  log %3d: case %2d vec %h pc %h addr %h frame %h cmd1b %h fpiar %h sr %h a6 %h", k, w0[31:16], w0[15:0], w1, w2, w3, w4[31:16], w5, w6[31:16], ram32(32'h711C + k * 32));
			end
		end
	endtask
endmodule
