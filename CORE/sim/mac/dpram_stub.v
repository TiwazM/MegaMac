// MegaMac 2026-12-24 (lat3): a Verilog stand-in for Minimig's bram.vhd `dpram` (two ports, one
// clock) so that sdram_ctrl.v's cpu_cache_new can be compiled with iverilog for tb_sdram_ctrl.
// The TG68K cache is idle in that bench (cpuCS 0, cache control 0): the contents never matter.
module dpram #(parameter addr_width = 8, parameter data_width = 8, parameter mem_init_file = " ") (
	input clock,
	input [addr_width-1:0] address_a, input wren_a, input [data_width-1:0] data_a, output reg [data_width-1:0] q_a,
	input [addr_width-1:0] address_b, input wren_b, input [data_width-1:0] data_b, output reg [data_width-1:0] q_b
);
	reg [data_width-1:0] mem [0:(1<<addr_width)-1];
	always @(posedge clock) begin
		if (wren_a) mem[address_a] <= data_a;
		q_a <= mem[address_a];
		if (wren_b) mem[address_b] <= data_b;
		q_b <= mem[address_b];
	end
endmodule
