//--------------------------------------------------------------------------//
// mac_bus.v - MegaMac, October 2026                                        //
//                                                                          //
// The Macintosh bus around the AP68040 island (CORE/rtl_mac/ap040_island.v //
// with MACBUS = 1), in place of Megamiga's cpu_wrapper.v. The island does   //
// every aligned RAM/ROM access itself through its fp_* port into the SDRAM  //
// (CPU address + 1 MB; ROM in the first MB, see mac_sdram.vhd). What comes  //
// out on its 16-bit, TG68K-shaped bus side (clkena completes a sub-cycle,   //
// data_in sampled on that edge) is decoded here:                            //
//                                                                          //
//   $00000000-$03FFFFFF  RAM, misaligned sub-cycles only -> the SDRAM's     //
//                        16-bit CPU port (ram_*; mac_sdram, via mega65.vhd) //
//   $4xxxxxxx            ROM (misaligned reads); writes are dropped         //
//   $F9000000-$F93FFFFF  RTG board memory (4 MB in HyperRAM): ram_* with    //
//                        ram_rtg = 1 (rtg_vram), bytes swapped like the     //
//                        Amiga driver expects (cpu_wrapper.v 337-340)       //
//   $F9800000-$F9800FFF  RTG registers (rtg.v, $B80xxx on the Amiga) and    //
//                        the blitter at +$800 (rtg_blitter.vhd)             //
//   $50000000-$53FFFFFF  the 256 KB I/O slice, repeated: offset $00000-$1FFFF  //
//                        -> mac_io.vhd (VIAs, djMEMC, IOSB, stubs), offset      //
//                        $20000-$3FFFF the IDE board (ide_board.vhd, RIPPLE)     //
//   $5FFFFFFC            the machine ID long $A55A2BAD (Quadra 800)          //
//   everything else      answers $FFFF the next clock (no bus error: the    //
//                        island never raises one for a data access)         //
//                                                                          //
// The RAM answer is registered (ram_rdy_r), exactly as cpu_wrapper does:    //
// the controller's ready comes from the 113.5 MHz domain and was 19 logic   //
// levels deep into the clock enable. A 2^24-clock watchdog completes a      //
// hung access with all ones (an SD card can hold the IDE data register for  //
// 250 ms). Interrupts: ipl_n_i is registered twice (active low, level).     //
// Increment M1: no devices but these; VIA, SCC, ASC, ADB come in M2.        //
//--------------------------------------------------------------------------//

