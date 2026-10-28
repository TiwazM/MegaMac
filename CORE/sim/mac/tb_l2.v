// MegaMac: the second-level cache - miss, allocate, hit, stores (byte, word, a crossing
// long), a conflict, the sweep after a reset. Small (IDX = 6: 64 lines) so the sweep is short.
`timescale 1ns/1ps
`include "ap040_defs.svh"
module tb_l2;
	reg clk = 0; always #11.9 clk = ~clk;
	reg nreset = 0;
	reg l_req = 0; reg [31:4] l_addr = 0; wire l_done, l_hit; wire [127:0] l_data;
	reg a_we = 0; reg [31:4] a_addr = 0; reg [127:0] a_data = 0;
	reg s_we = 0; reg [31:0] s_addr = 0; reg [1:0] s_size = 0; reg [31:0] s_wdata = 0; wire s_rdy, ready;
	reg i_we = 0; reg [31:4] i_addr = 0;
	ap040_l2 #(.IDX(6)) uut (.clk(clk), .nreset(nreset), .l_req(l_req), .l_addr(l_addr), .l_done(l_done), .l_hit(l_hit), .l_data(l_data),
		.a_we(a_we), .a_addr(a_addr), .a_data(a_data), .s_we(s_we), .s_addr(s_addr), .s_size(s_size), .s_wdata(s_wdata), .s_rdy(s_rdy), .i_we(i_we), .i_addr(i_addr), .ready(ready));
	integer errs = 0;
	task check(input c, input [8*64-1:0] what); begin if (c) $display("ok   %0s", what); else begin $display("FAIL %0s", what); errs = errs + 1; end end endtask
	task lookup(input [31:4] a, output hit, output [127:0] d); begin
		@(negedge clk); l_req = 1; l_addr = a; @(negedge clk); l_req = 0;
		while (!l_done) @(negedge clk); hit = l_hit; d = l_data; end endtask
	task alloc(input [31:4] a, input [127:0] d); begin @(negedge clk); a_we = 1; a_addr = a; a_data = d; @(negedge clk); a_we = 0; end endtask
	task store(input [31:0] a, input [1:0] sz, input [31:0] d); begin
		while (!s_rdy) @(negedge clk);
		s_we = 1; s_addr = a; s_size = sz; s_wdata = d; @(negedge clk); s_we = 0;
		while (!s_rdy) @(negedge clk); end endtask
	reg hit; reg [127:0] d; integer n; reg [127:0] line_a, line_b;
	initial begin
		line_a = 128'h000102030405060708090a0b0c0d0e0f;
		line_b = 128'h101112131415161718191a1b1c1d1e1f;
		repeat (3) @(negedge clk); nreset = 1;
		n = 0; while (!ready) begin @(negedge clk); n = n + 1; end
		check(n > 60 && n < 80, "the sweep takes 2^IDX clocks");
		lookup(28'h0001000, hit, d); check(!hit, "a cold line misses");
		alloc(28'h0001000, line_a);
		lookup(28'h0001000, hit, d); check(hit && d == line_a, "allocated: a hit with the line");
		store(32'h00010003, `AP040_SZ_B, 32'h000000aa);
		lookup(28'h0001000, hit, d); check(hit && d[127-24 -: 8] == 8'haa && d[127:104] == 24'h000102 && d[95:0] == line_a[95:0], "a byte store updates byte 3");
		store(32'h0001000e, `AP040_SZ_W, 32'h0000bbcc);
		lookup(28'h0001000, hit, d); check(hit && d[15:0] == 16'hbbcc && d[127:16] == {24'h000102, 8'haa, line_a[95:16]}, "a word store updates bytes 14, 15");
		store(32'h00010004, `AP040_SZ_L, 32'h11223344);
		lookup(28'h0001000, hit, d); check(hit && d[95:64] == 32'h11223344, "a long store updates bytes 4..7");
		alloc(28'h0001001, line_b);
		store(32'h0001000d, `AP040_SZ_L, 32'h55667788);                       // crosses: bytes 13,14,15 | next line byte 0
		lookup(28'h0001000, hit, d); check(hit && d[23:0] == 24'h556677, "a crossing long: the first line's last three bytes");
		lookup(28'h0001001, hit, d); check(hit && d[127:120] == 8'h88 && d[119:0] == line_b[119:0], "and the next line's first byte");
		store(32'h00020000, `AP040_SZ_L, 32'hdeadbeef);                       // not here: nothing
		lookup(28'h0002000, hit, d); check(!hit, "a store to an absent line allocates nothing");
		lookup(28'h0001000, hit, d); check(hit, "the line at index 0 still there");
		alloc(28'h0001400, line_b);                                           // the same index (6 bits: 0x400 >> 4 = 0x40 -> index 0), another tag
		lookup(28'h0001000, hit, d); check(!hit, "a conflict replaced it");
		lookup(28'h0001400, hit, d); check(hit && d == line_b, "with the new line");
		// an invalidation (a DMA write): the line goes, its neighbour stays, a store in flight is not disturbed
		alloc(28'h0001000, line_a);
		lookup(28'h0001000, hit, d); check(hit, "index 0 holds a line again");
		@(negedge clk); i_we = 1; i_addr = 28'h0001000; @(negedge clk); i_we = 0;
		while (!s_rdy) @(negedge clk);
		lookup(28'h0001000, hit, d); check(!hit, "an invalidation drops the line");
		lookup(28'h0001001, hit, d); check(hit, "its neighbour stays");
		alloc(28'h0001000, line_a);
		@(negedge clk); s_we = 1; s_addr = 32'h00010010; s_size = `AP040_SZ_L; s_wdata = 32'h99aabbcc;   // a store to index 1 ...
		i_we = 1; i_addr = 28'h0001000;                                                                // ... with an invalidation of index 0 in the same clock
		@(negedge clk); s_we = 0; i_we = 0;
		while (!s_rdy) @(negedge clk);
		lookup(28'h0001000, hit, d); check(!hit, "the invalidation next to a store: the line is gone");
		lookup(28'h0001001, hit, d); check(hit && d[127:96] == 32'h99aabbcc, "and the store landed");
		// (sonic-coh) a store decided in the invalidation's clock and presented in the next
		// (the island reads s_rdy one clock before it presents): it must land, the
		// invalidation waits for it
		alloc(28'h0001000, line_a); alloc(28'h0001001, line_b);
		while (!s_rdy) @(negedge clk);
		@(negedge clk); i_we = 1; i_addr = 28'h0001000;
		@(negedge clk); i_we = 0; s_we = 1; s_addr = 32'h00010014; s_size = `AP040_SZ_L; s_wdata = 32'h0badf00d;
		@(negedge clk); s_we = 0;
		while (!s_rdy) @(negedge clk);
		lookup(28'h0001001, hit, d); check(hit && d[95:64] == 32'h0badf00d, "a store presented the clock after an invalidation lands");
		lookup(28'h0001000, hit, d); check(!hit, "and the invalidation went through");
		@(negedge clk); nreset = 0; repeat (2) @(negedge clk); nreset = 1;
		lookup(28'h0001400, hit, d); check(!hit, "after a reset nothing hits (the sweep)");
		while (!ready) @(negedge clk);
		lookup(28'h0001400, hit, d); check(!hit, "and the line is gone");
		if (errs == 0) $display("PASS ap040_l2"); else $display("FAILED ap040_l2 (%0d)", errs);
		$finish;
	end
endmodule
