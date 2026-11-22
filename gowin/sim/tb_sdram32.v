// Simulation of gowin/rtl/gw_sdram32.v against a behavioural SDRAM model.
//   iverilog -g2005 -o tb gowin/sim/tb_sdram32.v gowin/sim/sdram_model.v gowin/rtl/gw_sdram32.v && vvp tb
// The model clocks on the inverted controller clock (the 180-degree case),
// with burst length 1, CAS latency 3, tAC 4 ns and tOH 2.5 ns. It checks
// the command protocol, and the client checks data through the same
// Next186-style interface the SoC uses, including 16-word reads that wrap
// a row end. With 180 degrees, rd_lat 0 should pass and rd_lat 1 fail.
`timescale 1ns / 1ps


module tb;
	reg clk = 0;
	always #5.05 clk = ~clk;	// 99 MHz
	wire sdram_clk = ~clk;		// 180 degrees

	reg  [1:0] cmd = 0;
	reg [22:0] addr = 0;
	reg [15:0] din = 0;
	wire [15:0] dout;
	wire rd_valid, wr_valid, init_done;
	wire [1:0] ack;
	reg  rst = 1, rd_lat = 0, stream = 0;
	wire bv; wire [31:0] beat;

	wire nCS, nRAS, nCAS, nWE, cke;
	wire [1:0] ba; wire [10:0] a; wire [31:0] dq; wire [3:0] dqm;

	SDRAM_32bit #(.INIT_WAIT(200)) dut (
		.sys_CLK(clk), .reset(rst), .rd_lat(rd_lat), .init_done(init_done),
		.dbg_stream(stream), .dbg_beat_valid(bv), .dbg_beat(beat),
		.sys_CMD(cmd), .sys_ADDR(addr), .sys_DIN(din), .sys_DOUT(dout),
		.sys_rd_data_valid(rd_valid), .sys_wr_data_valid(wr_valid), .sys_cmd_ack(ack),
		.sdr_CKE(cke), .sdr_nCS(nCS), .sdr_nRAS(nRAS), .sdr_nCAS(nCAS), .sdr_nWE(nWE),
		.sdr_BA(ba), .sdr_A(a), .sdr_DQ(dq), .sdr_DQM(dqm)
	);
	sdram_model m (.clk(sdram_clk), .nCS(nCS), .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE),
	               .BA(ba), .A(a), .DQ(dq), .DQM(dqm));

	function [15:0] pat(input [21:0] wa);
		pat = wa[15:0] ^ {wa[21:16], wa[21:12]} ^ 16'h5a5a;
	endfunction
	function [21:0] word_addr(input [20:0] ua, input [5:0] n);
		reg [7:0] c;
		begin c = ua[7:0] + n[5:1]; word_addr = {ua[20:8], c, n[0]}; end
	endfunction

	// write data: word for each wr_valid cycle, two cycles later
	reg [5:0] wcnt = 0, rcnt = 0;
	reg [20:0] base;
	reg [15:0] dn;
	integer errs = 0, nread = 0;
	always @(posedge clk) begin
		if (wr_valid) wcnt <= wcnt + 1;
		dn  <= pat(word_addr(base, wcnt));
		din <= dn;
		if (stream) begin
			if (bv) begin
				rcnt <= rcnt + 2; nread = nread + 2;
				if (beat !== {pat(word_addr(base, rcnt + 1)), pat(word_addr(base, rcnt))}) begin
					if (errs < 5) $display("%t BEAT: ua %h beat %0d got %h", $time, base, rcnt/2, beat);
					errs = errs + 1;
				end
			end
		end else if (rd_valid) begin
			rcnt <= rcnt + 1; nread = nread + 1;
			if (dout !== pat(word_addr(base, rcnt))) begin
				if (errs < 5) $display("%t DATA: ua %h word %0d got %h want %h", $time, base, rcnt, dout, pat(word_addr(base, rcnt)));
				errs = errs + 1;
			end
		end
	end

	task burst(input [1:0] c, input [20:0] ua, input integer words);
		integer n0;
		begin
			@(posedge clk); base <= ua; addr <= {2'b11, ua}; cmd <= c; wcnt <= 0; rcnt <= 0; n0 = nread;
			while (ack == 0) @(posedge clk);
			cmd <= 0;
			while (ack != 0 || rd_valid || bv) @(posedge clk);
			repeat (8) @(posedge clk);
			if (c != 2'b01 && nread - n0 != words) begin
				$display("%t COUNT: %0d words read, expected %0d", $time, nread - n0, words);
				errs = errs + 1;
			end
		end
	endtask

	integer i, pass_errs;
	initial begin
		for (pass_errs = 0; pass_errs < 2; pass_errs = pass_errs + 1) begin
			rd_lat = pass_errs;
			rst = 1; repeat (4) @(posedge clk); rst = 0;
			wait (init_done);
			errs = 0;
			// 3 rows in bank 0, a row in bank 3, same row index in two banks
			for (i = 0; i < 16; i = i + 1) burst(2'b01, i * 16, 32);	// row 0 bank 0, full row
			for (i = 0; i < 4; i = i + 1)  burst(2'b01, 21'h1FFF00 + i * 16, 32);	// top row, bank 3
			for (i = 0; i < 4; i = i + 1)  burst(2'b01, 21'h000400 + i * 16, 32);	// row 1 bank 0 (row miss)
			for (i = 0; i < 16; i = i + 1) burst(2'b11, i * 16, 32);	// back in row 0
			for (i = 0; i < 4; i = i + 1)  burst(2'b11, 21'h1FFF00 + i * 16, 32);
			for (i = 0; i < 4; i = i + 1)  burst(2'b11, 21'h000400 + i * 16, 32);
			for (i = 0; i < 16; i = i + 1) burst(2'b10, i * 16 + i, 16);	// x16 at offsets, last wraps
			burst(2'b10, 21'h0000FC, 16);	// explicit wrap: cols fc..ff then 00..03
			stream = 1;
			for (i = 0; i < 4; i = i + 1)  burst(2'b11, 21'h1FFF00 + i * 16, 32);	// back-to-back READs
			stream = 0;
			$display("rd_lat %0d: %0d data/count errors, %0d protocol errors, %0d words read",
			         rd_lat, errs, m.errors, nread);
		end
		$finish;
	end

	initial begin #20_000_000 $display("TIMEOUT"); $finish; end
endmodule
