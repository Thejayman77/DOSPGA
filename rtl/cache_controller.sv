//////////////////////////////////////////////////////////////////////////////////
//
// This file is part of the Next186 Soc PC project
// http://opencores.org/project,next186
//
// Filename: cache_controller.v
// Description: Part of the Next186 SoC PC project, cache controller
// Version 1.0
// Creation date: Jan2012
//
// Author: Nicolae Dumitrache 
// e-mail: ndumitrache@opencores.org
//
/////////////////////////////////////////////////////////////////////////////////
// 
// Copyright (C) 2012 Nicolae Dumitrache
// 
// This source file may be used and distributed without 
// restriction provided that this copyright statement is not 
// removed from the file and that any derivative work contains 
// the original copyright notice and the associated disclaimer.
// 
// This source file is free software; you can redistribute it 
// and/or modify it under the terms of the GNU Lesser General 
// Public License as published by the Free Software Foundation;
// either version 2.1 of the License, or (at your option) any 
// later version. 
// 
// This source is distributed in the hope that it will be 
// useful, but WITHOUT ANY WARRANTY; without even the implied 
// warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR 
// PURPOSE. See the GNU Lesser General Public License for more 
// details. 
// 
// You should have received a copy of the GNU Lesser General 
// Public License along with this source; if not, download it 
// from http://www.opencores.org/lgpl.shtml 
// 
///////////////////////////////////////////////////////////////////////////////////
// Additional Comments: 
//
// preloaded with bootstrap code
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns / 1ps
`define WAYS	2	// 2^ways
`define SETS	5	// 2^sets
`define LINE	6	// 2^LINE bytes / cache line
`define ADDR	25

