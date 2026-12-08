// DOSPGA's link to the tangLoader platform (../tangLoader, docs/CORE_PROTOCOL.md):
// the shell (core id 0x05), the in-game menu window, the master volume and the
// menu's input, for a core that keeps its own USB host (keyboard, mouse, USB
// storage) instead of tangLoader's USB block.
//
// - Menu window: 32 x 14 cells of 8x16 (256 x 224, the size of DOS text), so
//   it covers about as much of the 640-wide screen as the 16x32 window does
//   of the other cores' 1024-wide one.
// - Shell on clk_cpu, built without its SD engine (SD = 0): DOS owns the card.
//   Stream bytes with addr[23] set go to the menu window; others are dropped.
// - Core registers: 0x020-0x029 menu pad words (below), 0x800-0x801 master
//   volume (tl_audio_ctl), 0x900-0x901 menu window (tl_osd). 0x000 (USB block
//   status) is deliberately not answered: the S3 then knows there is no USB
//   block (no pad set-up, no Controllers item).
// - core_ctrl: [0] reset the PC (the menu's Reset; as the S1 button),
//   [1] pause (CPU stalled through io_ready, sound ramps to silence),
//   [2] menu shown (dim the picture, keys to the menu, not to DOS).
// - Keys: the DOS keyboard's newest USB boot report also makes a pad word, as
//   tangLoader's keyboard mapping does: arrows, Enter = A, Esc = B,
//   Space = Start, F12 = bit 15 (the menu key). F12 opens the menu
//   (tl_hotkeys) and never reaches DOS. When the menu opens, DOS gets a
//   release of every key; while it is open DOS gets no keyboard or mouse
//   reports; after it closes DOS gets reports again once every key is up.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module gw_tl_link #(
	parameter CLK_KHZ = 40500
) (
	input             clk,            // clk_cpu
	input             rst,            // clk_cpu: USB/keyboard reset (usb_cpu_reset)
	// GW_JTAG pads
	input             tck_pad_i,
	input             tms_pad_i,
	input             tdi_pad_i,
	output            tdo_pad_o,
	// keyboard reports: USB host (via its CDC) -> here -> the SoC's 8042
	input             kin_valid,
	input      [63:0] kin_report,
	output            kin_ready,
	output            kout_valid,
	input             kout_ready,
	output     [63:0] kout_report,
	// mouse reports ([2:0] buttons, [15:8] dx, [23:16] dy): dropped while the
	// menu is open; DOS's button state is reconciled on open and close
	input             min_valid,
	input      [23:0] min_report,
	output            min_ready,
	output            mout_valid,
	input             mout_ready,
	output     [23:0] mout_report,
	// to the PC
	output reg        pc_reset = 0,
	output reg        pc_pause = 0,
	output reg        menu_open = 0,
	output     [4:0]  level,
	// menu window (pclk)
	input             pclk,
	input      [10:0] osd_x,
	input      [9:0]  osd_y,
	output     [15:0] osd_color,
	input      [31:0] info            // clk: shell core_info (DOSPGA: [15:0] last OUT 0E0h)
);
	// ---------------------------------------------------------------- shell
	wire        rom_wr;
	wire [23:0] rom_addr;
	wire [7:0]  rom_data;
	wire [23:0] core_ctrl;
	wire        creg_req, creg_we;
	wire [15:0] creg_addr;
	wire [7:0]  creg_wdata;
	wire        menu_req;
	wire        osd_ack, vol_ack, pad_ack;
	wire [7:0]  osd_rd, vol_rd;
	reg  [7:0]  pad_rd = 0;
	tl_shell #(.CORE_ID(8'h05), .FILT(4), .CLK_KHZ(CLK_KHZ), .SD(0), .RESETTABLE(1)) shell (   // no SD engine: DOS owns the card
		.clk(clk), .rst(rst),
		.tck_pad_i(tck_pad_i), .tms_pad_i(tms_pad_i), .tdi_pad_i(tdi_pad_i), .tdo_pad_o(tdo_pad_o),
		.sd_clk(), .sd_mosi(), .sd_cs_n(), .sd_miso(1'b1),
		.rom_wr(rom_wr), .rom_addr(rom_addr), .rom_data(rom_data), .rom_ready(1'b1),
		.core_ctrl(core_ctrl), .core_status(16'h0001), .core_info(info), .menu_req(menu_req),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(osd_ack | vol_ack | pad_ack),
		.creg_rdata(osd_ack ? osd_rd : vol_ack ? vol_rd : pad_rd)
	);
	always @(posedge clk) begin
		pc_reset  <= core_ctrl[0];
		pc_pause  <= core_ctrl[1];
		menu_open <= core_ctrl[2];
	end

	// ---------------------------------------------------------------- volume
	tl_audio_ctl vol (
		.clk(clk), .creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(vol_ack), .creg_rdata(vol_rd), .vol_up(1'b0), .vol_down(1'b0), .level(level), .mute()
	);

	// ---------------------------------------------------------------- menu window
	tl_osd #(.X0(0), .Y0(0), .YS(1), .XS(1)) osd (   // 8x16 cells: 256 x 224, DOS text size
		.wclk(clk), .wr(rom_wr && rom_addr[23]), .waddr(rom_addr[9:0]), .wdata(rom_data),
		.creg_req(creg_req), .creg_we(creg_we), .creg_addr(creg_addr), .creg_wdata(creg_wdata),
		.creg_ack(osd_ack), .creg_rdata(osd_rd),
		.pclk(pclk), .x(osd_x), .y(osd_y), .color(osd_color), .nodim()
	);

	// ---------------------------------------------------------------- keyboard
	// pad bit for a key (USB HID usage), tangLoader's keyboard mapping (main/usb.c)
	function [15:0] key_bit(input [7:0] u);
		case (u)
		8'h52: key_bit = 16'h0001;    // up
		8'h51: key_bit = 16'h0002;    // down
		8'h50: key_bit = 16'h0004;    // left
		8'h4F: key_bit = 16'h0008;    // right
		8'h28, 8'h58: key_bit = 16'h0010;  // Enter, keypad Enter: A
		8'h29: key_bit = 16'h0020;    // Esc: B
		8'h2C: key_bit = 16'h0800;    // Space: Start
		8'h45: key_bit = 16'h8000;    // F12: the menu key
		default: key_bit = 16'h0000;
		endcase
	endfunction
	function [15:0] pad_of(input [63:0] r);
		pad_of = key_bit(r[23:16]) | key_bit(r[31:24]) | key_bit(r[39:32]) |
		         key_bit(r[47:40]) | key_bit(r[55:48]) | key_bit(r[63:56]);
	endfunction
	function [7:0] no_f12(input [7:0] u);
		no_f12 = u == 8'h45 ? 8'h00 : u;
	endfunction
	function [63:0] strip(input [63:0] r);   // F12 never reaches DOS
		strip = {no_f12(r[63:56]), no_f12(r[55:48]), no_f12(r[47:40]), no_f12(r[39:32]),
		         no_f12(r[31:24]), no_f12(r[23:16]), r[15:0]};
	endfunction
	localparam K_PASS = 2'd0, K_REL = 2'd1, K_BLOCK = 2'd2, K_WAITUP = 2'd3;
	reg  [1:0]  ks = K_PASS;
	reg  [15:0] pad = 0;              // pad word of the newest report
	reg         latest_up = 1;        // the newest report has no key and no modifier
	wire        kin_take = kin_valid && kin_ready;
	wire        in_up = kin_report[63:16] == 0 && kin_report[7:0] == 0;
	assign kout_valid  = ks == K_PASS ? kin_valid : ks == K_REL;
	assign kout_report = ks == K_PASS ? strip(kin_report) : 64'h0;
	assign kin_ready   = ks == K_PASS ? kout_ready : 1'b1;   // otherwise taken and dropped
	always @(posedge clk or posedge rst) begin
		if (rst) begin
			ks <= K_PASS;
			pad <= 0;
			latest_up <= 1;
		end else begin
			if (kin_take) begin pad <= pad_of(kin_report); latest_up <= in_up; end
			case (ks)
			K_PASS:   if (menu_open) ks <= K_REL;
			K_REL:    if (kout_ready) ks <= K_BLOCK;           // DOS took "nothing held"
			K_BLOCK:  if (!menu_open) ks <= (kin_take ? in_up : latest_up) ? K_PASS : K_WAITUP;
			K_WAITUP: if (menu_open) ks <= K_BLOCK;
			          else if (kin_take && in_up) ks <= K_PASS;
			endcase
		end
	end

	// mouse: not while the menu is open (or while DOS still has to see the key
	// releases). The converter keeps the last button state it was given, so a
	// button let go inside the menu would stay down in DOS: when reports flow
	// again DOS first gets the buttons as they are now, with no motion, if they
	// changed. Nothing is sent on open (the PC is paused; a release there showed
	// as a brief 0 after Resume for a button held throughout, hardware observation 2026-12-01).
	wire       m_pass = ks == K_PASS && !menu_open;
	reg  [2:0] m_sent = 0;            // buttons DOS was last given
	reg  [2:0] m_now = 0;             // buttons in the newest report
	wire [2:0] m_want = m_pass ? m_now : m_sent;
	wire       m_fix = m_sent != m_want;   // send DOS a buttons-only report first
	assign mout_valid  = m_fix || (m_pass && min_valid);
	assign mout_report = m_fix ? {16'h0, 5'h0, m_want} : min_report;
	assign min_ready   = !m_pass ? 1'b1 : m_fix ? 1'b0 : mout_ready;   // closed: drained and dropped
	always @(posedge clk or posedge rst)
		if (rst) begin
			m_sent <= 0;
			m_now <= 0;
		end else begin
			if (min_valid && min_ready) m_now <= min_report[2:0];
			if (mout_valid && mout_ready) m_sent <= m_fix ? m_want : min_report[2:0];
		end

	// menu key: tl_hotkeys (F12 = pad bit 15; nothing maps to Home or Select)
	tl_hotkeys #(.CLK_HZ(CLK_KHZ * 1000), .RESETTABLE(1)) hot (.clk(clk), .rst(rst), .pad1(pad), .pad2(16'h0), .menu_req(menu_req));

	// ---------------------------------------------------------------- pad registers
	// As tangLoader's USB block (fabric/usb/tl_usb.v): 0x020/0x021 player 1 held,
	// 0x022/0x023 player 2 (none), 0x024/0x025 presses since the last 0x024 read
	// (that read clears them), 0x026-0x029 presses per button: read 0 here, which
	// the S3 counts as one press (fast double taps between two polls count once).
	reg  [15:0] prev_pad = 0, presses = 0;
	reg  [7:0]  press_hi = 0;
	reg         pad_ack_r = 0;
	assign pad_ack = pad_ack_r;
	wire [15:0] rise = pad & ~prev_pad;
	wire        pad_sel = creg_req && creg_addr[15:4] == 12'h002 && creg_addr[3:0] <= 4'h9;
	always @(posedge clk or posedge rst) begin
		if (rst) begin
			prev_pad <= 0; presses <= 0; press_hi <= 0;
			pad_ack_r <= 0; pad_rd <= 0;
		end else begin
			prev_pad <= pad;
			pad_ack_r <= 0;
			if (pad_sel) begin
				pad_ack_r <= 1;
				case (creg_addr[3:0])
				4'h0: pad_rd <= pad[7:0];
				4'h1: pad_rd <= pad[15:8];
				4'h4: begin
					pad_rd <= presses[7:0]; press_hi <= presses[15:8];
					presses <= rise;
				end
				4'h5: pad_rd <= press_hi;
				default: pad_rd <= 8'h00;      // 0x022/0x023: no player 2; 0x026-0x029: no counts
				endcase
			end else
				presses <= presses | rise;
		end
	end
endmodule
