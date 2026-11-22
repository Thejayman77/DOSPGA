`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
//
// This file is part of the Next186 Soc PC project
// http://opencores.org/project,next186
//
// Filename: sound_gen.v
// Description: Part of the Next186 SoC PC project, 
//		stereo 2x16bit pulse density modulated sound generator
// 	44100 samples/sec
//		Disney Sound Source and Covox Speech compatible
// Version 1.0
// Creation date: Jan2015
//
// Author: Nicolae Dumitrache 
// e-mail: ndumitrache@opencores.org
//
/////////////////////////////////////////////////////////////////////////////////
// 
// Copyright (C) 2015 Nicolae Dumitrache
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
//////////////////////////////////////////////////////////////////////////////////
// Additional Comments: 
//
//	byte write: both channels are the same (Covox emulation), the 8bit sample value is shifted by 8, the channel selector is reset to LEFT
// word write: LEFT first, the queue is updated only after RIGHT value is written
// sample rate: 44100Hz
//////////////////////////////////////////////////////////////////////////////////
`define SPKVOL	11

module soundwave(
		input CLK,
		input clk_en,
		input [15:0]data,
		input we,
		input word,
		input speaker,
		input [15:0]cdda_l,
		input [15:0]cdda_r,
		input signed [15:0]sb_pcm,
		input [15:0]opl3left,
		input [15:0]opl3right,
		input [7:0]tandy_snd,
		output full,	// when not full, write max 2x1152 16bit samples
		output dss_full,
`ifdef GW_COVOX_DIRECT
		input stat_rd,	// JSJ: CPU read of port 0379h (DSS status)
`endif
		output [15:0] laudio,
		output [15:0] raudio,
		output reg AUDIO_L,
		output reg AUDIO_R
	);

	reg [31:0]wdata;
	reg lr = 1'b0;
	reg [2:0]write = 3'b000;
	wire qempty;
	wire [31:0]sample;
`ifdef GW_COVOX_DIRECT
	// JSJ: port 0378h serves two devices. Byte writes always enter the queue,
	// so the Disney Sound Source full flag (0379h bit6) behaves as before, but
	// what is heard depends on the program:
	// - DSS: its driver polls 0379h; within 1 s of such a read the queue is
	//   heard (6 copies per byte at 44.1 kHz = 7.35 kHz).
	// - Native 16-bit stereo word writes: the queue is heard.
	// - Otherwise Covox: a plain DAC, the last byte written is heard at once.
	//   Before, bytes were queued and the output dropped to the midpoint
	//   whenever the queue ran empty, so slow writers came out quiet and
	//   distorted and fast ones lagged and overflowed.
	// The queue output holds its last sample when empty instead of dropping.
	reg [31:0]covox_val = 32'hc000c000;
	reg [31:0]q_held = 32'hc000c000;
	reg q_pop = 1'b0;
	reg [15:0]dss_timer = 16'd0;	// 44.1 kHz periods left in DSS mode
	reg word_mode = 1'b0;
	wire fifo_audible = dss_timer != 16'd0 || word_mode;
	always @(posedge CLK) begin
		q_pop <= clk_en && !qempty;
		if (q_pop) q_held <= sample;
		if (stat_rd) dss_timer <= 16'd44100;
		else if (clk_en && dss_timer != 16'd0) dss_timer <= dss_timer - 1'b1;
		if (we) begin
			if (word) word_mode <= 1'b1;
			else begin
				word_mode <= 1'b0;
				covox_val <= {1'b1, data[7:0], 8'b00000001, data[7:0], 7'b0000000};
			end
		end
	end
	wire [31:0]sample1 = fifo_audible ? q_held : covox_val;
`else
	wire [31:0]sample1 = qempty ? 32'hc000c000 : sample;
