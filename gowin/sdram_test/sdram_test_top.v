// SDRAM bring-up test for the Tang Nano 20K.
//
// Drives gowin/rtl/gw_sdram32.v (the controller Next186 will use) through
// its Next186-style interface at 40.5 MHz (earlier runs: 99 MHz, commit
// fb9f86b; 81 MHz, 78c0650; 54 MHz, e61cfb2), and sweeps the two things we
// don't know yet: the SDRAM clock phase (16 steps of 22.5 deg, PLL
// dynamic phase) and the read-capture cycle (rd_lat 0/1). For each of the
// 32 combinations it re-initialises the SDRAM, then over all 8 MB:
//   1. writes 32-word bursts of an address-derived pattern,
//   2. reads it back in 32-word bursts,
//   3. reads it back in 16-word bursts at odd offsets, some wrapping
//      around the end of a row (as Next186's VGA reads can),
//   4. reads it back with READs on every clock (controller dbg_stream),
//      checking the raw 32-bit beats. This keeps the data bus driven, so
//      a capture point that only works on the floating bus's leftover
//      value fails here.
// The pattern changes with every pass, so stale data can't pass.
//
// HDMI shows 640x480: a 16 x 2 grid, phase 0..337.5 deg left to right,
// rd_lat 0 on the top row and 1 on the bottom. Cells: grey = not run
// yet, green = no errors, yellow = 1-15 errors, red = 16 or more. Colours
// are sticky: a cell keeps the worst result of all sweeps. The white
// outline is the combination being tested; the bar at the bottom grows
// one block per completed sweep (about 8 s each).
// White ticks above the grid mark 0 and 180 deg.
// LEDs (active low): 0 heartbeat, 1 both PLLs locked, 2 SDRAM init done,
// 3 error seen in the current combination.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module sdram_test_top (
	input         clk_27,
	output        tmds_clk_p,
	output        tmds_clk_n,
	output  [2:0] tmds_d_p,
	output  [2:0] tmds_d_n,
	output  [5:0] led,

	output        O_sdram_clk,
	output        O_sdram_cke,
	output        O_sdram_cs_n,
	output        O_sdram_cas_n,
	output        O_sdram_ras_n,
	output        O_sdram_wen_n,
	inout  [31:0] IO_sdram_dq,
	output [10:0] O_sdram_addr,
	output  [1:0] O_sdram_ba,
	output  [3:0] O_sdram_dqm
);
	// ---------------- clocks ----------------
	// video: 27 * 14 / 3 = 126 MHz serial, /5 = 25.2 MHz pixel
	wire sclk, pclk, vlock;
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(2),
		.DYN_FBDIV_SEL("false"), .FBDIV_SEL(13), .DYN_ODIV_SEL("false"), .ODIV_SEL(8),
		.PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
		.CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"),
		.CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) vpll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
		.CLKOUT(sclk), .LOCK(vlock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3()
	);
	CLKDIV #(.DIV_MODE("5"), .GSREN("false")) pdiv (
		.HCLKIN(sclk), .RESETN(vlock), .CALIB(1'b0), .CLKOUT(pclk)
	);

	// SDRAM: 27 * 3 / 2 = 40.5 MHz (VCO 648), to run the CPU and SDRAM on
	// one clock in the board top. CLKOUTP drives the SDRAM's
	// clock pin, with its phase set at run time; for a 50% duty cycle the
	// falling-edge setting must track the phase (DUTYDA = PSDA + 8).
	wire       mclk, mlock;
	reg  [3:0] psda = 0;
	wire [3:0] dutyda = psda + 4'd8;
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(1),
		.DYN_FBDIV_SEL("false"), .FBDIV_SEL(2), .DYN_ODIV_SEL("false"), .ODIV_SEL(16),
		.PSDA_SEL("0000"), .DYN_DA_EN("true"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
		.CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"),
		.CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) mpll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(psda), .DUTYDA(dutyda), .FDLY(4'd0),
		.CLKOUT(mclk), .LOCK(mlock), .CLKOUTP(O_sdram_clk), .CLKOUTD(), .CLKOUTD3()
	);

	reg [3:0] mrst_sr = 4'hf;
	always @(posedge mclk or negedge mlock)
		if (!mlock) mrst_sr <= 4'hf;
		else        mrst_sr <= {mrst_sr[2:0], 1'b0};
	wire mrst = mrst_sr[3];

	reg [3:0] vrst_sr = 4'hf;
	always @(posedge pclk or negedge vlock)
		if (!vlock) vrst_sr <= 4'hf;
		else        vrst_sr <= {vrst_sr[2:0], 1'b0};
	wire vrst = vrst_sr[3];

	// ---------------- controller ----------------
	reg   [1:0] cmd = 0;
	reg  [22:0] addr = 0;
	reg  [15:0] din = 0;
	wire [15:0] dout;
	wire        rd_valid, wr_valid, init_done;
	wire        beat_valid;
	wire [31:0] beat;
	wire  [1:0] ack;
	reg         ctl_rst = 1;
	reg         rd_lat = 0;
	reg  [1:0] pass = 0;		// 0 write, 1 read x32, 2 read x16, 3 stream

	SDRAM_32bit sdram (
		.sys_CLK(mclk), .reset(ctl_rst), .rd_lat(rd_lat), .init_done(init_done),
		.dbg_stream(pass == 3), .dbg_beat_valid(beat_valid), .dbg_beat(beat),
		.sys_CMD(cmd), .sys_ADDR(addr), .sys_DIN(din), .sys_DOUT(dout),
		.sys_rd_data_valid(rd_valid), .sys_wr_data_valid(wr_valid), .sys_cmd_ack(ack),
		.sdr_CKE(O_sdram_cke), .sdr_nCS(O_sdram_cs_n), .sdr_nRAS(O_sdram_ras_n),
		.sdr_nCAS(O_sdram_cas_n), .sdr_nWE(O_sdram_wen_n), .sdr_BA(O_sdram_ba),
		.sdr_A(O_sdram_addr), .sdr_DQ(IO_sdram_dq), .sdr_DQM(O_sdram_dqm)
	);

	// ---------------- tester ----------------
	// Pattern for a 22-bit word address: every address bit reaches the
	// data, so aliasing (e.g. a dropped row bit) shows as errors.
	reg [15:0] seed = 16'h1234;
	function [15:0] pat(input [21:0] wa, input [15:0] sd);
		pat = wa[15:0] ^ {wa[21:16], wa[21:12]} ^ sd;
	endfunction

	localparam T_RST = 0, T_INIT = 1, T_ISSUE = 2, T_RUN = 3, T_NEXT = 4;
	reg  [2:0] ts = T_RST;
	reg [16:0] blk = 0;		// 64-byte block, 0..131071
	reg  [4:0] cfg = 0;		// {rd_lat, phase}
	reg [15:0] errs = 0;		// errors in the current combination
	reg  [7:0] wait_cnt = 0;
	reg  [5:0] wcnt = 0, rcnt = 0;
	reg [20:0] base_ua;		// unit (32-bit) address of the burst
	reg [15:0] din_next;
	reg [63:0] status = 0;		// 2 bits per combination
	reg  [4:0] sweeps = 0;

	// unit address of the current block for each pass; the x16 reads start
	// blk[3:0] units into the block, so 1 in 16 of them wraps a row end
	wire [20:0] blk_ua = {blk, 4'b0000} + (pass == 2 ? {17'd0, blk[3:0]} : 21'd0);

	// expected word for the n-th word of a burst: the column wraps in its row
	function [21:0] word_addr(input [20:0] ua, input [5:0] n);
		reg [7:0] c;
		begin
			c = ua[7:0] + n[5:1];
			word_addr = {ua[20:8], c, n[0]};
		end
	endfunction

	wire [1:0] result = errs == 0 ? 2'd1 : errs < 16 ? 2'd2 : 2'd3;

	always @(posedge mclk) begin
		// write data: the word for each wr_valid cycle, two cycles later
		if (wr_valid) wcnt <= wcnt + 1'd1;
		din_next <= pat(word_addr(base_ua, wcnt), seed);
		din      <= din_next;

		// read check
		if (pass == 3) begin
			if (beat_valid) begin
				rcnt <= rcnt + 2'd2;
				if (beat != {pat(word_addr(base_ua, rcnt + 1'd1), seed), pat(word_addr(base_ua, rcnt), seed)}
				    && errs != 16'hffff)
					errs <= errs + 1'd1;
			end
		end else if (rd_valid) begin
			rcnt <= rcnt + 1'd1;
			if (dout != pat(word_addr(base_ua, rcnt), seed) && errs != 16'hffff)
				errs <= errs + 1'd1;
		end

		case (ts)
			T_RST: begin	// apply this combination, re-init the SDRAM
				ctl_rst <= 1;
				psda    <= cfg[3:0];
				rd_lat  <= cfg[4];
				wait_cnt <= wait_cnt + 1'd1;
				if (&wait_cnt) begin
					ctl_rst <= 0;
					ts <= T_INIT;
				end
			end
			T_INIT: if (init_done) begin
				pass <= 0; blk <= 0; errs <= 0;
				ts <= T_ISSUE;
			end
			T_ISSUE: begin	// hold the command until it's acknowledged
				base_ua <= blk_ua;
				addr    <= {2'b00, blk_ua};
				cmd     <= pass == 0 ? 2'b01 : pass == 2 ? 2'b10 : 2'b11;
				wcnt    <= 0;
				rcnt    <= 0;
				if (ack != 0) begin
					cmd <= 0;
					ts  <= T_RUN;
				end
			end
			T_RUN: if (ack == 0 && !rd_valid && !beat_valid && cmd == 0) begin
				// wait for the burst's data to drain, then move on
				wait_cnt <= wait_cnt + 1'd1;
				if (wait_cnt[3]) begin
					wait_cnt <= 0;
					blk <= blk + 1'd1;
					ts  <= T_ISSUE;
					if (&blk) begin
						if (pass == 3) ts <= T_NEXT;
						else pass <= pass + 1'd1;
					end
				end
			end
			T_NEXT: begin
				status[2*cfg +: 2] <= status[2*cfg +: 2] > result ? status[2*cfg +: 2] : result;
				seed <= seed + 16'h9e37;
				cfg  <= cfg + 1'd1;
				if (&cfg && !(&sweeps)) sweeps <= sweeps + 1'd1;
				wait_cnt <= 0;
				ts <= T_RST;
			end
		endcase

		if (mrst) begin
			ts <= T_RST; cfg <= 0; status <= 0; sweeps <= 0;
			ctl_rst <= 1; cmd <= 0; wait_cnt <= 0;
		end
	end

	// ---------------- display (640x480@60) ----------------
	// status changes a few times a second; plain 2-FF sync is enough for
	// a display (a torn bit shows for at most one frame)
	reg [63:0] st_m, st_p;
	reg  [4:0] cfg_m, cfg_p, sw_m, sw_p;
	always @(posedge pclk) begin
		st_m <= status; st_p <= st_m;
		cfg_m <= cfg;   cfg_p <= cfg_m;
		sw_m <= sweeps; sw_p <= sw_m;
	end

	reg [9:0] hc = 0, vc = 0;
	reg [5:0] frame = 0;
	always @(posedge pclk)
		if (vrst) begin hc <= 0; vc <= 0; end
		else if (hc == 799) begin
			hc <= 0;
			if (vc == 524) begin vc <= 0; frame <= frame + 1'd1; end
			else vc <= vc + 1'd1;
		end else hc <= hc + 1'd1;

	// grid: 16 columns of 36 px from x=32, cells 32 px wide;
	// row 0 at y=120..219, row 1 at y=240..339
	wire [9:0] gx   = hc - 10'd32;
	wire [9:0] gq   = gx / 36;
	wire [3:0] gcol = gq[3:0];	// only used inside the grid (in_x)
	wire [5:0] gxin = gx % 36;
	wire       in_x = hc >= 32 && hc < 32 + 16*36 && gxin < 32;
	wire       row0 = vc >= 120 && vc < 220;
	wire       row1 = vc >= 240 && vc < 340;
	wire [4:0] gcfg = {row1, gcol};
	wire [1:0] gst  = st_p[2*gcfg +: 2];
	wire [9:0] gy   = row1 ? vc - 10'd240 : vc - 10'd120;
	wire       edge_px = gxin < 2 || gxin > 29 || gy < 2 || gy > 97;
	wire       tick = vc >= 104 && vc < 112 && gxin >= 12 && gxin < 20 && (gcol == 0 || gcol == 8) && in_x;
	wire       bar  = vc >= 400 && vc < 420 && hc >= 32 && hc < 32 + sw_p * 18 && (hc - 32) % 18 < 16;

	reg [23:0] rgb;
	always @(*) begin
		rgb = 24'h101010;
		if (in_x && (row0 || row1)) begin
			case (gst)
				2'd0: rgb = 24'h404040;
				2'd1: rgb = 24'h00c040;
				2'd2: rgb = 24'he0c000;
				2'd3: rgb = 24'hd01010;
			endcase
			if (gcfg == cfg_p && edge_px) rgb = 24'hffffff;
		end else if (tick || bar)
			rgb = 24'hffffff;
	end

	reg        de_q = 0, hs_q = 1, vs_q = 1;
	reg [23:0] rgb_q = 0;
	always @(posedge pclk) begin
		de_q  <= hc < 640 && vc < 480;
		hs_q  <= ~(hc >= 656 && hc < 752);
		vs_q  <= ~(vc >= 490 && vc < 492);
		rgb_q <= (hc < 640 && vc < 480) ? rgb : 24'h0;
	end

	gw_dvi_tx dvi (
		.pclk(pclk), .sclk(sclk), .rst(vrst),
		.de(de_q), .hs(hs_q), .vs(vs_q),
		.r(rgb_q[23:16]), .g(rgb_q[15:8]), .b(rgb_q[7:0]),
		.tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
		.tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n)
	);

	// ---------------- LEDs ----------------
	reg init_p, err_p;
	always @(posedge pclk) begin init_p <= init_done; err_p <= errs != 0; end
	assign led = {2'b11, ~err_p, ~init_p, ~(vlock & mlock), ~frame[5]};
endmodule
