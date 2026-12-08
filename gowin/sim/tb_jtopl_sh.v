// gw_jtopl_sh.v vs upstream jtopl_sh / jtopl_sh_rst, lockstep, outputs compared
// four times per clock. Upstream modules are renamed ref_* at run time
// (gowin/sim/run_jtopl_sh.sh), the upstream files are not changed.
// Block-RAM cases: (26,3) no reset as u_csr0..2; (18,3) reset to 0 as
// u_group0..2; (18,3) reset to all ones (not used by jtopl; covers rstval).
// Fallback cases (upstream code path): (9,3), (10,15) reset to ones.
// Stimulus: random din; enables 2..20 clocks apart with long gaps (300..900)
// and pointer wrap; asynchronous resets asserted and released between clock
// edges, enables right after a reset release; directed first-edge-after-reset.
// Power-up: the upstream no-reset shift register starts X in simulation and 0
// on the FPGA; the reference is set to 0 (explicit, as the hardware).
// Negative control: an extra replacement instance gets back-to-back enables
// and must mismatch (shows the checker sees the read-ahead limit).
`timescale 1ns/1ps
module tb_jtopl_sh;
	reg clk = 0; always #5 clk = ~clk;
	reg cen = 0, cen_fast = 0, rst = 0;
	reg [25:0] din = 0;
	wire [25:0] r0, d0; wire [17:0] r1, d1, r2, d2; wire [8:0] r3, d3; wire [9:0] r4, d4; wire [25:0] dn, rn;
	ref_jtopl_sh     #(.width(26), .stages(3))                ra (.clk(clk), .cen(cen), .din(din),        .drop(r0));
	jtopl_sh         #(.width(26), .stages(3))                da (.clk(clk), .cen(cen), .din(din),        .drop(d0));
	ref_jtopl_sh_rst #(.width(18), .stages(3), .rstval(1'b0)) rb (.rst(rst), .clk(clk), .cen(cen), .din(din[17:0]), .drop(r1));
	jtopl_sh_rst     #(.width(18), .stages(3), .rstval(1'b0)) db (.rst(rst), .clk(clk), .cen(cen), .din(din[17:0]), .drop(d1));
	ref_jtopl_sh_rst #(.width(18), .stages(3), .rstval(1'b1)) rc (.rst(rst), .clk(clk), .cen(cen), .din(din[25:8]), .drop(r2));
	jtopl_sh_rst     #(.width(18), .stages(3), .rstval(1'b1)) dc (.rst(rst), .clk(clk), .cen(cen), .din(din[25:8]), .drop(d2));
	ref_jtopl_sh     #(.width(9), .stages(3))                 rd (.clk(clk), .cen(cen), .din(din[8:0]),   .drop(r3));
	jtopl_sh         #(.width(9), .stages(3))                 dd (.clk(clk), .cen(cen), .din(din[8:0]),   .drop(d3));
	ref_jtopl_sh_rst #(.width(10), .stages(15), .rstval(1'b1)) re (.rst(rst), .clk(clk), .cen(cen), .din(din[9:0]), .drop(r4));
	jtopl_sh_rst     #(.width(10), .stages(15), .rstval(1'b1)) de (.rst(rst), .clk(clk), .cen(cen), .din(din[9:0]), .drop(d4));
	// negative control: enables on consecutive clocks
	ref_jtopl_sh     #(.width(26), .stages(3))                rf (.clk(clk), .cen(cen_fast), .din(din),   .drop(rn));
	jtopl_sh         #(.width(26), .stages(3))                df (.clk(clk), .cen(cen_fast), .din(din),   .drop(dn));
	initial begin : zero_ref   // hardware power-up of the no-reset shift registers
		integer i;
		for (i = 0; i < 26; i = i + 1) begin ra.bits[i] = 0; rf.bits[i] = 0; end
		for (i = 0; i < 9; i = i + 1) begin rd.bits[i] = 0; dd.sh.bits[i] = 0; end   // fallback is upstream code: both sides X in simulation
	end
	// structural checks: the selected branches
	initial begin
		#1;
		if ($bits(da.br.mem) == 0 || $bits(db.br.mem) == 0 || $bits(dc.br.mem) == 0) $fatal(1, "block-RAM branch not taken");
		if ($bits(dd.sh.bits) == 0 || $bits(de.sh.bits) == 0) $fatal(1, "fallback branch not taken");
	end
	integer bad = 0, badn = 0, checks = 0, cens = 0, rsts = 0, after_rst = 0, longgaps = 0, seed = 5;
	task chk; begin
		checks = checks + 1;
		if (d0 !== r0 || d1 !== r1 || d2 !== r2 || d3 !== r3 || d4 !== r4) begin
			bad = bad + 1;
			if (bad < 6) $display("%0t mismatch: %h/%h %h/%h %h/%h %h/%h %h/%h", $time, d0, r0, d1, r1, d2, r2, d3, r3, d4, r4);
		end
		if (dn !== rn) badn = badn + 1;
	end endtask
	always @(posedge clk) begin #1 chk; #2 chk; #3 chk; #3.5 chk; end
	always @(posedge rst or negedge rst) begin #0.2 chk; #0.3 chk; end
	integer gap, n, t;
	initial begin
		repeat (3) @(posedge clk);
		// directed: reset, first enable right after the release
		#2.3 rst = 1; #4 rst = 0; rsts = rsts + 1;
		@(negedge clk); din = $random(seed); cen = 1; @(negedge clk); cen = 0; after_rst = after_rst + 1; cens = cens + 1;
		for (n = 0; n < 60000; n = n + 1) begin
			t = $unsigned($random(seed)) % 100;
			gap = t < 2 ? 300 + $unsigned($random(seed)) % 600 : 2 + $unsigned($random(seed)) % 19;
			if (t < 2) longgaps = longgaps + 1;
			repeat (gap - 1) begin @(negedge clk); din = $random(seed); end
			if (($unsigned($random(seed)) % 50) == 0) begin   // async reset between clock edges
				#($unsigned($random(seed)) % 4 + 0.7) rst = 1;
				#($unsigned($random(seed)) % 7 + 1.3) rst = 0;
				rsts = rsts + 1;
				if ($unsigned($random(seed)) % 2) begin @(negedge clk); cen = 1; @(negedge clk); cen = 0; after_rst = after_rst + 1; cens = cens + 1; end
			end
			@(negedge clk); din = $random(seed); cen = 1;
			@(negedge clk); cen = 0; cens = cens + 1;
		end
		// negative control: back-to-back enables on the extra pair
		repeat (200) begin @(negedge clk); din = $random(seed); cen_fast = 1; end
		@(negedge clk); cen_fast = 0; repeat (3) @(negedge clk);
		$display("%s: %0d mismatches in %0d checks; %0d enables (%0d long gaps, %0d right after a reset), %0d async resets; negative control (back-to-back enables) mismatches: %0d (must be > 0)",
			(bad == 0 && badn > 0) ? "PASS" : "FAIL", bad, checks, cens, longgaps, after_rst, rsts, badn);
		$finish;
	end
endmodule