module mac_bus
#(
	parameter CPU040_OPTS = 311,    // Megamiga's C_CPU040_OPTS: the island's speed-ups
	parameter L1_KB       = 4       // MegaMac 2026-12-11 (l1-size): each first-level cache's size in KB (4 / 8 / 16)
)
(
	input             clk,          // 28.375 MHz bus clock
	input             clk_cpu,      // the island's clock (45.4 MHz since 2026-12-25; 42.04 before)
	input             reset_n,      // bus clock, active low (system reset)

	// M4: the djMEMC bank bases (mac_io.vhd) for the RAM map (mac_rammap.v)
	input      [31:0] djmemc_bases,
	// 16-bit RAM / RTG memory port (mega65.vhd routes ram_rtg to rtg_vram)
	output            ram_sel,
	output            ram_rtg,
	output     [25:1] ram_addr,     // SDRAM word address (CPU + 1 MB) / RTG board offset
	output      [1:0] ram_state,    // the island's busstate (3 = write)
	output            ram_wr,
	output            ram_uds_n,
	output            ram_lds_n,
	output     [15:0] ram_din,
	input      [15:0] ram_dout,
	input             ram_ready,

	// fp port, straight through to mac_sdram
	output            fp_req,
	output            fp_we,
	output            fp_walk,      // MegaMac 2026-10-26: the counters
	output     [31:0] l2_hits,
	output            fp_line,
	output     [25:2] fp_addr,
	output      [3:0] fp_be,
	output     [31:0] fp_wdata,
	output     [95:0] fp_wline,     // MegaMac 2026-12-24 (lat3): a line write's longwords 1..3
	input     [127:0] fp_rdata,
	input             fp_ack,
	output            fpv_req,      // MegaMac 2026-10-27: the VRAM's own fast-port toggle (mac_vramfp.vhd)
	input             fpv_ack,
	input      [31:0] fpv_rdata,
	input     [127:0] fpv_rline,    // MegaMac 2026-10-27 (vramwt): a VRAM line fill's answer
	output            fpv_wr,       // MegaMac 2026-10-28 (vramff): a fire-and-forget VRAM write (one-clock strobe)
	input             fpv_wfull,    // ... held while the adapter's queue is nearly full
	// MegaMac 2026-10-28 (sonic): a DMA write into the RAM, one clock with its Macintosh
	// address - the island drops the line from its L1 data cache and the L2
	input             snoop_stb,
	input      [31:0] snoop_addr,
	// MegaMac 2026-10-28 (sonic-coh): the DMA agent's coherency handshake (ap040_island.v dc_*)
	input             dc_req,
	input             dc_we,
	input      [31:0] dc_addr,
	output            dc_ack,
	// MegaMac 2026-11-14 (blit-sweep): the blitter is done (a toggle) -> the island's data
	// cache drops its VRAM lines, vinv_ack toggles back (main.vhd holds the busy bit until then)
	input             vinv_req,
	output            vinv_ack,

	// RTG registers and blitter
	output            rtg_aen,
	output            rtg_rd,
	output            rtg_wr,
	output     [11:1] rtg_rs,
	output     [15:0] rtg_din,
	input      [15:0] rtg_dout,
	input             rtg_ready,
	output            blt_sel,
	input      [15:0] blt_dout,

	// the I/O slice (mac_io.vhd): held until io_ack
	output            io_sel,
	output            io_rw,
	output     [17:1] io_addr,
	output            io_uds_n,
	output            io_lds_n,
	output     [15:0] io_din,
	input      [15:0] io_dout,
	input             io_ack,

	// the shared memory (share_buf.vhd; the port was the IDE board's, which the Mac never saw)
	output            ide_sel,
	output            ide_rw,       // 1 = read
	output     [18:1] ide_addr,
	output            ide_uds_n,
	output            ide_lds_n,
	output     [15:0] ide_din,
	input      [15:0] ide_dout,
	input             ide_ready,

	input       [2:0] ipl_n,        // active low interrupt level (bus clock, level)

	// the access trace (mac_trace.vhd): every completed 16-bit cycle
	output            trace_stb,
	output     [31:0] trace_addr,
	output     [15:0] trace_data,
	output            trace_rd,
	output            trace_uds_n,
	output            trace_lds_n,
	output            berr,
	output            reset_out_n,  // the RESET instruction (level, active low)
	output     [31:0] cacr,
	output            overlay,      // the ROM answers at 0 (after reset)
	output     [31:0] dbg_addr,
	output      [1:0] dbg_state,
	output     [31:0] dbg_pc,       // the last retired instruction (clk_cpu domain!)
	output            dbg_halted,   // the core halted (double fault; clk_cpu domain)
	output     [15:0] dbg_sr,       // (irq-dbg, 2026-12-22) the SR and the interrupt-entry terms (clk_cpu domain)
	output     [15:0] dbg_irq,
	output     [15:0] dbg_hlt,      // (hlt-dbg, 2026-12-26) why the core halted, the faulting address, the frame's SP (clk_cpu)
	output     [31:0] dbg_hlt_a,
	output     [31:0] dbg_hlt_sp,
	output     [31:0] dbg_hlt_fa,   // (hlt-dbg2) the exception in progress: address, SSW word; the MMU's
	output     [31:0] dbg_hlt_ss,   // URP, SRP, TC, DTT0, DTT1
	output     [31:0] dbg_mmu_urp,
	output     [31:0] dbg_mmu_srp,
	output     [31:0] dbg_mmu_tc,
	output     [31:0] dbg_mmu_dtt0,
	output     [31:0] dbg_mmu_dtt1,
	output            dbg_ret,       // (ret-ring, 2026-12-23) an instruction retired this clk_cpu clock, its PC
	output     [31:0] dbg_ret_pc,
	output     [15:0] dbg_perf       // (perf, 2026-12-27) the performance counters' events, clk_cpu (ap040_island dbg_perf)
);

