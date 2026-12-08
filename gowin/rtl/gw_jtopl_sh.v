// DOSPGA replacements for jtopl's jtopl_sh and jtopl_sh_rst (rtl/jtopl/hdl,
// upstream, unchanged). REJECTED EXPERIMENT, not in the build: 79 CLS for 6
// BSRAMs (ROADMAP RESOURCE PASS step 2, gowin/runs/20261201-opl-bsram).
//
// Every instance keeps the upstream per-bit shift register (the generate
// "else" branches below are the upstream bodies, verbatim) except the
// 3-stage lines at least 12 bits wide: jtopl_op's u_csr0..2 (26 bits) and
// jtopl_reg_ch's u_group0..2 (18 bits, reset). Those cost 36 distributed RAMs
// and ~140 registers as shift registers; here each is one block RAM.
//
// Block-RAM delay line, cycle-exact with the shift register:
//   enable k writes din to slot k mod 3. After enable k the shift register's
//   drop is din(k-2), which sits in slot (k+1) mod 3, written two enables
//   earlier and not touched by enable k. So that slot is read ahead (one
//   clock after the previous enable is enough) and the drop register loads
//   it on the enable edge: drop changes on the same edge as bits[stages-1].
//   Requires at least 2 clocks between enables (jtopl: cen_opl2 every ~11
//   clk_cpu, cenop slower); gowin/sim/tb_jtopl_sh.v checks it and shows the
//   back-to-back case failing.
//   Reset (jtopl_sh_rst): asynchronous, as upstream: drop = rstval at once,
//   slot valid flags cleared, so a slot reads as rstval until written again
//   (no stale prefetched data after reset).
//   Power-up: block RAM and drop start at 0, as the hardware shift register
//   does (Gowin flip-flops/SSRAM start at 0; the simulation's X differs).
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3 (jtopl: Jose Tejada Gomez, GPLv3).

module jtopl_sh #(parameter width=5, stages=24 )
(
	input 				clk,
	input				cen,
	input	[width-1:0]	din,
   	output	[width-1:0]	drop
);
generate
if (stages == 3 && width >= 12) begin: br
	(* syn_ramstyle = "block_ram" *) reg [width-1:0] mem [0:3];
	integer k;
	initial for (k = 0; k < 4; k = k + 1) mem[k] = {width{1'b0}};
	reg  [1:0]       wa = 2'd0;                 // slot for the next enable
	wire [1:0]       ra = wa == 2'd2 ? 2'd0 : wa + 2'd1;   // its drop: slot (k+1) mod 3
	reg  [width-1:0] q = {width{1'b0}};          // read ahead
	reg  [width-1:0] d = {width{1'b0}};
	always @(posedge clk) begin
		q <= mem[ra];
		if (cen) begin
			mem[wa] <= din;
			wa <= ra;
			d <= q;
		end
	end
	assign drop = d;
end else begin: sh
reg [stages-1:0] bits[width-1:0];

genvar i;
	for (i=0; i < width; i=i+1) begin: bit_shifter
		always @(posedge clk) if(cen) begin
			bits[i] <= {bits[i][stages-2:0], din[i]};
		end
		assign drop[i] = bits[i][stages-1];
	end
end
endgenerate
endmodule

module jtopl_sh_rst #(parameter width=5, stages=18, rstval=1'b0 )
(
	input					rst,
	input 					clk,
	input					cen,
	input		[width-1:0]	din,
   	output		[width-1:0]	drop
);
generate
if (stages == 3 && width >= 12) begin: br
	(* syn_ramstyle = "block_ram" *) reg [width-1:0] mem [0:3];
	integer k;
	initial for (k = 0; k < 4; k = k + 1) mem[k] = {width{1'b0}};
	reg  [1:0]       wa = 2'd0;
	wire [1:0]       ra = wa == 2'd2 ? 2'd0 : wa + 2'd1;
	reg  [width-1:0] q = {width{1'b0}};
	reg  [2:0]       v = 3'd0;                   // slot written since reset
	reg  [width-1:0] d = {width{rstval}};
	always @(posedge clk) q <= mem[ra];
	always @(posedge clk) if (cen) mem[wa] <= din;
	always @(posedge clk, posedge rst)
		if (rst) begin
			wa <= 2'd0;
			v  <= 3'd0;
			d  <= {width{rstval}};
		end else if (cen) begin
			v[wa] <= 1'b1;
			wa <= ra;
			d <= v[ra] ? q : {width{rstval}};
		end
	assign drop = d;
end else begin: sh
reg [stages-1:0] bits[width-1:0];

genvar i;
integer k;
initial
	for (k=0; k < width; k=k+1) begin
		bits[k] = { stages{rstval}};
	end

	for (i=0; i < width; i=i+1) begin: bit_shifter
		always @(posedge clk, posedge rst)
			if( rst ) begin
				bits[i] <= {stages{rstval}};
			end else if(cen) begin
				bits[i] <= {bits[i][stages-2:0], din[i]};
			end
		assign drop[i] = bits[i][stages-1];
	end
end
endgenerate
endmodule
