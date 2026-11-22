// Unit test for rtl/cache_controller.sv, run against the RTL (Verilator) and
// against a Gowin netlist of the controller on its own (Icarus): see run.sh.
//
// A backing memory stands in for SDRAM: write-backs are stored per 64-byte
// line, refills return what was stored (or a pattern derived from the
// address if the line was never written). The test:
//   1. writes four words in one set (all ways), so each line is dirty;
//   2. reads five more lines in the same set, forcing every dirty line out;
//   3. reads the written words back: they must come back from memory intact;
//   4. checks a never-written line returns the pattern;
//   5. delayed-read stall: a read is presented on an enabled edge, then the
//      CPU is held by ext_ready (an I/O wait) while the next address is already
//      on the bus, for 1 and for 50 clocks; just before the first enabled edge
//      after the stall (where the BIU stores the read's data) dout must still
//      be the first read's data. Fails if the cache follows the new address
//      during an external stall (the SD SPI sequencer crash, 2026-11-14).
// Any mismatch, missing write-back or timeout ends the run with $fatal.
//
// The DDR side mimics ddr_186 + gw_sdram32: 32 words per line; on writes the
// controller takes ddr_dout three clocks after cache_read_data rises, on
// reads ddr_din arrives together with cache_write_data.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.
`timescale 1ns / 1ps
module tb_cache;
	reg clk = 0;
	always #12.346 clk = ~clk; // 40.5 MHz
`ifdef CACHE_COMMON_CLOCK
	wire ddr_clk = clk;
