// Whole OPL2: upstream jtopl (every module renamed ref_*, from rtl/jtopl/hdl
// unchanged) vs jtopl built with gowin/rtl/gw_jtopl_sh.v, same inputs, and
// snd, dout, irq_n, sample compared on every clk_cpu cycle (cycle-exact, so
// sample-exact). Clock enable as the SoC makes it (3.58 MHz out of 40.5 MHz),
// one phase at the minimum enable spacing of 2 clocks, and one with random
// spacing. Writes are single-clock chip selects at any phase of the enable,
// as the CPU makes them, address then data with the OPL2 write delays.
// Programs: melodic (9 channels, instruments, key on/off, notes),
// rhythm mode (0xBD drums), random register writes, timer writes and status
// reads; resets of the chip (the PC's reset) in the middle of sound.
// Power-up: the no-reset shift registers of both chips start at 0 as on the
// FPGA (simulation would start them X), set explicitly below.
//   gowin/sim/run_jtopl_eq.sh
`timescale 1ns/1ps
module tb_jtopl_eq;
	reg clk = 0; always #12.345 clk = ~clk;          // 40.5 MHz
	reg rst = 1, cen = 0;
	reg [7:0] din = 0; reg addr = 0, cs_n = 1, wr_n = 1;
	wire [7:0] rdout, ddout; wire rirq, dirq, rsmp, dsmp; wire signed [15:0] rsnd, dsnd;
	ref_jtopl2 r (.rst(rst), .clk(clk), .cen(cen), .din(din), .addr(addr), .cs_n(cs_n), .wr_n(wr_n),
		.dout(rdout), .irq_n(rirq), .snd(rsnd), .sample(rsmp));
	jtopl2     d (.rst(rst), .clk(clk), .cen(cen), .din(din), .addr(addr), .cs_n(cs_n), .wr_n(wr_n),
		.dout(ddout), .irq_n(dirq), .snd(dsnd), .sample(dsmp));
	// the 0-initialised hardware power-up of every no-reset shift register (jtopl_sh), both chips
	`include "tb_jtopl_eq_init.vh"
	// structural: the six block-RAM lines are the block-RAM branch in d
	initial begin
		#1;
		if ($bits(d.u_base.u_op.u_csr0.br.mem) == 0 || $bits(d.u_base.u_op.u_csr2.br.mem) == 0 ||
		    $bits(d.u_base.u_mmr.u_reg.u_reg_ch.u_group0.br.mem) == 0 || $bits(d.u_base.u_mmr.u_reg.u_reg_ch.u_group2.br.mem) == 0)
			$fatal(1, "block-RAM branch not taken");
	end
	// clock enable: 0 = SoC accumulator (358/4050), 1 = every 2nd clock, 2 = random 2..30
	integer cmode = 0, acc = 0, cgap = 0, seed = 9;
	always @(posedge clk) begin
		case (cmode)
		0: begin acc = acc + 358; if (acc >= 4050) begin acc = acc - 4050; cen <= 1; end else cen <= 0; end
		1: cen <= ~cen;
		default: begin if (cgap == 0) begin cen <= 1; cgap = 1 + $unsigned($random(seed)) % 29; end else begin cen <= 0; cgap = cgap - 1; end end
		endcase
	end
	// sample is slot[0]: high for a whole slot, so a sample is its rising edge
	reg rsmp_q = 0; always @(posedge clk) rsmp_q <= #2 rsmp;
	integer nz_ph = 0;
	integer bad = 0, cyc = 0, nz = 0, samples = 0, maxabs = 0;
	always @(posedge clk) begin
		#1;
		cyc = cyc + 1;
		if (cyc % 500000 == 0) $display("progress: cycle %0d, %0d samples, %0d mismatching", cyc, samples, bad);
		if (rsnd !== dsnd || rdout !== ddout || rirq !== dirq || rsmp !== dsmp) begin
			bad = bad + 1;
			if (bad < 8) $display("%0t mismatch snd %h/%h dout %h/%h irq %b/%b sample %b/%b", $time, dsnd, rsnd, ddout, rdout, dirq, rirq, dsmp, rsmp);
		end
		if (rsmp && !rsmp_q && !rst) begin samples = samples + 1; if (rsnd != 0) nz = nz + 1; if ((rsnd < 0 ? -rsnd : rsnd) > maxabs) maxabs = (rsnd < 0 ? -rsnd : rsnd); end
	end
	// one register write as the CPU does it: chip select for one clock, then the
	// OPL2's required delays counted in its own clock (3.3 us = 12 and 23 us = 84
	// clock enables, as a program waits with status reads); jtopl applies an
	// operator write when its slot comes round, up to 72 enables later
	integer ncen = 0; always @(posedge clk) if (cen) ncen = ncen + 1;
	task wait_cen(input integer n); integer c0; begin c0 = ncen; while (ncen < c0 + n) @(negedge clk); end endtask
	task wr(input [7:0] a, input [7:0] v); begin
		@(negedge clk); addr = 0; din = a; cs_n = 0; wr_n = 0; @(negedge clk); cs_n = 1; wr_n = 1;
		wait_cen(12); repeat ($unsigned($random(seed)) % 16) @(negedge clk);
		@(negedge clk); addr = 1; din = v; cs_n = 0; wr_n = 0; @(negedge clk); cs_n = 1; wr_n = 1;
		wait_cen(84); repeat ($unsigned($random(seed)) % 16) @(negedge clk);
	end endtask
	task rd_status; begin
		@(negedge clk); addr = 0; cs_n = 0; wr_n = 1; @(negedge clk); cs_n = 1; repeat (5) @(negedge clk);
	end endtask
	// bounded: a chip that stops producing samples fails instead of hanging the run
	task wait_samples(input integer n); integer s0, c0; begin s0 = samples; c0 = cyc;
		while (samples < s0 + n) begin @(negedge clk); if (cyc - c0 > n * 2000 + 10000) $fatal(1, "FAIL: no samples (%0d of %0d after %0d cycles)", samples - s0, n, cyc - c0); end
	end endtask
	// a simple instrument on channel c (operators per the OPL2 slot map)
	function [7:0] op1(input integer c); op1 = (c % 3) + 8 * (c / 3); endfunction
	task instrument(input integer c, input [7:0] mult, input [7:0] tl, input [7:0] ad, input [7:0] sr, input [7:0] fb, input [7:0] wv); begin
		wr(8'h20 + op1(c), mult); wr(8'h23 + op1(c), mult ^ 8'h21);
		wr(8'h40 + op1(c), tl);   wr(8'h43 + op1(c), 8'h00);
		wr(8'h60 + op1(c), ad);   wr(8'h63 + op1(c), ad ^ 8'h11);
		wr(8'h80 + op1(c), sr);   wr(8'h83 + op1(c), sr);
		wr(8'hE0 + op1(c), wv);   wr(8'hE3 + op1(c), wv ^ 8'h01);
		wr(8'hC0 + c, fb);
	end endtask
	task note(input integer c, input [9:0] fnum, input [2:0] blk, input on); begin
		wr(8'hA0 + c, fnum[7:0]); wr(8'hB0 + c, {2'b00, on, blk, fnum[9:8]});
	end endtask
	integer c, i, k, ph;
	initial begin
		repeat (40) @(negedge clk); rst = 0; repeat (40) @(negedge clk);
		for (ph = 0; ph < 3; ph = ph + 1) begin
			cmode = ph;
			// melodic: wave select on, 9 instruments, chords and notes
			wr(8'h01, 8'h20); wr(8'h08, 8'h40);
			for (c = 0; c < 9; c = c + 1) instrument(c, 8'h21 + c, 8'h10 + 2 * c, 8'hF2 - c, 8'h53 + c, {4'h0, c[2:0], 1'b0} | (c & 1), c & 3);
			for (k = 0; k < 6; k = k + 1) begin
				for (c = 0; c < 9; c = c + 1) note(c, 10'h157 + 37 * c + 11 * k, 3 + (c + k) % 3, 1);
				wait_samples(120);
				for (c = 0; c < 9; c = c + 2) note(c, 10'h157 + 37 * c + 11 * k, 3 + (c + k) % 3, 0);
				wait_samples(60);
				rd_status;
			end
			// rhythm mode: drums on and off
			wr(8'hBD, 8'h20);
			for (k = 0; k < 24; k = k + 1) begin
				wr(8'hBD, 8'h20 | (8'h1F & (k * 7 + 3)) | ((k & 1) ? 8'hC0 : 8'h00));
				wait_samples(40);
				wr(8'hBD, 8'h20);
				wait_samples(20);
			end
			wr(8'hBD, 8'h00);
			// timers + status
			wr(8'h02, 8'hF0); wr(8'h03, 8'hE0); wr(8'h04, 8'h03); wait_samples(50); rd_status;
			wr(8'h04, 8'h80); rd_status;
			// random register writes (200)
			for (i = 0; i < 200; i = i + 1) begin
				wr($random(seed), $random(seed));
				if ((i % 50) == 0) begin wait_samples(30); rd_status; end
			end
			wait_samples(80);
			// the PC's reset in the middle of sound, then sound again
			for (c = 0; c < 9; c = c + 1) note(c, 10'h200 + 5 * c, 4, 1);
			wait_samples(40);
			@(negedge clk); #3.1 rst = 1; repeat (200) @(negedge clk); #2.2 rst = 0;
			repeat (100) @(negedge clk);
			wr(8'h01, 8'h20);
			for (c = 0; c < 9; c = c + 1) begin instrument(c, 8'h01 + c, 8'h08, 8'hF4, 8'h44, 8'h0E, 0); note(c, 10'h180 + 9 * c, 4, 1); end
			wait_samples(150);
			if (nz == nz_ph) $fatal(1, "FAIL: phase %0d produced no sound", ph);
			nz_ph = nz;
			$display("phase %0d (clock enable mode %0d) done at cycle %0d: %0d mismatching cycles so far, %0d samples, %0d non-zero, peak %0d", ph, cmode, cyc, bad, samples, nz, maxabs);
		end
		$display("%s: %0d mismatching cycles in %0d; %0d samples (%0d non-zero, peak |snd| %0d)",
			(bad == 0 && nz > 3000) ? "PASS" : "FAIL", bad, cyc, samples, nz, maxabs);
		$finish;
	end
endmodule
