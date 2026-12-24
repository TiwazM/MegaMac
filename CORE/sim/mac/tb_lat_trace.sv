`timescale 1ps/1ps
// MegaMac 2026-12-11 (L2 and SDRAM latency, round 1): the whole miss chain clock by clock, as a
// second top-level module next to tb_move16 (hierarchical references; nothing in tb_move16.sv
// changes). Compile it WITH tb_move16.sv and set its parameters:
//   -P tb_lat_trace.LAT_PASS=N   the window (tb_move16's pass count while it is open)
//   -P tb_lat_trace.LAT_FROM=c   the first CPU clock of the window to print ...
//   -P tb_lat_trace.LAT_LEN=n    ... and how many
// Three line kinds, every one with the time in ns so the three clocks interleave:
//   C <time> <c_cpu>   the CPU clock: the pipe's read port, the bus unit's request, the data
//                      cache's state and fill channel, the island's L2 lookup, queue push, busy
//                      flag, answer synchroniser, prefetch
//   B <time>           the bus clock (28.375 MHz): the island's bus side - the write pointer's
//                      two synchroniser stages, the pop, the fast port's toggles, the answer toggle
//   S <time>           the 113.5 MHz clock: tb_move16's SDRAM model - the slot state, the
//                      request/ack toggles (sdram_ctrl.v's timing: RAS at state 0, a line is two
//                      slots acknowledged at the second's state 15, a write one slot at state 2/4)
module tb_lat_trace;
	parameter LAT_PASS = 1;
	parameter LAT_FROM = 0;
	parameter LAT_LEN  = 0;      // 0 = off
`define T   tb_move16
`define D   tb_move16.dut
`define CO  tb_move16.dut.core.core
`define DCA tb_move16.dut.core.g_cache.cache
`define IFU tb_move16.dut.core.core.u_if
	wire on = (LAT_LEN != 0) && `T.win && (`T.pass == LAT_PASS) && (`T.c_cpu >= LAT_FROM) && (`T.c_cpu < LAT_FROM + LAT_LEN);
	always @(posedge `T.clk_cpu) if (on) begin
		$display("C %0d %4d pc %h | rd req %b @%h ack %b fast %b | mem req %b wr %b @%h ack %b | dc c_req %b cst %2d beat %0d fill_req %b ack %b | if req %b ack %b | isl f_req %b @%h f_ack %b | l2 go %b look %b done %b hit %b miss %b alloc %b | n_go %b fill %b wp %0d rpg_s1 %h busy %b ack_s %b%b/%b | pf req %b pend %b alloc %b | stall ea %b eaf %b ex %b",
		         $time / 1000, `T.c_cpu, `T.dbg_pc,
		         `CO.d_rd_req, `CO.d_rd_addr, `CO.d_rd_ack, `CO.g_bus.d_rd_fast,
		         `CO.mem_req, `CO.mem_write, `CO.mem_addr, `CO.mem_ack,
		         `DCA.c_req, `DCA.cst, `DCA.r_beat, `DCA.fill_req, `DCA.fill_ack,
		         `IFU.f_req, `IFU.f_ack,
		         `D.f_req, {`D.f_addr, 4'd0}, `D.f_ack,
		         `D.l2_go, `D.l2_look, `D.l2_done, `D.l2_hit, `D.l2_miss, `D.l2_alloc,
		         `D.n_go, `D.n_fill, `D.c_wp, `D.c_rpg_s1, `D.c_busy, `D.c_ack_s[1], `D.c_ack_s[0], `D.c_ack_p,
		         `D.pf_req, `D.pf_pend, `D.pf_alloc,
		         `CO.ea_stall, `CO.eaf_stall, `CO.ex_stall);
	end
	always @(posedge `T.clk) if (on) begin
		$display("B %0d      | wpg %h s0 %h s1 %h rp %0d empty %b | b_fp %b b_pf %b b_fill %b | fp_req %b ack %b line %b @%h | ack_tr %b pf_tr %b",
		         $time / 1000, `D.c_wpg, `D.b_wpg_s0, `D.b_wpg_s1, `D.b_rp, `D.b_empty,
		         `D.b_fp, `D.b_pf, `D.b_fill, `T.fp_req, `T.fp_ack, `T.fp_line, {`T.fp_addr, 2'b00}, `D.b_ack_tr, `D.b_pf_tr);
	end
	always @(posedge `T.sysclk) if (on) begin
		$display("S %0d      | st %2d p_pend %b served %b cur %b t%0d cas_ok %b act_ok %b pre_ok %b | rb0 %b w%0d n%0d rb1 %b | rdok %0d wrok %0d | ras%b cas%b we%b",
		         $time / 1000, `T.sdc.sdram_state, `T.sdc.p_pend, `T.sdc.p_served, `T.sdc.cur_v, `T.sdc.cur_t, `T.sdc.nx_cas_ok, `T.sdc.nx_act_ok, `T.sdc.nx_pre_ok,
		         `T.sdc.rb0_v, `T.sdc.rb0_wait, `T.sdc.rb0_n, `T.sdc.rb1_v, `T.sdc.c_rdok, `T.sdc.c_wrok, `T.sdc.sd_ras, `T.sdc.sd_cas, `T.sdc.sd_we);
	end
endmodule
