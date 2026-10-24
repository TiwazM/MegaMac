// MegaMac: the Macintosh RAM map (M4, 2026-10-25) - 60 MB in four banks, as the
// Quadra 800 ROM sizes and places them through its memory controller (decoder
// kind 13: the djMEMC at $50F0E000, modelled in mac_io.vhd).
//
// The ROM sizes each bank in its own fixed 64 MB probe window - the reset value of
// its base register: bank n at n * 64 MB - accepts only 4/8/16/32/64 MB per bank
// (anything else spins for ever in the ROM, before the chime), and then writes
// every bank's base = the sum of the sizes before it (register $50F0E004 + 4n, low
// byte = the base in 4 MB units = CPU address bits 29..22; $50F0E02C = the top),
// so that RAM is one contiguous block from 0. The ROM never writes a size: a bank
// answers from its base on for its size (a real SIMM aliases inside its window).
//
// The banks here: 0 = 32 MB, 1 = 16 MB, 2 = 8 MB, 3 = 4 MB, behind one another in
// the SDRAM at the 4 MB units 0.., 8.., 12.., 14 (the caller adds the ROM's first
// MB). A base the ROM writes is always a multiple of the bank's size (the sizes
// descend), so the match is a masked compare on the page bits 29..22 - bits 31..30
// must be zero. Windows the ROM probes beyond these answer as no memory.
//
// Purely combinational: used by the island (fp port, in the CPU clock, with
// synchronised bases) and by mac_bus (the 16-bit port).
module mac_rammap (
	input  [31:22] addr,
	input  [31:0]  bases,        // [7:0] bank 0, [15:8] bank 1, [23:16] bank 2, [31:24] bank 3: the base in 4 MB units
	output         hit,
	output  [3:0]  unit          // the SDRAM 4 MB unit (0..14)
);
wire       hi0 = (addr[31:30] == 2'd0);
wire [7:0] p   = addr[29:22];
wire b0 = hi0 && (p[7:3] == bases[7:3]);       // 32 MB = 8 units
wire b1 = hi0 && (p[7:2] == bases[15:10]);     // 16 MB = 4 units
wire b2 = hi0 && (p[7:1] == bases[23:17]);     //  8 MB = 2 units
wire b3 = hi0 && (p      == bases[31:24]);     //  4 MB = 1 unit
assign hit  = b0 | b1 | b2 | b3;
assign unit = b0 ? {1'b0, p[2:0]} :
              b1 ? {2'b10, p[1:0]} :
              b2 ? {3'b110, p[0]} :
                   4'd14;
endmodule
