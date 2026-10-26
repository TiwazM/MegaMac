`timescale 1ns/1ps
// MegaMac: drive the island's FPU alone - FDIV of the operands CPU Info hangs on
module tb_fpu_fdiv;
	reg clk = 0, nreset = 0, ce = 1;
	always #10 clk = ~clk;
	reg req = 0; reg [2:0] op_class = 0; reg [6:0] opmode = 0; reg [2:0] src_fmt = 0, src_r = 0, dst_r = 0;
	reg [95:0] din = 0;
	wire done, accepted, unimp, unsupp, exc_req; wire [7:0] exc_vec; wire [95:0] dout; wire [3:0] fpcc;
	reg [1:0] cr_sel = 0; reg cr_we = 0; reg [31:0] cr_wdata = 0; wire [31:0] cr_rdata; wire bsun_enable;
	reg [2:0] fm_sel = 0; reg fm_we = 0; reg [95:0] fm_wdata = 0; wire [95:0] fm_rdata;
	wire fpu_used, fstate_unimp; wire [15:0] fstate_cmd1, fstate_cmd3; wire [2:0] fstate_stag, fstate_dtag, fstate_flags;
	wire [95:0] fstate_fpt, fstate_et; wire [7:0] cur_vec; wire frestore_e1_pend, frestore_resume;
	wire [2:0] fstate_grs; wire fstate_wbte15, fstate_busy; wire [95:0] fstate_wbt; wire [31:0] fstate_fpiar_c;

	ap040_fpu dut (
		.clk(clk), .nreset(nreset), .ce(ce),
		.req(req), .op_class(op_class), .opmode(opmode), .src_fmt(src_fmt), .src_r(src_r), .dst_r(dst_r), .din(din),
		.done(done), .accepted(accepted), .unimp(unimp), .unsupp(unsupp), .exc_req(exc_req), .exc_vec(exc_vec), .dout(dout),
		.fpcc(fpcc), .cr_sel(cr_sel), .cr_we(cr_we), .cr_wdata(cr_wdata), .cr_rdata(cr_rdata),
		.bsun_req(1'b0), .bsun_enable(bsun_enable), .ia_we(1'b0), .ia_wdata(32'd0),
		.fm_sel(fm_sel), .fm_we(fm_we), .fm_wdata(fm_wdata), .fm_rdata(fm_rdata),
		.fpu_used(fpu_used), .fstate_unimp(fstate_unimp), .fstate_cmd1(fstate_cmd1), .fstate_cmd3(fstate_cmd3),
		.fstate_stag(fstate_stag), .fstate_dtag(fstate_dtag), .fstate_flags(fstate_flags), .fstate_fpt(fstate_fpt),
		.fstate_et(fstate_et), .fsave_ack(1'b0), .frestore_idle(1'b0), .frestore_unimp(1'b0),
		.pend_capture(1'b0), .cur_vec(cur_vec), .frestore_e1_pend(frestore_e1_pend),
		.frestore_cusavepc(8'd0), .frestore_et15(1'b0), .frestore_fpt15(1'b0), .frestore_resume(frestore_resume),
		.fstate_grs(fstate_grs), .fstate_wbte15(fstate_wbte15), .fstate_busy(fstate_busy), .fstate_wbt(fstate_wbt),
		.fstate_fpiar_c(fstate_fpiar_c), .frestore_wbt(96'd0), .frestore_fpiar(32'd0), .frestore_busy(1'b0),
		.frestore_cmd1(16'd0), .frestore_cmd3(16'd0)
	);

	// X format image: {sign, exp[14:0], 16'b0, mantissa[63:0]} from a double's bits
	function [95:0] xd(input [63:0] d);
		reg [10:0] e; reg [51:0] f;
		begin
			e = d[62:52]; f = d[51:0];
			xd = {d[63], 15'(e - 11'd1023 + 15'd16383), 16'd0, 1'b1, f, 11'd0};
		end
	endfunction

	task wreg(input [2:0] r, input [95:0] v);
		begin @(negedge clk); fm_sel = r; fm_wdata = v; fm_we = 1; @(negedge clk); fm_we = 0; end
	endtask

	integer n, cyc, i, acc_c;
	task fdiv(input [2:0] s, input [2:0] d);
		begin
			@(negedge clk); op_class = 3'b000; opmode = 7'h20; src_r = s; dst_r = d; req = 1;
			@(negedge clk); req = 0;
			cyc = 0; acc_c = -1;
			while (!done && !unimp && !unsupp && !exc_req && cyc < 3000) begin if (accepted && acc_c < 0) acc_c = cyc; @(negedge clk); cyc = cyc + 1; end
			if (accepted && acc_c < 0) acc_c = cyc;
			$display("  fdiv fp%0d/fp%0d: %s after %0d cycles (accepted at %0d), fst=%0d loop_n=%0d", d, s,
				done ? "done" : unimp ? "UNIMP" : unsupp ? "UNSUPP" : exc_req ? "EXC" : "TIMEOUT", cyc, acc_c, dut.fst, dut.loop_n);
			@(negedge clk); fm_sel = d; @(negedge clk);
			$display("  fp%0d = %h", d, fm_rdata);
		end
	endtask

	initial begin
		repeat (3) @(negedge clk); nreset = 1; repeat (3) @(negedge clk);
		$display("3.0 / 1.5:");
		wreg(0, xd(64'h4008000000000000)); wreg(1, xd(64'h3FF8000000000000));
		fdiv(1, 0);
		$display("1.0 / 1.0000001, ten times (CPU Info's loop):");
		wreg(0, xd(64'h3FF0000000000000)); wreg(1, xd(64'h3FF000001AD7F29B));
		for (i = 0; i < 10; i = i + 1) fdiv(1, 0);
		$display("a second FDIV request 5 cycles into the first (busy):");
		wreg(0, xd(64'h3FF0000000000000));
		@(negedge clk); op_class = 0; opmode = 7'h20; src_r = 1; dst_r = 0; req = 1; @(negedge clk); req = 0;
		repeat (5) @(negedge clk);
		req = 1; @(negedge clk); req = 0;
		cyc = 0; n = 0;
		while (cyc < 200) begin if (done) begin n = n + 1; $display("    done #%0d at cycle %0d", n, cyc); end @(negedge clk); cyc = cyc + 1; end
		@(negedge clk); fm_sel = 0; @(negedge clk); $display("  fp0 = %h (%0d done pulses)", fm_rdata, n);
		$display("1.0 * 1.0000001 (FMUL, opmode $23):");
		wreg(0, xd(64'h3FF0000000000000));
		@(negedge clk); op_class = 0; opmode = 7'h23; src_r = 1; dst_r = 0; req = 1; @(negedge clk); req = 0;
		cyc = 0; while (!done && cyc < 3000) begin @(negedge clk); cyc = cyc + 1; end
		$display("  fmul: %s after %0d cycles", done ? "done" : "TIMEOUT", cyc);
		$finish;
	end
endmodule
