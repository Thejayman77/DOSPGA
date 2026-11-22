// Gowin-portable replacements for the Altera dcfifo / dcfifo_mixed_widths
// wrappers in rtl/ (q16, sndfifo, qdsp, fifo). Same module names and ports.
//
// Behaviour matched to the originals:
//   - lpm_showahead = OFF: q updates on the rdclk edge where rdreq is taken.
//   - overflow/underflow checking ON: wrreq when full / rdreq when empty
//     are ignored.
//   - usedw is the low lpm_widthu bits of the fill count (Altera dcfifo
//     without add_usedw_msb_bit), so it reads 0 when completely full.
//     The SoC only compares usedw against thresholds well below full.
//   - mixed widths: the first narrow word written lands in the LSBs.
// Pointers cross clock domains as Gray code through 2-FF synchronisers.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3, same as the Next186 sources.

module gw_sync #(parameter W = 1) (
	input              clk,
	input      [W-1:0] d,
	output reg [W-1:0] q
);
	reg [W-1:0] meta;
	always @(posedge clk) begin
		meta <= d;
		q    <= meta;
	end
endmodule

// Reset synchroniser: asynchronous assert, synchronous release.
module gw_rst_sync (
	input  clk,
	input  arst,
	output rst
);
	reg [1:0] r = 2'b11;
	always @(posedge clk or posedge arst)
		if (arst) r <= 2'b11;
		else      r <= {r[0], 1'b0};
	assign rst = r[1];
endmodule

// ---------------------------------------------------------------------------
// Generic dual-clock FIFO, 2**AW words of W bits.
// ---------------------------------------------------------------------------
module gw_dcfifo #(
	parameter W  = 8,
	parameter AW = 10
) (
	input               aclr,

	input               wrclk,
	input               wrreq,
	input      [W-1:0]  data,
	output              wrfull,
	output     [AW-1:0] wrusedw,

	input               rdclk,
	input               rdreq,
	output reg [W-1:0]  q,
	output              rdempty,
	output     [AW-1:0] rdusedw
);
	function [AW:0] bin2gray(input [AW:0] b); bin2gray = b ^ (b >> 1); endfunction
	function [AW:0] gray2bin(input [AW:0] g);
		integer k;
		begin
			gray2bin[AW] = g[AW];
			for (k = AW - 1; k >= 0; k = k - 1) gray2bin[k] = gray2bin[k+1] ^ g[k];
		end
	endfunction

	reg [W-1:0] mem [0:(1<<AW)-1];
	reg [AW:0]  wbin = 0, wgray = 0;
	reg [AW:0]  rbin = 0, rgray = 0;

	wire wrst, rrst;
	gw_rst_sync wrs (.clk(wrclk), .arst(aclr), .rst(wrst));
	gw_rst_sync rrs (.clk(rdclk), .arst(aclr), .rst(rrst));

	// Flags and fill counts are registered, as in Altera's dcfifo, so they
	// don't hang a Gray decode + subtract in front of the consumer's logic.
	// Each side uses the other side's pointer as of one cycle ago, so it can
	// only see the FIFO as fuller (write side) or emptier (read side) than
	// it really is, never the reverse.

	// write side
	wire [AW:0] rgray_w;
	reg  [AW:0] rbin_w = 0;
	reg  [AW:0] wused  = 0;
	gw_sync #(AW+1) s_r2w (.clk(wrclk), .d(rgray), .q(rgray_w));
	assign wrfull  = wused[AW];
	assign wrusedw = wused[AW-1:0];

	wire        wr_ok     = wrreq && !wrfull;
	wire [AW:0] wbin_next = wbin + wr_ok;

	always @(posedge wrclk)
		if (wrst) begin
			wbin   <= 0;
			wgray  <= 0;
			rbin_w <= 0;
			wused  <= 0;
		end else begin
			if (wr_ok) mem[wbin[AW-1:0]] <= data;
			wbin   <= wbin_next;
			wgray  <= bin2gray(wbin_next);
			rbin_w <= gray2bin(rgray_w);
			wused  <= wbin_next - rbin_w;
		end

	// read side
	wire [AW:0] wgray_r;
	reg  [AW:0] wbin_r = 0;
	reg  [AW:0] rused  = 0;
	reg         empty  = 1;
	gw_sync #(AW+1) s_w2r (.clk(rdclk), .d(wgray), .q(wgray_r));
	assign rdempty = empty;
	assign rdusedw = rused[AW-1:0];

	wire        rd_ok     = rdreq && !empty;
	wire [AW:0] rbin_next = rbin + rd_ok;

	always @(posedge rdclk)
		if (rrst) begin
			rbin   <= 0;
			rgray  <= 0;
			wbin_r <= 0;
			rused  <= 0;
			empty  <= 1;
		end else begin
			if (rd_ok) q <= mem[rbin[AW-1:0]];
			rbin   <= rbin_next;
			rgray  <= bin2gray(rbin_next);
			wbin_r <= gray2bin(wgray_r);
			rused  <= wbin_r - rbin_next;
			empty  <= wbin_r == rbin_next;
		end
