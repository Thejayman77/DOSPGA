// Gowin-portable replacements for the Altera altsyncram wrappers in rtl/.
// Same module names and ports, so the Next186 SoC sources are used unmodified.
//
// All originals use registered inputs and unregistered outputs, i.e. a
// plain synchronous RAM with 1-cycle read latency, and write-first
// (new data) read-during-write on the same port. Mixed-width ports follow
// Altera's convention: the lowest narrow address maps to the LSBs of the
// wide word. Wide/mixed memories are split into byte or halfword lanes so
// each lane is a simple pattern that infers cleanly to Gowin BSRAM.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3, same as the Next186 sources.

// Init files: Gowin resolves $readmemh names relative to the source file's
// folder, not the build folder, so the build scripts write gw_init.v with
// absolute paths to the generated .hex files. These fallbacks are only for
// other tools.
`ifndef GW_HEX_CACHE0
`define GW_HEX_CACHE0 "cache_bootload0.hex"
`define GW_HEX_CACHE1 "cache_bootload1.hex"
`define GW_HEX_CACHE2 "cache_bootload2.hex"
`define GW_HEX_CACHE3 "cache_bootload3.hex"
`define GW_HEX_FONT   "font.hex"
`endif

// ---------------------------------------------------------------------------
// Generic true dual-port RAM, independent clocks, write-first per port.
//
// Gowin's true dual-port BSRAM (DPB) supports only "normal" and
// "write-through" modes, and synthesis doesn't always infer write-through
// from the textbook template (it picked read-before-write on the cache's
// port B, which P&R rejects). So the array is written in normal mode, where
// the output isn't updated on a write, and write-first is rebuilt outside
// it: after a write the port shows the registered write data.
// ---------------------------------------------------------------------------
module gw_tdp_ram #(
	parameter AW = 10,
	parameter DW = 8,
	parameter INIT = ""
) (
	input           clk_a,
	input           ce_a,
	input           we_a,
	input  [AW-1:0] addr_a,
	input  [DW-1:0] din_a,
	output [DW-1:0] q_a,

	input           clk_b,
	input           ce_b,
	input           we_b,
	input  [AW-1:0] addr_b,
	input  [DW-1:0] din_b,
	output [DW-1:0] q_b,
	// debug (unconnected except in the cache's bus-trace build): the RAM's own
	// port-B output and the write-first forwarding flag
	output [DW-1:0] dbg_ram_qb,
	output          dbg_wr_b,
	output [DW-1:0] dbg_ram_qa
);
	reg [DW-1:0] mem [0:(1<<AW)-1];

	initial if (INIT != "") $readmemh(INIT, mem);

	reg [DW-1:0] ram_qa, ram_qb, wd_a, wd_b;
	reg          wr_a = 0, wr_b = 0;

	always @(posedge clk_a)
		if (ce_a) begin
			if (we_a) mem[addr_a] <= din_a;
			else      ram_qa <= mem[addr_a];
			wr_a <= we_a;
			wd_a <= din_a;
		end

	always @(posedge clk_b)
		if (ce_b) begin
			if (we_b) mem[addr_b] <= din_b;
			else      ram_qb <= mem[addr_b];
			wr_b <= we_b;
			wd_b <= din_b;
		end

	assign q_a = wr_a ? wd_a : ram_qa;
	assign q_b = wr_b ? wd_b : ram_qb;
	assign dbg_ram_qa = ram_qa;
	assign dbg_ram_qb = ram_qb;
	assign dbg_wr_b = wr_b;
endmodule

// Cache-only common-clock adapter: exclusive logical ports share one physical
// single-port RAM. No added request latency. Saved raw results preserve each
// logical port's hold semantics when the physical output serves the other port.
// Simultaneous requests are unsupported and checked in simulation.
module gw_cache_sp_lane #(parameter AW=11,DW=8,INIT="") (
 input clk_a,ce_a,we_a,input[AW-1:0]addr_a,input[DW-1:0]din_a,output[DW-1:0]q_a,
 input clk_b,ce_b,we_b,input[AW-1:0]addr_b,input[DW-1:0]din_b,output[DW-1:0]q_b,
 output[DW-1:0]dbg_ram_qa,dbg_ram_qb,output dbg_wr_b
);
 reg[DW-1:0]mem[0:(1<<AW)-1];
 initial if(INIT!="")$readmemh(INIT,mem);
 wire en=ce_a|ce_b;
 // Ports are exclusive when enabled. Select A explicitly so the late
 // CPU hit/enable does not also select every RAM address and data bit.
 wire we=ce_a?we_a:we_b;
 wire[AW-1:0]addr=ce_a?addr_a:addr_b;
 wire[DW-1:0]din=ce_a?din_a:din_b;
 reg[DW-1:0]raw,saved_a,saved_b,wd_a,wd_b;
 reg owner=0,read_valid=0,wr_a=0,wr_b=0;
 // One read register and one write process: infer SP, not DPB.
 always @(posedge clk_a) if(en) begin
  if(we)mem[addr]<=din;
  else raw<=mem[addr];
 end
 always @(posedge clk_a)begin
  if(read_valid)begin
   if(owner)saved_b<=raw;else saved_a<=raw;
  end
  read_valid<=en&&!we;
  if(en)owner<=ce_b;
  if(ce_a)begin wr_a<=we_a;wd_a<=din_a;end
  if(ce_b)begin wr_b<=we_b;wd_b<=din_b;end
 end
 assign dbg_ram_qa=read_valid&&!owner?raw:saved_a;
 assign dbg_ram_qb=read_valid&&owner?raw:saved_b;
 assign q_a=wr_a?wd_a:dbg_ram_qa;
 assign q_b=wr_b?wd_b:dbg_ram_qb;
 assign dbg_wr_b=wr_b;
 // synthesis translate_off
 always @(posedge clk_a)begin
  if(ce_a&&ce_b)$fatal(1,"cache SP adapter: overlapping logical ports");
  if(clk_b!==1'b1)$fatal(1,"cache SP adapter requires a common clock");
 end
 // synthesis translate_on
endmodule

// ---------------------------------------------------------------------------
// Generic simple dual-port RAM: one write port, one read port with enable.
// ---------------------------------------------------------------------------
module gw_sdp_ram #(
	parameter AW = 10,
	parameter DW = 16
) (
	input               wclk,
	input               we,
	input      [AW-1:0] waddr,
	input      [DW-1:0] din,

	input               rclk,
	input               re,
	input      [AW-1:0] raddr,
	output reg [DW-1:0] q
);
	reg [DW-1:0] mem [0:(1<<AW)-1];

	always @(posedge wclk)
		if (we) mem[waddr] <= din;

	always @(posedge rclk)
		if (re) q <= mem[raddr];
endmodule

// ---------------------------------------------------------------------------
// cache: 2048 x 32 true dual-port, byte enables, clock enables, two clocks.
// Initialised with the SD-card bootloader (gowin/init/cache_bootload*.hex).
// ---------------------------------------------------------------------------
module cache (
	input  [10:0] address_a,
	input  [10:0] address_b,
	input   [3:0] byteena_a,
	input   [3:0] byteena_b,
	input         clock_a,
	input         clock_b,
	input  [31:0] data_a,
	input  [31:0] data_b,
	input         enable_a,
	input         enable_b,
	input         wren_a,
	input         wren_b,
	output [31:0] q_a,
	output [31:0] q_b,
	output  [7:0] dbg_l2_ramq,	// lane 2 RAM output (before forwarding)
	output  [3:0] dbg_wr_b,		// per-lane forwarding flags
	output [31:0] dbg_raw_a // observation only, before forwarding
`ifdef GW_CACHE_SHADOW
 ,input shadow_freeze,output shadow_ready,output [255:0]shadow_report
