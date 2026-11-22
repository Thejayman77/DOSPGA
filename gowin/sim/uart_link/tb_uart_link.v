// UART link check (FPGA side): uart_dump transmits continuously (status lines
// and a frozen 1024-entry trace dump, as on the board) while uart_cmd
// receives host bytes at 115200 baud: first a lone CR, then the command
// sequence "T 00E0 0E6F", "P 020", "R". The TX stream is decoded; it is
// split into three 5 s phases (before the CR, after it, after the commands).
// Each must contain at least one dump header (D line) and 2 status lines
// (S lines: every ~0.5 s, but not while a dump is being sent; a full dump
// about every 3.9 s), and the transmitter must never be idle for more than
// GAP (default 2 s), counting the silence after the last byte at the end.
// Also checks the parsed command outputs and the reset pulse.
// Short mode (-DTB_SHORT -DPH=1.0e9 -DGAP=1.0e9, 3 s): too short for a dump,
// so the verdict is the gap check alone. With -DTB_STALL the monitored TX line
// is forced idle from 1.2 s on and the verdict is inverted: PASS means the
// checker detected the stall. gowin/sim/uart_link/run.sh runs both. Both modules run on pclk (25.2 MHz), as in gowin/nano20k/nano20k_top.v.
`timescale 1ns/1ps
module tb;
	reg clk = 0;
	always #19.841 clk = ~clk;		// 25.2 MHz
	localparam DIV = 219;
	localparam real BIT_NS = DIV * 39.683;
`ifndef PH
`define PH 5.0e9
`endif
`ifndef GAP
`define GAP 2.0e9
`endif

	// ---- DUT: command receiver ----
	reg rx = 1;
	wire trig_match, trig_bad, trig_cyc, trig_mem, trig_in, trig_time, trig_dsel, trig_wm, scr_tog, cpu_rst;
	wire [15:0] trig_port, trig_data, trig_count, trig_wdata, trig_inport;
	wire [10:0] trig_post;
	wire [11:0] trig_tmr;
	wire [19:0] trig_maddr;
	wire [5:0] pll_m;
	wire [3:0] pll_psda;
	uart_cmd #(.HOLD_BITS(10)) uc (.clk(clk), .rx(rx), .trig_match(trig_match), .trig_port(trig_port),
		.trig_data(trig_data), .trig_count(trig_count), .trig_post(trig_post), .trig_bad(trig_bad),
		.trig_cyc(trig_cyc), .trig_mem(trig_mem), .trig_in(trig_in), .trig_time(trig_time),
		.trig_dsel(trig_dsel), .trig_wm(trig_wm), .scr_tog(scr_tog), .trig_wdata(trig_wdata),
		.trig_tmr(trig_tmr), .trig_inport(trig_inport), .trig_maddr(trig_maddr),
		.pll_m(pll_m), .pll_psda(pll_psda), .cpu_rst(cpu_rst));

	// ---- DUT: telemetry transmitter, trace frozen (dumps repeat) ----
	wire tx, dump_sel;
	wire [9:0] dump_addr;
	wire [10:0] scr_addr;
	reg  [59:0] dump_q = 0;
	always @(posedge clk) dump_q <= {4'h9, 20'h0, 4'h0, dump_addr, 22'h0};	// registered RAM read
	uart_dump ud (.clk(clk), .tx(tx), .st(4'hF), .outs(8'h4E), .port(16'h00E0), .data(16'h0E6F),
		.addr(24'h0FE7FE), .v_count(16'h1234), .v_lines(10'd525), .v_nonblack(20'h12345), .v_soc(1'b1),
		.c_state(4'h0), .scr_tog(scr_tog), .scr_addr(scr_addr), .scr_q(16'h0741), .frozen(1'b1),
		.trig_idx(10'h095), .wptr(10'h07E), .dump_sel(dump_sel), .dump_addr(dump_addr), .dump_q(dump_q));

	// ---- host side: send bytes, decode the TX stream ----
	reg stall = 0;
`ifdef TB_STALL
	initial #(1.2e9) stall = 1;