`endif
	reg [31:0]lval = 0; 
	reg [31:0]rval = 0;
	reg [15:0]r_opl3left = 0;
	reg [15:0]r_opl3right = 0;
	wire [16:0]lmix_base = {cdda_l[15], cdda_l[15:0]} + {sample1[15], sample1[15:0]} + {r_opl3left[15], r_opl3left} + {tandy_snd, 6'd0} + (speaker << `SPKVOL); // signed mixer left
	wire [16:0]rmix_base = {cdda_r[15], cdda_r[15:0]} + {sample1[31], sample1[31:16]} + {r_opl3right[15], r_opl3right} + {tandy_snd, 6'd0} + (speaker << `SPKVOL); // signed mixer right
	// AC-couple the SB DAC BEFORE saturation. A completed DMA probe may leave
	// its last sample at a rail; post-mixer DC removal cannot undo clipped FM.
	// 44.1 kHz / (2*pi*512) ~= 13.7 Hz. Ten fractional bits keep settled
	// residual below one PCM count. Direct DAC and paused DMA remain valid.
	reg signed [25:0] sb_dc = 0;
	wire signed [25:0] sb_target = {sb_pcm,10'b0};
	wire signed [26:0] sb_error = {sb_target[25],sb_target} - {sb_dc[25],sb_dc};
	wire signed [26:0] sb_dc_next = $signed({sb_dc[25],sb_dc}) + (sb_error >>> 9);
	always @(posedge CLK)
		if(clk_en) sb_dc <= sb_dc_next[25:0];
	wire signed [16:0] sb_ac = $signed({sb_pcm[15],sb_pcm}) - $signed({sb_dc[25],sb_dc[25:10]});
	wire signed [17:0]lmix = $signed({lmix_base[16],lmix_base}) + $signed({sb_ac[16],sb_ac});
	wire signed [17:0]rmix = $signed({rmix_base[16],rmix_base}) + $signed({sb_ac[16],sb_ac});
	wire [15:0]lclamp = (~|lmix[17:15] | &lmix[17:15]) ? {!lmix[15], lmix[14:0]} : {16{!lmix[17]}}; // clamp to [-32768..32767] and add 32878
	wire [15:0]rclamp = (~|rmix[17:15] | &rmix[17:15]) ? {!rmix[15], rmix[14:0]} : {16{!rmix[17]}};
	wire lsign = lval[31:16] < lclamp;
	wire rsign = rval[31:16] < rclamp;
	wire [11:0]wrusedw;
	wire [11:0]rdusedw;
`ifdef GW_SNDFIFO_512
	// JSJ: 512-entry queue (gw_fifo.v). 03DA bit4 means "less than 64 entries
	// free"; the upstream promise of room for 1152 stereo samples is gone.
	assign full = wrusedw >= 12'd448;
`else
	assign full = wrusedw >= 12'd2940;
`endif
	assign dss_full = rdusedw > 12'd90;	// Disney sound source queue full
	assign laudio = lclamp;
	assign raudio = rclamp;

	sndfifo sndfifo_inst 
	(
		.wrclk(CLK), // input wr_clk
		.rdclk(CLK), // input rd_clk
		.data(wdata), // input [31 : 0] din
		.wrreq(|write), // input wr_en
		.rdreq(clk_en), // input rd_en
		.q(sample), // output [31 : 0] dout
		.wrusedw(wrusedw),
		.rdusedw(rdusedw),
		.rdempty(qempty) // output empty
	);


	always @(posedge CLK) begin
		r_opl3left <= opl3left;
		r_opl3right <= opl3right;

		lval <= lval - lval[31:7] + (lsign << 25);
		AUDIO_L <= lsign;

		rval <= rval - rval[31:7] + (rsign << 25);
		AUDIO_R <= rsign;
	end

	always @(posedge CLK) begin
		if(we) 
			if(word) begin
				lr <= !lr;
				write <= {2'b00, lr};
				if(lr) wdata[31:16] <= data;
				else wdata[15:0] <= data;
			end else begin
				lr <= 1'b0;		// left
				write <= 3'b110;
				wdata <= {1'b1, data[7:0], 8'b00000001, data[7:0], 7'b0000000};
			end
		else write <= write - |write;
	end


endmodule
