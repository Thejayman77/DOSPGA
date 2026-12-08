// gw_tl_link: keyboard gate (F12 never reaches DOS; release on open, nothing
// while open, resume after every key is up), mouse gate, menu key, pad
// registers 0x020-0x029 as tangLoader's USB block, core_ctrl outputs. The
// JTAG shell is replaced by a stub (tb_shell_stub) whose outputs the bench
// drives; tl_osd/tl_audio_ctl/tl_hotkeys are the real tangLoader modules.
//   iverilog -g2012 -DTL_FONT_HEX=\"../tangLoader/fabric/osd/font8x16.hex\" -s tb_tl_link -o /tmp/tl \
//     gowin/sim/tb_tl_link.v gowin/rtl/gw_tl_link.v ../tangLoader/fabric/osd/tl_osd.v \
//     ../tangLoader/fabric/audio/tl_audio_ctl.v ../tangLoader/fabric/hotkeys/tl_hotkeys.v && vvp -n /tmp/tl
`timescale 1ns/1ps
module tl_shell #(parameter [7:0] CORE_ID=0, parameter FILT=4, parameter CLK_KHZ=1, parameter SD=1, parameter RESETTABLE=0) (
	input clk, input rst, input tck_pad_i, tms_pad_i, tdi_pad_i, output tdo_pad_o,
	output sd_clk, sd_mosi, sd_cs_n, input sd_miso,
	output reg rom_wr=0, output reg [23:0] rom_addr=0, output reg [7:0] rom_data=0, input rom_ready,
	output reg [23:0] core_ctrl=0, input [15:0] core_status, input [31:0] core_info, input menu_req,
	output reg creg_req=0, output reg creg_we=0, output reg [15:0] creg_addr=0, output reg [7:0] creg_wdata=0,
	input creg_ack, input [7:0] creg_rdata);
	assign tdo_pad_o=0, sd_clk=0, sd_mosi=1, sd_cs_n=1;
	reg menu_flag=0;
	always @(posedge clk or posedge rst)
		if (RESETTABLE && rst) menu_flag <= 0; else if (menu_req) menu_flag <= 1;
	initial if (CORE_ID != 8'h05 || SD != 0) $fatal(1, "core id 0x05, shell without SD engine");
endmodule

module tb_tl_link;
	reg clk=0, pclk=0, run_clk=1; always #12.3 if(run_clk) clk=~clk; else clk=0; always #19.8 pclk=~pclk;
	reg rst=1;
	reg kin_valid=0; reg [63:0] kin_report=0; wire kin_ready;
	wire kout_valid; reg kout_ready=1; wire [63:0] kout_report;
	reg min_valid=0; reg [23:0] min_report=0; wire min_ready; wire mout_valid; reg mout_ready=1; wire [23:0] mout_report;
	wire pc_reset, pc_pause, menu_open; wire [4:0] level; wire [15:0] col;
	gw_tl_link #(.CLK_KHZ(1000)) dut(.clk(clk), .rst(rst), .tck_pad_i(1'b0), .tms_pad_i(1'b0), .tdi_pad_i(1'b0), .tdo_pad_o(),
		.kin_valid(kin_valid), .kin_report(kin_report), .kin_ready(kin_ready),
		.kout_valid(kout_valid), .kout_ready(kout_ready), .kout_report(kout_report),
		.min_valid(min_valid), .min_report(min_report), .min_ready(min_ready), .mout_valid(mout_valid), .mout_ready(mout_ready), .mout_report(mout_report),
		.pc_reset(pc_reset), .pc_pause(pc_pause), .menu_open(menu_open), .level(level),
		.pclk(pclk), .osd_x(11'd0), .osd_y(10'd0), .osd_color(col), .info(32'h0000600D));
	wire [23:0] ctrl = dut.shell.core_ctrl;
	// what DOS received: every accepted output report
	reg [63:0] dos_last=0; integer dos_n=0;
	always @(posedge clk) if (kout_valid && kout_ready) begin dos_last <= kout_report; dos_n <= dos_n + 1; end
	integer mouse_n=0; reg [23:0] mouse_last=0;
	always @(posedge clk) if (mout_valid && mout_ready) begin mouse_n <= mouse_n + 1; mouse_last <= mout_report; end
	task mouse(input [23:0] r); begin
		@(negedge clk); min_valid=1; min_report=r;
		@(posedge clk); while (!min_ready) @(posedge clk);
		@(negedge clk); min_valid=0;
		repeat(3) @(posedge clk);
	end endtask
	function [63:0] keys(input [7:0] mod, input [7:0] k0, input [7:0] k1);
		keys = {32'h0, k1, k0, 8'h00, mod};
	endfunction
	task send(input [63:0] r); begin
		@(negedge clk); kin_valid=1; kin_report=r;
		@(posedge clk); while (!kin_ready) @(posedge clk);
		@(negedge clk); kin_valid=0;
		repeat(3) @(posedge clk);
	end endtask
	task creg(input we, input [15:0] a, input [7:0] d, output [7:0] q); begin
		@(negedge clk); dut.shell.creg_req=1; dut.shell.creg_we=we; dut.shell.creg_addr=a; dut.shell.creg_wdata=d;
		@(negedge clk); dut.shell.creg_req=0;
		if (!(dut.osd_ack|dut.vol_ack|dut.pad_ack)) $fatal(1, "no ack at %h", a);
		q = dut.osd_ack ? dut.osd_rd : dut.vol_ack ? dut.vol_rd : dut.pad_rd;
	end endtask
	task setctrl(input [23:0] v); begin @(negedge clk); dut.shell.core_ctrl=v; repeat(3) @(posedge clk); end endtask
	reg [7:0] q; integer n0;
	initial begin
		repeat(5) @(posedge clk); rst=0; repeat(3) @(posedge clk);
		// 1. pass-through, F12 stripped, F12 press raises the menu flag
		send(keys(8'h02, 8'h04, 8'h00));                    // Shift + A
		if (dos_last !== keys(8'h02, 8'h04, 8'h00)) $fatal(1, "pass-through");
		send(keys(8'h00, 8'h45, 8'h05));                    // F12 + B
		if (dos_last !== keys(8'h00, 8'h00, 8'h05)) $fatal(1, "F12 must be stripped: %h", dos_last);
		repeat(3) @(posedge clk);
		if (!dut.shell.menu_flag) $fatal(1, "F12 must raise the menu request");
		send(keys(8'h00, 8'h00, 8'h00));
		// a key held when the menu opens: DOS must get its release, once
		send(keys(8'h00, 8'h1A, 8'h00));                    // W held
		// mouse passes while closed
		mouse(24'h050301);                                  // left button down, moving
		if (mouse_n != 1 || mouse_last !== 24'h050301) $fatal(1, "mouse pass");
		// 2. open (S3 writes 0x6)
		n0 = dos_n;
		setctrl(24'h6);
		if (!menu_open || !pc_pause) $fatal(1, "ctrl bits");
		if (mouse_n != 1) $fatal(1, "open: nothing to DOS's mouse (%0d)", mouse_n);
		repeat(4) @(posedge clk);
		if (dos_n != n0 + 1 || dos_last !== 64'h0) $fatal(1, "open must send one all-up report (%0d %h)", dos_n-n0, dos_last);
		creg(0, 16'h0024, 0, q);                            // the S3 drops presses latched before opening
		if (q !== 8'h00) $fatal(1, "presses before open, low byte: %h", q);
		creg(0, 16'h0025, 0, q); if (q !== 8'h80) $fatal(1, "the opening F12 press is latched: %h", q);
		// while open: arrows/Enter go to the pad words, not DOS; mouse dropped
		n0 = dos_n;
		send(keys(8'h00, 8'h51, 8'h00));                    // Down
		creg(0, 16'h0020, 0, q); if (q !== 8'h02) $fatal(1, "0x020 held down: %h", q);
		send(keys(8'h00, 8'h00, 8'h00));
		send(keys(8'h00, 8'h51, 8'h00)); send(keys(8'h00, 8'h00, 8'h00));   // Down twice in all
		creg(0, 16'h0024, 0, q); if (q !== 8'h02) $fatal(1, "0x024 presses: %h", q);
		creg(0, 16'h0025, 0, q); if (q !== 8'h00) $fatal(1, "0x025: %h", q);
		creg(0, 16'h0026, 0, q); if (q !== 8'h00) $fatal(1, "0x026: counts read 0: %h", q);
		creg(0, 16'h0024, 0, q); if (q !== 8'h00) $fatal(1, "0x024 must clear on read: %h", q);
		send(keys(8'h00, 8'h45, 8'h00));                    // F12 again (the S3 closes on it)
		creg(0, 16'h0024, 0, q); creg(0, 16'h0025, 0, q); if (q !== 8'h80) $fatal(1, "F12 press bit 15: %h", q);
		send(keys(8'h00, 8'h00, 8'h00));
		mouse(24'h000000);                                  // released inside the menu
		mouse(24'h000301);                                  // left down again, moving
		if (mouse_n != 1) $fatal(1, "mouse while open");
		if (dos_n != n0) $fatal(1, "DOS got %0d reports while the menu was open", dos_n-n0);
		// volume and window registers answer; 0x000 (USB block) must not
		creg(1, 16'h0800, 8'd30, q); creg(0, 16'h0800, 0, q); if (q !== 8'd30 || level !== 5'd30) $fatal(1, "volume");
		creg(0, 16'h0900, 0, q); if (q !== 8'h03) $fatal(1, "osd version");
		@(negedge clk); dut.shell.creg_req=1; dut.shell.creg_addr=16'h0000; @(negedge clk); dut.shell.creg_req=0;
		if (dut.osd_ack|dut.vol_ack|dut.pad_ack) $fatal(1, "0x000 must not answer");
		// 3. close with Enter still held (Resume chosen): DOS waits until all keys are up
		send(keys(8'h00, 8'h28, 8'h00));                    // Enter down
		setctrl(24'h0);
		send(keys(8'h00, 8'h28, 8'h00));
		if (dos_n != n0) $fatal(1, "keys held from the menu must not reach DOS");
		if (mouse_n != 1) $fatal(1, "mouse before the keys are up");
		send(keys(8'h00, 8'h00, 8'h00));                    // all up
		repeat(3) @(posedge clk);
		// held at open, let go and pressed again inside: DOS saw 1 all along, so nothing to fix
		if (mouse_n != 1) $fatal(1, "close: buttons unchanged, nothing to send (%0d %h)", mouse_n, mouse_last);
		send(keys(8'h00, 8'h04, 8'h00));                    // A: reaches DOS again
		if (dos_n != n0 + 1 || dos_last !== keys(8'h00, 8'h04, 8'h00)) $fatal(1, "resume pass-through");
		mouse(24'h000302);                                  // passes again
		if (mouse_n != 2 || mouse_last !== 24'h000302) $fatal(1, "mouse after resume");
		// held at open (right), let go inside the menu: DOS gets the release on close
		send(keys(8'h00, 8'h00, 8'h00));                    // A up first
		setctrl(24'h6); mouse(24'h000000); setctrl(24'h0); repeat(3) @(posedge clk);
		if (mouse_n != 3 || mouse_last !== 24'h000000) $fatal(1, "close: release made in the menu (%0d %h)", mouse_n, mouse_last);
		send(keys(8'h00, 8'h00, 8'h00));
		// 4. open while DOS is busy (kout_ready low): the release waits, input still drains
		mout_ready=0; kout_ready=0; setctrl(24'h6); send(keys(8'h00, 8'h52, 8'h00));
		mouse(24'h000100);                                  // drained while DOS is busy and the menu open
		mout_ready=1; repeat(3) @(posedge clk);
		if (mouse_n != 3) $fatal(1, "no buttons down: nothing to reconcile (%0d)", mouse_n);
		@(negedge clk); n0 = dos_n; kout_ready=1; repeat(3) @(negedge clk);
		if (dos_n != n0 + 1 || dos_last !== 64'h0) $fatal(1, "late release");
		send(keys(8'h00, 8'h00, 8'h00));
		setctrl(24'h0);                                     // all up already: straight to pass
		send(keys(8'h00, 8'h05, 8'h00));
		if (dos_last !== keys(8'h00, 8'h05, 8'h00)) $fatal(1, "close with nothing held");
		// 5. Reset (core_ctrl bit 0)
		setctrl(24'h1); if (!pc_reset || menu_open) $fatal(1, "reset bit"); setctrl(24'h0);
		// Reset with the CPU clock stopped must clear held keys, pending presses
		// and the latched menu request. A real F12 after release must still work.
		send(keys(0, 8'h45, 8'h52)); mouse(24'h000001);
		if (!dut.shell.menu_flag || dut.pad == 0) $fatal(1, "reset test not primed");
		@(negedge clk); run_clk=0; #50; rst=1; #1;
		if (dut.pad !== 0 || dut.prev_pad !== 0 || dut.presses !== 0 ||
		    dut.press_hi !== 0 || dut.pad_ack_r !== 0 || dut.pad_rd !== 0 ||
		    dut.menu_req !== 0 || dut.shell.menu_flag !== 0 ||
		    dut.m_sent !== 0 || dut.m_now !== 0) $fatal(1, "stopped-clock reset");
		run_clk=1; repeat(4) @(negedge clk); rst=0;
		repeat(8) @(negedge clk);
		if (dut.shell.menu_flag) $fatal(1, "false hotkey after reset");
		send(keys(0, 8'h45, 0));
		if (!dut.shell.menu_flag) $fatal(1, "F12 lost after reset");
		$display("PASS tl_link: stopped-clock reset and real F12 after release; F12 stripped + menu request, release on open, nothing to DOS while open, pad words/presses/counts, volume/window registers, 0x000 unanswered, resume only after keys up, mouse gate with button reconciliation on close only, late release, reset");
		$finish;
	end
	initial begin #2000000; $fatal(1, "timeout"); end
endmodule
