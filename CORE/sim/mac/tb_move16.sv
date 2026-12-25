`timescale 1ps/1ps
// MegaMac 2026-10-28 (CORE/sim/mac/run_move16.sh): what a MOVE16 costs on the island.
// The real island (ap040_island.v with MegaMac's parameters: mac_bus.v's CPU040_OPTS 311,
// MISPLIT, WRITE_BUF, FASTRAM, MACBUS, the L2) on its two clocks (42.037 MHz CPU, 28.375 MHz
// bus), with models of the two fast-port servers: the SDRAM controller (sdram_ctrl.v's
// 16-state slots at 113.5 MHz: a line read is two consecutive slots acknowledged at the
// second's state 15, a write one slot acknowledged at state 2 or 4, a refresh slot every
// 16th) and the VRAM adapter (mac_vramfp.vhd: the 16-entry write queue drained two clocks
// a longword, the 16 x 32-byte read cache, a hit answered in a clock, a line hit in four,
// a miss after the queue has drained plus a block fetch of LF_LAT clocks to the first word
// and a word a clock after). The program (move16_asm/move16.s) runs Speedometer's copy
// loop - 8 x MOVE16 (a4)+,(a5)+ an iteration - as Mac OS runs it (MMU on, 8 KB pages, RAM
// copyback, DTT0 for the VRAM) over the source and destination the bench puts in the
// parameter block (SRC, DST, N iterations of 128 bytes, PASSES). A word write to $50F3DFF0
// opens and closes the measured window; one PERF line per pass.
module tb_move16;
// SRC_ADDR / DST_ADDR in decimal ($00020000 = 131072, $F9000000 = 4177526784: iverilog -P
// refuses values above 2^31 and -D a quote; no comment on a define line - iverilog keeps it)
`ifndef SRC_ADDR
`define SRC_ADDR 131072
`endif
`ifndef DST_ADDR
`define DST_ADDR 4177526784
`endif
	parameter [31:0] SRC    = `SRC_ADDR;
	parameter [31:0] DST    = `DST_ADDR;
	parameter        N      = 256;
	parameter        PASSES = 3;
	parameter        LF_LAT = 24;          // VRAM block fetch: bus clocks to the first word
	parameter        TB_LDX = 1;           // (M8 round 5 item B) the island with LDX on = the board's OPTS 959; 0 = 831
	parameter        TB_WALLOC = 2;        // (walloc) the island's write-allocate: 0 drain, 1 every miss, 2 second touch (the board)
	parameter        P_L1_KB = 4;          // (l1-size, 2026-12-11) each first-level cache in KB: 4 = the lifted 64 sets, 16 = the board
	parameter        TB_BP = 1;            // (bp, 2026-12-12) the branch direction predictor (CPU040_OPTS bit 10): 1 = the board's 1983, 0 = 959
	parameter        TB_BPGH = 8;          // ... its global history bits (the island's default)
	parameter        TB_BPNT = 1;          // (2026-12-13) the not-taken guess itself (OPTS bit 11; the board runs with it OFF since the disk-driver failure)
	parameter        TRACE  = 0;           // 1: every fast-port event of pass 2's first iterations

	// clocks: 113.5 MHz (SDRAM), 28.375 MHz (bus) = 1/4 of it, 42.037 MHz (CPU), all from 0
	reg sysclk = 0, clk = 0, clk_cpu = 0;
	always #4405  sysclk  = ~sysclk;
	always #17620 clk     = ~clk;
	always #11894 clk_cpu = ~clk_cpu;
	reg nreset = 0;

	// the island
	wire [31:0] addr_out; wire [15:0] data_write; wire nwr, nuds, nlds, longword; wire [1:0] busstate;
	// (bp, 2026-12-12) the read-sensitive register's counter and the bus read data (below)
	// +iowait=N: every 16-bit sub-cycle to the I/O page $50F3xxxx waits N clocks before its
	// acknowledge, as the board's I/O slice does (mac_bus: clkena_in = ~cpu_req | bus_done); the
	// bench's registers act in the acknowledge clock only. Default 0 = acknowledged at once.
	reg esp_on = 0; wire esp_sel = esp_on && ((addr_out[31:16] & 16'hFFFB) == 16'h50F1);   // $50F1xxxx and its $50F5xxxx mirror (mac_io ignores bit 18; the ROM's pDMA port is $50F50100)
	wire esp_pdma = esp_sel && (addr_out[15:8] == 8'h01);
	wire [15:0] esp_rdata; wire esp_wait, esp_irq, esp_drq; wire [31:0] esp_cmds; wire [7:0] esp_cdb0;
	// VIA2's IFR at $50F03A00 (mac_io.vhd S_VIA_DONE: bit 0 = the SCSI DRQ level, bit 3 = its IRQ level, the byte on both lanes)
	// (2026-12-16) the register is decoded on its $200 window, as the ROM reads it: `and.b $1a03(a1),d0` (the IFR), `and.b
	// $1c13(a1),d0` (the IER, $50F03C00: the interrupt enable - bit 3 = the SCSI interrupt enabled under +scsiirq, else no
	// bit: the ROM's level-2 handler $40809BE4 dispatches on IFR & IER, and an IER of 0 sent every SCSI interrupt to the
	// 'none' vector while the chip's line stayed up = an interrupt storm, the first +scsiirq runs)
	reg scsiirq_on = 0; initial scsiirq_on = $test$plusargs("scsiirq");
	wire via2_ifr_sel = esp_on && (addr_out[31:9] == (32'h50F03A00 >> 9));
	wire via2_ier_sel = esp_on && (addr_out[31:9] == (32'h50F03C00 >> 9));
	wire [7:0] via2_ifr = {esp_irq | esp_drq, 3'b000, esp_irq, 2'b00, esp_drq};
	// (2026-12-17) the IER is a REGISTER the ROM writes (6522: bit 7 = set, else clear, the low 7 bits the mask); it
	// starts empty, as a reset leaves it, and +scsiirq delivers the chip's interrupt only while the ROM has enabled bit 3
	// (the first version forced bit 3 on: the ROM's polled SCSI Manager then spun at $40899704 - its level-2 handler
	// had taken the chip's interrupt status away)
	reg [6:0] via2_ier_m = 7'd0;
	wire [7:0] via2_ier = {1'b1, via2_ier_m};
	reg [2:0] ipl = 3'b111; integer irq_every = 0, irq_n = 0, n_irq = 0, irq_wait = 0; reg irq_ack = 0;
	// (2026-12-16) +scsiirq: the 53C96 model's interrupt line reaches the CPU at level 2 as VIA2's does on the board
	// (mac_io.vhd: VIA2 -> level 2; the chip's IRQ clears when its interrupt register is read), over the bench's own
	// level-1 timer interrupt
	wire [2:0] ipl_eff = (scsiirq_on && esp_irq && via2_ier_m[3]) ? 3'b101 : ipl;
	integer iowait = 0; reg [7:0] iow = 8'd0;	wire io_acc = (busstate != 2'b01) && (addr_out[31:20] == 12'h50F);
	wire bus_ce = !io_acc || ((iow == iowait[7:0]) && !(esp_sel && esp_pdma && esp_wait));
	always @(posedge clk) if (bus_ce && busstate == 2'b11 && via2_ier_sel) begin
		if (data_write[15]) via2_ier_m <= via2_ier_m | data_write[14:8]; else via2_ier_m <= via2_ier_m & ~data_write[14:8];
	end
	always @(posedge clk) if (io_acc && iow != iowait[7:0]) iow <= iow + 8'd1; else iow <= 8'd0;
	// a STATUS register at $50F3DFFA: a write sets its value and arms a change to (value ^ 1) after
	// +stflip=M clocks (the ROM's wait loop polls the 53C96's status for the phase bits to change)
	reg [15:0] st_val = 16'd0; integer stflip = 200; integer st_cnt = -1;
	reg [15:0] rdcnt = 16'd0;
	// (bp) a byte STREAM at $50F3DFFC/$50F3DFFE: every 16-bit read sub-cycle hands out the next word of
	// move16_asm/driver43.hex (the disk image's Apple_Driver43, 9728 bytes = the ROM's blind read) - the
	// SCSI pseudo-DMA port's shape with real data; bpio.s check 9 copies it the ROM's way and runs the
	// ROM's checksum over it (+drv=<file> for another stream)
	reg [15:0] drv_mem [0:8191]; reg [12:0] drv_ptr = 13'd0; reg [1023:0] drvfile, lowfile; longint tmo_ns;
	// (bp, 2026-12-13) +esp: the 53C96 model with a disk at ID 0 on the SCSI page $50F1xxxx (registers at
	// bits 7..4, the pseudo-DMA window at +$100), so the real ROM's SCSI Manager can run here (bpscsi.s)
	wire esp_stb = esp_sel && (busstate == 2'b10 || busstate == 2'b11) && bus_ce;
	esp_model i_esp (.clk(clk), .rst(!nreset), .stb(esp_stb), .pdma(esp_pdma), .reg_i(addr_out[7:4]), .rw(busstate == 2'b10),
	                 .uds_n(nuds), .lds_n(nlds), .wdata(data_write), .rdata(esp_rdata), .wait_o(esp_wait), .irq(esp_irq), .drq(esp_drq),
	                 .cmds_seen(esp_cmds), .last_cdb0(esp_cdb0));
	reg [31:0] mem [0:(1 << 20) - 1];
	// (2026-12-16) the Macintosh bus RAM and ROM: a MISALIGNED access takes the island's 16-bit adapter (mac_bus.v:
	// "RAM, misaligned sub-cycles only -> the SDRAM's 16-bit CPU port"; the fp port takes aligned longs and lines
	// only, e_fit) - the same longwords as the fp port's, RAM from fp 1 MB on, the ROM's MB at fp 0. Without this
	// every misaligned store that missed the cache vanished (bpraw.s; the ROM-level runs of 2026-12-16).
	wire        mb_ram  = (addr_out[31:22] == 10'd0);                      // CPU 0..4 MB
	wire        mb_rom  = (addr_out[31:20] == 12'h408);                    // the ROM's MB
	wire [19:0] mb_idx  = mb_rom ? {2'b00, addr_out[19:2]} : ({2'b00, addr_out[19:2]} + 20'h40000) + {addr_out[21:20], 18'd0};
	wire [31:0] mb_word = {chip.mem[widx(mb_idx, 1'b0)], chip.mem[widx(mb_idx, 1'b1)]};   // (lat3: the chip model's memory)
	always @(posedge clk) if (busstate == 2'b11 && mb_ram && !nwr) begin
		if (!nuds) begin if (addr_out[1]) chip.mem[widx(mb_idx, 1'b1)][15:8] <= data_write[15:8]; else chip.mem[widx(mb_idx, 1'b0)][15:8] <= data_write[15:8]; end
		if (!nlds) begin if (addr_out[1]) chip.mem[widx(mb_idx, 1'b1)][7:0]  <= data_write[7:0];  else chip.mem[widx(mb_idx, 1'b0)][7:0]  <= data_write[7:0];  end
	end
	wire [15:0] bus_din = esp_sel ? esp_rdata : via2_ifr_sel ? {via2_ifr, via2_ifr} : via2_ier_sel ? {via2_ier, via2_ier} :
	                      (busstate == 2'b10 && (mb_ram || mb_rom)) ? (addr_out[1] ? mb_word[15:0] : mb_word[31:16]) :
	                      ((addr_out & 32'hFFFBFFFF) == 32'h50F3DFF4 || (addr_out & 32'hFFFBFFFF) == 32'h50F3DFF6 || (addr_out & 32'hFFFBFFFF) == 32'h50F3DFF8) ? rdcnt :
	                      (addr_out == 32'h50F3DFFC || addr_out == 32'h50F3DFFE) ? drv_mem[drv_ptr] :
	                      (addr_out == 32'h50F3DFFA) ? st_val : 16'd0;
	wire        fp_req, fp_we, fp_line, fp_walk; wire [25:2] fp_addr; wire [3:0] fp_be; wire [31:0] fp_wdata; wire [95:0] fp_wline;
	wire [127:0] fp_rdata; wire fp_ack;
	wire        fpv_req, fpv_ack, fpv_wr, fpv_wfull; wire [31:0] fpv_rdata; wire [127:0] fpv_rline;
	wire [31:0] l2_hits, cacr_out, vbr_out, dbg_pc;
	wire        nresetout, dbg_halted, cache_maint, ids_rdy, mac_overlay; wire [1:0] ids_cons;

	ap040_island #(
		// MegaMac 2026-12-05: RAS and BTB on = the board's CPU040_OPTS 831 since M8 round 2 (the
		// bench ran pipe.s with them off and reported the pre-round-2 clocks)
		.POST_STORES(1), .STORE_BUF(1), .FWD(1), .RAS(1), .PRECISE(1), .SB_MMU(1), .BTFN(0), .LDX(TB_LDX), .WALLOC(TB_WALLOC), .BTB(1),   // (rdq2: TB_LDX = 1 tries the late-operand dispatch, CPU040_OPTS bit 7)
		.COPYBACK(1), .MISPLIT(1), .WRITE_BUF(1), .FASTRAM(1), .MACBUS(1), .L2(1), .L2_IDX(15),
		.L1_KB(P_L1_KB), .BP(TB_BP), .BP_GH(TB_BPGH), .BP_NT(TB_BPNT)
	) dut (
		.clk_cpu(clk_cpu), .clk(clk), .nreset(nreset), .clkena_in(bus_ce), .berr(1'b0),
		.data_in(bus_din), .addr_out(addr_out), .data_write(data_write), .nwr(nwr), .nuds(nuds), .nlds(nlds),
		.busstate(busstate), .longword(longword), .ipl(ipl_eff),
		.snoop_stb(1'b0), .snoop_addr(32'd0),
		.dc_req(1'b0), .dc_we(1'b0), .dc_addr(32'd0), .dc_ack(),
		.vinv_req(1'b0), .vinv_ack(),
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

	// ---------------------------------------------------------------------------------
	// the SDRAM: the REAL controller (sdram_ctrl.v, lat3's scheduler) on the chip model
	// (sdram_chip.sv, with its timing checks) - until 2026-12-24 a behavioural model of the
	// 16-state slots. The bench's longword array `mem` is the image loaded at the start and
	// copied into the chip (sd_load), and copied back for the verification (sd_sync); the
	// 16-bit Macintosh bus path reads and writes the chip directly. fp longword i lives in the
	// chip's words widx(i, 0) (the high word) and widx(i, 1).
	// ---------------------------------------------------------------------------------
	wire [12:0] sd_addr; wire [1:0] sd_ba; wire sd_cs, sd_we, sd_ras, sd_cas, sd_clk, sd_cke; wire [1:0] sd_dqm; wire [15:0] sd_data;
	wire [15:0] cpuRD_u, chipRD_u, flpRD_u; wire [47:0] chip48_u; wire ramready_u, flpAck_u, dmAck_u; wire [127:0] dmRD_u;
	sdram_ctrl sdc (
		.sysclk(sysclk), .c_7m(1'b0), .reset_n(nreset), .cache_rst(1'b1), .cache_inhibit(1'b1), .cpu_cache_ctrl(4'd0),
		.sd_addr(sd_addr), .sd_ba(sd_ba), .sd_cs(sd_cs), .sd_we(sd_we), .sd_ras(sd_ras), .sd_cas(sd_cas), .sd_dqm(sd_dqm),
		.sd_data(sd_data), .sd_clk(sd_clk), .sd_cke(sd_cke),
		.chipAddr(25'd0), .chipL(1'b1), .chipU(1'b1), .chipRW(1'b1), .chipDMA(1'b1), .chipWR(16'd0), .chipRD(chipRD_u), .chip48(chip48_u),
		.cpuAddr(25'd0), .cpuCS(1'b0), .cpustate(2'd0), .cpuL(1'b1), .cpuU(1'b1), .cpuWR(16'd0), .cpuRD(cpuRD_u), .ramready(ramready_u),
		.flpReq(1'b0), .flpAddr(22'd0), .flpWE(1'b0), .flpL(1'b0), .flpU(1'b0), .flpWR(16'd0), .flpRD(flpRD_u), .flpAck(flpAck_u),
		.fpReq(fp_req), .fpWE(fp_we), .fpLine(fp_line), .fpAddr(fp_addr), .fpBE(fp_be), .fpWR(fp_wdata), .fpWL(fp_wline), .fpRD(fp_rdata), .fpAck(fp_ack),
		.dmReq(1'b0), .dmWE(1'b0), .dmLine(1'b0), .dmAddr(24'd0), .dmBE(4'd0), .dmWR(32'd0), .dmAck(dmAck_u), .dmRD(dmRD_u)
	);
	sdram_chip #(.ROWB(12)) chip (.clk(sd_clk), .cke(sd_cke), .cs_n(sd_cs), .ras_n(sd_ras), .cas_n(sd_cas), .we_n(sd_we),
	                              .ba(sd_ba), .addr(sd_addr), .dqm(sd_dqm), .dq(sd_data));
	function [23:0] widx(input [19:0] i, input h);   // fp longword i (the bench's 4 MB) -> the chip's word
		widx = {2'b00, i[19:8], 1'b0, i[7:0], h};     // bank 0, row = i[19:8], column = {i[23]=0, i[7:0], h}
	endfunction
	function [31:0] rdl(input [19:0] i); rdl = {chip.mem[widx(i, 1'b0)], chip.mem[widx(i, 1'b1)]}; endfunction
	task sd_load; integer li; begin
		for (li = 0; li < (1 << 20); li = li + 1) begin chip.mem[widx(li, 1'b0)] = mem[li][31:16]; chip.mem[widx(li, 1'b1)] = mem[li][15:0]; end
	end endtask
	task sd_sync; integer li; begin
		for (li = 0; li < (1 << 20); li = li + 1) mem[li] = rdl(li);
	end endtask
	// the counters the PERF line reports: fast-port transactions by kind
	integer    sd_reads = 0, sd_lines = 0, sd_writes = 0, sd_wait = 0;
	reg        fp_req_c = 0;
	always @(posedge sysclk) begin
		fp_req_c <= fp_req;
		if (fp_req != fp_req_c) begin
			if (fp_we) sd_writes <= sd_writes + 1;
			else if (fp_line) sd_lines <= sd_lines + 1;
			else sd_reads <= sd_reads + 1;
		end
	end
	always @(posedge sd_clk) if (chip.errors != 0 && chip.errors < 2) $display("FAIL: the SDRAM chip model counts a timing violation (see SDRAM: lines)");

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
	// the measured window: the program's word writes to $50F3DFF0 on the 16-bit bus
	// ---------------------------------------------------------------------------------
	// (bp, 2026-12-12: speculative reads) a READ-SENSITIVE register on the 16-bit bus: a word
	// read of $50F3DFF4 (or $50F3DFF6: the second half of a longword) returns a counter and advances
	// it (a FIFO's shape); $50F3DFF8 reads the counter without touching it. move16_asm/bpio.s puts the read behind predicted branches and
	// checks the counts; a check that fails writes $BADn to $50F3DFF2.
	always @(posedge clk) begin
		if (bus_ce && busstate == 2'b10 && ((addr_out & 32'hFFFBFFFF) == 32'h50F3DFF4 || (addr_out & 32'hFFFBFFFF) == 32'h50F3DFF6)) rdcnt <= rdcnt + 16'd1;   // (+ the $50F7Dxxx mirror: a second I/O page)   // (both halves of a longword read count: a pDMA port's shape)
		if (bus_ce && busstate == 2'b10 && (addr_out == 32'h50F3DFFC || addr_out == 32'h50F3DFFE)) drv_ptr <= drv_ptr + 13'd1;
		if (bus_ce && busstate == 2'b11 && addr_out == 32'h50F3DFFA) begin st_val <= data_write; st_cnt <= stflip; end
		else if (st_cnt > 0) st_cnt <= st_cnt - 1;
		else if (st_cnt == 0) begin st_val <= st_val ^ 16'h0001; st_cnt <= -1; end
		if (bus_ce && busstate == 2'b11 && addr_out == 32'h50F3DFF6) $display("  (program note: word %04X written to $50F3DFF6 - e.g. an exception frame's format/vector word)", data_write);
		if (bus_ce && busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write[15:4] == 12'hBAD) begin
			$display("FAIL: speculative read check %0d failed, the counter reads %0d", data_write[3:0], rdcnt);
			$finish;
		end
	end
	// (bp, 2026-12-13) +prog=N: a progress line every N clocks (the long ROM-level runs)
	integer prog = 0, prog_n = 0;
	initial if (!$value$plusargs("prog=%d", prog)) prog = 0;
	always @(posedge clk) if (prog > 0) begin
		prog_n = prog_n + 1;
		if (prog_n == prog) begin prog_n = 0; $display("  progress %0t: pc %h, esp commands %0d (last $%02X), rdcnt %0d", $time, dbg_pc, esp_cmds, esp_cdb0, rdcnt); end
	end
	// (bp, 2026-12-15) +iotrace=N: the first N I/O-page accesses after the target decoded a command
	// (2026-12-17) +iofrom=<cmds>: start once the target has decoded that many commands (the driver's init's first
	// READ(10) is the 8th command of bpdrv's sequence); +ioclk prints the bus clock instead of the time
	integer iotrace = 0, iotr_n = 0, iofrom = 1; longint io_clk = 0;
	initial begin if (!$value$plusargs("iotrace=%d", iotrace)) iotrace = 0; if (!$value$plusargs("iofrom=%d", iofrom)) iofrom = 1; end
	always @(posedge clk) io_clk <= io_clk + 1;
	always @(posedge clk) if (iotrace > 0 && io_acc && bus_ce && esp_cmds >= iofrom && iotr_n < iotrace) begin
		iotr_n = iotr_n + 1;
		if ($test$plusargs("ioclk"))
			$display("  IO %0d: pc %h %s %h%s %h", io_clk, dbg_pc, (busstate == 2'b10) ? "rd" : "wr", addr_out, (nuds && !nlds) ? ".lo" : (!nuds && nlds) ? ".hi" : "   ", (busstate == 2'b10) ? bus_din : data_write);
		else
			$display("  IO %0t: pc %h %s %h%s %h", $time, dbg_pc, (busstate == 2'b10) ? "rd" : "wr", addr_out, (nuds && !nlds) ? ".lo" : (!nuds && nlds) ? ".hi" : "   ", (busstate == 2'b10) ? bus_din : data_write);
	end
	// (bp, 2026-12-15) +pctrace=N: the first N PC changes after the target decoded a command (arm: +pcfrom=<cmds>)
	integer pctrace = 0, pctr_n = 0, pcfrom = 1; reg [31:0] pc_q = 0;
	initial begin if (!$value$plusargs("pctrace=%d", pctrace)) pctrace = 0; if (!$value$plusargs("pcfrom=%d", pcfrom)) pcfrom = 1; end
	always @(posedge clk_cpu) if (pctrace > 0 && esp_cmds >= pcfrom && dbg_pc != pc_q) begin
		// RAM code and the ROM instructions right before and after it (+pcall: every change)
		if (pctr_n < pctrace && ($test$plusargs("pcall") || dbg_pc < 32'h00400000 || pc_q < 32'h00400000)
		    && (!$test$plusargs("pcjump") || dbg_pc > pc_q + 32'd10 || dbg_pc < pc_q)) begin   // +pcjump: only the jumps
			pctr_n = pctr_n + 1; $display("  PC %0t: %h (from %h)", $time, dbg_pc, pc_q);
		end
		pc_q = dbg_pc;
	end
	// (bp, 2026-12-15) +exctrace: every entry into the ROM's exception stub table $408026F0.. (vector 2 + (pc - F0) / 2)
	reg [31:0] xpc_q = 0; integer exctr_n = 0;
	always @(posedge clk_cpu) if ($test$plusargs("exctrace") && dbg_pc != xpc_q) begin
		if (dbg_pc >= 32'h408026F0 && dbg_pc < 32'h4080270C && exctr_n < 40) begin
			exctr_n = exctr_n + 1;
			$display("  EXC %0t: vector %0d, handler %h, from pc %h (esp commands %0d)", $time, 2 + (dbg_pc - 32'h408026F0) / 2, dbg_pc, xpc_q, esp_cmds);
		end
		xpc_q = dbg_pc;
	end
	// (bp, 2026-12-15) +flttrace: every data-side MMU fault with the request and the reason (dut.core.core.mmu)
	integer fltr_n = 0;
	always @(posedge clk_cpu) if ($test$plusargs("flttrace") && dut.core.g_mmu.mmu.c_flt && fltr_n < 40) begin
		fltr_n = fltr_n + 1;
		$display("  FLT %0t: pc %h, request %h (write %b size %0d fc %0d instr %b), ttr_fault %b atc_fault %b wst %0d, phys %h",
		         $time, dbg_pc, dut.core.g_mmu.mmu.c_addr, dut.core.g_mmu.mmu.c_write, dut.core.g_mmu.mmu.c_size, dut.core.g_mmu.mmu.c_fc, dut.core.g_mmu.mmu.c_instr,
		         dut.core.g_mmu.mmu.ttr_fault, dut.core.g_mmu.mmu.atc_fault, dut.core.g_mmu.mmu.wst, dut.core.g_mmu.mmu.phys_addr);
	end
	// (bp, 2026-12-15) +irq=N: a level-1 interrupt every N bus clocks (the board's VBL under the ROM's SCSI loops), held
	// until the program's handler writes $50F3DFEE; the handler is the program's (vector 25). Counted in n_irq.
	initial if (!$value$plusargs("irq=%d", irq_every)) irq_every = 0;
	always @(posedge clk) begin
		if (busstate == 2'b11 && addr_out == 32'h50F3DFEE) irq_ack <= 1;
		if (irq_every > 0) begin
			if (ipl == 3'b111) begin
				irq_n = irq_n + 1;
				if (irq_n >= irq_every && nreset) begin irq_n = 0; ipl <= 3'b110; irq_ack <= 0; irq_wait = 0; n_irq = n_irq + 1; end
			end else begin
				irq_wait = irq_wait + 1;
				if (irq_ack) ipl <= 3'b111;
				else if (irq_wait > 400000) begin $display("FAIL: interrupt %0d not taken within 400000 bus clocks, pc %h", n_irq, dbg_pc); $finish; end
			end
		end
	end
	integer pass = 0;
	reg [1023:0] hexfile;
	reg     win = 0;
	integer vfail, vi; reg [31:0] vexp, vgot;
	integer t_open, c_bus, c_cpu;
	integer fills, fill_clk, fill_t, l2h0, sdl0, sdr0, sdw0, vh0, vm0, vs0, vl0, fpr, fpr_clk, fpr_t, busy_clk, fpvr, fpvr_clk, fpvr_t;
	reg     f_req_q = 0, f_ack_q = 0, fp_req_q = 0, fpv_req_q = 0, b_fp_q = 0, pf_q = 0; integer pfs = 0;
	always @(posedge clk) begin
		if (busstate == 2'b11 && addr_out == 32'h50F3DFF0) begin
			if (data_write[15:0] != 0 && !win) begin
				win <= 1; t_open = $time; c_bus = 0; c_cpu = 0; fills = 0; fill_clk = 0; busy_clk = 0; pfs = 0;
				if (TRACE != 0) $display("  window %0d opens at %0t, pc %h", pass, $time, dbg_pc);   // (2026-12-16)
				l2h0 = l2_hits; sdl0 = sd_lines; sdr0 = sd_reads; sdw0 = sd_writes;
				vh0 = v_hits; vm0 = v_miss; vs0 = v_strobes; vl0 = v_lines; fpr = 0; fpr_clk = 0; fpvr = 0; fpvr_clk = 0;
			end
			else if (data_write[15:0] == 0 && win) begin
				win <= 0; pass = pass + 1;
				$display("PERF pass %0d: %0d iterations x 8 MOVE16 in %0d bus clocks (%0d CPU clocks, %0d ns): %0d.%02d bus / %0d.%02d CPU clocks a MOVE16, %0d MB/s",
				         pass, N, c_bus, c_cpu, ($time - t_open) / 1000,
				         c_bus / (N * 8), (c_bus * 100 / (N * 8)) % 100, c_cpu / (N * 8), (c_cpu * 100 / (N * 8)) % 100,
				         (N * 128 * 1000) / (($time - t_open) / 1000) );
				$display("     fills %0d (L1 line reads at the core), avg %0d.%0d CPU clocks request to answer; L2 hits %0d, prefetches %0d; CPU side waiting for an answer %0d%% of the clocks",
				         fills, fills ? fill_clk / fills : 0, fills ? (fill_clk * 10 / fills) % 10 : 0, l2_hits - l2h0, pfs, c_cpu ? busy_clk * 100 / c_cpu : 0);
				$display("     SDRAM: %0d line reads, %0d single reads, %0d writes; fp toggle->ack avg %0d.%0d bus clocks (%0d transactions)",
				         sd_lines - sdl0, sd_reads - sdr0, sd_writes - sdw0, fpr ? fpr_clk / fpr : 0, fpr ? (fpr_clk * 10 / fpr) % 10 : 0, fpr);
				$display("     VRAM: %0d strobed writes, %0d reads (%0d hits, %0d misses, %0d lines), fpv toggle->ack avg %0d.%0d bus clocks",
				         v_strobes - vs0, (v_hits - vh0) + (v_miss - vm0), v_hits - vh0, v_miss - vm0, v_lines - vl0, fpvr ? fpvr_clk / fpvr : 0, fpvr ? (fpvr_clk * 10 / fpvr) % 10 : 0);
			end
		end
		if (busstate == 2'b11 && addr_out == 32'h50F3DFF2 && data_write[15:0] == 16'h600D) begin
			if (rdcnt != 0) $display("SPECREAD: every check passed, the read-sensitive counter reads %0d", rdcnt);
			if (esp_on) begin
				$display("PASS: ESP - the program verified every block, the target decoded %0d commands, the last opcode $%02X, %0d interrupts", esp_cmds, esp_cdb0, n_irq);
				if ($test$plusargs("dumpcode")) begin   // the SCSI Manager's compiled TIB code (RAM $6B00..$6F00 on this dump)
					$display("DUMPCODE");
					for (vi = 32'h6B00 / 4; vi < 32'h6F00 / 4; vi = vi + 1) $display("%08x", rdl(32'h40000 + vi));
					$display("ENDDUMP");
				end
				$finish;
			end
			// (move16line) the destination holds the source, longword for longword
			vfail = 0;
			for (vi = 0; vi < N * 32; vi = vi + 1) begin
				vexp = (SRC[31:24] == 8'hF9) ? (SRC[21:2] + vi) : (32'hA5000000 + vi);
				vgot = (DST[31:24] == 8'hF9) ? vram[DST[21:2] + vi] : rdl(32'h40000 + DST[21:2] + vi);
				if (vgot !== vexp) begin
					if (vfail < 4) $display("FAIL: destination longword %0d (%h) = %h, expected %h", vi, DST + 4 * vi, vgot, vexp);
					vfail = vfail + 1;
				end
			end
			if (vfail != 0) $display("FAIL: %0d of %0d destination longwords wrong", vfail, N * 32);
			else $display("PASS: %0d passes, the destination verified (%0d longwords)", pass, N * 32);
			$finish;
		end
		if (win) begin
			c_bus = c_bus + 1;
			fp_req_q <= fp_req;
			if (fp_req != fp_req_q) begin fpr_t = c_bus; end
			if (fp_req == fp_req_q && fp_ack != fp_req_q && b_fp_q) begin end
			fpv_req_q <= fpv_req;
			if (fpv_req != fpv_req_q) fpvr_t = c_bus;
		end
	end
	// toggle-to-ack latencies at the bus side
	reg fp_ack_q = 0, fpv_ack_q = 0;
	always @(posedge clk) begin
		fp_ack_q <= fp_ack; fpv_ack_q <= fpv_ack;
		if (win && fp_ack != fp_ack_q) begin fpr = fpr + 1; fpr_clk = fpr_clk + (c_bus - fpr_t); end
		if (win && fpv_ack != fpv_ack_q) begin fpvr = fpvr + 1; fpvr_clk = fpvr_clk + (c_bus - fpvr_t); end
	end
	// the core's fill requests (CPU clock)
	always @(posedge clk_cpu) begin
		f_req_q <= dut.f_req; f_ack_q <= dut.f_ack; pf_q <= dut.pf_pend;
		if (win) begin
			c_cpu = c_cpu + 1;
			if (dut.pf_pend && !pf_q) pfs = pfs + 1;
			if (dut.c_busy) busy_clk = busy_clk + 1;
			if (dut.f_req && !f_req_q) begin fills = fills + 1; fill_t = c_cpu; end
			if (dut.f_ack && !f_ack_q) fill_clk = fill_clk + (c_cpu - fill_t);
		end
	end
	// a trace of the fast-port events
	always @(posedge clk) if (TRACE && win && pass == 1 && c_bus < 400) begin
		if (fp_req != fp_req_q) $display("  %5d bus: fp %s %s addr %h", c_bus, fp_we ? "WR" : "RD", fp_line ? "line" : "long", {fp_addr, 2'b00});
		if (fp_ack != fp_ack_q) $display("  %5d bus: fp ack", c_bus);
		if (fpv_wr) $display("  %5d bus: vram strobe addr %h", c_bus, {fp_addr[21:2], 2'b00});
		if (fpv_req != fpv_req_q) $display("  %5d bus: fpv %s %s addr %h", c_bus, fp_we ? "WR" : "RD", fp_line ? "line" : "long", {fp_addr[21:2], 2'b00});
		if (fpv_ack != fpv_ack_q) $display("  %5d bus: fpv ack", c_bus);
	end

	// TRACE = 2: the core clock by clock through pass 2's first MOVE16s - the MOVEM
	// sequencer (mask, the longwords read / still to store), the read port, the fast
	// read path, WB's store commits, the data cache's state and the fill channel
`define EAF dut.core.core.u_eaf
`define CORE dut.core.core
`define DC dut.core.g_cache.cache
	always @(posedge clk_cpu) if (TRACE == 2 && win && pass == 1 && c_cpu < 200) begin
		$display("  %4d cpu pc %h ph %0d mask %h have %b smask %b %s%s%s%s%s%s stall %b | rd_req %b ack %b fast %b | st %s %h | dc cst %0d req %b ack %b fill %b/%b dfp %b/%b | m_req %b ack %b",
		         c_cpu, dbg_pc, `EAF.ph, `EAF.mm_mask, `EAF.m16_have, `EAF.m16_smask,
		         `EAF.mms.issue ? "I" : "-", `EAF.mms.disp ? "D" : "-", `EAF.cap ? "C" : "-", `EAF.m16_sd ? "S" : "-", `EAF.m16_sf ? "F" : "-", `EAF.rd_pend ? "P" : "-",
		         `EAF.stall_in, `CORE.d_rd_req, `CORE.d_rd_ack, `CORE.g_bus.d_rd_fast,
		         (`CORE.retire && `CORE.exe_o.st_v) ? "WR" : "--", `CORE.exe_o.st_addr,
		         `DC.cst, `DC.c_req, `DC.c_ack, `DC.fill_req, `DC.fill_ack, `DC.dfp_en, `DC.dfp_thit, `DC.m_req, `DC.m_ack);
	end

	// TRACE = 3: the island's fill / prefetch bookkeeping through pass 1's first lines
	reg [63:0] t3_q = 0; wire [63:0] t3_now = {dut.f_req, dut.f_ack, dut.l2_look, dut.l2_miss, dut.l2_pend, dut.l2_alloc, dut.pf_req, dut.pf_pend, dut.pf_alloc, dut.pf_poison, dut.c_busy, dut.c_full, dut.m_req, dut.m_ack, dut.f_addr, dut.c_wp};
	integer t3_n = 0;
	always @(posedge clk_cpu) if (TRACE == 3 && win && pass == 0 && t3_now != t3_q && t3_n < 4000) begin t3_q <= t3_now; t3_n = t3_n + 1;
		$display("  %4d cpu pc %h | f_req %b addr %h ack %b | l2 look %b miss %b pend %b alloc %b go %b | pf req %b pend %b alloc %b poison %b addr %h last %h/%b | c_busy %b fill %b full %b wp %0d | m_req %b ack %b",
		         c_cpu, dbg_pc, dut.f_req, {dut.f_addr, 4'd0}, dut.f_ack, dut.l2_look, dut.l2_miss, dut.l2_pend, dut.l2_alloc, dut.l2_go,
		         dut.pf_req, dut.pf_pend, dut.pf_alloc, dut.pf_poison, {dut.pf_paddr, 4'd0}, {dut.pf_last, 4'd0}, dut.pf_last_v,
		         dut.c_busy, dut.c_fill, dut.c_full, dut.c_wp, dut.m_req, dut.m_ack); end
	always @(posedge clk) if (TRACE == 3 && win && pass == 0 && c_bus < 300)
		$display("  %4d bus | rp %0d empty %b b_fp %b b_pf %b b_fill %b fp_req %b ack %b fp_line %b addr %h | pf_tr %b ack_tr %b",
		         c_bus, dut.b_rp, dut.b_empty, dut.b_fp, dut.b_pf, dut.b_fill, fp_req, fp_ack, fp_line, {fp_addr, 2'b00}, dut.b_pf_tr, dut.b_ack_tr);

	// TRACE = 4 (M8, 2026-12-04): the front end clock by clock through pass TRACE_PASS's first
	// clocks - IF's fetch port and queue, the instruction read path's verdicts, ID's consumption,
	// the stages' stalls and WB's retire (pipe.s: where a loop turn's clocks go)
	parameter TRACE_PASS = 4;
`define IF dut.core.core.u_if
	always @(posedge clk_cpu) if (TRACE == 4 && win && pass == TRACE_PASS && c_cpu < 120) begin
		$display("  %4d pc %h | IF req %b gnt %b ack %b data %h fpc %h | q %0d @%h w0 %h w1 %h cons %0d | redir %b->%h | ifp try %b hit %b | id_v %b @%h | stall ea %b eaf %b ex %b | ret %b",
		         c_cpu, dbg_pc, `IF.f_req, `IF.f_gnt, `IF.f_ack, `IF.f_data, `IF.fpc, `IF.qcnt, `IF.qpc, `IF.q_w0, `IF.q_w1, `IF.consume,
		         `IF.redirect_valid, `IF.redirect_pc, dut.core.ifp_try, dut.core.ifp_hit,
		         `CORE.id_valid, `CORE.id_o.pc, `CORE.ea_stall, `CORE.eaf_stall, `CORE.ex_stall, `CORE.retire);
	end

	// TRACE = 5 (M8 round 2): the data side clock by clock - WB's store commits, the bus unit's
	// FIFO and port, the read slot, the fast/forwarded answers and why they are refused
`define BCU dut.core.core.g_bus.u_bcu
`define GB dut.core.core.g_bus
	parameter TRACE_FROM = 0;   // (2026-12-05) the first CPU clock of the window the TRACE=5 print starts at ...
	parameter TRACE_LEN = 120;  // ... and how many clocks it prints
	always @(posedge clk_cpu) if (TRACE == 5 && win && pass == TRACE_PASS && c_cpu >= TRACE_FROM && c_cpu < TRACE_FROM + TRACE_LEN) begin
		$display("  %4d pc %h id@%h | st %s %h sb_cnt %0d | mem req %b wr %b ack %b addr %h | rd req %b @%h ack %b fast %b fwd %b | fw_ok %b dfp hit %b ram %b ovl %b | exst_iss %b wbst_iss %b exst_ans %b older %b | dq_v %b go_rd %b | dc req %b ack %b cst %0d | stall ea %b eaf %b ex %b",
		         c_cpu, dbg_pc, `CORE.id_o.pc, (`CORE.retire && `CORE.exe_o.st_v) ? "WR" : "--", `CORE.exe_o.st_addr, `BCU.sb_cnt,
		         `CORE.mem_req, `CORE.mem_write, `CORE.mem_ack, `CORE.mem_addr,
		         `CORE.d_rd_req, `CORE.d_rd_addr, `CORE.d_rd_ack, `GB.d_rd_fast, `GB.d_rd_fwd,
		         `GB.fw_ok, dut.core.dfp_hit, dut.core.dfp_ram, `GB.sb_ovl,
		         `GB.ex_st_iss, `GB.wb_st_iss, `GB.ex_st_ans, `CORE.older_store, `BCU.dq_v, `BCU.go_rd,
		         `DC.c_req, `DC.c_ack, `DC.cst, `CORE.ea_stall, `CORE.eaf_stall, `CORE.ex_stall);
		// (M8 round 4) the data cache's verdicts on the request: update path, merge, drain, enables, the master side
		$display("         dc: upd_ok %b fits %b de %b nocache %b cb %b | look_hit %b merge %b dr_active %b posted %b | m_req %b m_ack %b | ce %b",
		         `DC.st_upd_ok, `DC.fits, `DC.de, `DC.c_nocache, `DC.c_cb, `DC.look_hit, `DC.st_merge, `DC.dr_active, `DC.st_posted, `DC.m_req, `DC.m_ack, `DC.ce);
		$display("         vb: set3d %b db %b | set3e %b db %b | set3f %b db %b | tag_we %b widx %h | inv_wren %b idx %h snoop %b | r_row %h r_tag %h a_row %h a_tag %h vq %b h %b%b%b%b",
		         `DC.vb[7'h3D], `DC.db[6'h3D], `DC.vb[7'h3E], `DC.db[6'h3E], `DC.vb[7'h3F], `DC.db[6'h3F], `DC.tag_we, `DC.tag_widx, `DC.inv_wren, `DC.inv_idx, `DC.snoop_wr,
		         `DC.r_row, `DC.r_tag, `DC.a_row, `DC.a_tag, `DC.vq, `DC.h3, `DC.h2, `DC.h1, `DC.h0);
		$display("         fwd2: look %b exe_v %b st_v %b stf.lk %b fw2_ok %b d_rd_fwd2 %b ex_st_ans %b dfp_ram %b dfp_ln %b | wb st %h sz %0d fc %0d | dq %h sz %0d fc %0d lk %b ln %b",
		         `GB.g_dfp.dfp_look, `CORE.exe_valid, `CORE.exe_o.st_v, `CORE.exe_o.stf.lk, `GB.fw2_ok, `GB.d_rd_fwd2, `GB.ex_st_ans, dut.core.dfp_ram, `GB.g_dfp.dfp_ln,
		         `CORE.exe_o.st_addr, `CORE.exe_o.st_size, `CORE.exe_o.st_fc, `BCU.dq_a, `BCU.dq_s, `BCU.dq_f, `BCU.dq_l, `BCU.dq_ln);
		// (M8 round 5 item B, rdq2) EA-fetch's read queue: the two entries, the issue rules, the next read
		$display("         rq: ph %0d eacv %b q0 %b%b t%0d q1 %b%b t%0d | room %b wait %b two %b iblk %b | nx %b t%0d | iss %b%b%b%b done %b%b%b%b | st.issue %b early %b | cap %b ldx_go %b ldx_pend %b | bcu dq %b%b nlk %b%b flk %b%b relk %b",
		         `EAF.ph, `EAF.eac_v_use, `EAF.rd_pend, `EAF.rd_drop, `EAF.rd_tag, `EAF.rq1_v, `EAF.rq1_drop, `EAF.rq1_tag,
		         `EAF.rq_room, `EAF.rq_wait, `EAF.rq_two_ok, `EAF.rq_iblk, `EAF.nx.v, `EAF.nx.t,
		         `EAF.iss_smi, `EAF.iss_dmi, `EAF.iss_sld, `EAF.iss_dld, `EAF.done_smi, `EAF.done_dmi, `EAF.done_sld, `EAF.done_dld,
		         `EAF.st.issue, `EAF.use_early, `EAF.cap, `EAF.ldx_go, `EAF.ldx_pend,
		         `BCU.dq_v, `BCU.dq2_v, `BCU.dq_nlk, `BCU.dq2_nlk, `BCU.dq_flk, `BCU.dq2_flk, `BCU.relk);
		$display("         rq2: i.pc %h cls %0d need s%b d%b smi %b dmi %b | nx %b t%0d a %h | early_v %b early.v %b t%0d a %h | rd_t %0d rd_addr %h | eac pc %h | ops_done %b",
		         `EAF.i.pc, `EAF.i.cls, `EAF.needs_ld_src, `EAF.needs_ld_dst, `EAF.need_smi, `EAF.need_dmi,
		         `EAF.nx.v, `EAF.nx.t, `EAF.nx.a, `EAF.early_v, `EAF.early.v, `EAF.early.t, `EAF.early.a, `EAF.rd_t, `EAF.rd_addr,
		         `CORE.eac_o.i.pc, `EAF.ops_done);
	end

	// TRACE = 6 (walk-l2): one line per walker read answered (the L2 or the queue), with the PC
	integer t6_n = 0;
	reg t6_look = 0; always @(posedge clk_cpu) t6_look <= dut.wl_look;
	always @(posedge clk_cpu) if (TRACE == 6 && (dut.wk_ack || dut.wk_berr) && t6_n < 4000) begin t6_n = t6_n + 1;
		$display("  %0t walk %s addr %h data %h %s pc %h", $time/1000, dut.wk_we ? "WR" : "rd", dut.wk_addr, dut.wk_data,
		         dut.wk_berr ? "BERR" : (t6_look && dut.l2_hit && !dut.c_busy) ? "L2" : "mem", dbg_pc);
	end
	always @(posedge clk_cpu) if (TRACE == 6 && t6_n < 4000) begin
		if (dut.l2_alloc) $display("  %0t ALLOC %h", $time/1000, {dut.l2_aaddr, 4'd0});
		if (dut.wl_look && dut.l2_done) $display("  %0t WLOOK %h hit %b pend %b poison %b", $time/1000, dut.wk_addr, dut.l2_hit, dut.l2_pend, dut.l2_poison);
		if (dut.n_go && dut.n_walk && !dut.wk_we) $display("  %0t WPUSH %h wln %b l2_pend_now %b", $time/1000, dut.wk_addr, dut.n_wln, dut.l2_pend);
	end
	// TRACE = 7 (walk-l2): the walker's request path clock by clock through two walks
	integer t7_n = 0;
	always @(posedge clk_cpu) if (TRACE == 7 && $time > 1663300000 && (dut.core.g_mmu.mmu.w_active || dut.wk_req || dut.wk_ack) && t7_n < 160) begin t7_n = t7_n + 1;
		$display("  %0t wst %0d active %b issued %b pend %b wait %b (cache wk_wait %b dma_hold %b gap %b) | wk_req %b addr %h | wl go %b look %b miss %b | l2 done %b hit %b srdy %b swe %b alloc %b | busy %b f_ack %b m_ack %b | wk_ack %b",
		         $time/1000, dut.core.g_mmu.mmu.wst, dut.core.g_mmu.mmu.w_active, dut.core.g_mmu.mmu.w_issued, dut.core.g_mmu.mmu.walk_pend, dut.core.g_mmu.mmu.walk_wait,
		         dut.core.wk_wait, dut.core.dma_hold, dut.core.dma_gap, dut.wk_req, dut.wk_addr, dut.wl_go, dut.wl_look, dut.wl_miss,
		         dut.l2_done, dut.l2_hit, dut.l2_srdy, dut.l2_swe, dut.l2_alloc, dut.c_busy, dut.f_ack, dut.m_ack, dut.wk_ack);
	end
	reg t8_go = 0; always @(posedge clk_cpu) if (dut.core.g_mmu.mmu.tc_e) t8_go <= 1;
	// TRACE = 8 (atc-rows, 2026-12-05): the MMU around a TC enable - the PFLUSH/sweep handshake
	// (every clock a flush is pending), then from the first clock with TC.E set: the PC with the
	// MMU's state, the request port's hold, the cache's state and the island's bus flags clock by
	// clock, and the walk condition's terms while a request waits. It found the first translated
	// fetch hanging on an X from the fast-path copies (iatc/datc, plain reg arrays: unwritten = X).
	integer t8_n = 0;
	always @(posedge clk_cpu) if (TRACE == 8 && (dut.core.g_mmu.mmu.pf_req || dut.core.g_mmu.mmu.sweep_on || dut.core.g_mmu.mmu.pf_done) && t8_n < 400) begin t8_n = t8_n + 1;
		$display("  %0t pf_req %b mode %b done %b | wst %0d sweep_on %b cnt %0d sw_we %b pb_we %b row %h | ce %b | pc %h",
		         $time/1000, dut.core.g_mmu.mmu.pf_req, dut.core.g_mmu.mmu.pf_mode, dut.core.g_mmu.mmu.pf_done, dut.core.g_mmu.mmu.wst,
		         dut.core.g_mmu.mmu.sweep_on, dut.core.g_mmu.mmu.sweep_cnt, dut.core.g_mmu.mmu.sw_we, dut.core.g_mmu.mmu.pb_we, dut.core.g_mmu.mmu.pb_row, dut.core.g_mmu.mmu.ce, dbg_pc);
	end
	reg [31:0] t8_pc = 0; integer t8_m = 0;
	always @(posedge clk_cpu) if (TRACE == 8 && t8_go && dbg_pc != t8_pc && t8_m < 300) begin t8_m = t8_m + 1; t8_pc <= dbg_pc;
		$display("  %0t PC %h | wst %0d c_req %b tc_e %b | ifp_en %b ifp_ok %b | dfp_en %b dfp_ok %b", $time/1000, dbg_pc, dut.core.g_mmu.mmu.wst, dut.core.g_mmu.mmu.c_req, dut.core.g_mmu.mmu.tc_e,
		         dut.core.g_mmu.mmu.ifp_en, dut.core.g_mmu.mmu.ifp_ok, dut.core.g_mmu.mmu.dfp_en, dut.core.g_mmu.mmu.dfp_ok);
	end
	integer t8_k = 0;
	always @(posedge clk_cpu) if (TRACE == 8 && t8_go && dut.core.g_mmu.mmu.c_req && t8_k < 12) begin t8_k = t8_k + 1;
		$display("  %0t REQ addr %h need_walk %b lk_fresh %b l_ld %b atc_hit %b ttr_hit %b walk_hold %b pass_hold %b c_flt %b hit0 %b a_w0 %h row_q[45:0] %h l_row %h a_row %h",
		         $time/1000, dut.core.g_mmu.mmu.c_addr, dut.core.g_mmu.mmu.need_walk, dut.core.g_mmu.mmu.lk_fresh, dut.core.g_mmu.mmu.l_ld, dut.core.g_mmu.mmu.atc_hit,
		         dut.core.g_mmu.mmu.ttr_hit, dut.core.g_mmu.mmu.walk_hold, dut.core.g_mmu.mmu.pass_hold, dut.core.g_mmu.mmu.c_flt, dut.core.g_mmu.mmu.hit0,
		         dut.core.g_mmu.mmu.a_w0, dut.core.g_mmu.mmu.row_q[45:0], dut.core.g_mmu.mmu.l_row, dut.core.g_mmu.mmu.a_row);
	end
	integer t8_j = 0;
	always @(posedge clk_cpu) if (TRACE == 8 && t8_go && t8_j < 140) begin t8_j = t8_j + 1;
		$display("  %0t HOLD c_req %b c_addr %h c_instr %b tc_e %b | pass_ok %b pass_hold %b pass_pa %h | m_req %b m_addr %h m_ack %b | wst %0d sweep_on %b pb_we %b | ifp_en %b ok %b pa %h | pc %h",
		         $time/1000, dut.core.g_mmu.mmu.c_req, dut.core.g_mmu.mmu.c_addr, dut.core.g_mmu.mmu.c_instr, dut.core.g_mmu.mmu.tc_e, dut.core.g_mmu.mmu.pass_ok, dut.core.g_mmu.mmu.pass_hold,
		         dut.core.g_mmu.mmu.pass_pa, dut.core.g_mmu.mmu.m_req, dut.core.g_mmu.mmu.m_addr, dut.core.g_mmu.mmu.m_ack, dut.core.g_mmu.mmu.wst, dut.core.g_mmu.mmu.sweep_on, dut.core.g_mmu.mmu.pb_we,
		         dut.core.g_mmu.mmu.ifp_en, dut.core.g_mmu.mmu.ifp_ok, dut.core.g_mmu.mmu.ifp_pa, dbg_pc);
	end
	integer t8_c = 0;
	always @(posedge clk_cpu) if (TRACE == 8 && t8_go && t8_c < 140) begin t8_c = t8_c + 1;
		$display("  %0t CACHE c_req %b c_addr %h instr %b | cst %0d ack_r %b err_hold %b dr_active %b bypass %b cinv %b/%b vinv %b/%b ci_inv_pend %b pass_active %b | m_req %b m_ack %b | isl b_fp %b b_req %b f_ack %b c_busy %b m_ack %b",
		         $time/1000, dut.core.g_cache.cache.c_req, dut.core.g_cache.cache.c_addr, dut.core.g_cache.cache.c_instr, dut.core.g_cache.cache.cst, dut.core.g_cache.cache.ack_r,
		         dut.core.g_cache.cache.err_hold, dut.core.g_cache.cache.dr_active, dut.core.g_cache.cache.bypass, dut.core.g_cache.cache.cinv_req, dut.core.g_cache.cache.cinv_done,
		         dut.core.g_cache.cache.vinv_req, dut.core.g_cache.cache.vinv_done, dut.core.g_cache.cache.ci_inv_pend, dut.core.g_cache.cache.pass_active,
		         dut.core.g_cache.cache.m_req, dut.core.g_cache.cache.m_ack, dut.b_fp, dut.b_req, dut.f_ack, dut.c_busy, dut.m_ack);
	end
	integer t8_b = 0;
	always @(posedge clk) if (TRACE == 8 && t8_go && t8_b < 70) begin t8_b = t8_b + 1;
		$display("  %0t BUS8 empty %b b_fp %b b_req %b b_ans %b b_walk %b b_fill %b b_pf %b | fp_req %b ack %b line %b we %b addr %h | fpv_req %b ack %b | e_fp %b e_mram %b e_fill %b e_addr %h | a_ack %b berr %b | ack_tr %b | c_busy %b f_ack %b m_ack %b wk_req %b wl_look %b l2_look %b",
		         $time/1000, dut.b_empty, dut.b_fp, dut.b_req, dut.b_ans, dut.b_walk, dut.b_fill, dut.b_pf, fp_req, fp_ack, fp_line, fp_we, {fp_addr, 2'b00},
		         fpv_req, fpv_ack, dut.e_fp, dut.e_mram, dut.e_fill, dut.e_addr, dut.a_ack, dut.berr, dut.b_ack_tr, dut.c_busy, dut.f_ack, dut.m_ack, dut.wk_req, dut.wl_look, dut.l2_look);
	end
	integer t6b_n = 0;
	always @(posedge clk) if (TRACE == 6 && $time > 447200000 && (dut.b_fp || dut.b_req || !dut.b_empty || dut.b_walk) && t6b_n < 60) begin t6b_n = t6b_n + 1;
		$display("  %0t BUS empty %b b_fp %b b_req %b b_ans %b b_walk %b b_fill %b b_pf %b | fp_req %b ack %b line %b we %b addr %h | fpv_req %b ack %b | e_fp %b e_mram %b e_fill %b e_addr %h | a_ack %b berr %b | ack_tr %b",
		         $time/1000, dut.b_empty, dut.b_fp, dut.b_req, dut.b_ans, dut.b_walk, dut.b_fill, dut.b_pf, fp_req, fp_ack, fp_line, fp_we, {fp_addr, 2'b00},
		         fpv_req, fpv_ack, dut.e_fp, dut.e_mram, dut.e_fill, dut.e_addr, dut.a_ack, dut.berr, dut.b_ack_tr);
	end

	integer i;
	initial begin
		for (i = 0; i < (1 << 20); i = i + 1) mem[i] = 32'h00000000;
		for (i = 0; i < 65536; i = i + 1) vram[i] = i;
		if (!$value$plusargs("hex=%s", hexfile)) hexfile = "move16_asm/move16.hex";   // (2026-12-04: +hex= another program, e.g. pipe.hex)
		for (i = 0; i < 8192; i = i + 1) drv_mem[i] = 16'h0000;
		if (!$value$plusargs("drv=%s", drvfile)) drvfile = "move16_asm/driver43.hex";
		if (!$value$plusargs("iowait=%d", iowait)) iowait = 0;
		if (!$value$plusargs("stflip=%d", stflip)) stflip = 200;
		$readmemh(drvfile, drv_mem);
		if ($test$plusargs("esp")) begin
			// (bp, 2026-12-13) the real ROM in the first MB (the ROM window $40800000 and, while the overlay is
			// on, address 0), bpF's low memory (vectors, trap table, SCSI globals) as RAM 0..256 KB, the program
			// at Mac $200000 (fp 3 MB), and the reset vector pointing at it
			esp_on = 1;
			$readmemh("move16_asm/quadra800.hex", mem, 0);
			if ($value$plusargs("low=%s", lowfile)) $readmemh(lowfile, mem, 32'h40000);   // (2026-12-16) another RAM image (bpdrv.s: the stuck rst Mac's first MB)
			else $readmemh("move16_asm/bpF_low.hex", mem, 32'h40000);
			$readmemh(hexfile, mem, 32'hC0000);
			mem[0] = 32'h0020F000; mem[1] = 32'h00200000;
		end else
		$readmemh(hexfile, mem);
		mem[32'h200] = SRC; mem[32'h201] = DST; mem[32'h202] = N; mem[32'h203] = PASSES;
		// the source: distinct longwords (RAM: fp byte 1 MB + address)
		if (!esp_on) for (i = 0; i < 16384; i = i + 1) mem[(32'h40000) + (SRC[21:2]) + i] = 32'hA5000000 + i;
		sd_load;                                         // (lat3) the image into the chip model
		#200000 nreset = 1;
		if ($value$plusargs("tmo=%d", tmo_ns)) #(tmo_ns);   // (2026-12-16) +tmo=<ns>: a shorter timeout, so a hung run still flushes its trace
		else #300000000000;   // (2026-12-05: 300 ms - pipe4.s with the bubble-sort windows runs past 60 ms)
		$display("FAIL: timeout, pass %0d, pc %h", pass, dbg_pc);
		$finish;
	end
endmodule
