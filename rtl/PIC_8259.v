//////////////////////////////////////////////////////////////////////////////////
//
// This file is part of the Next186 Soc PC project
// http://opencores.org/project,next186
//
// Filename: PIC_8259.v
// Description: Part of the Next186 SoC PC project, PIC controller
// Fixed-vector, edge-triggered PC master/slave PIC subset.
// Fully nested priority, masks, IRR/ISR reads and specific/non-specific EOI.
// ICW initialization/remapping, rotating priority and special modes unsupported.
// Version 1.0
// Creation date: May2012
//
// Author: Nicolae Dumitrache 
// e-mail: ndumitrache@opencores.org
//
// ISR added, switched to non-automatic end: July2021 Gyorgy Szombathelyi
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
// http://wiki.osdev.org/8259_PIC
//////////////////////////////////////////////////////////////////////////////////

`timescale 1ns / 1ps

module PIC_8259(
	input RST,
	input CS,
	input A,
	input WR,
	input [7:0]din,
	input slave,
	output wire [7:0]dout,
	output [7:0]ivect,
	input clk,		// cpu CLK
	output reg INT = 0,
	input IACK,
	input [7:0]I,	// 0:timer, 1:keyboard, 2:RTC, 3:mouse, 4: IDE0, 5: IDE1, 6: COM1, 7: Sound Blaster IRQ7
	output reg dbg_slave,
	output reg dbg_a,
	output reg dbg_wr,
	output reg [7:0] dbg_din
);

reg [7:0]ss_I = 0;
reg [7:0]s_I = 0;
reg [7:0]IMR_m = 8'hFF;
reg [7:0]IMR_s = 8'hFF;
reg [7:0]IRR = 0;
reg [7:0]ISR = 0;
reg cascade_ISR = 0; // Master IRQ2 is distinct from the slave ISR bits.
reg RIS_m = 0, RIS_s = 0; // OCW3 read selection belongs to each PIC.
reg      AEOI;

wire [7:0]IMR = {IMR_m[7],IMR_m[4],IMR_s[7:6],IMR_s[4],IMR_s[0],IMR_m[1:0]};

wire [7:0] pending = IRR & ~IMR;
wire [3:0] slave_request = {
    pending[5] && (ISR[5:2] == 0),
    pending[4] && (ISR[4:2] == 0),
    pending[3] && (ISR[3:2] == 0),
    pending[2] && !ISR[2]};
wire cascade_request = |slave_request;
wire master_high_clear = ISR[1:0] == 0;
wire cascade_allowed = master_high_clear && !cascade_ISR && !IMR_m[2];
// Use the same eligible requests for INT, vector selection and acknowledge.
// A slave in-service bit alone must not replace the master's cascade state.
wire [7:0] IRQ = {
    pending[7] && master_high_clear && !cascade_ISR && (ISR[7:6] == 0),
    pending[6] && master_high_clear && !cascade_ISR && !ISR[6],
    slave_request & {4{cascade_allowed}},
    pending[1] && (ISR[1:0] == 0),
    pending[0] && !ISR[0]};

assign dout = A ? (slave ? IMR_s : IMR_m) : slave ?
    (RIS_s ? {ISR[5:4], 1'b0, ISR[3], 3'b000, ISR[2]} :
             {IRR[5:4], 1'b0, IRR[3], 3'b000, IRR[2]}) :
    (RIS_m ? {ISR[7],2'b00,ISR[6],1'b0,cascade_ISR,ISR[1:0]} :
             {IRR[7],2'b00,IRR[6],1'b0,cascade_request,IRR[1:0]});

assign ivect = IRQ[0] ? 8'h08 :
               IRQ[1] ? 8'h09 :
               IRQ[2] ? 8'h70 :
               IRQ[3] ? 8'h74 :
               IRQ[4] ? 8'h76 :
               IRQ[5] ? 8'h77 :
               IRQ[6] ? 8'h0c :
               8'h0f; // withdrawn request: master spurious IRQ7

always @ (posedge clk) begin
	if (RST) begin
		ss_I <= 0;
		s_I <= 0;
		IMR_m <= 8'hFF;
		IMR_s <= 8'hFF;
		IRR <= 0;
		ISR <= 0;
		INT <= 0;
		RIS_m <= 0; RIS_s <= 0; cascade_ISR <= 0;
		AEOI <= 0;
	end else begin
		ss_I <= I;
		s_I <= ss_I;
		IRR <= (IRR | (~s_I & ss_I));	// front edge detection
		if(~INT) begin
            INT <= |IRQ;
		end else if(IACK) begin
			INT <= 1'b0;
			if (IRQ[0]) begin
				IRR[0] <= 0;
				ISR[0] <= !AEOI;
			end else if (IRQ[1]) begin
				IRR[1] <= 0;
				ISR[1] <= !AEOI;
			end else if (IRQ[2]) begin
				IRR[2] <= 0;
				ISR[2] <= !AEOI;
                cascade_ISR <= !AEOI;
			end else if (IRQ[3]) begin
				IRR[3] <= 0;
				ISR[3] <= !AEOI;
                cascade_ISR <= !AEOI;
			end else if (IRQ[4]) begin
				IRR[4] <= 0;
				ISR[4] <= !AEOI;
                cascade_ISR <= !AEOI;
			end else if (IRQ[5]) begin
				IRR[5] <= 0;
				ISR[5] <= !AEOI;
                cascade_ISR <= !AEOI;
			end else if (IRQ[6]) begin
				IRR[6] <= 0;
				ISR[6] <= !AEOI;
			end else if (IRQ[7]) begin
				IRR[7] <= 0;
				ISR[7] <= !AEOI;
			end
		end
		if(CS) begin
			dbg_a <= A;
			dbg_wr <= WR;
			dbg_slave <= slave;
		end
		if(CS & WR) begin
			dbg_din <= din;
			if (!A) begin
				if (!din[4]) begin
					// OCW
					if (!din[3]) begin
						// OCW2
						if (din[5]) begin
                            // OCW2 SL selects a specific level on this PIC.
                            if (din[6]) begin
                                if (slave) case (din[2:0])
                                    0: ISR[2] <= 0;
                                    4: ISR[3] <= 0;
                                    6: ISR[4] <= 0;
                                    7: ISR[5] <= 0;
                                    default: begin end
                                endcase
                                else case (din[2:0])
                                    0: ISR[0] <= 0;
                                    1: ISR[1] <= 0;
                                    2: cascade_ISR <= 0;
                                    4: ISR[6] <= 0;
                                    7: ISR[7] <= 0;
                                    default: begin end
                                endcase
                            end else if (slave) begin
                                if (ISR[2]) ISR[2] <= 0;
                                else if (ISR[3]) ISR[3] <= 0;
                                else if (ISR[4]) ISR[4] <= 0;
                                else if (ISR[5]) ISR[5] <= 0;
                            end else begin
                                if (ISR[0]) ISR[0] <= 0;
                                else if (ISR[1]) ISR[1] <= 0;
                                else if (cascade_ISR) cascade_ISR <= 0;
                                else if (ISR[6]) ISR[6] <= 0;
                                else if (ISR[7]) ISR[7] <= 0;
                            end
						end
					end else begin
						// OCW3
						if (din[1]) begin
                            if (slave) RIS_s <= din[0]; else RIS_m <= din[0];
                        end
					end
				end else begin
					// ICW
				end
			end else begin
				// OCW1
				if(slave) IMR_s <= din; else IMR_m <= din;
			end
		end
	end
end

endmodule