module cache_controller(
	// CPU side
	input clk,
	input [`ADDR-1:0]addr,
	output [31:0]dout,
	input [31:0]din,
	input mreq,
	input [3:0]wmask,
	output reg ce = 1'b1,	// clock enable for CPU
	input ext_ready,	// JSJ: the SoC's other CPU stall (io_ready): the CPU advances only on ce & ext_ready
	input [4:0] cpu_speed, // 0 - Maximum 1,2,3...15 - divide by 1,2,3...16

	// VGA snoop
	input [`ADDR-1:0] vga_addr,
	output vga_in_cache,

	// RAM side
	input ddr_clk,
	input [15:0]ddr_din,
	output reg[15:0]ddr_dout,
	input cache_write_data, // 1 when data must be written to cache, on posedge ddr_clk
	input cache_read_data, // 1 when data must be read from cache, on posedge ddr_clk
	output reg ddr_rd = 0,
	output reg ddr_wr = 0,
	output reg [`ADDR-`LINE-1:0]hiaddr
`ifdef CC_DEBUG
	,output [2:0] dbg_state, output [3:0] dbg_fit, output [3:0] dbg_free, output [3:0] dbg_cd, output [3:0] dbg_mwmask, output dbg_dirty, output dbg_mmreq, output [1:0] dbg_lru0, output dbg_rflush, output [4:0] dbg_index
`endif
`ifdef GW_DEBUG
	// JSJ: board bus-trace taps: controller state and the CPU-side RAM
	// port's enable (gowin/nano20k/bus_trace.v)
	,output [2:0] gdbg_state, output gdbg_enb
	// gdbg_vec, MSB first: STATE[2:0], ce, mmreq, hit, dirty, r_flush,
	// cache_write_data, cache_read_data, lowaddr[4:0], fit[3:0], ddr_rd,
	// ddr_wr, |mwmask, s_lowaddr5, vga_in_cache
	,output [23:0] gdbg_vec, output [24:0] gdbg_maddr
	// gdbg_dvec (lane 2 RAM = data bits 23:16), MSB first: lane-2 RAM output
	// before forwarding [7:0], dout[23:16] (forwarded, to the CPU), forwarding
	// flags lane 2, lane 3, mdin[23:16], port-B write enables lane 2, lane 3,
	// port-B clock enable, port-B address [10:0], mwmask[3:0], STATE[2:0], ce,
	// hit, cache_write_data, cache_read_data, r_flush, port-A enable,
	// port-A write, 2'b00
	,output [55:0] gdbg_dvec
`endif
`ifdef GW_WBCHECK
	// JSJ: write-back observation for gowin/rtl/gw_wbcheck.v: wbp_v marks the clock on
	// which cache_QA holds dword wbp_idx of a line being read for the SDRAM (the
	// second read of that dword, whose [31:16] ddr_dout takes as the odd word)
	,output wbp_v, output [3:0] wbp_idx, output [31:0] wbp_dw
 ,input wc_e0, input [15:0] wc_data, output [127:0] wc_report
`ifdef GW_CACHE_SHADOW
 ,output shadow_ready,output [255:0]shadow_report
`endif
`ifdef GW_WBPATH
 ,output reg wpath_v=0, output reg wpath_half=0, output reg [3:0] wpath_idx=0,
 output reg [31:0] wpath_dw=0, output reg wpath_unsafe=0, output [34:0] wpath_pattern
`endif
`endif
	);

	initial ce = 1'b1;

	reg [`ADDR-1:0]raddr;
	reg [31:0]rdin;
	reg [3:0]rwmask;
	reg rmreq;
	// JSJ: hold the request on every CPU stall, not only on the cache's own:
	// the BIU stores a read's data on its next enabled edge, so while the CPU
	// is held by ext_ready (an I/O wait, e.g. the SD SPI sequencer) the RAM
	// must keep reading the address latched on the last enabled edge.
	wire cce = ce & ext_ready;
	wire [`ADDR-1:0]maddr = cce ? addr : raddr;
	wire [31:0]mdin = cce ? din : rdin;
	wire [3:0]mwmask = cce ? wmask : rwmask;
	wire mmreq = cce ? mreq : rmreq;

	reg flushreq = 1'b0;
	reg [`WAYS+`SETS:0]flushcount = 0;
	wire r_flush = flushcount[`WAYS+`SETS];
	wire [`SETS-1:0]index = r_flush ? flushcount[`SETS-1:0] : maddr[`LINE+`SETS-1:`LINE];
	reg  [`ADDR-1:0] vga_addr_r;
	always @(posedge clk) vga_addr_r <= vga_addr;
	wire [`SETS-1:0]vga_index = vga_addr_r[`LINE+`SETS-1:`LINE];
	wire [(1<<`WAYS)-1:0]vga_fit;
	wire [(1<<`WAYS)-1:0]fit;
	wire [(1<<`WAYS)-1:0]free;
	
	// Single-writer, whole-set metadata RAMs. LRU starts {way3,way2,way1,way0}
	// = {3,2,1,0}; dirty bits start clear, matching the original boot state.
	// Each dirty entry has independent CPU and VGA asynchronous read addresses.
	reg [7:0] cache_lru_mem[0:31];
	reg [3:0] cache_dirty_mem[0:31];
	integer metadata_set;
	initial for(metadata_set=0;metadata_set<32;metadata_set=metadata_set+1)begin
		cache_lru_mem[metadata_set]=8'he4;
		cache_dirty_mem[metadata_set]=4'b0;
	end
	wire [7:0] lru_cpu=cache_lru_mem[index];
	wire [3:0] dirty_cpu=cache_dirty_mem[index];

	reg [2:0]STATE = 0;
	reg [`LINE-2:0]lowaddr = 0; //cache mem address
	reg s_lowaddr5 = 0;
	wire [31:0]cache_QA;
	wire [31:0]cache_raw_A;
	wire [7:0]l2_ramq;	// JSJ: debug, lane 2 RAM output before forwarding
	wire [3:0]lane_wr_b;	// JSJ: debug, per-lane write-first forwarding flags
	wire [`WAYS-1:0]lru[(1<<`WAYS)-1:0];
	// Share the CPU-index tag read between hit comparison and victim selection.
	wire [`ADDR-`SETS-`LINE-1:0]tag_q[0:(1<<`WAYS)-1];

	reg [4:0] ce_div;

	genvar i;
	generate
		for(i=0; i<(1<<`WAYS); i=i+1) begin: gen1
			// Separate banks give synthesis a fixed way and two read addresses.
			// Each bank has exactly one writer; victim selection still uses old tags.
			reg [`ADDR-`SETS-`LINE-1:0] tags[0:(1<<`SETS)-1];
			integer ts;
			initial for (ts=0; ts<(1<<`SETS); ts=ts+1)
				tags[ts] = (i == 0) ? 0 : (ts < 16) ? i : i-1;
			always @(posedge clk)
				if (STATE == 3'b000 && !r_flush && mmreq && !hit && fblk == i)
					tags[index] <= maddr[`ADDR-1:`LINE+`SETS];
			assign tag_q[i] = tags[index];
			assign fit[i] = ~r_flush && (tag_q[i] == maddr[`ADDR-1:`LINE+`SETS]);
			assign free[i] = r_flush ? (flushcount[`WAYS+`SETS-1:`SETS] == i) : ~|lru_cpu[i*`WAYS +: `WAYS];
			assign lru[i] = {`WAYS{fit[i]}} & lru_cpu[i*`WAYS +: `WAYS];

			assign vga_fit[i] = tags[vga_index] == vga_addr_r[`ADDR-1:`LINE+`SETS];
		end
	endgenerate

	wire hit = |fit;

	wire st0 = STATE == 3'b000;
//	assign ce = st0 && (~mreq || hit);
	wire dirty = |(free & dirty_cpu);

	wire vga_dirty = |cache_dirty_mem[vga_index] /* synthesis keep */;
	wire vga_hit = |vga_fit /* synthesis keep */;
	assign vga_in_cache = vga_dirty & vga_hit;
`ifdef GW_DEBUG
	assign gdbg_state = STATE; assign gdbg_enb = mmreq && hit && st0;
	assign gdbg_vec = {STATE, ce, mmreq, hit, dirty, r_flush, cache_write_data, cache_read_data,
	                   lowaddr, fit, ddr_rd, ddr_wr, |mwmask, s_lowaddr5, vga_in_cache};
	assign gdbg_maddr = maddr;
`endif
`ifdef CC_DEBUG
	assign dbg_state = STATE; assign dbg_fit = fit; assign dbg_free = free; assign dbg_cd = dirty_cpu;
	assign dbg_mwmask = mwmask; assign dbg_dirty = dirty; assign dbg_mmreq = mmreq; assign dbg_lru0 = lru_cpu[0 +: `WAYS]; assign dbg_rflush = r_flush; assign dbg_index = index;
`endif

	wire [`WAYS-1:0]blk = flushcount[`WAYS+`SETS-1:`SETS] | {|fit[3:2], fit[3] | fit[1]};
`ifdef GW_DEBUG
	wire [10:0] adb = {blk, ~index[`SETS-1:10-`LINE], index[10-`LINE-1:0], maddr[`LINE-1:2]};
	assign gdbg_dvec = {l2_ramq, dout[23:16], lane_wr_b[2], lane_wr_b[3], mdin[23:16],
	                    |mwmask & mwmask[2], |mwmask & mwmask[3], mmreq && hit && st0, adb, mwmask,
	                    STATE, ce, hit, cache_write_data, cache_read_data, r_flush,
	                    cache_write_data | cache_read_data, cache_write_data, 2'b00};
`endif
	wire [`WAYS-1:0]fblk = {|free[3:2], free[3] | free[1]};
	wire [`WAYS-1:0]csblk = lru[0] | lru[1] | lru[2] | lru[3];

`ifdef GW_WBCHECK
	reg wbp_rd = 0;
	reg [`LINE-2:0] wbp_la = 0;
	always @(posedge ddr_clk) begin wbp_rd <= cache_read_data; wbp_la <= lowaddr; end
	assign wbp_v = wbp_rd && wbp_la[0];	// odd word: QA = dword wbp_la[4:1], ddr_dout <= QA[31:16] now
	assign wbp_idx = wbp_la[`LINE-2:1];
	assign wbp_dw = cache_QA;
`ifdef GW_WBPATH
 wire wpath_write_now=cache_write_data || (mmreq && hit && st0 && |mwmask);
 reg wpath_write_prev=0;
 always @(posedge ddr_clk) begin
  wpath_v<=wbp_rd;wpath_half<=wbp_la[0];wpath_idx<=wbp_la[`LINE-2:1];
  `ifdef GW_WBRAW
  wpath_dw<=cache_raw_A;
`else
  wpath_dw<=cache_QA;
`endif
  wpath_write_prev<=wpath_write_now;
  wpath_unsafe<=wpath_write_prev || wpath_write_now;
 end
`endif
`endif
`ifdef SIM_CAPINJ
	// simulation-only: flip bit 21 (lane 2 bit 5) of one CPU write into the cache RAM
	// (port B) to physical byte address inj_b_addr (testbench arms inj_b_arm; once)
	reg inj_b_arm = 0, inj_b_done = 0;
	reg [`ADDR-1:0] inj_b_addr = 0;
	wire inj_b_now = inj_b_arm && !inj_b_done && mmreq && hit && st0 && mwmask[2] && maddr[`ADDR-1:2] == inj_b_addr[`ADDR-1:2];
	always @(posedge clk) if (inj_b_now) begin inj_b_done <= 1; $display("%t CAPINJ: B flip on the CPU write of %h", $time, inj_b_addr); end
	wire [31:0] mdin_x = mdin ^ (inj_b_now ? 32'h00200000 : 32'h0);
`else
	wire [31:0] mdin_x = mdin;
`endif
	always @(posedge ddr_clk) begin
		if(cache_write_data || cache_read_data) lowaddr <= lowaddr + 1'b1;
		ddr_dout <= lowaddr[0] ? cache_QA[15:0] : cache_QA[31:16];
	end

`ifdef GW_WBCHECK
`ifdef GW_WBPATH
 gw_pattern_coverage pattern_coverage(.clk(clk),.e0(wc_e0),.e0_data(wc_data),
 .en(mmreq && hit && st0),.mask(mwmask),.addr(maddr),.data(mdin_x),.metadata(wpath_pattern));
`endif
 gw_memtest_writecheck wr_check(.clk(clk), .e0(wc_e0), .e0_data(wc_data),
  .en(mmreq && hit && st0), .mask(mwmask), .addr(maddr),
  .ram_addr({blk, ~index[`SETS-1:10-`LINE], index[10-`LINE-1:0], maddr[`LINE-1:2]}),
  .data(mdin_x), .report(wc_report));
`endif
	cache cache_mem
	(
		.clock_a(ddr_clk), // input clka
		.enable_a(cache_write_data | cache_read_data), // input ena
	  	.byteena_a({lowaddr[0], lowaddr[0], ~lowaddr[0], ~lowaddr[0]}),
		.wren_a(cache_write_data), // input [0 : 0] wea
		.address_a({blk, ~index[`SETS-1:10-`LINE], index[10-`LINE-1:0], lowaddr[`LINE-2:1]}), // input [10 : 0] addra
		.data_a({ddr_din, ddr_din}), // input [31 : 0] dina
		.q_a(cache_QA), // output [31 : 0] douta
		.clock_b(clk), // input clkb
		.enable_b(mmreq && hit && st0), // input enb
		.wren_b(|mwmask),
		.byteena_b(mwmask), // input [3 : 0] web
		.address_b({blk, ~index[`SETS-1:10-`LINE], index[10-`LINE-1:0], maddr[`LINE-1:2]}), // input [10 : 0] addrb
		.data_b(mdin_x), // input [31 : 0] dinb (mdin_x = mdin except in SIM_CAPINJ simulations)
		.q_b(dout), // output [31 : 0] doutb
		.dbg_l2_ramq(l2_ramq), .dbg_wr_b(lane_wr_b), .dbg_raw_a(cache_raw_A)
`ifdef GW_CACHE_SHADOW
 ,.shadow_freeze(wc_e0 && (wc_data==16'h0bf0 || wc_data==16'h0bad || wc_data==16'h0e6e || wc_data==16'h0e7e || wc_data==16'h600d)), .shadow_ready(shadow_ready),.shadow_report(shadow_report)
`endif
	);

	// One write per complete set avoids Gowin's multi-writer RAM limitation.
	wire [3:0] dirty_set = {4{st0 && mmreq && (|mwmask)}} & fit;
	wire [3:0] dirty_clear = {4{st0 && (r_flush || (mmreq && !hit))}} & free;
	reg [7:0] lru_next;
	integer mw;
	always @* begin
		for(mw=0;mw<4;mw=mw+1)
			lru_next[mw*2 +: 2]=fit[mw] ? 2'b11 :
				lru_cpu[mw*2 +: 2] - (lru_cpu[mw*2 +: 2] > csblk);
	end
	always @(posedge clk)begin
		if(st0 && mmreq && hit)cache_lru_mem[index]<=lru_next;
		if(|(dirty_set|dirty_clear))
			cache_dirty_mem[index]<=(dirty_cpu & ~(dirty_set|dirty_clear)) | dirty_set;
	end

	always @(posedge clk) begin
		ce_div <= ce_div + 1'd1;
		if (ce_div == cpu_speed) ce_div <= 0;

		s_lowaddr5 <= lowaddr[`LINE-2];
		flushreq <= ~r_flush & (flushreq | vga_in_cache);
		if (~r_flush & vga_in_cache) flushcount[`WAYS+`SETS-1:0] <= vga_index;
		if(cce) begin
			raddr <= addr;
			rdin <= din;
			rwmask <= wmask;
			rmreq <= mreq;
		end

		case(STATE)
			3'b000: begin
				ce <= 1'b0;
				hiaddr <= dirty ? {tag_q[fblk], index} : maddr[`ADDR-1:`LINE];
				if(r_flush || (mmreq && !hit)) begin // cache miss or flush
					ddr_rd <= ~dirty & ~r_flush;
					ddr_wr <= dirty;
					STATE <= dirty ? 3'b011 : 3'b100;
				end else begin
					flushcount[`WAYS+`SETS] <= r_flush | flushreq;
					ce <= ce_div == 0;
				end
			end
			3'b011: begin	// write cache to ddr
				ddr_rd <= ~r_flush; //1'b1;
				if(s_lowaddr5) begin
					ddr_wr <= 1'b0;
					STATE <= 3'b111;
				end
			end
			3'b111: begin // read cache from ddr
				hiaddr <= maddr[`ADDR-1:`LINE];
				if(~s_lowaddr5) STATE <= 3'b100;
			end
			3'b100: begin	
				if(r_flush) begin
					flushcount[`WAYS+`SETS:`SETS] <= flushcount[`WAYS+`SETS:`SETS] + 1'b1;
					STATE <= 3'b000;
				end else if(s_lowaddr5) begin
					ddr_rd <= 1'b0;
					STATE <= 3'b101;
				end
			end
			3'b101: begin
				if(~s_lowaddr5) STATE <= 3'b000;
			end
		endcase
	end

endmodule

module seg_map(
	 input CLK,
	 input [3:0]cpuaddr,
	 output reg [8:0]cpurdata,
	 input [8:0]cpuwdata,
	 input [4:0]memaddr,
	 output [8:0]memdata,
	 input WE,
	 input [3:0]seg_addr,
	 output vga_planar_seg
    );

	// JSJ: initial loop instead of a '{...} initialiser (see cache_controller).
	// 0-11 -> 0-11 (10, 11 = VGA seg 1 and 2), 12-15 -> 18-21 (BIOS seg F -> 21),
	// 16 -> 22 (HMA), 17-31 -> 1-15 (VGA seg 1..6 and the rest).
	reg [8:0]map[0:31];
	integer mi;
	initial
		for (mi = 0; mi < 32; mi = mi + 1)
			map[mi] = mi < 12 ? mi : mi < 16 ? mi + 6 : mi == 16 ? 22 : mi - 16;
	reg [15:0]vga_seg = 16'h0000;
	assign memdata = map[memaddr];
	assign vga_planar_seg = vga_seg[seg_addr];
	
	always @(posedge CLK) begin
		if(WE) begin
			map[{1'b0, cpuaddr}] <= cpuwdata;
			vga_seg[cpuaddr] <= cpuwdata == 9'ha;
		end
		cpurdata <= map[{1'b0, cpuaddr}]; // cpuaddr is constrained at 2T multicycle, but here it should be ready after 1T!!!
	end

endmodule