`endif
);
	wire [31:0] ramq_all;
`ifdef GW_CACHE_SHADOW
 gw_cache_shadow shadow(.clk(clock_a),.ea(enable_a),.eb(enable_b),.wa(wren_a),.wb(wren_b),
 .ma(byteena_a),.mb(byteena_b),.aa(address_a),.ab(address_b),.da(data_a),.db(data_b),
 .raw_a(dbg_raw_a),.raw_b(ramq_all),.freeze(shadow_freeze),.ready(shadow_ready),.report(shadow_report));
`endif
	assign dbg_l2_ramq = ramq_all[23:16];
	genvar i;
	generate for (i = 0; i < 4; i = i + 1) begin : lane
`ifdef GW_CACHE_SP
		gw_cache_sp_lane #(
`else
		gw_tdp_ram #(
`endif
			.AW(11), .DW(8),
			.INIT(i == 0 ? `GW_HEX_CACHE0 :
			      i == 1 ? `GW_HEX_CACHE1 :
			      i == 2 ? `GW_HEX_CACHE2 : `GW_HEX_CACHE3)
		) ram (
			.clk_a(clock_a), .ce_a(enable_a), .we_a(wren_a & byteena_a[i]),
			.addr_a(address_a), .din_a(data_a[8*i +: 8]), .q_a(q_a[8*i +: 8]),
			.clk_b(clock_b), .ce_b(enable_b), .we_b(wren_b & byteena_b[i]),
			.addr_b(address_b), .din_b(data_b[8*i +: 8]), .q_b(q_b[8*i +: 8]),
			.dbg_ram_qb(ramq_all[8*i +: 8]), .dbg_wr_b(dbg_wr_b[i]),
			.dbg_ram_qa(dbg_raw_a[8*i +: 8])
		);
	end endgenerate
