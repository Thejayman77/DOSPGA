// On-chip CPU bus trace for bring-up: records every Next186 bus cycle into a
// 1024-entry block-RAM ring, freezes POST entries after the TRIG_OUT-th I/O
// write since CPU reset, and draws it as a hex dump on a 640x480 frame, one
// 240-entry page at a time.
//
// Recording (clk_cpu), one entry per accepted bus transaction:
//   memory: the memory interface takes a request on a clock with CE (cache
//           clock enable & io_ready) and MREQ. The BIU issues these on its own
//           cycles, not only when the core's CPU_CE is high.
//   I/O:    CPU_CE && IORQ (as the SoC's port decoders use it).
//   T AAAAAA DDDDDDDD
//   T = 8 memory read, C memory write, 4 I/O read, 6 I/O write
//   A = memory: {write mask[3:0], bus address ADDR[19:0]}; I/O: port
//   D = memory write: DOUT; memory read: the data the cache returned for this
//       request (port B is a registered RAM, so it's on DRAM_dout at the next
//       CE clock; entries are staged and committed then); I/O write: CPU_DOUT
// Type comes from the write mask (memory) and from accepted I/O cycles
// (CPU_CE && IORQ) only, never from raw WR/IORQ on a memory cycle. A memory
// and an I/O event in the same clock are both recorded: the I/O entry waits
// in its own slot for the next free RAM write.
// The same definition is printed by gowin/sim/tb_nano20k.v, so the board's
// dump can be compared with simulation entry by entry.
// TRIG_OUT counts accepted I/O writes; the on-screen status strip's OUT
// counter (dbg_outs) counts per CPU_CE cycle, so the two can differ.
//
// Display (pclk): 4 columns x 60 rows = 240 entries, oldest at the top of
// column 1. Once frozen, page p (0-3) starts 16 entries before the trigger
// plus 240*p; while live, the newest 240 are shown. The trigger entry (the
// TRIG_OUT-th OUT) is yellow, entries after it green, before it white. A
// red line at the top means the ring hasn't frozen yet (still live). The
// page number is drawn at the top right.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module bus_trace #(
	parameter TRIG_OUT = 546,
	parameter POST     = 1000
) (
	input             clk_cpu,
	input             rst,		// CPU reset: clears the counters and unfreezes
	input             cpu_ce,
	input             mem_ce,
	input             mreq,
	input             iorq,
	input             wr,
	input       [3:0] wmask,
	input      [20:0] addr,
	input      [31:0] din,
	input      [31:0] dout,
	input      [15:0] port,
	input      [15:0] iodout,
	input      [15:0] iodin,		// I/O read data (the CPU takes it on cpu_ce)
	// run-time trigger (from uart_cmd): match = 1 triggers on the first I/O
	// write of trig_data to trig_port, else on I/O write number trig_count.
	// Overrides TRIG_OUT when use_rt is high. Sampled while rst is high.
	input       [1:0] mflags,	// recorded in memory entries' type bits 1:0
	input             use_rt,
	input             rt_match,
	input      [15:0] rt_port,
	input      [15:0] rt_data,
	input      [15:0] rt_count,
	input      [10:0] rt_post,		// entries kept after the trigger (<= 1023)
	// rt_bad: trigger when `bad` is high (instead of on an OUT).
	// rt_cyc: cycle mode: record cyc_vec every clock (type 1 entries)
	// instead of bus transactions.
	input             rt_bad,
	input             rt_cyc,
	input             rt_in,		// two-stage: after the OUT trigger matches, trigger on
	input      [15:0] rt_inport,	// the next IN from rt_inport (FFFF: the second memory write)
	input             rt_time,		// trigger rt_tmr x 2^20 clocks after reset
	input      [11:0] rt_tmr,
	input             rt_mem,		// trigger on the first memory access to word rt_maddr
	input      [19:0] rt_maddr,
	input             rt_wm,		// ...and only a write with rt_wdata in either half
	input      [15:0] rt_wdata,
	input             bad,
	input      [55:0] cyc_vec,
	output reg        frozen = 0,

	input             pclk,
	input       [9:0] px,		// 0..639
	input       [9:0] py,		// 0..479
	input       [1:0] page,
	output reg [23:0] rgb = 0,	// 2 pclk behind px/py

	// second reader (pclk), e.g. the UART dump: when dump_sel is high the
	// RAM read port follows dump_addr instead of the screen; dump_q is the
	// entry one pclk later. trig_idx_o / wptr_o: pointers (static once frozen).
	input             dump_sel,
	input       [9:0] dump_addr,
	output     [59:0] dump_q,
	output      [9:0] trig_idx_o,
	output      [9:0] wptr_o
);
	// ---------------- recorder ----------------
	wire        mem_ev = mem_ce && mreq;		// request accepted by the cache
	wire        io_ev  = cpu_ce && iorq;		// accepted I/O cycle
	wire        mem_wr = |wmask;

	// memory stage: waits for its read data (next CE clock)
	reg         st_v = 0, st_rd = 0;
	reg  [59:0] st_e;
	wire        commit = st_v && mem_ce;
	wire [59:0] c_ent  = st_rd ? {st_e[59:32], din} : st_e;

	// I/O entry, complete when accepted; bit 60 marks the trigger entry
	reg  [15:0] outs = 0;
	reg         trig_armed = 1;
	reg         m_match = 0;
	reg  [15:0] m_port, m_data, m_count = TRIG_OUT;
	wire        hit = (m_bad || m_mem || m_time) ? 1'b0 : m_match ? (port == m_port && iodout == m_data) : (outs + 1'd1 == m_count);
	reg         m_in = 0, in_stage = 0, in_w1 = 0;
	reg         m_time = 0;
	reg  [11:0] m_tmr = 0;
	reg  [31:0] clk_n = 0;
	reg  [15:0] m_inport = 0;
	wire        io_is_trig = io_ev && trig_armed &&
	                         (m_in ? (in_stage && !wr && port == m_inport) : (wr && hit));
	wire [60:0] io_ent = {io_is_trig, 4'b0100 | {2'b00, wr, 1'b0}, 8'h00, port,
	                      {16'h0000, wr ? iodout : iodin}};

	// An I/O entry that must follow a staged memory entry waits in io_hold.
	reg         io_hold_v = 0;
	reg  [60:0] io_hold;
	// Rule: same-clock memory + I/O are recorded memory first; an I/O cycle
	// otherwise goes in behind any memory entry still waiting for its data.
	wire        io_wait  = io_ev && (mem_ev || (st_v && !commit));
	wire        io_now   = io_ev && !io_wait;		// straight into the queue
	wire        hold_out = io_hold_v && commit;	// release behind the commit
	// queue in front of the ring: up to two pushes per clock (the memory
	// commit, then an I/O entry, i.e. in bus order), one pop per clock
	reg  [60:0] qd [0:7];
	reg   [2:0] qh = 0, qt = 0;
	reg   [3:0] qn = 0;
	wire        push_io = io_now || hold_out;
	wire [60:0] io_push = hold_out ? io_hold : io_ent;
	wire  [1:0] npush = commit + push_io;
	wire        pop = qn != 0;

	reg   [9:0] wptr = 0;
	reg         trig = 0;
	reg   [9:0] trig_idx = 0;
	reg  [10:0] post = 0;
	reg  [10:0] m_post = POST;

	reg         m_bad = 0, m_cyc = 0, m_mem = 0;
	reg  [19:0] m_maddr = 0;
	reg         m_wm = 0;
	reg  [15:0] m_wd = 0;
	wire        adv = m_cyc || pop;		// a ring entry is written this clock
	reg  [59:0] ring [0:1023];
	always @(posedge clk_cpu)
		if (adv && !frozen) ring[wptr] <= m_cyc ? {4'h1, cyc_vec} : qd[qh][59:0];

	always @(posedge clk_cpu) begin
		if (commit)  qd[qt] <= {1'b0, c_ent};
		if (push_io) qd[commit ? qt + 3'd1 : qt] <= io_push;
		if (io_wait) io_hold <= io_ent;
	end

	always @(posedge clk_cpu)
		if (rst) begin
			st_v <= 0; qh <= 0; qt <= 0; qn <= 0; io_hold_v <= 0;
			m_match <= use_rt && rt_match; m_port <= rt_port; m_data <= rt_data;
			m_count <= use_rt ? rt_count : TRIG_OUT;
			m_post  <= use_rt ? rt_post : POST;
			m_bad   <= use_rt && rt_bad; m_cyc <= use_rt && rt_cyc;
			m_mem   <= use_rt && rt_mem; m_maddr <= rt_maddr;
			m_wm    <= use_rt && rt_wm; m_wd <= rt_wdata;
			wptr <= 0; outs <= 0; trig_armed <= 1; trig <= 0; post <= 0; frozen <= 0;
			m_in <= use_rt && rt_in; m_inport <= rt_inport; in_stage <= 0; in_w1 <= 0;
			m_time <= use_rt && rt_time; m_tmr <= rt_tmr; clk_n <= 0;
		end else begin
			if (mem_ev) begin
				st_v  <= 1;
				st_rd <= !mem_wr;
				st_e  <= {1'b1, mem_wr, mflags, wmask, addr[19:0], mem_wr ? dout : 32'h0};
			end else if (commit)
				st_v <= 0;

			if (io_wait) io_hold_v <= 1;
			else if (hold_out) io_hold_v <= 0;
			if (io_ev && wr) outs <= outs + 1'd1;
			if (io_is_trig) trig_armed <= 0;
			if (m_in && io_ev && wr && hit) in_stage <= 1;
			if (in_stage && mem_ev && mem_wr) in_w1 <= 1;
			clk_n <= clk_n + 1'd1;

			qt <= qt + npush;
			qh <= qh + pop;
			qn <= qn + npush - pop;		// never overflows: pushes average well under one a clock

			// direct triggers (no queue marker): bad flag, memory address,
			// second memory write after the OUT (two-stage, port FFFF; the first
			// is typically the CALL that follows it), and any
			// OUT trigger in cycle mode
			if (trig_armed && ((m_bad && bad) || (m_mem && mem_ev && addr[19:2] == m_maddr[19:2] &&
			                    (!m_wm || (mem_wr && (dout[31:16] == m_wd || dout[15:0] == m_wd)))) ||
			                   (m_in && m_inport == 16'hFFFF && in_w1 && mem_ev && mem_wr) ||
			                   (m_time && clk_n[31:20] == m_tmr) ||
			                   (m_cyc && io_is_trig))) begin	// entries before trig_idx predate it
				trig <= 1; trig_idx <= wptr; trig_armed <= 0;
			end
			if (adv && !frozen) begin
				wptr <= wptr + 1'd1;
				if (!m_cyc && qd[qh][60]) begin
					trig <= 1;
					trig_idx <= wptr;
				end
				if (trig) begin
					post <= post + 1'd1;
					if (post == m_post - 1'd1) frozen <= 1;
				end
			end
		end

	// ---------------- viewer ----------------
	// 80 x 60 cells of 8 x 8; 4 columns of 20 cells: "T AAAAAA DDDDDDDD   "
	reg [2:0] frz_s = 0;
	reg [9:0] wptr_p, trig_p;
	always @(posedge pclk) begin
		frz_s  <= {frz_s[1:0], frozen};
		wptr_p <= wptr;		// static once frozen; may tear while live
		trig_p <= trig_idx;
	end

	wire [6:0] col  = px[9:3];
	wire [5:0] row  = py[8:3];
	wire [6:0] grp  = col / 20;
	wire [6:0] pos  = col % 20;
	wire [7:0] k    = grp * 60 + row;		// 0..239, oldest first
	wire [9:0] base = frz_s[2] ? trig_p - 10'd16 + page * 10'd240 : wptr_p - 10'd240;
	wire [9:0] ridx = base + k;

	reg  [59:0] ent;
	assign dump_q     = ent;
	assign trig_idx_o = trig_p;
	assign wptr_o     = wptr_p;
	reg   [6:0] pos_d;
	reg   [2:0] cx_d, cy_d;
	reg         vis_d, is_trig_d, after_d, top_d, pgcell_d;
	always @(posedge pclk) begin
		ent       <= ring[dump_sel ? dump_addr : ridx];
		pos_d     <= pos;
		cx_d      <= px[2:0];
		cy_d      <= py[2:0];
		vis_d     <= grp < 4;
		is_trig_d <= ridx == trig_p;
		after_d   <= (ridx - trig_p) < 10'd1000 && ridx != trig_p;	// after the trigger (mod 1024)
		top_d     <= py == 10'd0 || py == 10'd1;
		pgcell_d  <= px[9:3] == 7'd79 && py[8:3] == 6'd0;
	end

	// nibble for this cell (stage 2)
	reg  [3:0] nib;
	reg        show;
	always @(*) begin
		show = 1; nib = 0;
		case (pos_d)
			7'd0:  nib = ent[59:56];
			7'd2:  nib = ent[55:52];
			7'd3:  nib = ent[51:48];
			7'd4:  nib = ent[47:44];
			7'd5:  nib = ent[43:40];
			7'd6:  nib = ent[39:36];
			7'd7:  nib = ent[35:32];
			7'd9:  nib = ent[31:28];
			7'd10: nib = ent[27:24];
			7'd11: nib = ent[23:20];
			7'd12: nib = ent[19:16];
			7'd13: nib = ent[15:12];
			7'd14: nib = ent[11:8];
			7'd15: nib = ent[7:4];
			7'd16: nib = ent[3:0];
			default: show = 0;
		endcase
	end

	// 8x8 hex glyphs, row 0 at the top, bit 7 = leftmost pixel
	function [7:0] glyph(input [3:0] n, input [2:0] y);
		reg [63:0] g;
		begin
			case (n)
				4'h0: g = 64'h3C666E7666663C00;
				4'h1: g = 64'h1838181818187E00;
				4'h2: g = 64'h3C66060C30607E00;
				4'h3: g = 64'h3C66061C06663C00;
				4'h4: g = 64'h0C1C3C6C7E0C0C00;
				4'h5: g = 64'h7E607C0606663C00;
				4'h6: g = 64'h3C66607C66663C00;
				4'h7: g = 64'h7E660C1818181800;
				4'h8: g = 64'h3C66663C66663C00;
				4'h9: g = 64'h3C66663E06663C00;
				4'hA: g = 64'h183C667E66666600;
				4'hB: g = 64'h7C66667C66667C00;
				4'hC: g = 64'h3C66606060663C00;
				4'hD: g = 64'h786C6666666C7800;
				4'hE: g = 64'h7E60607860607E00;
				default: g = 64'h7E60607860606000;
			endcase
			glyph = g[63 - 8 * y -: 8];
		end
	endfunction

	wire [7:0] grow = glyph(nib, cy_d);	// (indexing a function result isn't legal Verilog)
	wire [7:0] prow = glyph({2'b00, page}, cy_d);
	wire on = (vis_d && show && grow[7 - cx_d]) || (pgcell_d && prow[7 - cx_d]);
	always @(posedge pclk)
		rgb <= (top_d && !frz_s[2]) ? 24'hff0000 :
		       !on ? 24'h000000 :
		       is_trig_d ? 24'hffff00 : after_d ? 24'h40ff40 : 24'hffffff;
endmodule
