// SDRAM controller for the Tang Nano 20K's in-package SDRAM (GW2AR-18:
// 64 Mbit, 32-bit, 4 banks x 2048 rows x 256 columns), presenting the same
// system-side interface as Next186's SDRAM_16bit (rtl/sdram.v).
//
// System side, as in the original:
//   sys_ADDR is in units of 2 words (32 bits) = one column here. A row is
//   256 columns = 512 words, the same as MiST's 16-bit chip, so Next186's
//   "row size = 512 words" logic still holds. {row, bank, column} =
//   sys_ADDR[20:10], [9:8], [7:0]; bits [22:21] are ignored (8 MB, not 32).
//   sys_CMD 01 = write 32 words, 10 = read 16 words, 11 = read 32 words.
//   Bursts wrap within the row, like the original's full-page bursts.
//   sys_cmd_ack holds the command while it runs.
//   Writes: sys_wr_data_valid is high for 32 cycles; the word for each
//   valid cycle is taken from sys_DIN two cycles later (same as the original).
//   Reads: sys_rd_data_valid is high for 16 or 32 consecutive cycles with
//   one word per cycle on sys_DOUT. Consumers key on valid, so the start
//   latency may differ from the original controller.
//   Words within a 32-bit column: even word in [15:0], odd in [31:16].
//
// SDRAM side: burst length 1, CAS latency 3. A burst becomes one READ or
// WRITE command every 2 cycles, each moving 2 words, so data rates match
// the 1 word/cycle system side with no buffering. Rows are left open
// between commands; refresh precharges all banks.
//
// rd_lat picks the cycle that captures read data: 0 = CL+1 clocks after
// the READ, 1 = CL+2. Which one works depends on the SDRAM clock phase;
// gowin/sdram_test sweeps both.
//
// dbg_stream (test only, tie to 0): reads issue a READ every cycle instead
// of every other, and the raw 32-bit beats come out on dbg_beat. With
// READs every other cycle the data lines float between beats and keep the
// last value, so a late capture point can pass by luck; back-to-back reads
// keep the bus driven, so only a truly valid capture point passes.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module SDRAM_32bit #(
	parameter CL        = 3,
	parameter T_RP      = 2,	// 15 ns
	parameter T_RCD     = 2,	// 15 ns
	parameter T_RC      = 7,	// 60 ns (refresh to anything)
	parameter T_WR      = 2,
	parameter T_MRD     = 2,
`ifdef GW_DIAG37125
	parameter REF_INT   = 275, // preserve nominal 7.407 us refresh timer
`else
	parameter REF_INT   = 300,	// cycles between refreshes: <= 7.5 us down to 40 MHz
`endif
	parameter INIT_WAIT = 20000	// power-up wait, >= 200 us
) (
	input             sys_CLK,
	input             reset,		// synchronous; re-runs the init sequence
	input             rd_lat,
	input             dbg_stream,
	output reg        dbg_beat_valid = 0,
	output reg [31:0] dbg_beat,
	output reg        init_done = 0,

	input       [1:0] sys_CMD,
	input      [22:0] sys_ADDR,
	input      [15:0] sys_DIN,
	output reg [15:0] sys_DOUT,
	output reg        sys_rd_data_valid = 0,
	output reg        sys_wr_data_valid = 0,
	output reg  [1:0] sys_cmd_ack = 0,

	output            sdr_CKE,
	output            sdr_nCS,
	output            sdr_nRAS,
	output            sdr_nCAS,
	output            sdr_nWE,
	output reg  [1:0] sdr_BA = 0,
	output reg [10:0] sdr_A = 0,
	inout      [31:0] sdr_DQ,
	output      [3:0] sdr_DQM
`ifdef GW_WBCHECK	// diagnostic: write-back -> refill checker (gowin/rtl/gw_wbcheck.v)
	,input            sys_src,	// with sys_CMD 01: 1 = cache write-back
	output            wbc_mis, wbc_cleared,
	output      [9:0] wbc_mis_line,
	output     [23:0] wbc_n_wb, wbc_n_cmp, wbc_n_mis, wbc_n_noref, wbc_n_inv, wbc_n_bad,
	input             wbc_mark_fail,	// lane-2 bit-5 tracker (gw_wbcheck.v): freeze
	input      [15:0] wbc_cap_sel,	// readout select / data (port E4)
	output     [15:0] wbc_cap_q,
	input             wbc_p_v,	// cache port-A write-back observation (cache_controller.sv)
	input       [3:0] wbc_p_idx,
	input      [31:0] wbc_p_dw