`else
	reg ddr_clk = 0;
	always #6.173 ddr_clk = ~ddr_clk; // 81 MHz
`endif

	reg  [24:0] addr = 0;
	reg  [31:0] din = 0;
	reg         mreq = 0;
	reg   [3:0] wmask = 0;
	reg         ext_ready = 1;	// the SoC's other CPU stall (io_ready)
	wire [31:0] dout;
	wire        ce, vga_in_cache, ddr_rd, ddr_wr;
	wire [15:0] ddr_dout;
	wire [18:0] hiaddr;
	reg         cwd = 0, crd = 0;
	reg  [15:0] ddr_din = 0;

	cache_controller dut (
		.clk(clk), .addr(addr), .dout(dout), .din(din), .mreq(mreq), .wmask(wmask), .ce(ce), .ext_ready(ext_ready),
		.cpu_speed(5'd0), .vga_addr(25'h1ffffc0), .vga_in_cache(vga_in_cache),
		.ddr_clk(ddr_clk), .ddr_din(ddr_din), .ddr_dout(ddr_dout),
		.cache_write_data(cwd), .cache_read_data(crd), .ddr_rd(ddr_rd), .ddr_wr(ddr_wr), .hiaddr(hiaddr)
	);

	// ---------------- backing memory ----------------
	reg [15:0] mem [0:(1<<15)-1];	// 1024 lines x 32 words, indexed {line[9:0], word}
	reg        written [0:1023];
	integer    i;
	initial for (i = 0; i < 1024; i = i + 1) written[i] = 0;
	function [15:0] pattern(input [18:0] line, input [4:0] w);
		pattern = {line[10:0], w} ^ 16'hA5A5;
	endfunction

	integer n_wb = 0, n_fill = 0, k;
	reg [18:0] line;
	reg  [2:0] crd_sh = 0;
	reg  [4:0] wb_k;
	always @(posedge ddr_clk) begin
		crd_sh <= {crd_sh[1:0], crd};
		if (crd_sh[1]) begin	// ddr_dout for the word whose read started 3 clocks ago
			mem[{line[9:0], wb_k}] <= ddr_dout;
			wb_k <= wb_k + 1'd1;
		end
	end

	initial forever begin
		@(posedge ddr_clk);
		if (ddr_wr) begin
			line = hiaddr; n_wb = n_wb + 1; wb_k = 0;
			if (line[18:10] != 0) $fatal(1, "write-back to line %h outside the test range", line);
			for (k = 0; k < 32; k = k + 1) begin crd <= 1; @(posedge ddr_clk); end
			crd <= 0;
			repeat (8) @(posedge ddr_clk);
			written[line[9:0]] = 1;
		end else if (ddr_rd) begin
			line = hiaddr; n_fill = n_fill + 1;
			for (k = 0; k < 32; k = k + 1) begin
				cwd <= 1;
				ddr_din <= written[line[9:0]] ? mem[{line[9:0], k[4:0]}] : pattern(line, k[4:0]);
				@(posedge ddr_clk);
			end
			cwd <= 0;
			repeat (8) @(posedge ddr_clk);
		end
	end

	// ---------------- CPU side ----------------
	task access(input [24:0] a, input [3:0] m, input [31:0] d);
		begin
			@(posedge clk); while (!ce) @(posedge clk);
			addr <= a; wmask <= m; din <= d; mreq <= 1;
			@(posedge clk); while (!ce) @(posedge clk);
			mreq <= 0; wmask <= 0;
			@(posedge clk); while (!ce) @(posedge clk);
		end
	endtask

	// all in set 0 (addr[10:6] = 0), tags differ (addr[24:11])
	localparam [24:0] A0 = 25'h0004000, A1 = 25'h0004800, A2 = 25'h0005000, A3 = 25'h0005800;
	localparam [24:0] B0 = 25'h0006000, B1 = 25'h0006800, B2 = 25'h0007000, B3 = 25'h0007800, B4 = 25'h0008000;
	reg [31:0] expect_v;
	task check(input [24:0] a, input [31:0] v);
		begin
			access(a, 4'h0, 0);
			if (dout !== v) $fatal(1, "read %h: got %h, expected %h", a, dout, v);
			$display("read %h = %h ok", a, dout);
		end
	endtask

	// read a on an enabled edge, then hold the CPU (ext_ready = 0) for n clocks
	// with the next address b already presented; check the data the BIU would
	// store on the first enabled edge after the stall
	task stall_read(input [24:0] a, input [24:0] b, input [31:0] v, input integer n);
		begin
			@(posedge clk); while (!ce) @(posedge clk);
			addr <= a; wmask <= 0; mreq <= 1;
			@(posedge clk); while (!ce) @(posedge clk);	// enabled edge: read of a issued
			ext_ready <= 0; addr <= b;			// CPU held, next fetch address on the bus
			repeat (n) @(posedge clk);
			ext_ready <= 1;
			@(negedge clk);					// just before the first enabled edge
			if (dout !== v) $fatal(1, "stall %0d: read %h returned %h (expected %h): data followed the new address", n, a, dout, v);
			$display("stall %0d clocks: read %h = %h ok", n, a, dout);
			@(posedge clk); mreq <= 0;
		end
	endtask

	initial begin
		repeat (20) @(posedge clk);
		access(A0 + 4, 4'hf, 32'hdeadbeef);
		access(A1 + 8, 4'hf, 32'h01234567);
		access(A2 + 12, 4'h3, 32'h0000cafe);	// low half only
		access(A3 + 60, 4'hf, 32'h89abcdef);	// last word of the line
		access(B0, 4'h0, 0);
		access(B1, 4'h0, 0);
		access(B2, 4'h0, 0);
		access(B3, 4'h0, 0);
		access(B4, 4'h0, 0);
		if (n_wb < 4) $fatal(1, "only %0d write-backs for 4 dirty lines", n_wb);
		check(A0 + 4, 32'hdeadbeef);
		check(A1 + 8, 32'h01234567);
		// A2+12 had only its low half written: high half is the refill pattern
		expect_v = {pattern(A2[24:6], 5'd7), 16'hcafe};
		check(A2 + 12, expect_v);
		check(A3 + 60, 32'h89abcdef);
		// a line never written returns the pattern
		check(25'h0009040, {pattern(19'h00241, 5'd1), pattern(19'h00241, 5'd0)});
		// 5. delayed-read stall (both lines are resident and different)
		access(25'h0009040, 4'hf, 32'h11112222);	// "A"
		access(25'h0009080, 4'hf, 32'h33334444);	// "B", another set
		stall_read(25'h0009040, 25'h0009080, 32'h11112222, 1);
		stall_read(25'h0009040, 25'h0009080, 32'h11112222, 50);
		stall_read(25'h0009080, 25'h0009040, 32'h33334444, 1);
		$display("PASS: %0d fills, %0d write-backs", n_fill, n_wb);
		$finish;
	end
	initial begin #5_000_000 $fatal(1, "TIMEOUT: %0d fills, %0d write-backs", n_fill, n_wb); end
endmodule
