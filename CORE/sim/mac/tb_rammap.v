// MegaMac: the RAM map against the ROM's probe sequence (iverilog)
`timescale 1ns/1ps
module tb_rammap;
reg [31:0] addr; reg [31:0] bases; wire hit; wire [3:0] unit; integer errs = 0;
mac_rammap uut (.addr(addr[31:22]), .bases(bases), .hit(hit), .unit(unit));
task chk(input [31:0] a, input h, input [3:0] u, input [8*40:1] what); begin
	addr = a; #1;
	if (hit !== h || (h && unit !== u)) begin
		errs = errs + 1; $display("FAIL %0s: %08X hit %0d unit %0d, want %0d %0d", what, a, hit, unit, h, u);
	end else $display("ok   %0s: %08X -> %0d %0d", what, a, hit, unit);
end endtask
initial begin
	// the reset / sizing-time bases: bank n at n * 64 MB (the ROM writes $100 + $10 * n, low byte)
	bases = {8'h30, 8'h20, 8'h10, 8'h00};
	chk(32'h00000000, 1, 0,  "bank 0 bottom");
	chk(32'h01FFFFFC, 1, 7,  "bank 0 top");
	chk(32'h02000000, 0, 0,  "above bank 0: nothing (bank 0 sized 32)");
	chk(32'h03FFFFFC, 0, 0,  "64 MB top: nothing");
	chk(32'h04000000, 1, 8,  "bank 1 quick test");
	chk(32'h07FFFFFC, 0, 0,  "bank 1 window top: nothing");
	chk(32'h05000000, 0, 0,  "bank 1 +16 MB: nothing");
	chk(32'h04FFFFFC, 1, 11, "bank 1 top (16 MB)");
	chk(32'h08000000, 1, 12, "bank 2 quick test");
	chk(32'h087FFFFC, 1, 13, "bank 2 top (8 MB)");
	chk(32'h08800000, 0, 0,  "bank 2 +8 MB: nothing");
	chk(32'h0C000000, 1, 14, "bank 3 quick test");
	chk(32'h0C3FFFFC, 1, 14, "bank 3 top (4 MB)");
	chk(32'h0C400000, 0, 0,  "bank 3 +4 MB: nothing");
	chk(32'h10000000, 0, 0,  "256 MB: nothing");
	chk(32'h40800000, 0, 0,  "ROM: not RAM");
	chk(32'h10000000, 0, 0,  "window 4: nothing");
	chk(32'h1C3FFFFC, 0, 0,  "window 7: nothing");
	chk(32'h20000000, 0, 0,  "group 2 window: nothing");
	chk(32'h24000000, 0, 0,  "group 2 window 2: nothing");
	// the ROM's programming afterwards: bank 1 at 32 MB (8), bank 2 at 48 (12), bank 3 at 56 (14)
	bases = {8'd14, 8'd12, 8'd8, 8'd0};
	chk(32'h01FFFFFC, 1, 7,  "bank 0 top");
	chk(32'h02000000, 1, 8,  "bank 1 at 32 MB");
	chk(32'h02FFFFFC, 1, 11, "bank 1 top");
	chk(32'h03000000, 1, 12, "bank 2 at 48 MB");
	chk(32'h037FFFFC, 1, 13, "bank 2 top");
	chk(32'h03800000, 1, 14, "bank 3 at 56 MB");
	chk(32'h03BFFFFC, 1, 14, "bank 3 top = 60 MB - 4");
	chk(32'h03C00000, 0, 0,  "60 MB: nothing");
	chk(32'h04000000, 0, 0,  "the old window: nothing");
	if (errs == 0) $display("PASS mac_rammap"); else $display("FAILED mac_rammap");
	$finish;
end
endmodule