`ifdef GW_WBPATH
 ,input [34:0] wpath_pattern,input wpath_v,wpath_half,wpath_unsafe,input [3:0] wpath_idx,input [31:0] wpath_dw
 ,output wpath_ready,output [255:0] wpath_report
`endif
`endif
);
	localparam [2:0] CL3 = CL;
	localparam [3:0] C_NOP = 4'b0111, C_ACT = 4'b0011, C_RD  = 4'b0101,
	                 C_WR  = 4'b0100, C_PRE = 4'b0010, C_REF = 4'b0001,
	                 C_MRS = 4'b0000;

	reg [3:0] cmd = C_NOP;	// {nCS, nRAS, nCAS, nWE}
	assign {sdr_nCS, sdr_nRAS, sdr_nCAS, sdr_nWE} = cmd;
	assign sdr_CKE = 1'b1;
	// One register per pin for DQM and the DQ output enables, kept separate
	// (syn_preserve) so each packs into its pin's I/O block. A single shared
	// enable register can't be packed (fanout 32), so its delay to the pins
	// changed with every placement: on the board that corrupted writes in a
	// placement-dependent way (CPU crashes and video garbage).
	reg  [3:0] dqm_hi = 4'hf /* synthesis syn_preserve = 1 */;	// high until init is done
	assign sdr_DQM = dqm_hi;

	reg [31:0] dq_out;
	// Held active-low to match Gowin's IOBUF OEN directly: an active-high
	// register needs an inverter in front of OEN, and that blocks packing.
	reg [31:0] dq_oen = 32'hffffffff /* synthesis syn_preserve = 1 */;
	genvar gi;
	generate for (gi = 0; gi < 32; gi = gi + 1) begin : dqbuf
		assign sdr_DQ[gi] = dq_oen[gi] ? 1'bz : dq_out[gi];
	end endgenerate
	reg [31:0] dq_in;
	wire [31:0] w_beat;	// the beat a WRITE issues (dq_out), also what the checker observes
	wire [15:0] r_inj;	// XORed into the odd read word on its way out (0 outside SIM_CAPINJ)
	always @(posedge sys_CLK) dq_in <= sdr_DQ;

	localparam S_INIT = 0, S_PALL = 1, S_IREF = 2, S_MRS = 3, S_IDLE = 4,
	           S_RPALL = 5, S_RREF = 6, S_ROW = 7, S_RD = 8, S_WR = 9,
	           S_DONE = 10, S_WAIT = 11;
	reg  [3:0] st = S_INIT, st_next = S_INIT;
	reg [14:0] dly = 0;	// cycles left in S_WAIT
	reg  [3:0] iref = 0;	// init refresh count

	// refresh timer
	reg [10:0] ref_cnt = 0;
	reg        ref_due = 0, ref_ack = 0;
	always @(posedge sys_CLK)
		if (ref_ack || reset) begin
			ref_due <= 0;
			ref_cnt <= 0;
		end else if (ref_cnt == REF_INT - 1) begin
			ref_due <= 1;
		end else
			ref_cnt <= ref_cnt + 1'd1;

	// open-row tracking
	reg  [3:0] open = 0;
	reg [10:0] open_row [0:3];

	// current command
	reg [10:0] row;
	reg  [1:0] bank;
	reg  [7:0] col;
	reg  [4:0] beats;	// beats to go (8 or 16)
	reg        phase;	// read: issue on phase 0
	reg  [2:0] gap = 0;	// idle cycles before the next command is taken

	// write data path: sys_wr_data_valid -> sys_DIN two cycles later
	reg  [5:0] wv_cnt = 0;	// write-valid cycles left
	reg  [2:0] odv = 0;
	reg [15:0] din_q, din_lo;
	reg        wpair = 0;	// 1 = holding the even word
	reg  [7:0] wcol;
	reg  [4:0] wleft;

	// read data path
	reg  [7:0] rp = 0;	// rp[n]: a READ was on the pins n clocks ago
	reg [15:0] rd_hi;
	reg        rd_second = 0;
	wire       beat_in = rd_lat ? rp[CL+2] : rp[CL+1];

	integer i;
	always @(posedge sys_CLK) begin
		cmd   <= C_NOP;
		dq_oen <= 32'hffffffff;
		rp    <= {rp[6:0], 1'b0};
		ref_ack <= 0;

		// --- write data pipeline (independent of the state machine) ---
		if (wv_cnt != 0) wv_cnt <= wv_cnt - 1'd1;
		sys_wr_data_valid <= wv_cnt > 1;
		odv   <= {odv[1:0], sys_wr_data_valid};
		din_q <= sys_DIN;
		if (odv[2]) begin
			if (!wpair) begin
				din_lo <= din_q;
				wpair  <= 1;
			end else begin
				cmd    <= C_WR;
				sdr_BA <= bank;
				sdr_A  <= {3'b000, wcol};	// A10 = 0: no auto-precharge
				dq_out <= w_beat;
				dq_oen <= 32'h0;
				wcol   <= wcol + 1'd1;
				wleft  <= wleft - 1'd1;
				wpair  <= 0;
			end
		end

		// --- read data: one 32-bit beat -> two words on consecutive cycles ---
		sys_rd_data_valid <= 0;
		rd_second <= 0;
		dbg_beat_valid <= beat_in;
		dbg_beat       <= dq_in;
		if (beat_in) begin
			sys_DOUT  <= dq_in[15:0];
			rd_hi     <= dq_in[31:16] ^ r_inj;	// r_inj: 0 except in SIM_CAPINJ simulations
			sys_rd_data_valid <= 1;
			rd_second <= 1;
		end else if (rd_second) begin
			sys_DOUT  <= rd_hi;
			sys_rd_data_valid <= 1;
		end

		// --- command state machine ---
		case (st)
			S_INIT: begin
				init_done <= 0;
				dqm_hi    <= 4'hf;
				open      <= 0;
				st        <= S_WAIT; dly <= INIT_WAIT; st_next <= S_PALL;
			end
			S_PALL: begin
				cmd <= C_PRE; sdr_A[10] <= 1'b1;
				iref <= 0;
				st <= S_WAIT; dly <= T_RP - 1; st_next <= S_IREF;
			end
			S_IREF: begin
				cmd  <= C_REF;
				iref <= iref + 1'd1;
				st <= S_WAIT; dly <= T_RC - 1;
				st_next <= iref == 7 ? S_MRS : S_IREF;
			end
			S_MRS: begin
				// A9=0 burst write, CAS latency, sequential, burst length 1
				cmd <= C_MRS; sdr_BA <= 2'b00;
				sdr_A <= {4'b0000, CL3, 1'b0, 3'b000};
				st <= S_WAIT; dly <= T_MRD - 1; st_next <= S_IDLE;
			end
			S_IDLE: begin
				init_done <= 1;
				dqm_hi    <= 4'h0;
				if (gap != 0)
					gap <= gap - 1'd1;
				else if (ref_due)
					st <= S_RPALL;
				else if (|sys_CMD) begin
					sys_cmd_ack <= sys_CMD;
					{row, bank, col} <= sys_ADDR[20:0];
					beats <= sys_CMD == 2'b10 ? 5'd8 : 5'd16;
					st <= S_ROW;
				end
			end
			S_RPALL: begin
				cmd <= C_PRE; sdr_A[10] <= 1'b1;
				open <= 0;
				st <= S_WAIT; dly <= T_RP - 1; st_next <= S_RREF;
			end
			S_RREF: begin
				cmd <= C_REF;
				ref_ack <= 1;
				st <= S_WAIT; dly <= T_RC - 1; st_next <= S_IDLE;
			end
			S_ROW: begin
				sdr_BA <= bank;
				if (open[bank] && open_row[bank] == row) begin
					phase <= 0;
					if (sys_cmd_ack[1])
						st <= S_RD;
					else begin
						wv_cnt <= 6'd33;	// valid high for 32 cycles
						wcol   <= col;
						wleft  <= 5'd16;
						wpair  <= 0;
						st     <= S_WR;
					end
				end else if (open[bank]) begin
					cmd <= C_PRE; sdr_A[10] <= 1'b0;	// precharge this bank
					open[bank] <= 0;
					st <= S_WAIT; dly <= T_RP - 1; st_next <= S_ROW;
				end else begin
					cmd <= C_ACT; sdr_A <= row;
					open[bank] <= 1;
					open_row[bank] <= row;
					st <= S_WAIT; dly <= T_RCD - 1; st_next <= S_ROW;
				end
			end
			S_RD: begin
				phase <= ~phase;
				if (!phase || dbg_stream) begin
					cmd <= C_RD; sdr_BA <= bank;
					sdr_A <= {3'b000, col};
					rp[0] <= 1;
					col   <= col + 1'd1;
					beats <= beats - 1'd1;
					if (beats == 1) st <= S_DONE;
				end
			end
			S_WR: begin
				// the write pipeline above issues the WRITEs
				if (wleft == 0 && !odv[2]) begin
					st <= S_WAIT; dly <= T_WR; st_next <= S_DONE;
				end
			end
			S_DONE: begin
				sys_cmd_ack <= 2'b00;
				gap <= 3'd4;
				st  <= S_IDLE;
			end
			S_WAIT: begin
				if (dly == 0) st <= st_next;
				else dly <= dly - 1'd1;
			end
		endcase

		if (reset) begin
			st <= S_INIT;
			sys_cmd_ack <= 0;
			wv_cnt <= 0;
			gap <= 0;
		end
	end
`ifdef GW_WBCHECK
	// observation points: acceptance (the S_IDLE branch that latches
	// sys_cmd_ack), each WRITE issue (dq_out <= {din_q, din_lo}), and each read
	// beat the controller consumes (beat_in: the dq_in sample it copies to
	// sys_DOUT / rd_hi)
	wire wbc_acc = st == S_IDLE && gap == 0 && !ref_due && |sys_CMD && !reset;
