// Behavioural stand-ins for the Gowin primitives used by the board tops,
// for Icarus simulation only (not cycle-accurate models of the silicon).
`timescale 1ns / 1ps

// rPLL: CLKOUT = 27 MHz * (FBDIV_SEL+1) / (IDIV_SEL+1); CLKOUTP shifted by
// PSDA (dynamic) or PSDA_SEL (static) x 22.5 deg; CLKOUTD = CLKOUT /
// DYN_SDIV_SEL; CLKOUTD3 = CLKOUT / 3. LOCK rises after 2 us.
// The divided outputs lag CLKOUT by DIV_DLY ns (default 4). That's a
// modelling choice, not a measurement: Gowin STA can't report the real
// CLKOUT/CLKOUTD skew (it starts a generated clock at the divider output
// with zero latency). With zero delay, divided and undivided edges land in
// the same timestep and the simulation gets scheduling races instead.
module rPLL #(
	parameter FCLKIN = "27", parameter DYN_IDIV_SEL = "false", parameter IDIV_SEL = 0,
	parameter DYN_FBDIV_SEL = "false", parameter FBDIV_SEL = 0,
	parameter DYN_ODIV_SEL = "false", parameter ODIV_SEL = 8,
	parameter PSDA_SEL = "0000", parameter DYN_DA_EN = "false", parameter DUTYDA_SEL = "1000",
	parameter CLKOUT_FT_DIR = 1'b1, parameter CLKOUTP_FT_DIR = 1'b1,
	parameter CLKOUT_DLY_STEP = 0, parameter CLKOUTP_DLY_STEP = 0,
	parameter CLKFB_SEL = "internal", parameter CLKOUT_BYPASS = "false",
	parameter CLKOUTP_BYPASS = "false", parameter CLKOUTD_BYPASS = "false",
	parameter DYN_SDIV_SEL = 2, parameter CLKOUTD_SRC = "CLKOUT",
	parameter CLKOUTD3_SRC = "CLKOUT", parameter DEVICE = "GW2AR-18C",
	parameter real START_NS = 0.0	// sim only: delay before CLKOUT starts (sets
					// this PLL's phase against the other one)
) (
	input CLKIN, CLKFB, RESET, RESET_P,
	input [5:0] FBDSEL, IDSEL, ODSEL,
	input [3:0] PSDA, DUTYDA, FDLY,
	output reg CLKOUT = 0, output reg CLKOUTP = 0,
	output reg CLKOUTD = 0, output reg CLKOUTD3 = 0,
	output reg LOCK = 0
);
	// dynamic feedback divider: 64 - FBDSEL (Gowin's encoding, prim_sim.v);
	// a change is taken at the next half period (no re-lock modelled)
	real period;
	always @* period = 1000.0 / 27.0 * (IDIV_SEL + 1) /
	                   (DYN_FBDIV_SEL == "true" ? (64 - FBDSEL) : (FBDIV_SEL + 1));
`ifndef DIV_DLY
`define DIV_DLY 4.0
`endif
	reg cd = 0, cd3 = 0;
	always @(cd)  CLKOUTD  <= #(`DIV_DLY) cd;
	always @(cd3) CLKOUTD3 <= #(`DIV_DLY) cd3;
	initial begin
		#2000 LOCK = 1;
	end
	initial begin
		#(START_NS);
		forever #(period / 2) CLKOUT = ~CLKOUT;
	end
	wire [3:0] ph = DYN_DA_EN == "true" ? PSDA : 4'd0;
	always @(CLKOUT) begin
		CLKOUTP <= #(period * ph / 16.0) CLKOUT;
	end
	integer nd = 0, n3 = 0;
	always @(posedge CLKOUT) begin
		nd = nd + 1; if (nd >= DYN_SDIV_SEL / 2) begin nd = 0; cd = ~cd; end
	end
	always @(CLKOUT) begin	// toggle every 3 half-periods = /3, 50% duty
		n3 = n3 + 1; if (n3 >= 3) begin n3 = 0; cd3 = ~cd3; end
	end
endmodule

module CLKDIV #(parameter DIV_MODE = "2", parameter GSREN = "false") (
	input HCLKIN, RESETN, CALIB, output reg CLKOUT = 0
);
	// Divide by 2 or 4: CLKOUT rises on every 2nd / 4th rising edge of
	// HCLKIN, lagging it by CLKDIV_DLY ns (default 0.1, a token insertion
	// delay so the edges don't share a timestep). Divide by 5 ("5", used for
	// the DVI pixel clock) toggles every 5 input half-periods. Held low and
	// restarted while RESETN is low. "3.5" isn't modelled.
`ifndef CLKDIV_DLY
`define CLKDIV_DLY 0.1
`endif
	localparam integer RISES  = DIV_MODE == "2" ? 1 : DIV_MODE == "4" ? 2 : 0;	// rising edges per half-period
	localparam integer HALVES = DIV_MODE == "5" ? 5 : 0;
	initial if (RISES == 0 && HALVES == 0) begin
		$display("CLKDIV sim model: DIV_MODE %s not supported", DIV_MODE);
		$finish;
	end
	integer n = 0;
	reg q = 0;
	always @(q) CLKOUT <= #(`CLKDIV_DLY) q;
	generate if (RISES != 0) begin : rises
		always @(posedge HCLKIN or negedge RESETN)
			if (!RESETN) begin n = 0; q = 0; end
			else begin n = n + 1; if (n >= RISES) begin n = 0; q = ~q; end end
	end else begin : halves
		always @(HCLKIN or negedge RESETN)
			if (!RESETN) begin n = 0; q = 0; end
			else begin n = n + 1; if (n >= HALVES) begin n = 0; q = ~q; end end
	end endgenerate
endmodule

module OSER10 #(parameter GSREN = "false", parameter LSREN = "true") (
	output Q, input D0, D1, D2, D3, D4, D5, D6, D7, D8, D9, input PCLK, FCLK, RESET
);
	assign Q = D0;
endmodule

module TLVDS_OBUF (output O, output OB, input I);
	assign O = I;
	assign OB = ~I;
endmodule

// The SoC's two VHDL blocks, stubbed: Tandy sound and the MPU-401 UART.
module sn76489_top (
	input clock_i, clock_en_i, res_n_i, ce_n_i, we_n_i,
	output ready_o, input [7:0] d_i, output [7:0] aout_o
);
	assign ready_o = 1'b1;
	assign aout_o = 8'd0;
endmodule

module gh_uart_16550 #(parameter MPU_MODE = 1'b0, parameter MPU_DIV = 3) (
	input clk, BR_clk, rst, CS, WR, input [2:0] ADD, input [7:0] D, output [7:0] RD,
	input sRX, output sTX, input RIn, CTSn, DSRn, DCDn, input DIV2,
	output TX_Full, output RX_Empty
);
	assign RD = 8'hff;
	assign sTX = 1'b1;
	assign TX_Full = 1'b0;
	assign RX_Empty = 1'b1;
endmodule
