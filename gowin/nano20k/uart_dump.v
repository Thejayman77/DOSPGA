// Bring-up telemetry over the Tang Nano 20K's USB serial port (the BL616's
// second channel, FPGA pin 69 -> host). 115200 8N1 from the 25.2 MHz pixel
// clock. Fixed 27-character text lines:
//
//   S t oo pppp dddd aaaaaa f      status, every ~0.5 s:
//                                  t = {PLLs locked, BIOS loaded, CPU
//                                  running, FifoStart}, oo = OUT count,
//                                  pppp/dddd = last OUT port/data,
//                                  aaaaaa = bus address (sampled once a
//                                  frame: in a loop running from the
//                                  prefetch queue it can be the core's data
//                                  address, not the code), f = trace frozen
//   V vvvv lll nnnnn u            video, after each S line: SoC vsync
//                                  count, lines in its last frame, non-black
//                                  SoC pixels in its last frame, u = 1 if the
//                                  SoC picture is shown (0 = fallback),
//                                  then c = cache controller {sticky bad
//                                  state seen, STATE} (V vvvv lll nnnnn u c)
//   D ttt www                      dump header: trigger and write pointers
//   G rr <80 characters>           rendered text screen row rr (hex), sent
//                                  for rows 00-18 after an S command;
//                                  characters outside 20-7E are shown as '.'
//   E iii T AAAAAA DDDDDDDD *      trace entry i (0 = oldest), in the
//                                  format bus_trace.v records; '*' marks
//                                  the trigger entry
//
// While the trace is frozen, the whole 1024-entry ring is re-sent about
// every 4 s (2.4 s of data plus status lines), so a host can connect at any
// time. Read it with gowin/tools/board_trace.py.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module uart_dump #(
	parameter DIV = 219		// 25.2 MHz / 219 = 115068 baud (-0.1%)
) (
	input             clk,		// pclk
	output reg        tx = 1,

	input       [3:0] st,
	input       [7:0] outs,
	input      [15:0] port,
	input      [15:0] data,
	input      [23:0] addr,
	input      [15:0] v_count,
	input       [9:0] v_lines,
	input      [19:0] v_nonblack,
	input             v_soc,
	input       [3:0] c_state,
	input             scr_tog,		// toggles on each S command (uart_cmd)
	output     [10:0] scr_addr,
	input      [15:0] scr_q,

	input             frozen,
	input       [9:0] trig_idx,
	input       [9:0] wptr,
	output reg        dump_sel = 0,
	output reg  [9:0] dump_addr = 0,
	input      [59:0] dump_q
);
	// ---------------- transmitter ----------------
	reg  [7:0] div_cnt = 0;
	reg  [3:0] bit_cnt = 0;
	reg  [8:0] shreg = 9'h1ff;	// data bits then the stop bit
	reg        busy = 0;
	reg        start = 0;
	reg  [7:0] byte_in;
	always @(posedge clk)
		if (!busy) begin
			tx <= 1;
			if (start) begin
				tx <= 0;			// start bit
				shreg <= {1'b1, byte_in};
				busy <= 1; bit_cnt <= 0; div_cnt <= 0;
			end
		end else if (div_cnt == DIV - 1) begin
			div_cnt <= 0;
			if (bit_cnt == 4'd9) busy <= 0;		// stop bit has had its time
			else begin
				tx <= shreg[0];			// data bits 0-7, then stop
				shreg <= {1'b1, shreg[8:1]};
				bit_cnt <= bit_cnt + 1'd1;
			end
		end else
			div_cnt <= div_cnt + 1'd1;

	// ---------------- line engine ----------------
	function [7:0] hx(input [3:0] n);
		hx = n < 10 ? 8'h30 + n : 8'h41 + n - 10;
	endfunction

	localparam K_STATUS = 0, K_HEADER = 1, K_ENTRY = 2, K_VIDEO = 3, K_SCREEN = 4;
	reg  [2:0] kind = K_STATUS;
	reg  [6:0] ci = 0;		// char index 0..26 (screen lines 0..86)
	reg  [4:0] srow = 0;		// screen row being sent
	reg        scr_pend = 0;
	reg  [2:0] scr_s = 0;
	wire [6:0] last_ci = kind == K_SCREEN ? 7'd86 : 7'd26;
	assign scr_addr = srow * 7'd80 + (ci - 7'd5);
	wire [7:0] sc = scr_q[7:0];
	reg  [9:0] eidx = 0;		// entry number in the dump
	reg [59:0] e;			// latched entry
	reg        e_trig;
	// latched status fields
	reg  [3:0] l_st;   reg  [7:0] l_outs;
	reg [15:0] l_port, l_data;
	reg [23:0] l_addr;
	reg        l_frz;
	reg [15:0] l_vc; reg [9:0] l_vl; reg [19:0] l_vn; reg l_vs; reg [3:0] l_cs;

	reg [7:0] ch;
	always @(*) begin
		ch = 8'h20;
		if (ci == last_ci - 1'd1) ch = 8'h0d;
		else if (ci == last_ci) ch = 8'h0a;
		else if (kind == K_SCREEN) begin
			if (ci == 0) ch = "G";
			else if (ci == 2) ch = hx({3'b000, srow[4]});
			else if (ci == 3) ch = hx(srow[3:0]);
			else if (ci >= 5) ch = (sc >= 8'h20 && sc < 8'h7f) ? sc : ".";
		end else case (kind)
			K_STATUS: case (ci)
				0: ch = "S";
				2: ch = hx(l_st);
				4: ch = hx(l_outs[7:4]);   5: ch = hx(l_outs[3:0]);
				7: ch = hx(l_port[15:12]); 8: ch = hx(l_port[11:8]); 9: ch = hx(l_port[7:4]); 10: ch = hx(l_port[3:0]);
				12: ch = hx(l_data[15:12]); 13: ch = hx(l_data[11:8]); 14: ch = hx(l_data[7:4]); 15: ch = hx(l_data[3:0]);
				17: ch = hx(l_addr[23:20]); 18: ch = hx(l_addr[19:16]); 19: ch = hx(l_addr[15:12]);
				20: ch = hx(l_addr[11:8]);  21: ch = hx(l_addr[7:4]);   22: ch = hx(l_addr[3:0]);
				24: ch = l_frz ? "F" : "-";
				default: ch = 8'h20;
			endcase
			K_VIDEO: case (ci)
				0: ch = "V";
				2: ch = hx(l_vc[15:12]); 3: ch = hx(l_vc[11:8]); 4: ch = hx(l_vc[7:4]); 5: ch = hx(l_vc[3:0]);
				7: ch = hx({2'b00, l_vl[9:8]}); 8: ch = hx(l_vl[7:4]); 9: ch = hx(l_vl[3:0]);
				11: ch = hx(l_vn[19:16]); 12: ch = hx(l_vn[15:12]); 13: ch = hx(l_vn[11:8]); 14: ch = hx(l_vn[7:4]); 15: ch = hx(l_vn[3:0]);
				17: ch = l_vs ? "1" : "0";
				19: ch = hx(l_cs);
				default: ch = 8'h20;
			endcase
			K_HEADER: case (ci)
				0: ch = "D";
				2: ch = hx({2'b00, trig_idx[9:8]}); 3: ch = hx(trig_idx[7:4]); 4: ch = hx(trig_idx[3:0]);
				6: ch = hx({2'b00, wptr[9:8]});     7: ch = hx(wptr[7:4]);     8: ch = hx(wptr[3:0]);
				default: ch = 8'h20;
			endcase
			default: case (ci)		// K_ENTRY
				0: ch = "E";
				2: ch = hx({2'b00, eidx[9:8]}); 3: ch = hx(eidx[7:4]); 4: ch = hx(eidx[3:0]);
				6: ch = hx(e[59:56]);
				8: ch = hx(e[55:52]);  9: ch = hx(e[51:48]); 10: ch = hx(e[47:44]);
				11: ch = hx(e[43:40]); 12: ch = hx(e[39:36]); 13: ch = hx(e[35:32]);
				15: ch = hx(e[31:28]); 16: ch = hx(e[27:24]); 17: ch = hx(e[23:20]); 18: ch = hx(e[19:16]);
				19: ch = hx(e[15:12]); 20: ch = hx(e[11:8]);  21: ch = hx(e[7:4]);   22: ch = hx(e[3:0]);
				24: ch = e_trig ? "*" : " ";
				default: ch = 8'h20;
			endcase
		endcase
	end

	// sequencer
	localparam Q_IDLE = 0, Q_SEND = 1, Q_WAIT = 2, Q_FETCH = 3, Q_FETCH2 = 4;
	reg  [2:0] q = Q_IDLE;
	reg [23:0] tmr = 0;		// status / re-dump pacing
	reg        dumping = 0;
	reg  [2:0] since_dump = 0;	// status lines sent since the last dump
	always @(posedge clk) begin
		start <= 0;
		if (tmr != 0) tmr <= tmr - 1'd1;
		scr_s <= {scr_s[1:0], scr_tog};
		if (scr_s[2] != scr_s[1]) scr_pend <= 1;
		case (q)
			Q_IDLE:
				if (scr_pend && !dumping) begin	// screen rows, then back to normal
					kind <= K_SCREEN; ci <= 0; q <= Q_SEND;
				end else if (dumping) begin		// next entry of the dump
					dump_sel  <= 1;
					dump_addr <= wptr + eidx;	// oldest first
					q <= Q_FETCH;
				end else if (tmr == 0) begin
					if (frozen && since_dump >= 3'd3) begin
						kind <= K_HEADER; dumping <= 1; eidx <= 0; since_dump <= 0;
					end else begin
						kind <= K_STATUS;
						l_st <= st; l_outs <= outs; l_port <= port; l_data <= data;
						l_addr <= addr; l_frz <= frozen;
						l_vc <= v_count; l_vl <= v_lines; l_vn <= v_nonblack; l_vs <= v_soc; l_cs <= c_state;
						if (since_dump != 3'd7) since_dump <= since_dump + 1'd1;
						tmr <= 24'd12_600_000;	// ~0.5 s
					end
					ci <= 0; q <= Q_SEND;
				end
			Q_FETCH:  q <= Q_FETCH2;		// RAM address registered
			Q_FETCH2: begin				// dump_q valid
				e <= dump_q; e_trig <= (wptr + eidx) == trig_idx;
				dump_sel <= 0;
				kind <= K_ENTRY; ci <= 0; q <= Q_SEND;
			end
			Q_SEND: if (!busy && !start) begin
				byte_in <= ch; start <= 1; q <= Q_WAIT;
			end
			Q_WAIT: if (!busy && !start) begin	// byte done
				if (ci == last_ci) begin
					q <= Q_IDLE;
					if (kind == K_SCREEN) begin
						if (srow == 5'd24) begin srow <= 0; scr_pend <= 0; end
						else srow <= srow + 1'd1;
					end
					if (kind == K_STATUS) begin		// follow each status line with the video line
						kind <= K_VIDEO; ci <= 0; q <= Q_SEND;
					end
					if (kind == K_ENTRY) begin
						eidx <= eidx + 1'd1;
						if (eidx == 10'd1023) dumping <= 0;
					end
				end else begin
					ci <= ci + 1'd1; q <= Q_SEND;
				end
			end
		endcase
	end
endmodule

// ---------------------------------------------------------------------------
// Commands from the host over the same USB serial port (FPGA pin 70),
// 115200 8N1 on the pixel clock. Each ends with CR or LF:
//   T pppp dddd   trigger the bus trace on the first I/O write of dddd to
//                 port pppp (takes effect from the next CPU reset)
//   C nnnn        trigger on I/O write number nnnn (hex)
//   P nnn         keep nnn (hex, 1..3FF) entries after the trigger; the rest
//                 of the 1024-entry ring holds what came before it
//   B             trigger on the cache-controller bad flag instead of an OUT
//   K             cycle mode: record the cache controller every clock
//                 (type 1 entries, see nano20k_top.v) instead of the bus
//   I pppp        two-stage: once the T/C trigger has matched, trigger on
//                 the next IN from port pppp instead (I FFFF: the second
//                 memory write)
//   Z nnn         trigger nnn (hex) x 2^20 CPU clocks after the CPU starts
//   M aaaaa       trigger on the first memory access to the 32-bit word at
//                 bus address aaaaa (hex, 20 bits)
//   J             cycle mode with the cache data-path vector instead
//                 (rtl/cache_controller.sv gdbg_dvec)
//   W dddd        with M: only a write with dddd in either 16-bit half
//   N             back to normal: bus transactions, OUT trigger
//   F mm          CPU/SDRAM clock = 27 * mm / 8 MHz (hex; 0C = 40.5 MHz,
//                 0B = 37.1, 0D = 43.9, 0E = 47.3). The PLL re-locks, so
//                 SDRAM and BIOS reload and the CPU restarts by itself.
//   Q p           SDRAM clock phase step (PSDA, hex 0-F; default 12 = C)
//   S             send the rendered text screen (G lines)
//   R             restart the CPU (~1 ms reset); the trace re-arms
// Trigger settings take effect at the next CPU reset. After configuration
// the CPU is held in reset until the first R (or 2^HOLD_BITS clocks, ~5 s),
// so a trigger can be set before it runs and RAM is as fresh as in the
// simulation.
// ---------------------------------------------------------------------------
module uart_cmd #(
	parameter DIV = 219,
	parameter [3:0] PSDA = 4'd12,
	parameter HOLD_BITS = 27
) (
	input             clk,		// pclk
	input             rx,
	output reg        trig_match = 0,	// 1: port/data match, 0: count
	output reg [15:0] trig_port = 0,
	output reg [15:0] trig_data = 0,
	output reg [15:0] trig_count = 16'd20,
	output reg [10:0] trig_post = 11'd1000,
	output reg        trig_bad = 0,
	output reg        trig_cyc = 0,
	output reg        trig_mem = 0,
	output reg        trig_in = 0,
	output reg        trig_time = 0,
	output reg        trig_dsel = 0,
	output reg        trig_wm = 0,
	output reg        scr_tog = 0,
	output reg [15:0] trig_wdata = 0,
	output reg [11:0] trig_tmr = 0,
	output reg [15:0] trig_inport = 0,
	output reg [19:0] trig_maddr = 0,
	output reg  [5:0] pll_m = 6'd12,
	output reg  [3:0] pll_psda = PSDA,
	output reg        cpu_rst = 0
);
	// receiver
	reg  [2:0] rs = 3'b111;
	reg  [9:0] cnt = 0;		// up to 1.5 bit times (328)
	reg  [3:0] bitn = 0;
	reg  [7:0] sh;
	reg        busy = 0, got = 0;
	reg  [7:0] rbyte;
	always @(posedge clk) begin
		rs <= {rs[1:0], rx};
		got <= 0;
		if (!busy) begin
			if (!rs[2]) begin busy <= 1; cnt <= DIV + DIV / 2; bitn <= 0; end	// start bit
		end else if (cnt != 0)
			cnt <= cnt - 1'd1;
		else if (bitn == 4'd8) begin
			busy <= 0;
			if (rs[2]) begin got <= 1; rbyte <= sh; end		// valid stop bit
		end else begin
			sh <= {rs[2], sh[7:1]};
			bitn <= bitn + 1'd1;
			cnt <= DIV - 1;
		end
	end

	// line parser: letter, then up to 8 hex digits (spaces ignored)
	reg  [7:0] cmd = 0;
	reg [31:0] arg = 0;
	reg [19:0] rst_cnt = 0;
	reg [HOLD_BITS:0] hold = 0;		// counts until the MSB sets
	wire       is_hex = (rbyte >= "0" && rbyte <= "9") || (rbyte >= "A" && rbyte <= "F") || (rbyte >= "a" && rbyte <= "f");
	wire [3:0] hval = rbyte <= "9" ? rbyte - "0" : (rbyte | 8'h20) - "a" + 4'd10;
	always @(posedge clk) begin
		if (rst_cnt != 0) rst_cnt <= rst_cnt - 1'd1;
		if (!hold[HOLD_BITS]) hold <= hold + 1'd1;
		cpu_rst <= rst_cnt != 0 || !hold[HOLD_BITS];
		if (got) begin
			if (rbyte == 8'h0d || rbyte == 8'h0a) begin
				case (cmd)
					"T", "t": begin trig_match <= 1; trig_port <= arg[31:16]; trig_data <= arg[15:0]; end
					"C", "c": begin trig_match <= 0; trig_count <= arg[15:0]; end
					"P", "p": trig_post <= arg[10:0];
					"B", "b": trig_bad <= 1;
					"K", "k": trig_cyc <= 1;
					"M", "m": begin trig_mem <= 1; trig_maddr <= arg[19:0]; end
					"F", "f": pll_m <= arg[5:0];
					"Q", "q": pll_psda <= arg[3:0];
					"I", "i": begin trig_in <= 1; trig_inport <= arg[15:0]; end
					"Z", "z": begin trig_time <= 1; trig_tmr <= arg[11:0]; end
					"J", "j": begin trig_cyc <= 1; trig_dsel <= 1; end
					"W", "w": begin trig_wm <= 1; trig_wdata <= arg[15:0]; end
					"S", "s": scr_tog <= ~scr_tog;
					"N", "n": begin trig_bad <= 0; trig_cyc <= 0; trig_mem <= 0; trig_in <= 0; trig_time <= 0; trig_dsel <= 0; trig_wm <= 0; end
					"R", "r": begin rst_cnt <= 20'd25200; hold[HOLD_BITS] <= 1; end	// ~1 ms
					default: ;
				endcase
				cmd <= 0; arg <= 0;
			end else if (cmd == 0 && rbyte != " ")
				cmd <= rbyte;
			else if (is_hex)
				arg <= {arg[27:0], hval};
		end
	end
endmodule