`ifdef GW_WBPATH
 gw_wbpath pathcheck(.clk(sys_CLK),.acc(wbc_acc),.cmd(sys_CMD),.src(sys_src),.line(sys_ADDR[20:4]),
 .pattern(wpath_pattern),.pv(wpath_v),.half(wpath_half),.pi(wpath_idx),.pd(wpath_dw),.unsafe(wpath_unsafe),
 .wv(odv[2] && wpair),.wd(w_beat),.freeze(wbc_mark_fail),
 .report_ready(wpath_ready),.report(wpath_report));
`endif
	gw_wbcheck wbc (
		.clk(sys_CLK), .acc(wbc_acc), .acc_cmd(sys_CMD), .acc_src(sys_src), .acc_addr(sys_ADDR[20:0]),
		.wbeat(odv[2] && wpair), .wdata(w_beat),
		.rbeat(beat_in && !dbg_stream), .rdata(dq_in),
		.mis(wbc_mis), .mis_line(wbc_mis_line), .mis_exp(), .mis_act(), .mis_cyc(), .mis_n_wb(), .mis_n_cmp(),
		.n_wb(wbc_n_wb), .n_cmp(wbc_n_cmp), .n_mis(wbc_n_mis), .n_noref(wbc_n_noref), .n_inv(wbc_n_inv),
		.n_bad(wbc_n_bad), .cleared(wbc_cleared),
		.mark_fail(wbc_mark_fail), .cap_sel(wbc_cap_sel), .cap_q(wbc_cap_q), .bt_closed(), .bt_drained(),
		.p_v(wbc_p_v), .p_idx(wbc_p_idx), .p_dw(wbc_p_dw)
	);
