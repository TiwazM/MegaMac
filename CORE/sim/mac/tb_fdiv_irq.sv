`timescale 1ns/1ps
// MegaMac 2026-10-26 (CORE/sim/mac/run_fdiv_irq.sh): the FDIV loop CPU Info hung on, run on the core alone (its L1
// memory stand-in) with the REAL FPU, while a level-1 interrupt fires every IRQ_PERIOD
// clocks (the Mac's VBL/ADB interrupts hit a 28-cycle FDIV many times per second).
//   loop: FDIV.X FP1,FP0 ; SUBQ.L #1,D0 ; BNE loop    (FP0 = 1, FP1 = 3: the 23-round divide)
// then FMOVE.L FP0,D2 (waits for the unit) and BRA *.
`include "ap040_pipe_defs.svh"
module tb_fdiv_irq;
	parameter IRQ_PERIOD = 97;
	parameter IRQ_LEN    = 6;
	parameter CE_PROF    = 0;        // 1: ce low every third clock
	parameter PROG       = 0;        // the loop body: 0 FDIV.X FP1,FP0; 1 FADD.X FP1,FP0; 2 FMOVE.D (A0),FP0 aligned; 3 the same at 2 mod 4
	parameter TRACE      = 0;        // 1: a clock-by-clock trace of two iterations
	parameter [15:0] W0  = 16'h0;    // MegaMac 2026-10-31: a two-word loop body of your own (W0 != 0 overrides PROG)
	parameter [15:0] W1  = 16'h0;
	parameter [15:0] W2  = 16'h0;    // ... and a second instruction behind it (W2 != 0: the loop's SUBQ/BNE move down by four)
	parameter [15:0] W3  = 16'h0;
	localparam [31:0] PC_RESET = 32'h0000_0400;

	reg clk = 0, nreset = 0, ce = 1;
	always #5 clk = ~clk;
	reg [2:0] ipl = 3'b111;
	wire fp_ce = ce;

	wire        dbg_wb_valid, dbg_ex_valid; wire [31:0] dbg_ex_pc; wire [31:0] dbg_wb_pc, dbg_eaf_pc, dbg_d0, dbg_d2; wire [15:0] dbg_sr;

	wire        fp_req, fp_done, fp_accepted, fp_last, fp_unimp, fp_unsupp, fp_ia_we, fp_exc_req;
	wire  [7:0] fp_exc_vec;
	wire        fp_cr_we;
	wire  [1:0] fp_cr_sel;
	wire [31:0] fp_cr_wdata, fp_cr_rdata;
	wire        fp_fm_we;
	wire  [2:0] fp_fm_sel;
	wire [95:0] fp_fm_wdata, fp_fm_rdata;
	wire        fp_used, fp_frst, fp_fridle, fp_bsun_en, fp_bsun_req;
	wire  [3:0] fp_fpcc;
	wire        fp_st_unimp, fp_st_wbte15, fp_fsave_ack, fp_fr_unimp, fp_fr_wbte15;
	wire [15:0] fp_st_cmd1, fp_st_cmd3, fp_fr_cmd1, fp_fr_cmd3;
	wire  [2:0] fp_st_stag, fp_st_dtag, fp_st_flags, fp_st_grs;
	wire  [2:0] fp_fr_stag, fp_fr_dtag, fp_fr_flags, fp_fr_grs;
	wire [95:0] fp_st_fpt, fp_st_et, fp_fr_fpt, fp_fr_et;
	wire        fp_st_busy, fp_fr_busy, fp_fr_et15, fp_fr_fpt15, fp_fr_resume;
	wire [95:0] fp_st_wbt, fp_fr_wbt;
	wire [31:0] fp_st_fpiar, fp_fr_fpiar;
	wire  [7:0] fp_fr_cusavepc;
	wire        fp_pcap, fp_fr_e1pend;
	wire  [7:0] fp_cur_vec;
	wire  [2:0] fp_op_class, fp_src_fmt, fp_src_r, fp_dst_r;
	wire  [6:0] fp_opmode;
	wire [95:0] fp_din, fp_dout;
	wire [31:0] fp_ia_wdata;

	ap040_pipe_core #(
		.PC_RESET(PC_RESET), .PROG_WORDS(32'h7FFF_FFFF), .HAS_FPU(1), .IRQ(1)
	) dut (
		.clk(clk), .nreset(nreset), .ce(ce), .ipl(ipl),
		.dbg_ex_valid(dbg_ex_valid), .dbg_ex_pc(dbg_ex_pc), .dbg_wb_valid(dbg_wb_valid), .dbg_wb_pc(dbg_wb_pc), .dbg_eaf_pc(dbg_eaf_pc),
		.dbg_d0(dbg_d0), .dbg_d2(dbg_d2), .dbg_sr(dbg_sr),
		.fp_req(fp_req), .fp_op_class(fp_op_class), .fp_opmode(fp_opmode),
		.fp_src_fmt(fp_src_fmt), .fp_src_r(fp_src_r), .fp_dst_r(fp_dst_r), .fp_din(fp_din),
		.fp_ia_we(fp_ia_we), .fp_ia_wdata(fp_ia_wdata),
		.fp_cr_sel(fp_cr_sel), .fp_cr_we(fp_cr_we), .fp_cr_wdata(fp_cr_wdata), .fp_cr_rdata(fp_cr_rdata),
		.fp_fm_sel(fp_fm_sel), .fp_fm_we(fp_fm_we), .fp_fm_wdata(fp_fm_wdata), .fp_fm_rdata(fp_fm_rdata),
		.fp_fpcc(fp_fpcc), .fp_bsun_en(fp_bsun_en), .fp_bsun_req(fp_bsun_req),
		.fp_used(fp_used), .fp_frst(fp_frst), .fp_fridle(fp_fridle),
		.fp_st_unimp(fp_st_unimp), .fp_st_cmd1(fp_st_cmd1), .fp_st_cmd3(fp_st_cmd3),
		.fp_st_stag(fp_st_stag), .fp_st_dtag(fp_st_dtag), .fp_st_flags(fp_st_flags), .fp_st_grs(fp_st_grs),
		.fp_st_wbte15(fp_st_wbte15), .fp_st_fpt(fp_st_fpt), .fp_st_et(fp_st_et),
		.fp_fsave_ack(fp_fsave_ack), .fp_fr_unimp(fp_fr_unimp), .fp_fr_cmd1(fp_fr_cmd1), .fp_fr_cmd3(fp_fr_cmd3),
		.fp_fr_stag(fp_fr_stag), .fp_fr_dtag(fp_fr_dtag), .fp_fr_flags(fp_fr_flags), .fp_fr_grs(fp_fr_grs),
		.fp_fr_wbte15(fp_fr_wbte15), .fp_fr_fpt(fp_fr_fpt), .fp_fr_et(fp_fr_et),
		.fp_st_busy(fp_st_busy), .fp_st_wbt(fp_st_wbt), .fp_st_fpiar(fp_st_fpiar),
		.fp_fr_busy(fp_fr_busy), .fp_fr_wbt(fp_fr_wbt), .fp_fr_fpiar(fp_fr_fpiar),
		.fp_fr_cusavepc(fp_fr_cusavepc), .fp_fr_et15(fp_fr_et15), .fp_fr_fpt15(fp_fr_fpt15),
		.fp_fr_resume(fp_fr_resume), .fp_pcap(fp_pcap), .fp_fr_e1pend(fp_fr_e1pend), .fp_cur_vec(fp_cur_vec),
		.fp_done(fp_done), .fp_accepted(fp_accepted), .fp_last(fp_last), .fp_unimp(fp_unimp), .fp_unsupp(fp_unsupp),
		.fp_exc_req(fp_exc_req), .fp_exc_vec(fp_exc_vec), .fp_dout(fp_dout)
	);