// ---------------------------------------------------------------- island
wire        f_rst_out;
wire [31:0] f_addr;
wire [15:0] f_dout;
wire        f_wr, f_uds, f_lds, f_lw;
wire  [1:0] f_state;
wire [31:0] a_cacr, f_vbr;
wire        a_maint;
wire        ids_rdy;
wire  [1:0] ids_cons;
wire        bus_berr;
wire        bus_done;
wire [15:0] a_din;

wire        cpu_req = (f_state != 2'b01);

reg   [2:0] ipl_s0, ipl_s1;
always @(posedge clk) begin
	ipl_s0 <= ipl_n;
	ipl_s1 <= ipl_s0;
end

ap040_island #(
	.POST_STORES(CPU040_OPTS[0]), .STORE_BUF(CPU040_OPTS[1]),
	.FWD(CPU040_OPTS[2]),         .RAS(CPU040_OPTS[3]),
	.PRECISE(CPU040_OPTS[4]),     .SB_MMU(CPU040_OPTS[5]),
	.BTFN(CPU040_OPTS[6]),        .LDX(CPU040_OPTS[7]),
	.COPYBACK(CPU040_OPTS[8]),    .BTB(CPU040_OPTS[9]),       // MegaMac M8 round 2: bit 9 = the branch target buffer (831 = 311 + RAS 8 + BTB 512)
	.BP(CPU040_OPTS[10]),                                     // MegaMac M9 bp (2026-12-12): bit 10 = the branch direction predictor's table (1983 = 959 + 1024)
	.BP_NT(CPU040_OPTS[11]),                                  // MegaMac bp (2026-12-13): bit 11 = its not-taken GUESS (3007 = the full predictor; off at 1983: the disk driver's open fails with it, M9-bp/bpF-R6)
	.ICOH(CPU040_OPTS[12]),                                   // MegaMac icoh (2026-12-27): bit 12 = the coherent instruction bank, CINV/CPUSH without the refill (8127 = 4031 + 4096)
	.MISPLIT(1),                    // MegaMac 2026-10-26: Mac OS's word-aligned stack (every push/pop a longword at 2 mod 4) - reads and stores (the FP hang seen with it was the released-FP-op bug in ap040_ea_fetch.v, fixed)
	.WRITE_BUF(1),
	.FASTRAM(1),
	.MACBUS(1),
	.L2(1), .L2_IDX(15),            // MegaMac 2026-12-25: the 512 KB second-level cache (Steve: no 3D unit, the block RAM is free - 176 of 365 tiles on M9-clk45-R6);
	                                // 2026-10-26..12-25 it was 14 = 256 KB (MacBench 17; 512 KB 18, none 15: the block RAM was kept for the 3D unit and Ethernet)
	.L1_KB(L1_KB)                   // MegaMac 2026-12-11 (l1-size)
) cpu_inst_p (
	.clk_cpu(clk_cpu),
	.clk(clk),
	.nreset(reset_n),
	.clkena_in(~cpu_req | bus_done | bus_berr),
	.berr(bus_berr),
	.data_in(a_din),
	.addr_out(f_addr),
	.data_write(f_dout),
	.nwr(f_wr),
	.nuds(f_uds),
	.nlds(f_lds),
	.busstate(f_state),
	.longword(f_lw),
	.ipl(ipl_s1),
	.snoop_stb(snoop_stb),
	.snoop_addr(snoop_addr),
	.dc_req(dc_req), .dc_we(dc_we), .dc_addr(dc_addr), .dc_ack(dc_ack),   // MegaMac (sonic-coh)
	.vinv_req(vinv_req), .vinv_ack(vinv_ack),                              // MegaMac (blit-sweep)
	.cache_z2_ena(1'b0),
	.cache_z3_base0(8'd0),
	.cache_z3_ena0(1'b0),
	.cache_z3_base1(7'd0),
	.cache_z3_ena1(1'b0),
	.mac_bases(djmemc_bases),
	.cache_rom_ena(1'b0),
	.cache_slow_ena(1'b0),
	.mac_overlay(overlay),
	.fp_req(fp_req),
	.fp_we(fp_we),
	.fp_walk(fp_walk), .l2_hits(l2_hits),
	.fp_line(fp_line),
	.fp_addr(fp_addr),
	.fp_be(fp_be),
	.fp_wdata(fp_wdata),
	.fp_wline(fp_wline),
	.fp_rdata(fp_rdata),
	.fp_ack(fp_ack),
	.fpv_req(fpv_req), .fpv_ack(fpv_ack), .fpv_rdata(fpv_rdata), .fpv_rline(fpv_rline),
	.fpv_wr(fpv_wr), .fpv_wfull(fpv_wfull),
	.ide_win(9'd0),                 // no read-ahead stream (the board's ids_rdy_i is tied 0)
	.ids_rdy(ids_rdy),
	.ids_we(1'b0),
	.ids_data(16'd0),
	.ids_last(1'b0),
	.ids_cons(ids_cons),
	.nresetout(f_rst_out),
	.cacr_out(a_cacr),
	.vbr_out(f_vbr),
	.dbg_pc(dbg_pc),
	.dbg_halted(dbg_halted),
	.dbg_sr(dbg_sr), .dbg_irq(dbg_irq), .dbg_ret(dbg_ret), .dbg_ret_pc(dbg_ret_pc), .dbg_perf(dbg_perf),
	.dbg_hlt(dbg_hlt), .dbg_hlt_a(dbg_hlt_a), .dbg_hlt_sp(dbg_hlt_sp),
	.dbg_hlt_fa(dbg_hlt_fa), .dbg_hlt_ss(dbg_hlt_ss), .dbg_mmu_urp(dbg_mmu_urp), .dbg_mmu_srp(dbg_mmu_srp),   // (hlt-dbg2)
	.dbg_mmu_tc(dbg_mmu_tc), .dbg_mmu_dtt0(dbg_mmu_dtt0), .dbg_mmu_dtt1(dbg_mmu_dtt1),
	.cache_maint(a_maint)
);

assign reset_out_n = f_rst_out;
assign cacr        = a_cacr;
assign dbg_addr    = f_addr;
assign dbg_state   = f_state;

// ---------------------------------------------------------------- decode
wire is_rom   = (f_addr[31:28] == 4'h4) | (overlay & (f_addr[31:20] == 12'd0));
wire        mr_hit;                                          // M4: 60 MB in four banks (mac_rammap.v)
wire  [3:0] mr_unit;
mac_rammap f_map (.addr(f_addr[31:22]), .bases(djmemc_bases), .hit(mr_hit), .unit(mr_unit));
wire is_ram   = mr_hit & ~is_rom;
wire is_vram  = (f_addr[31:22] == 10'h3E4) & ~f_addr[21];   // $F9000000-$F91FFFFF: 2 MB for the CPU (the ROM's
                                                             // VRAM probe finds 2 MB; the expander's shadow is above)
wire is_rtg   = (f_addr[31:12] == 20'hF9800);               // $F9800000-$F9800FFF
wire is_slice = (f_addr[31:26] == 6'b010100);               // $50000000-$53FFFFFF, 256 KB repeated
wire is_ide   = is_slice & (f_addr[17:13] == 5'b11110);      // slice offset $3C000-$3DFFF ($50F3C000): the shared
                                                             // memory of the SD card folder (share_buf.vhd, M5)
wire is_io    = is_slice & ~f_addr[17];                      // slice offset $00000-$1FFFF
wire is_id    = (f_addr[31:2] == 30'h17FFFFFF);              // $5FFFFFFC: the machine ID
wire is_romwr = is_rom & ~f_wr;                              // dropped

// RAM / ROM / RTG memory through the 16-bit port, with the registered answer
wire        ramsel_i = cpu_req & (is_ram | (is_rom & f_wr) | is_vram);
reg         ram_rdy_r;
reg  [15:0] ram_dat_r;
wire [15:0] ramdat = is_vram ? {ram_dout[7:0], ram_dout[15:8]} : ram_dout;
always @(posedge clk) begin
	if (!reset_n) ram_rdy_r <= 1'b0;
	else          ram_rdy_r <= ~ram_rdy_r & cpu_req & ramsel_i & ram_ready;
	if (ram_ready) ram_dat_r <= ramdat;
end
assign ram_sel   = ramsel_i & ~ram_rdy_r;
assign ram_rtg   = is_vram;
assign ram_addr  = is_vram ? {4'd0, f_addr[21:1]} :
                   is_rom  ? {6'd0, f_addr[19:1]} :
                             ({mr_unit, f_addr[21:1]} + 25'h0080000);   // the bank's unit + 1 MB
assign ram_state = f_state;
assign ram_wr    = (f_state == 2'b11);
assign ram_uds_n = is_vram ? f_lds : f_uds;
assign ram_lds_n = is_vram ? f_uds : f_lds;
assign ram_din   = is_vram ? {f_dout[7:0], f_dout[15:8]} : f_dout;

// RTG registers + blitter: rtg.v answers with ready (1 clock for a read)
assign rtg_aen = cpu_req & is_rtg;
assign rtg_rd  = f_wr;
assign rtg_wr  = ~f_wr & (~f_uds | ~f_lds);
assign rtg_rs  = f_addr[11:1];
assign rtg_din = f_dout;
assign blt_sel = rtg_aen & (f_addr[11:8] == 4'h8);

// IDE board: the select drops for one clock after every completed access
// (ide_board.vhd holds ready until the select drops, cpu_wrapper.v 276-280)
reg  ext_done;
wire ext_sel = cpu_req & is_ide & ~ext_done;
always @(posedge clk) begin
	if (!reset_n) ext_done <= 1'b0;
	else          ext_done <= ext_sel & ide_ready;
end
assign ide_sel   = ext_sel;
assign ide_rw    = f_wr;
assign ide_addr  = f_addr[18:1];
assign ide_uds_n = f_uds;
assign ide_lds_n = f_lds;
assign ide_din   = f_dout;

// the I/O slice: the select is held until mac_io acknowledges (a VIA waits for the E clock)
assign io_sel   = cpu_req & is_io;
assign io_rw    = f_wr;
assign io_addr  = f_addr[17:1];
assign io_uds_n = f_uds;
assign io_lds_n = f_lds;
assign io_din   = f_dout;

// the machine ID long ($A55A2BAD): the high word at $5FFFFFFC, the low one at $5FFFFFFE
wire [15:0] id_dout = f_addr[1] ? 16'h2BAD : 16'hA55A;

// everything else (and writes into the ROM): done the next clock, data all ones
wire is_other = ~(is_ram | is_rom | is_vram | is_rtg | is_ide | is_io | is_id) | is_romwr;
reg  dum_ack;
always @(posedge clk) begin
	if (!reset_n) dum_ack <= 1'b0;
	else          dum_ack <= cpu_req & is_other & ~dum_ack;
end

// the machine ID: done the next clock like the dummy
reg  id_ack;
always @(posedge clk) begin
	if (!reset_n) id_ack <= 1'b0;
	else          id_ack <= cpu_req & is_id & ~id_ack;
end

assign bus_done = ram_rdy_r | (rtg_aen & rtg_ready) | (ext_sel & ide_ready) | (io_sel & io_ack) | id_ack | dum_ack;
assign a_din    = ram_rdy_r ? ram_dat_r :
                  ext_sel   ? ide_dout :
                  io_sel    ? io_dout :
                  id_ack    ? id_dout :
                  blt_sel   ? blt_dout :
                  rtg_aen   ? rtg_dout : 16'hFFFF;

// the trace: one pulse per completed 16-bit cycle, with the address and the data that passed
assign trace_stb   = cpu_req & bus_done;
assign trace_addr  = f_addr;
assign trace_data  = f_wr ? a_din : f_dout;
assign trace_rd    = f_wr;
assign trace_uds_n = f_uds;
assign trace_lds_n = f_lds;
assign berr        = bus_berr;

// watchdog, 2^24 clocks = 591 ms (the IDE data register inside a block, see the header)
ap040_bus_timeout #(.COUNTER_BITS(24)) bus_timeout (
	.clk(clk),
	.nreset(reset_n & f_rst_out),
	.req(cpu_req),
	.complete(bus_done),
	.berr(bus_berr)
);

endmodule
