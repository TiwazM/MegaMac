`timescale 1ps/1ps
// MegaMac 2026-11-05 (CORE/sim/mac/run_stale.sh): the island's memory path against KNOWN ANSWERS - the
// board's stale read of 2026-11-04/05 (a 2-mod-4 longword load returning old data). tb_dmastress's
// machine (the real island, both clocks, the SDRAM slot model, the 16-bit Macintosh bus with +buswait
// wait states, level-2 interrupts held until acknowledged) with: the island's cache parameters as
// bench parameters (iverilog -Ptb_stale.P_L2=0 -Ptb_stale.P_L2_IDX=8 -Ptb_stale.P_COPYBACK=0
// -Ptb_stale.P_MISPLIT=0), a 64 MB memory model behind the fast port and the bus (so several aliases
// of one L2 index hold different data), the page tables built here (the whole RAM 0-64 MB mapped
// 1:1, +cm=0|1|2|3 = write-through | COPYBACK (default) | uncached serialized | uncached; the code
// at $40800000 write-through, the I/O page serialized), and the report protocol of stale_asm/
// gen_stale.py's programs: $50F3DFF2 = $600D pass, $FA5A a check failed (the check's return address
// in $50F3DFF8, the value read in $50F3DFFC), $FAxx an unexpected exception.
module tb_stale;
	parameter P_L2 = 1, P_L2_IDX = 14, P_COPYBACK = 1, P_MISPLIT = 1, P_L1_KB = 4;   // (l1-size) P_L1_KB 16 = the board's caches since 2026-12-11
	parameter P_ICOH = 1;   // (icoh, 2026-12-27) the coherent instruction bank; run_stale.sh's icoh0 configuration runs the lifted one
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
	reg [31:0] mem [0:(1 << 24) - 1];   // 64 MB: the ROM's megabyte, then the RAM
	function [23:0] fpi(input [31:0] a); fpi = (a >> 2) + 24'h40000; endfunction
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
	wire        hi_ram  = 1'b0;   // (tb_stale: the whole RAM is the fast port's)
	wire [31:0] hi_word = hmem[addr_out[19:2]];
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && hi_ram && !nwr) begin
		n_buswr = n_buswr + 1;
		if (!nuds) begin if (addr_out[1]) hmem[addr_out[19:2]][15:8]  <= data_write[15:8]; else hmem[addr_out[19:2]][31:24] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) hmem[addr_out[19:2]][7:0]   <= data_write[7:0];  else hmem[addr_out[19:2]][23:16] <= data_write[7:0];  end
		if (bustrace) $display("  BUSWR %h %h uds=%b lds=%b pc=%h", addr_out, data_write, !nuds, !nlds, dbg_pc);
	end
	wire        mb_ram  = addr_out < 32'h03C00000;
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

	ap040_island #(
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(0), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(1),   // (M8 round 5 item B, rdq2: LDX on = the board's CPU040_OPTS 959)
		.COPYBACK(P_COPYBACK), .MISPLIT(P_MISPLIT), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(P_L2), .L2_IDX(P_L2_IDX),
		.L1_KB(P_L1_KB), .ICOH(P_ICOH)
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
		if (data_write[7:0] == 8'h5A)
			$display("FAIL: tb_stale - STALE/WRONG DATA: the check returning to %h read %h (see the listing for the expected value), marker %0d; last PCs:",
			         {rep_hi, rep_lo}, rep2, marker);
		else
		$display("FAIL: tb_stale - the program took exception vector %h (08 bus error, 0C address error, 10 illegal, 2C F-line) at PC %h, fault address %h, iteration marker %0d; last PCs:",
		         data_write[7:0], {rep_hi, rep_lo}, rep2, marker); pchist; l2dump; evlog; dump_log; $finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF0) begin marker <= data_write; marker_v <= 1; end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF2 && data_write == 16'h600D) begin
		if (errors == 0) $display("PASS: tb_stale (%0d DMA writes, %0d reads, max latency %0d)", n_wr, n_rd, max_lat);
		else $display("FAIL: tb_stale, %0d errors", errors);
		dump_log; $finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out == 32'h50F3DFF2 && data_write[15:4] == 12'hBAD) begin
		$display("FAIL: tb_stale - the program found corrupted data: check %0d (1 table checksum, 2 work region, 3 stack), iteration marker %0d, report %h %h; last PCs:",
		         data_write[3:0], marker, {rep_hi, rep_lo}, rep2); pchist; evlog;
		$finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && bus_ce && addr_out[31:2] == 30'h143CF7FF) begin
		if (!addr_out[1]) rep2[31:16] <= data_write; else rep2[15:0] <= data_write;
	end
	always @(posedge clk) if (dbg_halted) begin
		$display("FAIL: tb_stale - the CPU halted (double fault), pc %h; last PCs:", dbg_pc); pchist;
		dump_log; $finish;
	end

	integer r, pi, cmsel; reg [7:0] cmb;
	task ptw(input [31:0] a, input [31:0] d); mem[fpi(a)] = d; endtask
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
		for (i = 0; i < (1 << 24); i = i + 1) mem[i] = 32'h00000000;
		for (i = 0; i < (1 << 18); i = i + 1) hmem[i] = 32'h00000000;
		if (!$value$plusargs("hex=%s", hexfile)) hexfile = "move16_asm/dmastress.hex";
		$readmemh(hexfile, mem);
		// the page tables (8 KB pages, root $100000): RAM 0-64 MB 1:1 with the cache mode +cm, the code, the I/O page
		if (!$value$plusargs("cm=%d", cmsel)) cmsel = 1;
		cmb = (cmsel == 0) ? 8'h19 : (cmsel == 1) ? 8'h39 : (cmsel == 2) ? 8'h59 : 8'h79;
		if (!$test$plusargs("umset")) cmb = cmb & 8'hE7;   // U and M clear: the walker writes them at the first use (+umset: preset)
		ptw(32'h100000, $test$plusargs("umset") ? 32'h10020A : 32'h100202); ptw(32'h100004, $test$plusargs("umset") ? 32'h100E0A : 32'h100E02); ptw(32'h100080, 32'h10040A); ptw(32'h1000A0, 32'h10060A);
		for (r = 0; r < 256; r = r + 1) begin
			ptw(((r < 128) ? 32'h100200 : 32'h100E00) + (r % 128) * 4, (32'h140000 + r * 128) | ($test$plusargs("umset") ? 32'h0A : 32'h02));
			for (pi = 0; pi < 32; pi = pi + 1) ptw(32'h140000 + r * 128 + pi * 4, ((r * 32 + pi) << 13) | cmb);
		end
		ptw(32'h100480, 32'h100A0A); ptw(32'h1006F0, 32'h100C0A);
		for (pi = 0; pi < 32; pi = pi + 1) begin
			ptw(32'h100A00 + pi * 4, (32'h40800000 + (pi << 13)) | 32'h19);
			ptw(32'h100C00 + pi * 4, (32'h50F00000 + (pi << 13)) | 32'h59);
		end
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
	`define CA tb_stale.dut.core.g_cache.cache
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
	integer irqmul = 1;
	integer irqon = 0, irqafter = 0, n_evt = 0; reg evt = 0;   // (fline2) +irqon=1 after the unimp pulse, 2 after the vector-11 entry
	initial begin
		wait (nreset); wait (marker == 1);
		if ($value$plusargs("seed=%d", sd)) iseed = iseed ^ (sd * 32'h7F4A7C15);
		if (!$value$plusargs("irqon=%d", irqon)) irqon = 0;
		if (!$value$plusargs("irqmul=%d", irqmul)) irqmul = 1;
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
			repeat ((20 + iseed[23:16]) * irqmul) @(posedge clk);   // (+irqmul=N: sparser interrupts, shorter runs)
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
	always @(posedge clk_cpu) if (started && !(dbg_pc[31:20] == 12'h408 || dbg_pc[31:20] == 12'h005 || dbg_pc < 32'h00100000)) begin   // (the board's routine at $BA9C8/$BD586)
		$display("FAIL: tb_stale - PC %h outside the code (marker %0d); last PCs:", dbg_pc, marker); pchist;
		$finish;
	end
	integer tmo_ms;
	initial begin
		if (!$value$plusargs("tmo=%d", tmo_ms)) tmo_ms = 60;   // simulated ms (misalign_nc: every access on the bus)
		#(tmo_ms * 64'd1000000000);
		$display("FAIL: tb_stale - timeout, marker %0d, pc %h; last PCs:", marker, dbg_pc); pchist;
		dump_log; $finish;
	end


	// ---- the L2 / fill-channel probes (CPU clock): a ring of the last events, dumped at a failure, and
	// a checker for CODE lines (the program's copy at $0050xxxx is never written after the start: every
	// fill of one must return the memory's line) - the stale line at its origin
	`define ISL tb_stale.dut
	reg [1023:0] l2e [0:4095]; integer l2n = 0; reg [1023:0] l2s; integer l2log = 0, n_badline = 0, cyc = 0;
	initial if (!$value$plusargs("l2log=%d", l2log)) l2log = 0;
	task l2put(input [1023:0] e); begin l2e[l2n % 4096] = e; l2n = l2n + 1; if (l2log != 0) $display("    %0s", e); end endtask
	task l2dump; integer k; begin $display("  the last L2/fill events:");
		for (k = (l2n < 4096 ? 0 : l2n - 4096); k < l2n; k = k + 1) $display("    %0s", l2e[k % 4096]); end endtask
	reg f_req_q = 0, f_ack_q = 0, pf_req_q = 0, pf_pend_q = 0, pf_alloc_q = 0, pf_poison_q = 0, l2_miss_q = 0;
	wire [127:0] memline = {mem[fpi({`ISL.f_addr, 4'd0})], mem[fpi({`ISL.f_addr, 4'd0}) + 1], mem[fpi({`ISL.f_addr, 4'd0}) + 2], mem[fpi({`ISL.f_addr, 4'd0}) + 3]};
	always @(posedge clk_cpu) if (nreset) begin
		cyc = cyc + 1;
		if (`ISL.f_req && !f_req_q) begin $sformat(l2s, "%0d fill req %h0 pc %h", cyc, `ISL.f_addr, dbg_pc); l2put(l2s); end
		if (`ISL.l2_look && `ISL.l2_done) begin $sformat(l2s, "%0d   l2 lookup %h0: %s data %h", cyc, `ISL.f_addr, `ISL.l2_hit ? "HIT" : "miss", `ISL.l2_rdata); l2put(l2s); end
		if (`ISL.l2_miss && !l2_miss_q) begin $sformat(l2s, "%0d   -> the queue (l2_miss)", cyc); l2put(l2s); end
		if (`ISL.f_ack && !f_ack_q) begin
			$sformat(l2s, "%0d fill ACK %h0 data %h", cyc, `ISL.f_addr, `ISL.f_data); l2put(l2s);
			if (`ISL.f_addr[31:20] == 12'h005 && `ISL.f_data !== memline) begin
				n_badline = n_badline + 1;
				$display("FAIL: tb_stale - WRONG LINE: the fill of the code line %h0 was answered with %h, the memory holds %h (cpu clock %0d, pc %h)",
				         `ISL.f_addr, `ISL.f_data, memline, cyc, dbg_pc);
				l2dump; evlog; dump_log; $finish;
			end
		end
		if (`ISL.l2_alloc) begin $sformat(l2s, "%0d   l2 ALLOC %h0 data %h", cyc, `ISL.l2_aaddr, `ISL.l2_adata); l2put(l2s); end
		if (`ISL.l2_swe) begin $sformat(l2s, "%0d   l2 store %h size %0d data %h", cyc, `ISL.l2_saddr, `ISL.l2_ssize, `ISL.l2_sdata); l2put(l2s); end
		if (`ISL.l2_inv) begin $sformat(l2s, "%0d   l2 inv %h0", cyc, `ISL.l2_iaddr); l2put(l2s); end
		if (`ISL.pf_req && !pf_req_q) begin $sformat(l2s, "%0d   prefetch armed %h0", cyc, `ISL.pf_paddr); l2put(l2s); end
		if (`ISL.pf_pend && !pf_pend_q) begin $sformat(l2s, "%0d   prefetch queued %h0", cyc, `ISL.pf_paddr); l2put(l2s); end
		if (`ISL.pf_alloc && !pf_alloc_q) begin $sformat(l2s, "%0d   prefetch answer %h0 data %h poison %b", cyc, `ISL.pf_paddr, `ISL.b_pfdata_w, `ISL.pf_poison); l2put(l2s); end
		if (`ISL.pf_poison && !pf_poison_q) begin $sformat(l2s, "%0d   prefetch POISONED %h0", cyc, `ISL.pf_paddr); l2put(l2s); end
		f_req_q <= `ISL.f_req; f_ack_q <= `ISL.f_ack; pf_req_q <= `ISL.pf_req; pf_pend_q <= `ISL.pf_pend; pf_alloc_q <= `ISL.pf_alloc; pf_poison_q <= `ISL.pf_poison; l2_miss_q <= `ISL.l2_miss;
	end

	// +t0=N +t1=M: the L2's ports and store machine, clock by clock, between those cpu clocks (cyc)
	integer t0c = 0, t1c = 0;
	initial begin if (!$value$plusargs("t0=%d", t0c)) t0c = 0; if (!$value$plusargs("t1=%d", t1c)) t1c = 0; end
	generate if (P_L2 != 0) begin : g_l2trace
		always @(posedge clk_cpu) if (nreset && cyc >= t0c && cyc <= t1c)
			$display("  cyc %0d: l_req=%b l_addr=%h0 | a_we=%b a_addr=%h0 | s_we=%b s_addr=%h w_v=%b w_sec=%b w_addr=%h tb_addr=%h tb_q={v=%b tag=%h} tag_hit=%b db_we=%h db_addr=%h | s_rdy=%b quiet=%b pf_alloc=%b pf_pend=%b pf_poison=%b l2_look=%b c_busy=%b n_go=%b",
				cyc, `ISL.g_l2.l2.l_req, `ISL.g_l2.l2.l_addr, `ISL.g_l2.l2.a_we, `ISL.g_l2.l2.a_addr, `ISL.g_l2.l2.s_we, `ISL.g_l2.l2.s_addr, `ISL.g_l2.l2.w_v, `ISL.g_l2.l2.w_sec, `ISL.g_l2.l2.w_addr,
				`ISL.g_l2.l2.tb_addr, `ISL.g_l2.l2.tb_q[28 - P_L2_IDX], `ISL.g_l2.l2.tb_q[27 - P_L2_IDX:0], `ISL.g_l2.l2.w_tag_hit, `ISL.g_l2.l2.db_we, `ISL.g_l2.l2.db_addr,
				`ISL.l2_srdy, `ISL.l2_quiet, `ISL.pf_alloc, `ISL.pf_pend, `ISL.pf_poison, `ISL.l2_look, `ISL.c_busy, `ISL.n_go);
		// the invariant the island must keep: no allocation while a store is in the L2's pipeline - its tag
		// read (s_we) or its write clock (w_v): the store would be written into the newly allocated line
		// (lat3, 2026-12-24: the pipeline's names; s_st/sa were the old store machine's)
		integer n_araces = 0, n_asame = 0;
		always @(posedge clk_cpu) if (nreset && `ISL.g_l2.l2.a_we && (`ISL.g_l2.l2.s_we || `ISL.g_l2.l2.w_v)) begin
			n_araces = n_araces + 1;
			if (`ISL.g_l2.l2.a_addr[4+P_L2_IDX-1:4] == (`ISL.g_l2.l2.s_we ? `ISL.g_l2.l2.s_addr[4+P_L2_IDX-1:4] : `ISL.g_l2.l2.w_widx)) n_asame = n_asame + 1;
			if (n_araces <= 20) $display("  cyc %0d L2 RACE: allocation of %h0 while a store to %h is in the L2's pipeline (s_we=%b w_v=%b, same index: %b)",
				cyc, `ISL.g_l2.l2.a_addr, `ISL.g_l2.l2.s_we ? `ISL.g_l2.l2.s_addr : `ISL.g_l2.l2.w_addr, `ISL.g_l2.l2.s_we, `ISL.g_l2.l2.w_v,
				`ISL.g_l2.l2.a_addr[4+P_L2_IDX-1:4] == (`ISL.g_l2.l2.s_we ? `ISL.g_l2.l2.s_addr[4+P_L2_IDX-1:4] : `ISL.g_l2.l2.w_widx));
		end
	end endgenerate
	integer n_irqs_dummy = 0;
	task dump_log;
		begin
			$display("counts: irqs=%0d lobus_writes=%0d l2_hits=%0d", n_irq, n_mbwr, l2_hits);
			if (P_L2 != 0) $display("l2 races: %0d allocations while a store was in the L2's store machine, %0d of them into the store's index", g_l2trace.n_araces, g_l2trace.n_asame);
			$display("program: checks=%0d irqs_taken=%0d", mem[fpi(32'h7000)], mem[fpi(32'h700C)]);
		end
	endtask
endmodule
