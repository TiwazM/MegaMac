`timescale 1ps/1ps
// MegaMac 2026-10-28 (sonic-coh): the DMA coherency handshake (ap040_island.v dc_*) on the
// real island, as tb_move16.sv builds it (both clocks, the SDRAM slot model). The program
// (move16_asm/dmastress.s) dirties lines in its copyback RAM and announces four tests on
// $50F3DFF0; the bench is the DMA agent: it asks the island through dc_req/dc_ack before it
// reads or writes the SDRAM model, drives the mailbox $50F3DFF4 the program polls, and
// checks what each side sees. PASS when all four agree.
module tb_dmastress;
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
	integer irql = 2;                      // +ipl=N: the device's interrupt level (A/UX's SONIC = 3, 2026-12-22)
	reg  [15:0] mailbox = 0; integer n_irq = 0; reg irq_ack = 0; reg [31:0] rep2 = 0;
	// (icoh, 2026-12-27) directed DMA for a program: the address at $50F3DFE8 and the data at $50F3DFE4
	// (longwords, two word writes each), then marker 13 = "DMA-write the longword" (the handshake, then
	// the SDRAM model) or 14 = "read the longword RAW from the SDRAM model" (no handshake: what memory
	// holds, read back at $50F3DFE4); the mailbox counts the requests served - the program polls it
	reg [31:0] ddata = 0, daddr = 0, dread = 0; reg dserv = 0; reg [15:0] dcount = 0;
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7F9) begin
		if (!addr_out[1]) ddata[31:16] <= data_write; else ddata[15:0] <= data_write; end
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FA) begin
		if (!addr_out[1]) daddr[31:16] <= data_write; else daddr[15:0] <= data_write; end
	// (2026-12-22) two devices: +ipl=N (acked at $50F3DFF6) and +ipl2=M (acked at $50F3DFEE), each held
	// until served; the IPL lines carry the higher one. A read of $50F3DFEC gives the program both levels.
	reg dev1_on = 0, dev2_on = 0; integer irql2 = 0; integer n_irq2 = 0; reg irq_ack2 = 0;
	wire [2:0] lvl_mix = (dev1_on && dev2_on) ? ((irql[2:0] > irql2[2:0]) ? irql[2:0] : irql2[2:0]) : dev1_on ? irql[2:0] : dev2_on ? irql2[2:0] : 3'd0;
	wire [2:0] ipl = ~lvl_mix;
	reg [15:0] marker = 0; reg marker_v = 0; reg dc_req_q = 0, dc_ack_q = 0;
	// the Macintosh bus: the mailbox, and the RAM for the accesses that take the 16-bit adapter
	// (MISLINE: a misaligned store that misses the cache drains this way, as on the board)
	wire        mb_ram  = addr_out < 32'h08000000;
	wire [31:0] mb_word = mem[fpi(addr_out)];
	// (2026-12-22 night, the A/UX hang) a 32-bit scratch REGISTER on the Macintosh bus at $50F3DFE0, read
	// back as written (byte enables): the SONIC's RWP for a program's memory-indirect RMW of an I/O word
	reg [31:0] scratch = 0;
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7F8 && !nwr) begin
		if (!nuds) begin if (addr_out[1]) scratch[15:8]  <= data_write[15:8]; else scratch[31:24] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) scratch[7:0]   <= data_write[7:0];  else scratch[23:16] <= data_write[7:0];  end
	end
	wire [15:0] data_in = (busstate == 2'b10 && addr_out == 32'h50F3DFF4) ? mailbox :
	                      (busstate == 2'b10 && addr_out[31:2] == 30'h143CF7F9) ? (addr_out[1] ? dread[15:0] : dread[31:16]) :
	                      (busstate == 2'b10 && addr_out == 32'h50F3DFEC) ? {8'd0, irql2[3:0], irql[3:0]} :
	                      (busstate == 2'b10 && addr_out[31:2] == 30'h143CF7F8) ? (addr_out[1] ? scratch[15:0] : scratch[31:16]) :
	                      (busstate == 2'b10 && mb_ram) ? (addr_out[1] ? mb_word[15:0] : mb_word[31:16]) : 16'd0;
	always @(posedge clk) if (busstate == 2'b11 && mb_ram && !nwr) begin
		if (!nuds) begin if (addr_out[1]) mem[fpi(addr_out)][15:8]  <= data_write[15:8]; else mem[fpi(addr_out)][31:24] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) mem[fpi(addr_out)][7:0]   <= data_write[7:0];  else mem[fpi(addr_out)][23:16] <= data_write[7:0];  end
	end

	parameter P_L1_KB = 4;   // (l1-size) each first-level cache's size in KB: 4 = the lifted 64 sets, 16 = the board since 2026-12-11
	parameter P_ICOH  = 1;   // (icoh, 2026-12-27) the coherent instruction bank; 0 = the lifted cache (-P tb_dmastress.P_ICOH=0)

	ap040_island #(
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(0), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(1),   // (M8 round 5 item B, rdq2: LDX on = the board's CPU040_OPTS 959)
		.COPYBACK(1), .MISPLIT(1), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(1), .L2_IDX(15),
		.L1_KB(P_L1_KB),  // (l1-size, 2026-12-11: -P tb_dmastress.P_L1_KB=16 runs the 16 KB caches)
		.ICOH(P_ICOH)
	) dut (
		.clk_cpu(clk_cpu), .clk(clk), .nreset(nreset), .clkena_in(1'b1), .berr(1'b0),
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
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FE) begin   // DFF8..DFFB
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FF) begin   // DFFC..DFFF
		if (!addr_out[1]) rep_hi <= data_write;
		else begin rep_lo <= data_write; rep_v <= 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF6) irq_ack <= 1;
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFEE) irq_ack2 <= 1;
	// (2026-12-22 night) +pchist: the board's PC sampler on the bench - dbg_pc (WB's copy of exe_o.pc, valid or
	// not) sampled every 97 CPU clocks, counted by its word address inside the program's 8 KB (pc[12:1]), the top
	// values printed at the end: which addresses show up while a window runs
	integer pcs [0:4095]; integer pcs_n = 0; integer pcs_i;
	initial for (pcs_i = 0; pcs_i < 4096; pcs_i = pcs_i + 1) pcs[pcs_i] = 0;
	always @(posedge clk_cpu) if ($test$plusargs("pchist")) begin
		pcs_n = pcs_n + 1;
		if (pcs_n % 97 == 0) pcs[dbg_pc[12:1]] = pcs[dbg_pc[12:1]] + 1;
	end
	task pcsamp_print; integer best, bv, i, k; begin
		$display("pcsamp: %0d samples", pcs_n / 97);
		for (i = 0; i < 24; i = i + 1) begin
			bv = 0; best = 0;
			for (k = 0; k < 4096; k = k + 1) if (pcs[k] > bv) begin bv = pcs[k]; best = k; end
			if (bv == 0) i = 24; else begin $display("  %08h %6d", best * 2, bv); pcs[best] = 0; end
		end
	end endtask
	always @(posedge clk) if ($test$plusargs("iolog") && busstate == 2'b11 && addr_out[31:8] == 24'h50F3DF) $display("%0t IOLOG write %h data %h pc %h", $time, addr_out, data_write, dbg_pc);   // (2026-12-22) the program's report/ack writes
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write[15:8] == 8'hFA) begin
		$display("FAIL: tb_dmastress - the program took exception vector %h (08 bus error, 0C address error, 10 illegal, 2C F-line) at PC %h, fault address %h, iteration marker %0d; last PCs:",
		         data_write[7:0], {rep_hi, rep_lo}, rep2, marker); pchist; evlog; $finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF0) begin marker <= data_write; marker_v <= 1; end
	// (icoh) +icesc=N: force the I-checker's escalation every N bus clocks (the sweep of the instruction
	// rows from C_IDLE), which the traffic alone rarely provokes
	integer icesc_n = 0, icesc_c = 0;
	initial if (!$value$plusargs("icesc=%d", icesc_n)) icesc_n = 0;
	always @(posedge clk) if (icesc_n != 0 && P_ICOH != 0 && nreset) begin
		icesc_c = icesc_c + 1;
		if (icesc_c >= icesc_n) begin icesc_c = 0; dut.core.g_cache.cache.ic_esc = 1'b1; end
	end
	// (icoh) the I-checker's events: checks, row clears, redo-slot uses, escalations, I-mode look-ups and pushes
	integer ic_n_chk = 0, ic_n_clr = 0, ic_n_redo = 0, ic_n_esc = 0, ic_n_il = 0, ic_n_ilp = 0;
	always @(posedge clk_cpu) begin
		if (dut.core.g_cache.cache.ic1_v) ic_n_chk = ic_n_chk + 1;
		if (dut.core.g_cache.cache.ic_inv_srv) ic_n_clr = ic_n_clr + 1;
		if (dut.core.g_cache.cache.icr_v && !dut.core.g_cache.cache.ic_snp) ic_n_redo = ic_n_redo + 1;
		if (dut.core.g_cache.cache.ic_esc_clr) ic_n_esc = ic_n_esc + 1;
		if (dut.core.g_cache.cache.ce && dut.core.g_cache.cache.cst == 4'd11 && dut.core.g_cache.cache.wl_imode && dut.core.g_cache.cache.wl_ph) begin
			ic_n_il = ic_n_il + 1; if (dut.core.g_cache.cache.wl_match != 0) ic_n_ilp = ic_n_ilp + 1; end
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write == 16'h600D) begin
		$display("  icoh: %0d checks, %0d I-row clears, %0d redo-slot reads, %0d escalations, %0d I-mode look-ups (%0d pushed)", ic_n_chk, ic_n_clr, ic_n_redo, ic_n_esc, ic_n_il, ic_n_ilp);
		if (errors == 0) $display("PASS: tb_dmastress (%0d DMA writes, %0d reads, max latency %0d)", n_wr, n_rd, max_lat);
		else $display("FAIL: tb_dmastress, %0d errors", errors);
		if ($test$plusargs("pchist")) pcsamp_print;
		$finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write[15:4] == 12'hBAD) begin
		$display("FAIL: tb_dmastress - the program found corrupted data: check %0d (1 table checksum, 2 work region, 3 stack), iteration marker %0d, report %h %h; last PCs:",
		         data_write[3:0], marker, {rep_hi, rep_lo}, rep2); pchist; evlog;
		$finish;
	end
	always @(posedge clk) if (busstate == 2'b11 && addr_out[31:2] == 30'h143CF7FF) begin
		if (!addr_out[1]) rep2[31:16] <= data_write; else rep2[15:0] <= data_write;
	end
	always @(posedge clk) if (dbg_halted) begin
		$display("FAIL: tb_dmastress - the CPU halted (double fault), pc %h; last PCs:", dbg_pc); pchist;
		$finish;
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
	always @(posedge clk) if (busstate == 2'b11 && addr_out == 32'h50F3DFF6) begin $sformat(evs, "%0t handler ack", $time); evput(evs); end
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
		if (!$value$plusargs("hex=%s", hexfile)) hexfile = "move16_asm/dmastress.hex";
		$readmemh(hexfile, mem);
		nodma = $test$plusargs("nodma"); noirq = $test$plusargs("noirq");
		if (!$value$plusargs("latlog=%d", latlog)) latlog = 0;
		$display("  program %0s, DMA %0s, interrupts %0s", hexfile, nodma ? "off" : "on", noirq ? "off" : "on");
		#200000 nreset = 1;
		wait (marker_v && marker == 1); marker_v = 0;
		if ($value$plusargs("seed=%d", sd)) seed = seed ^ (sd * 32'h9E3779B9);
		$display("  the storm starts at %0t (seed %0d)", $time, sd);
		forever begin
			// (icoh) a program's directed request first (marker 13 / 14; served once per marker write)
			if ((marker == 13 || marker == 14) && !dserv) begin
				dserv = 1; dcount = dcount + 1;
				if ($test$plusargs("iolog")) $display("%0t DIRECTED marker %0d addr %h data %h count %0d", $time, marker, daddr, ddata, dcount);
				if (marker == 13) begin coh(1, daddr); mem[fpi(daddr)] = ddata; n_wr = n_wr + 1; end
				else dread = mem[fpi(daddr)];
				mailbox = dcount;
			end
			else if (marker != 13 && marker != 14) dserv = 0;
			if (nodma) @(posedge clk);
			else begin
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
	end

	// probes into the data cache for the stack line (row 63 = addr[9:4] of $3DFF0), in a time window
	`define CA tb_dmastress.dut.core.g_cache.cache
	reg [63:0] t_lo = 64'd0, t_hi = 64'd99999999999999;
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
	// the second device (+ipl2=M): its own pace, held until the handler writes $50F3DFEE
	initial begin   // the levels at time 0: the program reads them from $50F3DFEC before its first marker
		if (!$value$plusargs("ipl=%d", irql)) irql = 2;
		if (!$value$plusargs("ipl2=%d", irql2)) irql2 = 0;
		$display("  device 1 at level %0d, device 2 at level %0d", irql, irql2);
	end
	reg [31:0] iseed2 = 32'h5EED0002; integer i2;
	initial begin
		wait (nreset); wait (marker == 1);
		if (irql2 == 0 || noirq) wait (0);
		forever begin
			iseed2 = iseed2 * 32'h41C64E6D + 32'h3039;
			repeat (30 + iseed2[24:16]) @(posedge clk);
			dev2_on = 1; n_irq2 = n_irq2 + 1; irq_ack2 = 0;
			i2 = 0;
			while (!irq_ack2 && i2 < 200000) begin @(posedge clk); i2 = i2 + 1; end
			if (!irq_ack2) begin errors = errors + 1; $display("FAIL: device 2 interrupt %0d (level %0d) not taken within 200000 bus clocks, pc %h", n_irq2, irql2, dbg_pc); $finish; end
			dev2_on = 0;
		end
	end
	reg [31:0] iseed = 32'h0BADF00D;
	initial begin
		wait (nreset); wait (marker == 1);
		if ($value$plusargs("seed=%d", sd)) iseed = iseed ^ (sd * 32'h7F4A7C15);
		if (noirq) wait (0);
		if (!$value$plusargs("nirq=%d", nirq_max)) nirq_max = 1000000;
		if (!$value$plusargs("logirq=%d", logirq)) logirq = 0;
		forever begin
			iseed = iseed * 32'h41C64E6D + 32'h3039;
			repeat (20 + iseed[23:16]) @(posedge clk);
			if (n_irq >= nirq_max) wait (0);
			dev1_on = 1; n_irq = n_irq + 1; irq_ack = 0;
			if (n_irq == logirq) begin logpc = 40; logfp = 40; $display("  irq %0d raised at %0t, pc %h", n_irq, $time, dbg_pc); end
			i = 0;
			while (!irq_ack && i < 200000) begin @(posedge clk); i = i + 1; end     // the device holds the line until served
			if (!irq_ack) begin errors = errors + 1; $display("FAIL: interrupt %0d not taken within 200000 bus clocks, pc %h", n_irq, dbg_pc); $finish; end
			dev1_on = 0;
		end
	end
	always @(posedge clk) if (rep_v) begin
		rep_v <= 0;
		$display("  interrupts: %0d raised, %0d taken by the handler", n_irq, {rep_hi, rep_lo});
		if ({rep_hi, rep_lo} < n_irq / 2) begin errors = errors + 1; $display("FAIL: most interrupts were lost"); end
	end
	// (M8 round 5, st-acc) the store stream clock by clock from TRACE_T (ps) for TRACE_N CPU clocks:
	// WB's hand-over, the bus unit's port and pointers, the cache's acceptance and merge
	parameter TRACE_T = 0;
	parameter TRACE_N = 0;
	integer trn = 0;
	always @(posedge clk_cpu) if (TRACE_N != 0 && $time >= TRACE_T && trn < TRACE_N) begin trn = trn + 1;
		$display("  %0t pc %h | wb st_v %b @%h %h | mem req %b wr %b @%h %h acc %b ack %b flt %b | sb cnt %0d ip %0d rp %0d wp %0d out %0d sp_on %b spw %b | dc cst %0d c_req %b acc %b pa_ok %b merge %b lat %b posted %b dr %b | dq %b",
		         $time, dbg_pc, dut.core.core.g_bus.u_bcu.st_v, dut.core.core.g_bus.u_bcu.st_addr, dut.core.core.g_bus.u_bcu.st_data,
		         dut.core.core.mem_req, dut.core.core.mem_write, dut.core.core.mem_addr, dut.core.core.mem_wdata, dut.core.core.mem_acc, dut.core.core.mem_ack, dut.core.core.mem_flt,
		         dut.core.core.g_bus.u_bcu.sb_cnt, dut.core.core.g_bus.u_bcu.sb_ip, dut.core.core.g_bus.u_bcu.sb_rp, dut.core.core.g_bus.u_bcu.sb_wp, dut.core.core.g_bus.u_bcu.st_out,
		         dut.core.core.g_bus.u_bcu.sp_on, dut.core.core.g_bus.u_bcu.spw_ack,
		         dut.core.g_cache.cache.cst, dut.core.g_cache.cache.c_req, dut.core.g_cache.cache.c_acc, dut.core.g_cache.cache.pa_ok, dut.core.g_cache.cache.st_merge,
		         dut.core.g_cache.cache.st_lat, dut.core.g_cache.cache.st_posted, dut.core.g_cache.cache.dr_active, dut.core.core.g_bus.u_bcu.dq_v);
	end
	reg started = 0;
	always @(posedge clk_cpu) if (dbg_pc[31:20] == 12'h408) started <= 1;
	always @(posedge clk_cpu) if (started && !(dbg_pc[31:20] == 12'h408 || dbg_pc < 32'h00040000)) begin
		$display("FAIL: tb_dmastress - PC %h outside the code (marker %0d); last PCs:", dbg_pc, marker); pchist;
		$finish;
	end
	integer tmo_ms;
	initial begin
		if (!$value$plusargs("tmo=%d", tmo_ms)) tmo_ms = 60;   // simulated ms (misalign_nc: every access on the bus)
		#(tmo_ms * 64'd1000000000);
		$display("FAIL: tb_dmastress - timeout, marker %0d, pc %h; last PCs:", marker, dbg_pc); pchist;
		$finish;
	end
endmodule
