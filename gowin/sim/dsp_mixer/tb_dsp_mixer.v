// DSP-mapped soundwave (gowin/nano20k/experiments/dsp-soundwave.gsc): the
// GowinSynthesis netlist of sw_ctx.v (soundwave with the Nano 20K build's
// constant inputs, syn_dspstyle=dsp) against the RTL, cycle by cycle.
// Netlist side: Gowin's own primitive models (IDE/simlib/gw2a/prim_sim.v),
// flip-flops at their INIT values and DSP registers cleared through a GSR
// pulse, as configuration leaves them (the
// mixer has no reset input: power-up is its reset). Every output (laudio,
// raudio, full, dss_full) is compared with !== twice per clock, just before
// and just after the rising edge, so a value or a cycle shift is a failure
// (negative control: run.sh NEGCTL=1 must FAIL).
// Phases: power-up idle; each source alone at its extremes; Covox bytes;
// the DSS queue (status reads, byte writes, queue full); 16-bit word writes
// (queue, full flag, signed extremes); every source at once at the same
// rail (clipping both ways) and opposed; random everything. Clock enable:
// the board's 44.1 kHz, back-to-back, and random spacing.
//   gowin/sim/dsp_mixer/run.sh
`timescale 1ns/1ps
module tb_dsp_mixer;
	// Global set/reset: the FPGA asserts it during configuration, which also
	// clears the DSP registers (DOUT/A/B registers have no INIT); released
	// before the first clock edge, as configuration finishes before the clock.
	reg gsr_n = 1; initial begin #1 gsr_n = 0; #4 gsr_n = 1; end   // a real edge, after time 0
	GSR GSR (.GSRI(gsr_n));
	reg CLK = 0; always #12.345 CLK = ~CLK;
	reg clk_en = 0, we = 0, word = 0, speaker = 0, stat_rd = 0;
	reg [15:0] data = 0, opl3left = 0, opl3right = 0;
	reg [6:0] tandy7 = 0;
	reg [7:0] sb_hi = 0;
	wire rf, rd, nf, nd; wire [15:0] rl, rr, nl, nr;
	sw_ctx   r (.CLK(CLK), .clk_en(clk_en), .we(we), .word(word), .speaker(speaker), .stat_rd(stat_rd), .data(data),
		.opl3left(opl3left), .opl3right(opl3right), .tandy7(tandy7), .sb_hi(sb_hi), .full(rf), .dss_full(rd), .laudio(rl), .raudio(rr));
	g_sw_ctx n (.CLK(CLK), .clk_en(clk_en), .we(we), .word(word), .speaker(speaker), .stat_rd(stat_rd), .data(data),
		.opl3left(opl3left), .opl3right(opl3right), .tandy7(tandy7), .sb_hi(sb_hi), .full(nf), .dss_full(nd), .laudio(nl), .raudio(nr));
	integer bad = 0, cyc = 0, seed = 17, bad_l = 0, bad_r = 0, bad_f = 0, bad_d = 0;
	integer c_full = 0, c_dss = 0, c_top = 0, c_bot = 0, c_cen = 0, c_b2b = 0, c_we = 0, c_word = 0, c_stat = 0;
	reg cen_q = 0;
	// compare twice per clock: after the rising edge (registered results) and
	// just before it, after the inputs have changed on the falling edge (so an
	// output that moves a cycle early or late is caught either way)
	task cmp(input integer when); begin
		if (nl !== rl || nr !== rr || nf !== rf || nd !== rd) begin
			bad = bad + 1;
			if (nl !== rl) bad_l = bad_l + 1; if (nr !== rr) bad_r = bad_r + 1; if (nf !== rf) bad_f = bad_f + 1; if (nd !== rd) bad_d = bad_d + 1;
			if (bad <= 10) $display("%0t cycle %0d %s MISMATCH laudio %h/%h raudio %h/%h full %b/%b dss_full %b/%b (netlist/RTL)",
				$time, cyc, when ? "before edge" : "after edge", nl, rl, nr, rr, nf, rf, nd, rd);
		end
	end endtask
	always @(posedge CLK) begin
		#11 cmp(0);
		cyc = cyc + 1;
		if (rf) c_full = c_full + 1;
		if (rd) c_dss = c_dss + 1;
		if (rl == 16'hFFFF || rr == 16'hFFFF) c_top = c_top + 1;
		if (rl == 16'h0000 || rr == 16'h0000) c_bot = c_bot + 1;
	end
	always @(negedge CLK) #11 cmp(1);
	// clock enable: 0 = 44.1 kHz from 40.5 MHz (as the board), 1 = every clock, 2 = random 1..6
	integer cmode = 0, acc = 0, gap = 0;
	always @(negedge CLK) begin
		case (cmode)
		0: begin acc = acc + 441; if (acc >= 405000) begin acc = acc - 405000; clk_en = 1; end else clk_en = 0; end
		1: clk_en = 1;
		default: begin if (gap == 0) begin clk_en = 1; gap = $unsigned($random(seed)) % 6; end else begin clk_en = 0; gap = gap - 1; end end
		endcase
		if (clk_en) c_cen = c_cen + 1;
		if (clk_en && cen_q) c_b2b = c_b2b + 1;
		cen_q = clk_en;
	end
	// one CPU port strobe: one clock
	task io_we(input [15:0] d, input w); begin
		@(negedge CLK); #1 data = d; word = w; we = 1; c_we = c_we + 1; if (w) c_word = c_word + 1;
		@(negedge CLK); #1 we = 0; word = $random(seed);
	end endtask
	task stat; begin @(negedge CLK); #1 stat_rd = 1; c_stat = c_stat + 1; @(negedge CLK); #1 stat_rd = 0; end endtask
	task idle(input integer n); begin repeat (n) @(negedge CLK); end endtask
	task sources(input [15:0] ol, input [15:0] orr, input [6:0] t, input [7:0] sb, input sp); begin
		@(negedge CLK); #1 opl3left = ol; opl3right = orr; tandy7 = t; sb_hi = sb; speaker = sp;
	end endtask
	integer i, k, ph;
	reg [15:0] ext [0:5];
	initial begin
		ext[0] = 16'h7FFF; ext[1] = 16'h8000; ext[2] = 16'h0000; ext[3] = 16'hFFFF; ext[4] = 16'h0001; ext[5] = 16'h8001;
		for (ph = 0; ph < 3; ph = ph + 1) begin
			cmode = ph;
			// power-up / quiet
			idle(3000);
			// each source alone at its extremes
			for (k = 0; k < 6; k = k + 1) begin sources(ext[k], ext[5 - k], 0, 0, 0); idle(4000); end
			sources(0, 0, 7'h7F, 0, 0); idle(4000); sources(0, 0, 7'h00, 0, 0); idle(2000);
			sources(0, 0, 0, 8'h7F, 0); idle(20000); sources(0, 0, 0, 8'h80, 0); idle(20000); sources(0, 0, 0, 8'h00, 0); idle(20000);
			for (k = 0; k < 20; k = k + 1) begin sources(0, 0, 0, 0, k & 1); idle(500); end
			// Covox: bytes at the extremes, then ramps
			for (k = 0; k < 6; k = k + 1) begin io_we(ext[k], 0); idle(1500); end
			for (k = 0; k < 64; k = k + 1) begin io_we(k * 4, 0); idle(50 + $unsigned($random(seed)) % 300); end
			// DSS: status reads make the queue audible; fill it past dss_full
			stat; for (k = 0; k < 200; k = k + 1) begin io_we($random(seed), 0); if (k % 16 == 0) stat; idle($unsigned($random(seed)) % 20); end
			idle(30000);
			// 16-bit word writes: signed extremes, fill the queue past "full", drain
			for (k = 0; k < 6; k = k + 1) begin io_we(ext[k], 1); io_we(ext[5 - k], 1); idle(200); end
			for (k = 0; k < 520; k = k + 1) begin io_we(k[0] ? ext[k % 6] : $random(seed), 1); idle($unsigned($random(seed)) % 3); end
			idle(60000);
			// every source at once: positive rail, negative rail, opposed
			sources(16'h7FFF, 16'h7FFF, 7'h7F, 8'h7F, 1); for (k = 0; k < 40; k = k + 1) begin io_we(16'h7FFF, 1); idle(100); end idle(20000);
			sources(16'h8000, 16'h8000, 7'h00, 8'h80, 0); for (k = 0; k < 40; k = k + 1) begin io_we(16'h8000, 1); idle(100); end idle(20000);
			sources(16'h7FFF, 16'h8000, 7'h7F, 8'h80, 1); for (k = 0; k < 40; k = k + 1) begin io_we(k[0] ? 16'h7FFF : 16'h8000, 1); idle(100); end idle(20000);
			// random everything
			for (i = 0; i < 4000; i = i + 1) begin
				case ($unsigned($random(seed)) % 8)
				0: io_we($random(seed), 0);
				1, 2: io_we($random(seed), 1);
				3: stat;
				4: sources($random(seed), $random(seed), $random(seed), $random(seed), $random(seed));
				5: sources(ext[$unsigned($random(seed)) % 6], ext[$unsigned($random(seed)) % 6], ($random(seed) & 1) ? 7'h7F : 7'h00,
				           ($random(seed) & 1) ? 8'h7F : 8'h80, $random(seed));
				default: ;
				endcase
				idle($unsigned($random(seed)) % 60);
			end
			sources(0, 0, 0, 0, 0); idle(20000);
			$display("phase %0d (clock enable mode %0d) cycle %0d: %0d mismatches so far", ph, cmode, cyc, bad);
		end
		$display("coverage: %0d clock enables (%0d back-to-back), %0d writes (%0d word), %0d status reads; cycles with full %0d, dss_full %0d, output at top rail %0d, bottom rail %0d",
			c_cen, c_b2b, c_we, c_word, c_stat, c_full, c_dss, c_top, c_bot);
		$display("mismatching cycles by output: laudio %0d raudio %0d full %0d dss_full %0d", bad_l, bad_r, bad_f, bad_d);
		$display("%s: %0d mismatching comparisons in %0d cycles (2 per cycle)", (bad == 0 && c_full > 0 && c_dss > 0 && c_top > 0 && c_bot > 0 && c_b2b > 0) ? "PASS" : "FAIL", bad, cyc);
		$finish;
	end
endmodule
