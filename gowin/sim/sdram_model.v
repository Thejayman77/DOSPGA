// Behavioural model of the Nano 20K's in-package SDRAM (4 banks x 2048 rows
// x 256 columns x 32 bits) for burst length 1 and CAS latency 3, as set by
// gowin/rtl/gw_sdram32.v. Clocked by the SDRAM clock pin; tAC 4 ns, tOH
// 2.5 ns; checks the command protocol and counts violations in `errors`.
`timescale 1ns / 1ps

module sdram_model (
	input         clk,
	input         nCS, nRAS, nCAS, nWE,
	input   [1:0] BA,
	input  [10:0] A,
	inout  [31:0] DQ,
	input   [3:0] DQM
);
	reg [31:0] mem [0:(1<<21)-1];
	integer k;
	initial for (k = 0; k < (1<<21); k = k + 1) mem[k] = 0;	// no X into the SoC
	reg  [3:0] active = 0;
	reg [10:0] arow [0:3];
	reg        mode_set = 0;
	integer    errors = 0;
	// fault-injection hooks for testbenches (off by default):
	// inj_rd_xor: XORed into the next read of word inj_rd_addr, then cleared;
	// redir_en: WRITEs to row redir_from go to row redir_to instead
	reg [20:0] inj_rd_addr = 0;
	reg [31:0] inj_rd_xor = 0;
	reg        redir_en = 0;
	reg [10:0] redir_from = 0, redir_to = 0;
	integer    redirected = 0;

	reg [31:0] dq_drv;
	reg        dq_en = 0;
	assign DQ = dq_en ? dq_drv : 32'hzzzzzzzz;

	// read pipeline: CL = 3
	reg [20:0] rq_addr [0:3];
	reg  [3:0] rq_v = 0;

	always @(posedge clk) begin
		rq_v <= {rq_v[2:0], 1'b0};
		rq_addr[1] <= rq_addr[0]; rq_addr[2] <= rq_addr[1]; rq_addr[3] <= rq_addr[2];
		if (rq_v[2]) begin	// CL edges after the READ: data out tAC later, held one clock + tOH
			#4 dq_drv = mem[rq_addr[3]] ^ (rq_addr[3] == inj_rd_addr ? inj_rd_xor : 32'h0); dq_en = 1;
			if (rq_addr[3] == inj_rd_addr) inj_rd_xor = 0;
		end
		if (!nCS) case ({nRAS, nCAS, nWE})
			3'b011: begin	// ACT
				if (active[BA]) begin $display("%t MODEL: ACT to open bank %0d", $time, BA); errors = errors + 1; end
				active[BA] <= 1; arow[BA] <= A;
			end
			3'b101: begin	// READ
				if (!active[BA]) begin $display("%t MODEL: READ closed bank", $time); errors = errors + 1; end
				if (A[10]) begin $display("%t MODEL: unexpected auto-precharge", $time); errors = errors + 1; end
				rq_addr[0] <= {arow[BA], BA, A[7:0]};
				rq_v[0] <= 1;
			end
			3'b100: begin	// WRITE
				if (!active[BA]) begin $display("%t MODEL: WRITE closed bank", $time); errors = errors + 1; end
				if (DQM != 0) begin $display("%t MODEL: WRITE with DQM set", $time); errors = errors + 1; end
				if (redir_en && arow[BA] == redir_from) begin
					mem[{redir_to, BA, A[7:0]}] <= DQ; redirected = redirected + 1;
				end else
					mem[{arow[BA], BA, A[7:0]}] <= DQ;
			end
			3'b010: begin	// PRE
				if (A[10]) active <= 0; else active[BA] <= 0;
			end
			3'b001: begin	// REF
				if (active != 0) begin $display("%t MODEL: REF with open banks", $time); errors = errors + 1; end
			end
			3'b000: begin	// MRS
				if (A != 11'h030) begin $display("%t MODEL: mode %h, expected 030", $time, A); errors = errors + 1; end
				mode_set <= 1;
			end
		endcase
	end
	// output hold: one clock + tOH after it was driven, then high-Z
	always @(posedge clk) if (dq_en && !rq_v[2]) begin #2.5 dq_en = 0; end
endmodule