endmodule

// ---------------------------------------------------------------------------
// q16: RS232 receive queue, 1024 x 8.
// ---------------------------------------------------------------------------
module q16 (
	input  [7:0] data,
	input        rdclk,
	input        rdreq,
	input        wrclk,
	input        wrreq,
	output [7:0] q,
	output       rdempty,
	output       wrfull
);
	gw_dcfifo #(.W(8), .AW(10)) f (
		.aclr(1'b0),
		.wrclk(wrclk), .wrreq(wrreq), .data(data), .wrfull(wrfull), .wrusedw(),
		.rdclk(rdclk), .rdreq(rdreq), .q(q), .rdempty(rdempty), .rdusedw()
	);
endmodule

// ---------------------------------------------------------------------------
// sndfifo: 44.1 kHz stereo sample queue (port 0378h).
// GW_SNDFIFO_512 (gw_defines.v): 512 x 32, single clock, one BSRAM. Both
// sides run on clk_cpu in soundwave.v, so wrclk clocks the whole queue and
// rdclk must be the same clock. Disney Sound Source paces itself at about 90
// entries (soundwave.v dss_full) and Covox needs less; only Next186's native
// 16-bit stereo streaming used the 4096-deep queue. Visible behaviour as
// gw_dcfifo: q updates on the edge that takes rdreq, flags and counts are
// registered, writes when full and reads when empty are ignored. Counts are
// exact (no pointer-crossing lag) and read 512 when full instead of wrapping.
// Otherwise: upstream 4096 x 32 dual-clock queue.
// ---------------------------------------------------------------------------
module sndfifo (
	input  [31:0] data,
	input         rdclk,
	input         rdreq,
	input         wrclk,
	input         wrreq,
	output [31:0] q,
	output        rdempty,
	output [11:0] rdusedw,
	output [11:0] wrusedw
);
`ifdef GW_SNDFIFO_512
	reg [31:0] mem [0:511];
	reg [31:0] q_r;
	reg  [9:0] wp = 10'd0, rp = 10'd0, used = 10'd0;
	reg        empty = 1'b1;
	wire       wr_ok   = wrreq && !used[9];
	wire       rd_ok   = rdreq && !empty;
	wire [9:0] wp_next = wp + wr_ok;
	wire [9:0] rp_next = rp + rd_ok;
	always @(posedge wrclk) begin
		if (wr_ok) mem[wp[8:0]] <= data;
		// A word is read only after a clock in which empty was 0, so it was
		// written at least one clock earlier: no same-address read/write.
		if (rd_ok) q_r <= mem[rp[8:0]];
		wp    <= wp_next;
		rp    <= rp_next;
		used  <= wp_next - rp_next;
		empty <= wp_next == rp_next;
	end
	assign q       = q_r;
	assign rdempty = empty;
	assign rdusedw = {2'b00, used};
	assign wrusedw = {2'b00, used};
`else
	gw_dcfifo #(.W(32), .AW(12)) f (
		.aclr(1'b0),
		.wrclk(wrclk), .wrreq(wrreq), .data(data), .wrfull(), .wrusedw(wrusedw),
		.rdclk(rdclk), .rdreq(rdreq), .q(q), .rdempty(rdempty), .rdusedw(rdusedw)
	);