`include "ap040_fpu_tie.vh"

	function integer widx(input [31:0] a);
		widx = ((a - PC_RESET) >> 1) & 32'hFFF;
	endfunction
	task poke(input [31:0] a, input [15:0] w);
		dut.u_l1.mem[widx(a)] = w;
	endtask

	integer cyc = 0, irqs = 0, busy_req = 0, i, t_loop = 0, iter = 0;
	always @(posedge clk) if (nreset && ce && dbg_wb_valid && dbg_wb_pc == 32'h422) begin
		if (t_loop == 0) t_loop = cyc;
		iter = iter + 1;
	end
	always @(posedge clk) if (TRACE != 0 && nreset && iter >= 5 && iter <= 6)
		$display("  clk %0d ce=%b ph=%0d ex=%b%h wb=%b%h req=%b acc=%b done=%b bg=%b rd_req=%b rd_ack=%b fp_stt=%0d fp_k=%0d fst=%0d eaf=%h v=%b ob=%b last=%b ser=%b",
			cyc, ce, dut.u_eaf.ph, dbg_ex_valid, dbg_ex_pc[11:0], dbg_wb_valid, dbg_wb_pc[11:0], fp_req, fp_accepted, fp_done, dut.u_eaf.fp_bg, dut.u_eaf.rd_req, dut.u_eaf.rd_ack, dut.u_eaf.fp_stt, dut.u_eaf.fp_k, u_fpu.fst,
			dut.u_eaf.i.pc, dut.u_eaf.eac_v_use, dut.u_eaf.older_busy, fp_last, dut.u_eaf.eaf_blk);
	always @(posedge clk) begin
		cyc <= cyc + 1;
		if (CE_PROF != 0) ce <= ((cyc % 3) != 2);
		ipl <= ((cyc % IRQ_PERIOD) < IRQ_LEN) ? 3'b110 : 3'b111;
		if (nreset && ce && dbg_wb_valid && dbg_wb_pc == 32'h440) irqs = irqs + 1;
		if (nreset && ce && fp_req && u_fpu.fst != 0) busy_req = busy_req + 1;
	end

	reg fp_bg_q = 0;
	// every done pulse of the unit: what EA-fetch was doing in that clock
	always @(posedge clk)
		if (nreset && fp_done)
			$display("  done at clk %0d: ce=%b ph=%0d flush=%b wf_go=%b fp_bg=%b fp_sent=%b irq_pend=%b eaf_pc=%h wb_pc=%h",
				cyc, ce, dut.u_eaf.ph, dut.u_eaf.flush, dut.u_eaf.wf_go, dut.u_eaf.fp_bg, dut.u_eaf.fp_sent, dut.u_eaf.irq_pend, dbg_eaf_pc, dbg_wb_pc);
	always @(posedge clk)
		if (nreset && ce && dut.u_eaf.fp_bg != fp_bg_q) begin
			fp_bg_q <= dut.u_eaf.fp_bg;
			$display("  fp_bg -> %b at clk %0d (ph=%0d eaf_pc=%h)", dut.u_eaf.fp_bg, cyc, dut.u_eaf.ph, dbg_eaf_pc);
		end
	initial begin
		#1;
		poke(32'h400, 16'h46FC); poke(32'h402, 16'h2700);                     // MOVE #$2700,SR
		poke(32'h404, 16'h2E7C); poke(32'h406, 16'h0000); poke(32'h408, 16'h1000);   // MOVEA.L #$1000,SP
		poke(32'h40A, 16'h7201);                                              // MOVEQ #1,D1
		poke(32'h40C, 16'hF201); poke(32'h40E, 16'h4000);                     // FMOVE.L D1,FP0
		poke(32'h410, 16'h7203);                                              // MOVEQ #3,D1
		poke(32'h412, 16'hF201); poke(32'h414, 16'h4080);                     // FMOVE.L D1,FP1
		poke(32'h416, 16'h46FC); poke(32'h418, 16'h2000);                     // MOVE #$2000,SR (interrupts on)
		poke(32'h41A, 16'h207C); poke(32'h41C, 16'h0000); poke(32'h41E, (PROG == 3) ? 16'h04F2 : 16'h04F0);   // MOVEA.L #$4F0/$4F2,A0
		poke(32'h4F0, 16'h3FF8); poke(32'h4F2, 16'h0000); poke(32'h4F4, 16'h0000); poke(32'h4F6, 16'h0000);   // 1.5 at $4F0 (its bytes 2..9 at $4F2: 0000 0000 0000 0000 = 0.0, fine)
		poke(32'h420, 16'h7064);                                              // MOVEQ #100,D0
		if (W0 != 16'h0) begin poke(32'h422, W0); poke(32'h424, W1); end
		else case (PROG)
			1: begin poke(32'h422, 16'hF200); poke(32'h424, 16'h0422); end    // FADD.X FP1,FP0
			2, 3: begin poke(32'h422, 16'hF210); poke(32'h424, 16'h5400); end // FMOVE.D (A0),FP0
			default: begin poke(32'h422, 16'hF200); poke(32'h424, 16'h0420); end   // FDIV.X FP1,FP0
		endcase
		if (W2 != 16'h0) begin
			poke(32'h426, W2); poke(32'h428, W3);                             // the second instruction
			poke(32'h42A, 16'h5380);                                          // SUBQ.L #1,D0
			poke(32'h42C, 16'h66F4);                                          // BNE.S $422
			poke(32'h42E, 16'hF202); poke(32'h430, 16'h6000);                 // FMOVE.L FP0,D2 (at $42E in both layouts: the end mark)
			poke(32'h432, 16'h60FE);                                          // BRA.S *
		end else begin
		poke(32'h426, 16'h5380);                                              // SUBQ.L #1,D0
		poke(32'h428, 16'h66F8);                                              // BNE.S $422
		poke(32'h42A, 16'hF202); poke(32'h42C, 16'h6000);                     // FMOVE.L FP0,D2
		poke(32'h42E, 16'h60FE);                                              // BRA.S *
		end
		poke(32'h440, 16'h4E73);                                              // RTE (the interrupt handler)
		poke(32'h064, 16'h0000); poke(32'h066, 16'h0440);                     // vector 25: level-1 autovector
		repeat (3) @(posedge clk); nreset = 1;
		i = 0;
		while (i < 60000 && !(dbg_wb_valid && dbg_wb_pc == 32'h42E)) begin @(posedge clk); i = i + 1; end
		if (dbg_wb_valid && dbg_wb_pc == 32'h42E)
			$display("PASS: the loop finished after %0d clocks (%0d per iteration), %0d interrupts taken, D0=%h D2=%h, requests while busy: %0d",
				i, (i - t_loop) / 100, irqs, dbg_d0, dbg_d2, busy_req);
		else
			$display("HANG after %0d clocks: %0d interrupts taken, D0=%h, EA-fetch pc=%h ph=%0d fp_bg=%b fp_sent=%b fp_dn=%b unit fst=%0d, requests while busy: %0d",
				i, irqs, dbg_d0, dbg_eaf_pc, dut.u_eaf.ph, dut.u_eaf.fp_bg, dut.u_eaf.fp_sent, dut.u_eaf.fp_dn, u_fpu.fst, busy_req);
		$finish;
	end
endmodule