endmodule

// ---------------------------------------------------------------------------
// sr_font: 4096 x 8 true dual-port, initialised with the VGA text font.
// ---------------------------------------------------------------------------
module sr_font (
	input  [11:0] address_a,
	input  [11:0] address_b,
	input         clock_a,
	input         clock_b,
	input   [7:0] data_a,
	input   [7:0] data_b,
	input         wren_a,
	input         wren_b,
	output  [7:0] q_a,
	output  [7:0] q_b
);
	gw_tdp_ram #(.AW(12), .DW(8), .INIT(`GW_HEX_FONT)) ram (
		.clk_a(clock_a), .ce_a(1'b1), .we_a(wren_a),
		.addr_a(address_a), .din_a(data_a), .q_a(q_a),
		.clk_b(clock_b), .ce_b(1'b1), .we_b(wren_b),
		.addr_b(address_b), .din_b(data_b), .q_b(q_b)
	);
endmodule

// ---------------------------------------------------------------------------
// DAC_SRAM: VGA palette. Port A 1024 x 8, port B 256 x 32 (mixed width).
// Byte n of port-B word k is port-A address 4k+n.
// ---------------------------------------------------------------------------
module DAC_SRAM (
	input   [9:0] address_a,
	input   [7:0] address_b,
	input         clock_a,
	input         clock_b,
	input   [7:0] data_a,
	input  [31:0] data_b,
	input         wren_a,
	input         wren_b,
	output  [7:0] q_a,
	output [31:0] q_b
);
	wire [7:0] qa_lane [0:3];
	reg  [1:0] lane_sel_a;

	always @(posedge clock_a) lane_sel_a <= address_a[1:0];
	assign q_a = qa_lane[lane_sel_a];

	genvar i;
	generate for (i = 0; i < 4; i = i + 1) begin : lane
		gw_tdp_ram #(.AW(8), .DW(8)) ram (
			.clk_a(clock_a), .ce_a(1'b1), .we_a(wren_a && address_a[1:0] == i),
			.addr_a(address_a[9:2]), .din_a(data_a), .q_a(qa_lane[i]),
			.clk_b(clock_b), .ce_b(1'b1), .we_b(wren_b),
			.addr_b(address_b), .din_b(data_b[8*i +: 8]), .q_b(q_b[8*i +: 8])
		);
	end endgenerate
endmodule

// ---------------------------------------------------------------------------
// instrmem: DSP32 program memory, 1024 x 16, single clock, read enable.
// ---------------------------------------------------------------------------
module instrmem (
	input         clock,
	input  [15:0] data,
	input   [9:0] rdaddress,
	input         rden,
	input   [9:0] wraddress,
	input         wren,
	output [15:0] q
);
	gw_sdp_ram #(.AW(10), .DW(16)) ram (
		.wclk(clock), .we(wren), .waddr(wraddress), .din(data),
		.rclk(clock), .re(rden), .raddr(rdaddress), .q(q)
	);
endmodule

// ---------------------------------------------------------------------------
// datamem16: DSP32 data memory. Write 256 x 32, read 512 x 16, two clocks.
// Read address 2k returns bits [15:0] of written word k, 2k+1 bits [31:16].
// ---------------------------------------------------------------------------
module datamem16 (
	input  [31:0] data,
	input   [8:0] rdaddress,
	input         rdclock,
	input   [7:0] wraddress,
	input         wrclock,
	input         wren,
	output [15:0] q
);
	wire [15:0] q_lo, q_hi;
	reg         sel_hi;

	always @(posedge rdclock) sel_hi <= rdaddress[0];
	assign q = sel_hi ? q_hi : q_lo;

	gw_sdp_ram #(.AW(8), .DW(16)) lo (
		.wclk(wrclock), .we(wren), .waddr(wraddress), .din(data[15:0]),
		.rclk(rdclock), .re(1'b1), .raddr(rdaddress[8:1]), .q(q_lo)
	);
	gw_sdp_ram #(.AW(8), .DW(16)) hi (
		.wclk(wrclock), .we(wren), .waddr(wraddress), .din(data[31:16]),
		.rclk(rdclock), .re(1'b1), .raddr(rdaddress[8:1]), .q(q_hi)
	);
endmodule
