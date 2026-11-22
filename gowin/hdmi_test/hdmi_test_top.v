// HDMI bring-up test for the Tang Nano 20K. Checks the PLL, the TMDS
// serialisers and pinout, and whether the display accepts the two timings
// Next186's VGA produces at its 25 MHz pixel clock (BIOS CRTC tables):
//   640x480@60 (800x525 total)  - modes 11h/12h
//   640x400@70 (800x449 total)  - text mode 3 and mode 13h (most Sierra games)
// Button S1 toggles between them; starts in 640x480.
//
// Screen, top to bottom (V = 480 or 400 visible lines):
//   first half      eight colour bars (white yellow cyan green magenta red blue black)
//   next quarter    grey ramp, black to white
//   last quarter    32-pixel grid with a red square bouncing left/right
//   1-pixel white border around the whole frame: if any edge is missing,
//   the display is overscanning or cropping.
// LEDs (active low): LED0 blinks about once a second, LED1 lights on PLL
// lock, LED2 lights in 640x400 mode.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module hdmi_test_top (
	input        clk_27,
	input        key_s1,	// pressed = high
	output       tmds_clk_p,
	output       tmds_clk_n,
	output [2:0] tmds_d_p,
	output [2:0] tmds_d_n,
	output [5:0] led
);
	// 27 MHz * 14 / 3 = 126 MHz serial clock (VCO 1008 MHz), /5 = 25.2 MHz
	// pixel clock. 640x480@60 nominally wants 25.175 MHz; 25.2 is within
	// 0.1% and gives 60.0 Hz exactly with the 800x525 total.
	wire sclk, pclk, lock;
	rPLL #(
		.FCLKIN("27"),
		.DYN_IDIV_SEL("false"), .IDIV_SEL(2),
		.DYN_FBDIV_SEL("false"), .FBDIV_SEL(13),
		.DYN_ODIV_SEL("false"), .ODIV_SEL(8),
		.PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1),
		.CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"),
		.CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
		.DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT"),
		.DEVICE("GW2AR-18C")
	) pll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
		.PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
		.CLKOUT(sclk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3()
	);

	CLKDIV #(.DIV_MODE("5"), .GSREN("false")) pdiv (
		.HCLKIN(sclk), .RESETN(lock), .CALIB(1'b0), .CLKOUT(pclk)
	);

	// reset: held until the PLL locks, released synchronously on pclk
	reg [3:0] rst_sr = 4'hf;
	always @(posedge pclk or negedge lock)
		if (!lock) rst_sr <= 4'hf;
		else       rst_sr <= {rst_sr[2:0], 1'b0};
	wire rst = rst_sr[3];

	// S1: synchronise, debounce (~10 ms), toggle mode on press
	reg  [2:0]  key_s = 0;
	reg  [17:0] key_cnt = 0;
	reg         key_db = 0, key_db_q = 0;
	reg         m400 = 0;
	always @(posedge pclk) begin
		key_s <= {key_s[1:0], key_s1};
		if (key_s[2] == key_db) key_cnt <= 0;
		else if (&key_cnt) key_db <= key_s[2];
		else key_cnt <= key_cnt + 1'd1;
		key_db_q <= key_db;
		if (key_db && !key_db_q) m400 <= ~m400;
	end

	// Horizontal timing is the same in both modes: 640 + 16 + 96 + 48 = 800.
	// 640x480@60: V 480 + 10 + 2 + 33 = 525, syncs H- V-.
	// 640x400@70: V 400 + 12 + 2 + 35 = 449, syncs H- V+.
	// Mode changes take effect at the start of a frame.
	localparam H_ACT = 640, H_FP = 16, H_SYNC = 96, H_TOT = 800;
	localparam V_SYNC = 2;
	reg        mode = 0;	// latched m400
	wire [9:0] V_ACT = mode ? 10'd400 : 10'd480;
	wire [9:0] V_FP  = mode ? 10'd12  : 10'd10;
	wire [9:0] V_TOT = mode ? 10'd449 : 10'd525;
	wire [9:0] V_BAR = mode ? 10'd200 : 10'd240;	// end of colour bars
	wire [9:0] V_RMP = mode ? 10'd300 : 10'd360;	// end of grey ramp
	wire [9:0] V_BOX = mode ? 10'd334 : 10'd400;	// top of the square

	reg [9:0] hc = 0, vc = 0;
	reg [6:0] bar_px = 0;	// 0..79 within the current colour bar
	reg [2:0] bar = 0;
	reg [7:0] box_pos = 0;	// in 4-pixel steps
	reg       box_dir = 0;
	wire [9:0] box_x = {box_pos, 2'b00};
	reg [5:0] frame = 0;

	always @(posedge pclk)
		if (rst) begin
			hc <= 0; vc <= 0; bar_px <= 0; bar <= 0;
			box_pos <= 0; box_dir <= 0; frame <= 0; mode <= 0;
		end else begin
			if (hc == H_TOT - 1) begin
				hc <= 0;
				bar_px <= 0; bar <= 0;
				if (vc == V_TOT - 1) begin
					vc <= 0;
					mode <= m400;
					frame <= frame + 1'd1;
					// bounce a 32-px square across the bottom band, 4 px/frame
					if (!box_dir) begin
						if (box_pos == (H_ACT - 32) / 4 - 1) box_dir <= 1;
						else box_pos <= box_pos + 1'd1;
					end else begin
						if (box_pos == 0) box_dir <= 0;
						else box_pos <= box_pos - 1'd1;
					end
				end else
					vc <= vc + 1'd1;
			end else begin
				hc <= hc + 1'd1;
				if (bar_px == 79) begin bar_px <= 0; bar <= bar + 1'd1; end
				else bar_px <= bar_px + 1'd1;
			end
		end

	// pixel colour for (hc, vc), registered together with the syncs
	wire active = hc < H_ACT && vc < V_ACT;
	wire border = hc == 0 || hc == H_ACT - 1 || vc == 0 || vc == V_ACT - 1;
	wire [17:0] ramp = hc * 10'd409;	// 0..639 -> 0..255 in ramp[17:10]
	wire grid = hc[4:0] == 0 || vc[4:0] == 0;
	wire box  = hc >= box_x && hc < box_x + 32 && vc >= V_BOX && vc < V_BOX + 32;

	reg [23:0] rgb;
	always @(*) begin
		if (border)
			rgb = 24'hffffff;
		else if (vc < V_BAR)
			case (bar)
				3'd0: rgb = 24'hffffff;
				3'd1: rgb = 24'hffff00;
				3'd2: rgb = 24'h00ffff;
				3'd3: rgb = 24'h00ff00;
				3'd4: rgb = 24'hff00ff;
				3'd5: rgb = 24'hff0000;
				3'd6: rgb = 24'h0000ff;
				3'd7: rgb = 24'h000000;
			endcase
		else if (vc < V_RMP)
			rgb = {3{ramp[17:10]}};
		else if (box)
			rgb = 24'hff2020;
		else if (grid)
			rgb = 24'h808080;
		else
			rgb = 24'h000000;
	end

	reg        de_q = 0, hs_q = 1, vs_q = 1;
	reg [23:0] rgb_q = 0;
	always @(posedge pclk) begin
		de_q  <= active;
		hs_q  <= ~(hc >= H_ACT + H_FP && hc < H_ACT + H_FP + H_SYNC);
		vs_q  <= (vc >= V_ACT + V_FP && vc < V_ACT + V_FP + V_SYNC) ^ ~mode;
		rgb_q <= active ? rgb : 24'h000000;
	end

	gw_dvi_tx dvi (
		.pclk(pclk), .sclk(sclk), .rst(rst),
		.de(de_q), .hs(hs_q), .vs(vs_q),
		.r(rgb_q[23:16]), .g(rgb_q[15:8]), .b(rgb_q[7:0]),
		.tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
		.tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n)
	);

	assign led = {3'b111, ~mode, ~lock, ~frame[5]};
endmodule