`endif
	wire txm = tx | stall;		// the line the host decoder watches
	task send_byte(input [7:0] b);
		integer i;
		begin
			rx = 0; #(BIT_NS);
			for (i = 0; i < 8; i = i + 1) begin rx = b[i]; #(BIT_NS); end
			rx = 1; #(BIT_NS);
		end
	endtask
	task send_line(input [8*16-1:0] s, input integer n);
		integer i;
		begin
			for (i = n - 1; i >= 0; i = i - 1) send_byte(s[8*i +: 8]);
			send_byte(8'h0d);
		end
	endtask

	integer nbytes = 0, bad_stop = 0, ph = 0;
	integer ns_[0:2], nd_[0:2], nb_[0:2];
	integer j, k;
	initial for (j = 0; j < 3; j = j + 1) begin ns_[j] = 0; nd_[j] = 0; nb_[j] = 0; end
	reg [8*40-1:0] line = 0;
	reg [7:0] rb;
	reg [15:0] head = 0;	// first two characters of the current line
	integer lc = 0;
	realtime last_tx = 0, max_gap = 0;
	always begin	// TX decoder
		@(negedge txm);
		#(BIT_NS * 1.5);
		for (k = 0; k < 8; k = k + 1) begin rb[k] = txm; #(BIT_NS); end
		if (txm !== 1'b1) bad_stop = bad_stop + 1;
		if ($realtime - last_tx > max_gap) max_gap = $realtime - last_tx;
		last_tx = $realtime;
		nbytes = nbytes + 1; nb_[ph] = nb_[ph] + 1;
		if (rb == 8'h0a) begin
			if (head == "S ") begin ns_[ph] = ns_[ph] + 1;
				if (ns_[ph] <= 2) $display("%0t ps  phase %0d TX: %s", $time, ph, line[8*27-1:0]); end
			if (head == "D ") begin nd_[ph] = nd_[ph] + 1; $display("%0t ps  phase %0d TX: %s", $time, ph, line[8*27-1:0]); end
			line = 0; lc = 0; head = 0;
		end else if (rb != 8'h0d) begin
			line = {line[8*39-1:0], rb};
			if (lc < 2) head = {head[7:0], rb};
			lc = lc + 1;
		end
	end

	reg rst_seen = 0;
	always @(posedge clk) if (cpu_rst && ph == 2) rst_seen <= 1;
	initial begin
		#(`PH);
		ph = 1; $display("%0t ps  host: lone CR", $time);
		send_byte(8'h0d);
		#(`PH);
		ph = 2; $display("%0t ps  host: T 00E0 0E6F / P 020 / R", $time);
		send_line("T 00E0 0E6F", 11); #2000000;
		send_line("P 020", 5); #2000000;
		send_line("R", 1);
		#(`PH);
		for (j = 0; j < 3; j = j + 1) $display("phase %0d: %0d bytes, %0d status lines, %0d dump headers", j, nb_[j], ns_[j], nd_[j]);
		if ($realtime - last_tx > max_gap) max_gap = $realtime - last_tx;	// silence after the last byte
		$display("bad stop bits %0d, longest TX gap %0.3f s (incl. %0.3f s since the last byte)", bad_stop, max_gap / 1.0e9, ($realtime - last_tx) / 1.0e9);
		$display("trig_match %b port %h data %h post %h, reset pulse %b, pll_m %0d psda %0d",
			trig_match, trig_port, trig_data, trig_post, rst_seen, pll_m, pll_psda);
		$display("GAP CHECK: %s (longest gap %0.3f s, limit %0.3f s)", max_gap < `GAP ? "PASS" : "FAIL", max_gap / 1.0e9, `GAP / 1.0e9);
`ifdef TB_SHORT
`ifdef TB_STALL
		if (bad_stop == 0 && max_gap >= `GAP) $display("PASS (negative test: the stall was detected)");
`else
		if (bad_stop == 0 && max_gap < `GAP) $display("PASS (short control: no gap over the limit)");
`endif
		else $display("FAIL");
`else
		if (bad_stop == 0 && ns_[0] >= 2 && ns_[1] >= 2 && ns_[2] >= 2 && max_gap < `GAP && nd_[0] >= 1 && nd_[1] >= 1 && nd_[2] >= 1 &&
		    trig_match && trig_port == 16'h00e0 && trig_data == 16'h0e6f && trig_post == 11'h020 && rst_seen &&
		    pll_m == 12 && pll_psda == 12)
			$display("PASS");
		else
			$display("FAIL");
`endif
		$finish;
	end
endmodule
