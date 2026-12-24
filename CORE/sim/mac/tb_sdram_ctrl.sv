// MegaMac 2026-12-24 (lat3): the first bench of sdram_ctrl.v itself - the controller against the
// chip model (sdram_chip.sv) on its fast port (fp: single writes with every byte-enable pattern,
// line reads, line writes), its DMA port (dm: single writes, single and line reads) and the chipset
// port (16-bit writes with the byte selects), with the refresh slots falling where they fall. A
// reference array holds what every write should have left; every read is checked against it, and
// the chip model counts the timing rules the controller breaks. Addresses stay in rows 0..63 of all
// four banks and both column halves (the model's memory).
//   iverilog -g2012 -o work/tb_sdram_ctrl.vvp tb_sdram_ctrl.sv sdram_chip.sv ../../rtl_mac/sdram_ctrl.v ../../rtl_mac/cpu_cache_new.v
//   vvp work/tb_sdram_ctrl.vvp
`timescale 1ns/1ps
module tb_sdram_ctrl;
	reg sysclk = 0; always #4.405 sysclk = ~sysclk;        // 113.5 MHz
	reg c_7m = 0;                                          // 7.09 MHz = sysclk / 16, the slot grid
	integer c7 = 0;
	always @(posedge sysclk) begin c7 = c7 + 1; if (c7 == 8) begin c7 = 0; c_7m <= ~c_7m; end end
	reg reset_n = 0;

	wire [12:0] sd_addr; wire [1:0] sd_ba; wire sd_cs, sd_we, sd_ras, sd_cas, sd_clk, sd_cke; wire [1:0] sd_dqm; wire [15:0] sd_data;
	// the chipset port
	reg  [25:1] chipAddr = 0; reg chipL = 1, chipU = 1, chipRW = 1, chipDMA = 1; reg [15:0] chipWR = 0; wire [15:0] chipRD; wire [47:0] chip48;
	// the fast port
	reg fpReq = 0, fpWE = 0, fpLine = 0; reg [25:2] fpAddr = 0; reg [3:0] fpBE = 0; reg [31:0] fpWR = 0; reg [95:0] fpWL = 0; wire [127:0] fpRD; wire fpAck;
	// the DMA port
	reg dmReq = 0, dmWE = 0, dmLine = 0; reg [25:2] dmAddr = 0; reg [3:0] dmBE = 0; reg [31:0] dmWR = 0; wire dmAck; wire [127:0] dmRD;
	wire [15:0] cpuRD; wire ramready; wire [15:0] flpRD; wire flpAck;

	sdram_ctrl dut (
		.sysclk(sysclk), .c_7m(c_7m), .reset_n(reset_n), .cache_rst(1'b1), .cache_inhibit(1'b1), .cpu_cache_ctrl(4'd0),
		.sd_addr(sd_addr), .sd_ba(sd_ba), .sd_cs(sd_cs), .sd_we(sd_we), .sd_ras(sd_ras), .sd_cas(sd_cas), .sd_dqm(sd_dqm),
		.sd_data(sd_data), .sd_clk(sd_clk), .sd_cke(sd_cke),
		.chipAddr(chipAddr), .chipL(chipL), .chipU(chipU), .chipRW(chipRW), .chipDMA(chipDMA), .chipWR(chipWR), .chipRD(chipRD), .chip48(chip48),
		.cpuAddr(25'd0), .cpuCS(1'b0), .cpustate(2'd0), .cpuL(1'b1), .cpuU(1'b1), .cpuWR(16'd0), .cpuRD(cpuRD), .ramready(ramready),
		.flpReq(1'b0), .flpAddr(22'd0), .flpWE(1'b0), .flpL(1'b0), .flpU(1'b0), .flpWR(16'd0), .flpRD(flpRD), .flpAck(flpAck),
		.fpReq(fpReq), .fpWE(fpWE), .fpLine(fpLine), .fpAddr(fpAddr), .fpBE(fpBE), .fpWR(fpWR), .fpWL(fpWL), .fpRD(fpRD), .fpAck(fpAck),
		.dmReq(dmReq), .dmWE(dmWE), .dmLine(dmLine), .dmAddr(dmAddr), .dmBE(dmBE), .dmWR(dmWR), .dmAck(dmAck), .dmRD(dmRD)
	);
	sdram_chip chip (.clk(sd_clk), .cke(sd_cke), .cs_n(sd_cs), .ras_n(sd_ras), .cas_n(sd_cas), .we_n(sd_we),
	                 .ba(sd_ba), .addr(sd_addr), .dqm(sd_dqm), .dq(sd_data));

	// the reference: a longword per fp address, rows 0..63 of every bank and column half
	reg [31:0] refm [0:(1 << 17) - 1];
	function [16:0] ridx(input [25:2] a); ridx = {a[25], a[24:23], a[15:2]}; endfunction
	function [25:2] raddr(input [31:0] r);   // a random fp address inside the model's rows
		raddr = {r[31], r[30:29], 7'd0, r[15:2]};
	endfunction
	integer errs = 0, checks = 0;
	integer seed = 1;

	task fp_write(input [25:2] a, input [3:0] be, input [31:0] d);
		begin
			@(negedge sysclk); fpAddr = a; fpBE = be; fpWR = d; fpWE = 1; fpLine = 0; fpReq = ~fpReq;
			while (fpAck != fpReq) @(negedge sysclk);
			if (be[3]) refm[ridx(a)][31:24] = d[31:24];
			if (be[2]) refm[ridx(a)][23:16] = d[23:16];
			if (be[1]) refm[ridx(a)][15:8]  = d[15:8];
			if (be[0]) refm[ridx(a)][7:0]   = d[7:0];
		end
	endtask
	task fp_wline(input [25:2] a, input [127:0] d);
		begin
			@(negedge sysclk); fpAddr = {a[25:4], 2'b00}; fpBE = 4'b1111; fpWR = d[127:96]; fpWL = d[95:0]; fpWE = 1; fpLine = 1; fpReq = ~fpReq;
			while (fpAck != fpReq) @(negedge sysclk);
			refm[ridx({a[25:4], 2'b00})] = d[127:96]; refm[ridx({a[25:4], 2'b01})] = d[95:64];
			refm[ridx({a[25:4], 2'b10})] = d[63:32];  refm[ridx({a[25:4], 2'b11})] = d[31:0];
		end
	endtask
	task fp_read(input [25:2] a, input [8*32-1:0] what);
		reg [31:0] got;
		begin
			@(negedge sysclk); fpAddr = a; fpWE = 0; fpLine = 0; fpReq = ~fpReq;
			while (fpAck != fpReq) @(negedge sysclk);
			got = a[3] ? (a[2] ? fpRD[31:0] : fpRD[63:32]) : (a[2] ? fpRD[95:64] : fpRD[127:96]);
			checks = checks + 1;
			if (got !== refm[ridx(a)]) begin errs = errs + 1; if (errs <= 20) $display("FAIL %0s: fp read %h got %h want %h", what, {a, 2'b00}, got, refm[ridx(a)]); end
		end
	endtask
	task fp_rline(input [25:2] a, input [8*32-1:0] what);
		reg [127:0] want;
		begin
			@(negedge sysclk); fpAddr = {a[25:4], 2'b00}; fpWE = 0; fpLine = 1; fpReq = ~fpReq;
			while (fpAck != fpReq) @(negedge sysclk);
			want = {refm[ridx({a[25:4], 2'b00})], refm[ridx({a[25:4], 2'b01})], refm[ridx({a[25:4], 2'b10})], refm[ridx({a[25:4], 2'b11})]};
			checks = checks + 1;
			if (fpRD !== want) begin errs = errs + 1; if (errs <= 20) $display("FAIL %0s: fp line %h got %h want %h", what, {a[25:4], 4'd0}, fpRD, want); end
		end
	endtask
	task dm_write(input [25:2] a, input [3:0] be, input [31:0] d);
		begin
			@(negedge sysclk); dmAddr = a; dmBE = be; dmWR = d; dmWE = 1; dmLine = 0; dmReq = ~dmReq;
			while (dmAck != dmReq) @(negedge sysclk);
			if (be[3]) refm[ridx(a)][31:24] = d[31:24];
			if (be[2]) refm[ridx(a)][23:16] = d[23:16];
			if (be[1]) refm[ridx(a)][15:8]  = d[15:8];
			if (be[0]) refm[ridx(a)][7:0]   = d[7:0];
		end
	endtask
	task dm_rline(input [25:2] a, input [8*32-1:0] what);
		reg [127:0] want;
		begin
			@(negedge sysclk); dmAddr = {a[25:4], 2'b00}; dmWE = 0; dmLine = 1; dmReq = ~dmReq;
			while (dmAck != dmReq) @(negedge sysclk);
			want = {refm[ridx({a[25:4], 2'b00})], refm[ridx({a[25:4], 2'b01})], refm[ridx({a[25:4], 2'b10})], refm[ridx({a[25:4], 2'b11})]};
			checks = checks + 1;
			if (dmRD !== want) begin errs = errs + 1; if (errs <= 20) $display("FAIL %0s: dm line %h got %h want %h", what, {a[25:4], 4'd0}, dmRD, want); end
		end
	endtask
	// a chipset write: the port is sampled at the slot grid's state 0 (c_7m's rising edge), held for one 7 MHz period
	task chip_write(input [25:1] a, input l, input u, input [15:0] d);
		begin
			@(posedge c_7m); @(negedge sysclk);
			chipAddr = a; chipWR = d; chipL = !l; chipU = !u; chipRW = 0; chipDMA = 0;
			repeat (16) @(negedge sysclk);
			chipRW = 1; chipDMA = 1; chipL = 1; chipU = 1;
			repeat (4) @(negedge sysclk);
			if (u) begin if (a[1]) refm[ridx({a[25:2]})][15:8] = d[15:8]; else refm[ridx({a[25:2]})][31:24] = d[15:8]; end
			if (l) begin if (a[1]) refm[ridx({a[25:2]})][7:0]  = d[7:0];  else refm[ridx({a[25:2]})][23:16] = d[7:0]; end
		end
	endtask

	// +trace: the scheduler's state every even cycle (the first 400 after init), for a hang
	integer tr_on = 0, tr_n = 0, tr_c = 0;
	always @(posedge sysclk) if (tr_on) begin
		tr_c = tr_c + 1;
		if (tr_c % 2000 == 0 && tr_c < 40000) $display("%0t: reset %b x %0d initstate %0d init_done %b state %0d c_7m %b", $time, dut.reset, 0, dut.initstate, dut.init_done, dut.sdram_state, c_7m);
	end
	initial if ($test$plusargs("trace")) tr_on = 1;
	always @(posedge sysclk) if (tr_on && dut.init_done && !dut.sdram_state[0] && tr_n < 400) begin
		tr_n = tr_n + 1;
		$display("%0t: cur_v %b t %0d ba %0d row %h col %h open %b cas_ok %b pre_ok %b act_ok %b | sel_v %b t %0d | rb0 %b w%0d n%0d rb1 %b | p_pend %b served %b fpReq %b fpAck %b | ref %b rfc %0d | ras %0d%0d%0d%0d rp %0d%0d%0d%0d rdok %0d wrok %0d | cmd ras%b cas%b we%b",
			$time, dut.cur_v, dut.cur_t, dut.cur_ba, dut.cur_row, dut.cur_col, dut.nx_open, dut.nx_cas_ok, dut.nx_pre_ok, dut.nx_act_ok, dut.sel_v, dut.sel_t,
			dut.rb0_v, dut.rb0_wait, dut.rb0_n, dut.rb1_v, dut.p_pend, dut.p_served, fpReq, fpAck, dut.ref_due, dut.c_rfc,
			dut.c_ras[0], dut.c_ras[1], dut.c_ras[2], dut.c_ras[3], dut.c_rp[0], dut.c_rp[1], dut.c_rp[2], dut.c_rp[3], dut.c_rdok, dut.c_wrok, dut.sd_ras, dut.sd_cas, dut.sd_we);
	end
	// +rdtrace: the first fp read, every sysclk
	integer rt_on = 0, rt_n = 0;
	initial if ($test$plusargs("rdtrace")) rt_on = 1;
	always @(posedge sysclk) if (rt_on && dut.init_done && !fpWE && fpReq != fpAck && rt_n < 40) begin
		rt_n = rt_n + 1;
		$display("%0t st%0d cmd ras%b cas%b we%b dqm %b | dq %h oe_ctl %b oe_chip %b | sdata_reg %h | rb0 %b w%0d n%0d | rd_dqm %0d",
			$time, dut.sdram_state, dut.sd_ras, dut.sd_cas, dut.sd_we, dut.sd_dqm, sd_data, dut.sd_data_oe, chip.dq_oe, dut.sdata_reg, dut.rb0_v, dut.rb0_wait, dut.rb0_n, dut.rd_dqm);
	end
	integer wt_on = 0;
	always @(posedge sysclk) if (wt_on) begin
		$display("%0t st%0d ras%b cas%b we%b ba%0d a%h dqm %b dq %h oe %b | sdata %h | cur %b t%0d cas_ok %b act_ok %b pre_ok %b open %b | wv %b%b%b | rb0 %b w%0d n%0d | req %b ack %b pend %b served %b | rdok %0d wrok %0d rcd %0d",
			$time, dut.sdram_state, dut.sd_ras, dut.sd_cas, dut.sd_we, dut.sd_ba, dut.sd_addr, dut.sd_dqm, sd_data, dut.sd_data_oe, dut.sdata_reg,
			dut.cur_v, dut.cur_t, dut.nx_cas_ok, dut.nx_act_ok, dut.nx_pre_ok, dut.nx_open, dut.wv1, dut.wv2, dut.wv3, dut.rb0_v, dut.rb0_wait, dut.rb0_n,
			fpReq, fpAck, dut.p_pend, dut.p_served, dut.c_rdok, dut.c_wrok, dut.c_rcd[dut.nx_ba]);
	end
	reg [28:0] op_log [0:7]; integer op_k [0:7]; integer op_shown = 0;
	integer k, n;
	reg [31:0] r, r2;
	reg [25:2] a;
	reg [127:0] ld;
	initial begin
		for (k = 0; k < (1 << 17); k = k + 1) refm[k] = 32'd0;
		repeat (20) @(negedge sysclk); reset_n = 1;
		while (!dut.init_done) @(negedge sysclk);
		repeat (64) @(negedge sysclk);
		$display("init done at %0t; mode: burst %0d, write burst single %0d", $time, chip.mr_bl, chip.mr_wbl);
		if ($test$plusargs("wrtest")) begin
			// a write followed at once by a read of the same longword, traced every sysclk
			wt_on = 1;
			fp_write(24'h0003f04, 4'b1111, 32'h12345678);
			fp_read(24'h0003f04, "wrtest");
			fp_read(24'h0003f04, "wrtest again");
			wt_on = 0;
			$display("wrtest: %0d errors", errs); $finish;
		end
		if (chip.mr_wbl) $display("FAIL: the mode register still programs single-location writes");

		// 1. single writes with every byte-enable pattern, then every one read back
		for (k = 0; k < 240; k = k + 1) begin
			r = $random(seed); r2 = $random(seed);
			a = raddr(r);
			fp_write(a, (k < 16) ? k[3:0] : r2[3:0], r2);
		end
		for (k = 0; k < 240; k = k + 1) begin r = $random(seed); fp_read(raddr(r), "single writes"); end
		$display("1: single writes: %0d checks, %0d errors, chip %0d", checks, errs, chip.errors);

		// 2. line writes, read back as lines and as longwords, on the fp and the dm port
		for (k = 0; k < 120; k = k + 1) begin
			r = $random(seed); ld = {$random(seed), $random(seed), $random(seed), $random(seed)};
			fp_wline(raddr(r), ld);
		end
		for (k = 0; k < 120; k = k + 1) begin
			r = $random(seed); a = raddr(r);
			case (k % 3)
				0: fp_rline(a, "line writes");
				1: fp_read(a, "line writes");
				2: dm_rline(a, "line writes");
			endcase
		end
		$display("2: line writes: %0d checks, %0d errors, chip %0d", checks, errs, chip.errors);

		// 3. back-to-back line writes into one row and across banks (the second slot, the refresh in between)
		for (k = 0; k < 64; k = k + 1) begin
			ld = {$random(seed), $random(seed), $random(seed), $random(seed)};
			fp_wline({1'b0, k[7:6], 7'd0, 6'd3, k[5:0], 2'b00}, ld);
		end
		for (k = 0; k < 64; k = k + 1) fp_rline({1'b0, k[7:6], 7'd0, 6'd3, k[5:0], 2'b00}, "back-to-back lines");
		$display("3: back-to-back line writes: %0d checks, %0d errors, chip %0d", checks, errs, chip.errors);

		// 4. the dm port's single writes and the chipset port's 16-bit writes with byte selects
		for (k = 0; k < 60; k = k + 1) begin
			r = $random(seed); r2 = $random(seed);
			dm_write(raddr(r), r2[3:0] | 4'b0001, r2);
			r = $random(seed); r2 = $random(seed);
			chip_write({raddr(r), r2[4]}, r2[5] | !r2[6], r2[6], r2[31:16]);
		end
		for (k = 0; k < 120; k = k + 1) begin r = $random(seed); fp_read(raddr(r), "dm and chipset writes"); end
		$display("4: dm and chipset writes: %0d checks, %0d errors, chip %0d", checks, errs, chip.errors);

		// 5. everything mixed
		for (k = 0; k < 600; k = k + 1) begin
			r = $random(seed); r2 = $random(seed); a = raddr(r);
			op_log[k % 8] = {r2[31:29], a, 2'b00}; op_k[k % 8] = k;
			if (errs != 0 && !op_shown) begin
				op_shown = 1;
				for (n = 1; n <= 8; n = n + 1) $display("  op %0d: case %0d addr %h", op_k[(k + n) % 8], op_log[(k + n) % 8][28:26], op_log[(k + n) % 8][25:0]);
			end
			case (r2[31:29])
				0: fp_write(a, r2[3:0], $random(seed));
				1: begin ld = {$random(seed), $random(seed), $random(seed), $random(seed)}; fp_wline(a, ld); end
				2: fp_read(a, "mixed");
				3: fp_rline(a, "mixed");
				4: dm_write(a, r2[3:0] | 4'b1000, $random(seed));
				5: dm_rline(a, "mixed");
				6: chip_write({a, r2[4]}, 1'b1, r2[6], r2[31:16]);
				7: begin fp_write(a, 4'b1111, $random(seed)); fp_read(a, "mixed write-read"); end
			endcase
		end
		$display("5: mixed: %0d checks, %0d errors, chip %0d (%0d activates, %0d refreshes)", checks, errs, chip.errors, chip.acts, chip.refs);

		if (errs == 0 && chip.errors == 0) $display("PASS sdram_ctrl (%0d checks)", checks);
		else $display("FAILED sdram_ctrl (%0d data errors, %0d chip errors)", errs, chip.errors);
		$finish;
	end
endmodule