`endif
`ifdef SIM_CAPINJ
	// simulation-only fault injection on region line inj_idx, beat inj_beat
	// (testbench sets them and arms inj_w_arm / inj_r_arm; each fires once): W
	// flips bit 21 (lane 2 bit 5) of that beat as the WRITE issues it (the
	// checker and the SDRAM both see the flipped beat: "before the write
	// checkpoint"); R flips bit 5 of the odd word on its way from the controller
	// to the cache (rd_hi -> sys_DOUT), leaving dq_in, which the checker
	// observes, intact ("after the read checkpoint").
	reg inj_w_arm = 0, inj_w_done = 0, inj_r_arm = 0, inj_r_done = 0;
	reg [9:0] inj_idx = 0;
	reg [3:0] inj_beat = 0;
	wire inj_hit = wbc.cur_act && wbc.cur_reg && wbc.cur_idx == inj_idx && wbc.cur_n == {1'b0, inj_beat};
	wire inj_w_now = inj_w_arm && !inj_w_done && odv[2] && wpair && wbc.cur_cmd == 2'b01 && inj_hit;
	wire inj_r_now = inj_r_arm && !inj_r_done && beat_in && wbc.cur_cmd == 2'b11 && inj_hit;
	always @(posedge sys_CLK) begin
		if (inj_w_now) begin inj_w_done <= 1; $display("%t CAPINJ: W flip, target beat %h", $time, {din_q, din_lo}); end
		if (inj_r_now) begin inj_r_done <= 1; $display("%t CAPINJ: R flip on delivery, target beat %h", $time, dq_in); end
	end
	assign w_beat = {din_q, din_lo} ^ (inj_w_now ? 32'h00200000 : 32'h0);
	assign r_inj = inj_r_now ? 16'h0020 : 16'h0;
`else
	assign w_beat = {din_q, din_lo};
	assign r_inj = 16'h0;
`endif
endmodule