`endif
endmodule

// ---------------------------------------------------------------------------
// qdsp: CPU -> DSP32 command queue, 16 x 17.
// ---------------------------------------------------------------------------
module qdsp (
	input  [16:0] data,
	input         rdclk,
	input         rdreq,
	input         wrclk,
	input         wrreq,
	output [16:0] q,
	output        rdempty
);
	gw_dcfifo #(.W(17), .AW(4)) f (
		.aclr(1'b0),
		.wrclk(wrclk), .wrreq(wrreq), .data(data), .wrfull(), .wrusedw(),
		.rdclk(rdclk), .rdreq(rdreq), .q(q), .rdempty(rdempty), .rdusedw()
	);
endmodule

// ---------------------------------------------------------------------------
// fifo: VGA line FIFO. Write 512 x 16 (SDRAM clock), read 256 x 32 (pixel
// clock), asynchronous clear.
// ---------------------------------------------------------------------------
module fifo (
	input         aclr,
	input  [15:0] data,
	input         rdclk,
	input         rdreq,
	input         wrclk,
	input         wrreq,
	output [31:0] q,
	output        rdempty,	// JSJ: read-side empty, for the underrun counter (ddr_186.v)
	output  [8:0] wrusedw
);
	function [9:0] bin2gray10(input [9:0] b); bin2gray10 = b ^ (b >> 1); endfunction
	function [8:0] bin2gray9(input [8:0] b);  bin2gray9  = b ^ (b >> 1); endfunction
	function [9:0] gray2bin10(input [9:0] g);
		integer k;
		begin
			gray2bin10[9] = g[9];
			for (k = 8; k >= 0; k = k - 1) gray2bin10[k] = gray2bin10[k+1] ^ g[k];
		end
	endfunction
	function [8:0] gray2bin9(input [8:0] g);
		integer k;
		begin
			gray2bin9[8] = g[8];
			for (k = 7; k >= 0; k = k - 1) gray2bin9[k] = gray2bin9[k+1] ^ g[k];
		end
	endfunction

	// two 256 x 16 lanes: even 16-bit words -> lo, odd -> hi
	reg [15:0] mem_lo [0:255];
	reg [15:0] mem_hi [0:255];
	reg [9:0]  wbin = 0, wgray = 0;	// write pointer, 16-bit words
	reg [8:0]  rbin = 0, rgray = 0;	// read pointer, 32-bit words

	wire wrst, rrst;
	gw_rst_sync wrs (.clk(wrclk), .arst(aclr), .rst(wrst));
	gw_rst_sync rrs (.clk(rdclk), .arst(aclr), .rst(rrst));

	// write side, pointer in 16-bit words
	wire [8:0] rgray_w;
	gw_sync #(9) s_r2w (.clk(wrclk), .d(rgray), .q(rgray_w));
	wire [9:0] wused = wbin - {gray2bin9(rgray_w), 1'b0};
	wire       wfull = wused[9];
	assign wrusedw = wused[8:0];

	always @(posedge wrclk)
		if (wrst) begin
			wbin  <= 0;
			wgray <= 0;
		end else if (wrreq && !wfull) begin
			if (wbin[0]) mem_hi[wbin[8:1]] <= data;
			else         mem_lo[wbin[8:1]] <= data;
			wbin  <= wbin + 1'd1;
			wgray <= bin2gray10(wbin + 1'd1);
		end

	// read side, pointer in 32-bit words
	wire [9:0] wgray_r;
	gw_sync #(10) s_w2r (.clk(rdclk), .d(wgray), .q(wgray_r));
	wire [9:0] wbin_r = gray2bin10(wgray_r);
	wire [8:0] rused  = wbin_r[9:1] - rbin;
	wire       rempty = rused == 0;
	assign rdempty = rempty;

	reg [31:0] q_r;
	assign q = q_r;

	always @(posedge rdclk)
		if (rrst) begin
			rbin  <= 0;
			rgray <= 0;
		end else if (rdreq && !rempty) begin
			q_r   <= {mem_hi[rbin[7:0]], mem_lo[rbin[7:0]]};
			rbin  <= rbin + 1'd1;
			rgray <= bin2gray9(rbin + 1'd1);
		end
endmodule
