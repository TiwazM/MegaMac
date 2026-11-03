`timescale 1ns/1ps
// MegaMac 2026-11-02 (CORE/sim/mac/run_funimp.sh): the island's core alone (its L1 memory
// stand-in) with the REAL FPU, running funimp_asm/funimp.s - an unimplemented FP instruction
// (FSIN, FMOVECR, FINT: vector 11, format $2, the $41/$30 UNIMP state for the FPSP's FSAVE)
// in every position of the FP hand-over, a ROM-like F-line handler (FSAVE, log the frame,
// FRESTORE, RTE) and a level-1 interrupt handler that does an FP context switch, while an
// interrupt fires every IRQ_PERIOD clocks (0 = none). The bench traces every `unimp` pulse
// of the unit and whether EA-fetch took it, every exception entry of vectors 11/14/55, every
// FSAVE's frame kind and every FRESTORE's, and dumps the program's log at the end, so the
// output of two RTL states can be diffed.
//   vvp tb_funimp.vvp +prog=<hex> [+mode=0|1] [+trace=1]
`include "ap040_pipe_defs.svh"
module tb_funimp;
	parameter IRQ_PERIOD = 0;
	parameter IRQ_LEN    = 6;
	parameter IRQ_ACK    = 0;        // 1: the line is held from the period boundary until the handler's write to $7040 (a device that holds its request, as the Mac's do)
	parameter L1_AW      = 15;
	localparam [31:0] PC_RESET = 32'h0000_0400;
	localparam [31:0] PC_HALT  = 32'h0000_0404;
	localparam        L1_WORDS = (1 << L1_AW);

	reg clk = 0, nreset = 0, ce = 1;
	always #5 clk = ~clk;
	reg [2:0] ipl = 3'b111;
	wire fp_ce = ce;

	wire        dbg_wb_valid, dbg_ex_valid; wire [31:0] dbg_ex_pc; wire [31:0] dbg_wb_pc, dbg_eaf_pc, dbg_d0, dbg_d2, dbg_d6; wire [15:0] dbg_sr;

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
		.PC_RESET(PC_RESET), .PROG_WORDS(32'h7FFF_FFFF), .L1_AW(L1_AW), .HAS_FPU(1), .IRQ(1)
	) dut (
		.clk(clk), .nreset(nreset), .ce(ce), .ipl(ipl),
		.dbg_ex_valid(dbg_ex_valid), .dbg_ex_pc(dbg_ex_pc), .dbg_wb_valid(dbg_wb_valid), .dbg_wb_pc(dbg_wb_pc), .dbg_eaf_pc(dbg_eaf_pc),
		.dbg_d0(dbg_d0), .dbg_d2(dbg_d2), .dbg_d6(dbg_d6), .dbg_sr(dbg_sr),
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
		widx = ((a - PC_RESET) >> 1) & (L1_WORDS - 1);
	endfunction
	function [31:0] peek32(input [31:0] a);
		peek32 = {dut.u_l1.mem[widx(a)], dut.u_l1.mem[widx(a + 2)]};
	endfunction

	reg [15:0] img [0:L1_WORDS-1];
	reg [1023:0] progf;
	integer mode = 0, trace = 0;
	integer cyc = 0, i, n_unimp = 0, n_unimp_lost = 0, n_v11 = 0, n_v55 = 0, n_v14 = 0, n_other = 0, n_fsave = 0, n_frestore = 0, n_req_busy = 0;
	integer n_irq = 0;
	reg [3:0] ph_q = 0;
	reg [15:0] ack_q = 0; integer ack_cnt = 0;
	reg       in_fpu_q = 0;

	wire [3:0] ph = dut.u_eaf.ph;
	wire       fp_live = dut.u_eaf.fp_live;
	wire       st_exc_go = dut.u_eaf.st.exc_go;
	wire [7:0] st_ev = dut.u_eaf.st.ev;
	wire [3:0] st_ef = dut.u_eaf.st.ef;
	wire [31:0] st_epc = dut.u_eaf.st.epc;
	wire [31:0] st_eaddr = dut.u_eaf.st.eaddr;
`ifdef OLD_RTL   // the second round's EA-fetch (4c00666) has no older_live / ser_wait
	wire       older_live = 1'b0, ser_wait = 1'b0;
`else
	wire       older_live = dut.u_eaf.older_live, ser_wait = dut.u_eaf.ser_wait;
`endif

	always @(posedge clk) begin
		cyc <= cyc + 1;
		if (IRQ_PERIOD != 0 && IRQ_ACK == 0) ipl <= ((cyc % IRQ_PERIOD) < IRQ_LEN) ? 3'b110 : 3'b111;
		if (IRQ_PERIOD != 0 && IRQ_ACK != 0) begin
			// the device raises its request IRQ_PERIOD clocks after the handler's last acknowledge
			// (the island bench's shape), and holds it until the next one
			if (dut.u_l1.mem[widx(32'h7042)] != ack_q) begin ipl <= 3'b111; ack_cnt <= 0; end
			else if (ipl == 3'b111) begin
				if (ack_cnt >= IRQ_PERIOD) ipl <= 3'b110; else ack_cnt <= ack_cnt + 1;
			end
			ack_q <= dut.u_l1.mem[widx(32'h7042)];
		end
		if (nreset && ce) begin
			if (fp_req && u_fpu.fst != 0) n_req_busy = n_req_busy + 1;
			// the unit's unimp pulse: taken (fp_live, in P_FPU, no stall) or lost?
			if (fp_unimp) begin
				n_unimp = n_unimp + 1;
				if (!(ph == 4'd11 && fp_live && st_exc_go && st_ev == 8'd11)) n_unimp_lost = n_unimp_lost + 1;
				$display("  clk %0d unimp: ph=%0d fp_live=%b fp_sent=%b stall=%b taken=%b eaf_pc=%h ex=%b%h wb=%b%h case=%0d",
					cyc, ph, fp_live, dut.u_eaf.fp_sent, dut.u_eaf.stall_in, (st_exc_go && st_ev == 8'd11), dbg_eaf_pc,
					dbg_ex_valid, dbg_ex_pc[15:0], dbg_wb_valid, dbg_wb_pc[15:0], dbg_d6[15:0]);
			end
			// every exception entry EA-fetch decides on, vectors 11, 14, 55 and the FP arithmetic ones
			if (st_exc_go && (st_ev == 8'd11 || st_ev == 8'd14 || st_ev == 8'd55 || (st_ev >= 8'd48 && st_ev <= 8'd54))) begin
				case (st_ev)
					8'd11: n_v11 = n_v11 + 1;
					8'd55: n_v55 = n_v55 + 1;
					8'd14: n_v14 = n_v14 + 1;
					default: n_other = n_other + 1;
				endcase
				$display("  clk %0d EXC vec=%0d fmt=%h epc=%h eaddr=%h ph=%0d eaf_pc=%h fst=%0d st_unimp=%b used=%b case=%0d",
					cyc, st_ev, st_ef, st_epc, st_eaddr, ph, dbg_eaf_pc, u_fpu.fst, fp_st_unimp, fp_used, dbg_d6[15:0]);
			end
			// FSAVE: the frame kind in its entry clock
			if (ph == 4'd11 && !in_fpu_q && dut.u_eaf.fp_sv) begin
				n_fsave = n_fsave + 1;
				$display("  clk %0d FSAVE at %h: %s (st_unimp=%b busy=%b used=%b fst=%0d) case=%0d", cyc, dbg_eaf_pc,
					!fp_used ? "NULL" : fp_st_unimp ? (fp_st_busy ? "BUSY $4160" : "UNIMP $4130") : "IDLE $4100",
					fp_st_unimp, fp_st_busy, fp_used, u_fpu.fst, dbg_d6[15:0]);
			end
			if (fp_frst || fp_fridle || fp_fr_unimp) begin
				n_frestore = n_frestore + 1;
				$display("  clk %0d FRESTORE at %h: %s (cmd1=%h flags=%b resume=%b) case=%0d", cyc, dbg_eaf_pc,
					fp_frst ? "NULL" : fp_fridle ? "IDLE" : (fp_fr_busy ? "BUSY" : "UNIMP"), fp_fr_cmd1, fp_fr_flags, fp_fr_resume, dbg_d6[15:0]);
			end
			if (dbg_wb_valid && dbg_wb_pc == 32'h7EA) n_irq = n_irq + 1;
			if (trace != 0)
				$display("  clk %0d ph=%0d ex=%b%h wb=%b%h req=%b acc=%b done=%b unimp=%b bg=%b sent=%b live=%b fp_stt=%0d fst=%0d eaf=%h v=%b ob=%b ol=%b ser=%b stall=%b sr=%h ipl=%b irq_pend=%b irq_arm=%b irq_go=%b exc_go=%b ev=%0d cls=%0d",
					cyc, ph, dbg_ex_valid, dbg_ex_pc[15:0], dbg_wb_valid, dbg_wb_pc[15:0], fp_req, fp_accepted, fp_done, fp_unimp, dut.u_eaf.fp_bg,
					dut.u_eaf.fp_sent, fp_live, dut.u_eaf.fp_stt, u_fpu.fst, dut.u_eaf.i.pc, dut.u_eaf.eac_v_use, dut.u_eaf.older_busy,
					older_live, ser_wait, dut.u_eaf.stall_in, dbg_sr, ipl, dut.u_eaf.irq_pend, dut.u_eaf.irq_arm, dut.u_eaf.irq_go, st_exc_go, st_ev, dut.u_eaf.i.cls);
			if (trace != 0 && (st_exc_go && st_ev >= 8'd24 && st_ev <= 8'd31))
				$display("  clk %0d IRQ-ENTRY vec=%0d irq_lvl=%0d hold=%0d lvl_r=%0d irq_req=%b take_lvl=%0d ipl=%b sr=%h eaf_pc=%h", cyc, st_ev, dut.irq_lvl, dut.g_irq.irq_hold_lvl, dut.g_irq.irq_lvl_r, dut.irq_req, dut.u_eaf.irq_take_lvl, ipl, dbg_sr, dbg_eaf_pc);
			in_fpu_q <= (ph == 4'd11);
		end
	end

	integer k, n_log;
	reg [31:0] w0, w1, w2, w3, w4, w5, w6;
	initial begin
		if (!$value$plusargs("prog=%s", progf)) begin $display("usage: +prog=<image.hex> [+mode=N] [+trace=1]"); $finish; end
		if (!$value$plusargs("mode=%d", mode)) mode = 0;
		if (!$value$plusargs("trace=%d", trace)) trace = 0;
		for (i = 0; i < L1_WORDS; i = i + 1) img[i] = 16'h4E71;
		$readmemh(progf, img);
		for (i = 0; i < L1_WORDS; i = i + 1)
			dut.u_l1.mem[(i - (PC_RESET >> 1)) & (L1_WORDS - 1)] = img[i];
		dut.u_l1.mem[widx(32'h7020)] = 16'h0;
		dut.u_l1.mem[widx(32'h7022)] = mode[15:0];
		$display("== funimp: mode=%0d irq_period=%0d", mode, IRQ_PERIOD);
		repeat (3) @(posedge clk); nreset = 1;
		i = 0;
		while (i < 400000 && !(dbg_wb_valid && dbg_wb_pc == PC_HALT)) begin @(posedge clk); i = i + 1; end
		if (!(dbg_wb_valid && dbg_wb_pc == PC_HALT))
			$display("HANG after %0d clocks: EA-fetch pc=%h ph=%0d fp_bg=%b fp_sent=%b fp_dn=%b unit fst=%0d case=%0d wb=%h",
				i, dbg_eaf_pc, ph, dut.u_eaf.fp_bg, dut.u_eaf.fp_sent, dut.u_eaf.fp_dn, u_fpu.fst, dbg_d6[15:0], dbg_wb_pc);
		else
			$display("HALT after %0d clocks", i);
		$display("counts: vector11=%0d vector55=%0d vector14=%0d fparith=%0d unimp_pulses=%0d unimp_lost=%0d fsave=%0d frestore=%0d irq=%0d req_while_busy=%0d",
			n_v11, n_v55, n_v14, n_other, n_unimp, n_unimp_lost, n_fsave, n_frestore, n_irq, n_req_busy);
		$display("program: fline=%0d bad_frames=%0d cases=%0d irqs=%0d irq_idle=%0d irq_unimp=%0d irq_other=%0d irq_null=%0d chk=%h ckpts=%0d",
			peek32(32'h7000), peek32(32'h7004), peek32(32'h7008), peek32(32'h700C), peek32(32'h7014), peek32(32'h7018), peek32(32'h701C), peek32(32'h7024), peek32(32'h7030), peek32(32'h7034));
		$display("inline frames: c12 after handler=%h c12 after fadd=%h c18 before switch=%h c18 other=%h c30 end=%h",
			peek32(32'h7E00), peek32(32'h7E04), peek32(32'h7E08), peek32(32'h7E0C), peek32(32'h7E10));
		n_log = (peek32(32'h7010) - 32'h7100) / 28;
		$display("log: %0d entries (case fmt/vec pc addr frame0 cmdreg1b fpiar sr/mode)", n_log);
		for (k = 0; k < n_log && k < 400; k = k + 1) begin
			w0 = peek32(32'h7100 + k * 28); w1 = peek32(32'h7104 + k * 28); w2 = peek32(32'h7108 + k * 28);
			w3 = peek32(32'h710C + k * 28); w4 = peek32(32'h7110 + k * 28); w5 = peek32(32'h7114 + k * 28); w6 = peek32(32'h7118 + k * 28);
			$display("  log %3d: case %2d vec %h pc %h addr %h frame %h cmd1b %h fpiar %h sr %h", k, w0[31:16], w0[15:0], w1, w2, w3, w4[31:16], w5, w6[31:16]);
		end
		$display("D2=%h", dbg_d2);
		$finish;
	end
endmodule
