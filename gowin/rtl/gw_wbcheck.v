// Write-back -> refill boundary checker (diagnostic, GW_WBCHECK; design:
// gowin/experiments/wbcheck/DESIGN.md). Passive: it only observes
// gw_sdram32's command acceptance and the 32-bit beats at its I/O data
// registers, and drives no functional signal.
//
// For SDRAM lines L with L[16:10] == REGION (L = sys_ADDR[20:4], 64-byte
// lines; REGION 2 = physical 0x20000-0x2FFFF):
// - a command-01 write to a region line invalidates its entry when the
//   command is accepted; a complete (16-beat) write whose source is the cache
//   write-back then stores {valid, CRC} of its 16 beats;
// - a complete (16-beat) command-11 refill of a region line with a valid entry
//   is compared with it; the first mismatch is latched (sticky until
//   reconfiguration). The entry stays valid (a read does not change SDRAM).
// CRC: CRC-32, polynomial 0x04C11DB7 (normal, MSB-first), each 32-bit beat
// fed bit 31 first, beats in transfer order 0..15, initial value 0xFFFFFFFF,
// no final XOR, no reflection (the CRC-32/MPEG-2 convention). The beat is
// registered first and the CRC updated one clock later (beats are at least
// 2 clocks apart), so the CRC logic only sees registered inputs.
//
// Lane-2 bit-5 tracking (BITTRACK_DESIGN.md, "port-A" revision): for every
// region line, bit 21 (byte lane 2, bit 5) of each of the 16 dwords of its last
// complete cache write-back at two points: P, the cache RAM's port-A output
// (cache_QA) as ddr_dout takes the dword's odd word, and W, the beat the SDRAM
// controller issues ({din_q, din_lo}). Table operations go through one in-order
// sequencer (invalidate at write acceptance, store at write completion). The
// tracker only observes; nothing in the memory path waits for it.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module gw_wbcheck #(
	parameter [6:0] REGION = 7'd2
) (
	input             clk,
	input             acc,		// gw_sdram32 accepted a command this clock
	input       [1:0] acc_cmd,	// 01 write 16 beats, 10 VGA read 8 beats, 11 refill 16 beats
	input             acc_src,	// command 01 only: 1 = cache write-back (ddr_186)
	input      [20:0] acc_addr,	// sys_ADDR at acceptance (32-bit column units)
	input             wbeat,	// a WRITE is issued with dq_out <= wdata
	input      [31:0] wdata,
	input             rbeat,	// the controller consumes rdata (= dq_in) as a read beat
	input      [31:0] rdata,

	output reg        mis = 0,	// a mismatch has been seen (sticky)
	output reg  [9:0] mis_line = 0,	// first mismatch: line index within the region
	output reg [31:0] mis_exp = 0, mis_act = 0, mis_cyc = 0,
	output reg [23:0] mis_n_wb = 0, mis_n_cmp = 0,	// counters at the first mismatch
	output reg [23:0] n_wb = 0,	// complete cache write-backs recorded
	output reg [23:0] n_cmp = 0,	// complete refills compared with a valid entry
	output reg [23:0] n_mis = 0,	// of those, mismatches
	output reg [23:0] n_noref = 0,	// complete region refills with no valid entry
	output reg [23:0] n_inv = 0,	// region writes from another source (entry left invalid)
	output reg [23:0] n_bad = 0,	// anomalies (see below)
	output reg        cleared = 0,	// table initialisation done

	// ---- lane-2 bit-5 tracker ----
	input             mark_fail,	// accepted OUT E0 of 0BF0/0BAD/0E6E/0E7E: close (freeze)
	input      [15:0] cap_sel,	// readout select (port E4): [15] status word n, else {line[9:0], field[1:0]}
	output reg [15:0] cap_q = 0,	// selected word (a few clocks after cap_sel)
	output            bt_closed, bt_drained,
	input             p_v,		// cache_QA holds dword p_idx of the line being written back
	input       [3:0] p_idx,
	input      [31:0] p_dw
);
	function [31:0] crc32_step(input [31:0] c, input [31:0] d);
		integer i;
		reg [31:0] r;
		begin
			r = c;
			for (i = 31; i >= 0; i = i - 1)
				r = {r[30:0], 1'b0} ^ ((r[31] ^ d[i]) ? 32'h04C11DB7 : 32'h0);
			crc32_step = r;
		end
	endfunction

	function [23:0] sat(input [23:0] v);
		sat = &v ? v : v + 1'd1;
	endfunction

	// ---- table: 1024 x {valid, CRC}; one write and one read port ----
	reg [32:0] tbl [0:1023];
	reg        t_we = 0;
	reg  [9:0] t_wa = 0, t_ra = 0;
	reg [32:0] t_wd = 0, t_q = 0;
	always @(posedge clk) begin
		if (t_we) tbl[t_wa] <= t_wd;
		t_q <= tbl[t_ra];
	end

	reg [31:0] cyc = 0;
	reg [10:0] clr_a = 0;	// clear sweep 0..1023 after configuration

	// ---- transaction whose beats are arriving: latched at acceptance ----
	reg        cur_act = 0;
	reg  [1:0] cur_cmd = 0;
	reg        cur_src = 0, cur_reg = 0, cur_al = 0;
	reg  [9:0] cur_idx = 0;
	reg  [4:0] cur_n = 0;	// beats seen so far
	wire [4:0] cur_len  = cur_cmd == 2'b10 ? 5'd8 : 5'd16;
	wire       cur_beat = cur_act && (cur_cmd == 2'b01 ? wbeat : rbeat);
	wire       cur_end  = cur_beat && cur_n == cur_len - 1'd1;
	wire       acc_in   = acc_addr[20:14] == REGION;	// line[16:10]
	wire [9:0] acc_idx  = acc_addr[13:4];

	// ---- tracker: per-transaction fields (latched at acceptance) ----
	reg        closed = 0;	// frozen by mark_fail (sticky)
	reg  [7:0] post = 0;	// region transfers accepted after the close (saturating)
	reg        cur_rec = 0;	// the current transaction is a tracked region transfer
	reg [15:0] cur_p = 0;	// P: bit 21 of each port-A dword sample, by p_idx
	reg  [4:0] cur_pn = 0;	// P samples so far
	reg        cur_pok = 1;	// they came in order 0..15, one each
	reg [15:0] cur_bits = 0;	// beat[21] of its beats so far
	wire       cur_b21 = cur_cmd == 2'b01 ? wdata[21] : rdata[21];
	wire [15:0] cur_bits_n = cur_bits | ({15'd0, cur_b21} << cur_n[3:0]);
	reg        inv_pend = 0;	// a write's invalidation waiting for earlier updates
	reg  [9:0] inv_idx = 0;

	// ---- beat pipeline ----
	reg [31:0] b_d = 0;
	reg        b_v = 0, b_first = 0, b_last = 0;
	reg  [1:0] b_cmd = 0;
	reg        b_src = 0, b_reg = 0, b_al = 0;
	reg  [9:0] b_idx = 0;
	reg [31:0] crc = 32'hffffffff;
	wire [31:0] crc_n = crc32_step(b_first ? 32'hffffffff : crc, b_d);
	reg        d_v = 0;	// a transaction's last beat has been folded in
	reg  [1:0] d_cmd = 0;
	reg        d_src = 0, d_reg = 0, d_al = 0;
	reg  [9:0] d_idx = 0;
	reg [31:0] d_crc = 0;
	reg        b_rec = 0, d_rec = 0, c_rec = 0, q_rec = 0;
	reg [15:0] b_p = 0, d_p = 0;
	reg        b_pv = 0, d_pv = 0;
	reg [15:0] b_bits = 0, d_bits = 0, c_bits = 0, q_bits = 0;
	reg        c_v = 0, q_v = 0;	// refill: table read issued / data valid
	reg  [9:0] c_idx = 0, q_idx = 0;
	reg [31:0] c_crc = 0, q_crc = 0;

	// operation queue, 4 deep: {type 1 inv / 2 write-back / 3 refill, index, bits, crc}
	reg [45:0] fq [0:3];	// {P, type, index, W bits, {0, pv}}
	reg  [2:0] f_wp = 0, f_rp = 0;	// 3-bit pointers: f_wp - f_rp = entries (0..4)
	wire [2:0] f_n = f_wp - f_rp;
	reg        op_push;
	reg  [1:0] op_t, op_c;
	reg  [9:0] op_i;
	reg [15:0] op_b, op_p;
	wire       pipe_busy = (b_v && b_last && b_rec) || (d_v && d_rec) || (c_v && c_rec) || (q_v && q_rec);
	reg [15:0] n_unpaired = 0;
	// n_bad counts clocks with any of: a write beat with no write transaction,
	// a read beat with no read transaction, a command accepted while the
	// previous one still expects beats (other than its last beat this clock),
	// a command accepted before the table clear finished, a region write or
	// refill not aligned to a line, two table writes wanted in one clock.
	reg bad, we_now;
	always @(posedge clk) begin
		cyc <= cyc + 1'd1;
		bad = 0; we_now = 0; op_push = 0; op_t = 0; op_c = 0; op_i = 0; op_b = 0; op_p = 0;
		if (mark_fail) closed <= 1;
		t_we <= 0;

		if (wbeat && !(cur_act && cur_cmd == 2'b01)) bad = 1;
		if (rbeat && !(cur_act && cur_cmd[1])) bad = 1;

		// P: port-A samples of the cache write-back in progress
		if (p_v) begin
			if (cur_act && cur_cmd == 2'b01 && cur_src) begin
				cur_p[p_idx] <= p_dw[21]; cur_pn <= cur_pn + 1'd1;
				if (p_idx != cur_pn[3:0] || cur_pn[4]) cur_pok <= 0;
			end else bad = 1;	// a port-A write-back sample outside a cache write
		end

		// stage 1: register the beat with its transaction's identity
		b_v <= 0;
		if (cur_beat) begin
			b_v <= 1; b_d <= cur_cmd == 2'b01 ? wdata : rdata;
			b_first <= cur_n == 0; b_last <= cur_end;
			b_cmd <= cur_cmd; b_src <= cur_src; b_reg <= cur_reg; b_al <= cur_al; b_idx <= cur_idx;
			b_rec <= cur_end && cur_rec; b_bits <= cur_bits_n;
			b_p <= cur_p; b_pv <= cur_pok && cur_pn == 5'd16;
			cur_bits <= cur_bits_n;
			cur_n <= cur_n + 1'd1;
			if (cur_end) cur_act <= 0;
		end
		// acceptance (written after stage 1, so it takes over the cur_ registers)
		if (acc) begin
			if ((cur_act && !cur_end) || !cleared) bad = 1;
			cur_act <= acc_cmd != 2'b00;
			cur_cmd <= acc_cmd; cur_src <= acc_src;
			cur_reg <= acc_in && cleared; cur_al <= acc_addr[3:0] == 4'd0;
			cur_idx <= acc_idx; cur_n <= 0;
			// tracker: region refills and writes accepted before the close
			cur_rec <= acc_in && cleared && acc_addr[3:0] == 4'd0 && acc_cmd != 2'b10 && !closed;
			cur_bits <= 0; cur_p <= 0; cur_pn <= 0; cur_pok <= 1;
			if (acc_in && cleared && acc_cmd != 2'b10 && closed && post != 8'hff) post <= post + 1'd1;
			if (acc_in && cleared && acc_cmd == 2'b01 && !closed) begin	// rule 1: invalidate, in order
				if (inv_pend) bad = 1;
				inv_pend <= 1; inv_idx <= acc_idx;
			end
			if (acc_in && acc_cmd != 2'b10 && acc_addr[3:0] != 4'd0) bad = 1;
			if (acc_cmd == 2'b01 && acc_in && cleared) begin	// invalidate at the start
				we_now = 1; t_we <= 1; t_wa <= acc_idx; t_wd <= 33'd0;
				if (!acc_src) n_inv <= sat(n_inv);
			end
		end

		// stage 2: CRC; the last beat hands the transaction to stage 3
		d_v <= 0;
		if (b_v) begin
			crc <= crc_n;
			if (b_last) begin
				d_v <= 1; d_crc <= crc_n;
				d_cmd <= b_cmd; d_src <= b_src; d_reg <= b_reg; d_al <= b_al; d_idx <= b_idx;
				d_rec <= b_rec; d_bits <= b_bits; d_p <= b_p; d_pv <= b_pv;
			end
		end

		// stage 3: store a cache write-back, or read the entry for a refill
		c_v <= 0;
		if (d_v && d_reg && d_al) begin
			if (d_cmd == 2'b01 && d_src) begin
				if (we_now) bad = 1;
				we_now = 1; t_we <= 1; t_wa <= d_idx; t_wd <= {1'b1, d_crc};
				n_wb <= sat(n_wb);
			end else if (d_cmd == 2'b11) begin
				t_ra <= d_idx; c_v <= 1; c_idx <= d_idx; c_crc <= d_crc;
				c_rec <= d_rec; c_bits <= d_bits;
			end
		end
		// stage 4: t_q now holds tbl[c_idx] (read on the previous clock)
		q_v <= c_v; q_idx <= c_idx; q_crc <= c_crc;
		q_rec <= c_rec; q_bits <= c_bits;
		if (q_v) begin
			if (!t_q[32]) n_noref <= sat(n_noref);
			else begin
				n_cmp <= sat(n_cmp);
				if (t_q[31:0] != q_crc) begin
					n_mis <= sat(n_mis);
					if (!mis) begin
						mis <= 1; mis_line <= q_idx; mis_exp <= t_q[31:0]; mis_act <= q_crc; mis_cyc <= cyc;
						mis_n_wb <= n_wb; mis_n_cmp <= n_cmp;
					end
				end
			end
		end

		// ---- tracker operations, in transaction order ----
		// completion of a cache write-back (rule 2): stage 3
		if (d_v && d_rec && d_cmd == 2'b01 && d_src) begin
			if (inv_pend) bad = 1;	// its own invalidation must have gone first
			op_push = 1; op_t = 2'd2; op_i = d_idx; op_b = d_bits; op_c = {1'b0, d_pv}; op_p = d_p;
		end
		// a write's invalidation (rule 1), once no earlier completion is pending
		if (inv_pend && !pipe_busy && !op_push) begin
			op_push = 1; op_t = 2'd1; op_i = inv_idx; op_b = 0; op_c = 0; op_p = 0; inv_pend <= 0;
		end
		if (op_push) begin
			if (f_n == 3'd4) bad = 1;	// queue full (should not happen)
			else begin fq[f_wp[1:0]] <= {op_p, op_t, op_i, op_b, op_c}; f_wp <= f_wp + 1'd1; end
		end

		// table clear after configuration (traffic before it ends is counted as bad)
		if (!cleared) begin
			t_we <= 1; t_wa <= clr_a[9:0]; t_wd <= 33'd0;
			clr_a <= clr_a + 1'd1;
			if (clr_a == 11'd1023) cleared <= 1;
		end

		if (bad) n_bad <= sat(n_bad);
	end

	// ---- tracker table: 1024 x 36 = {2'b00, pv, wv, P[15:0], W[15:0]} ----
	reg [35:0] bt [0:1023];
	reg        bt_we = 0;
	reg  [9:0] bt_wa = 0;
	reg [35:0] bt_wd = 0, bt_q = 0;
	reg  [9:0] e_idx = 0;	// sequencer: entry being updated
	reg [15:0] e_bits = 0;
	reg  [1:0] e_crc = 0, e_st = 0;	// 0 idle, 1 read issued, 2 merge
	wire [9:0] bt_ra = e_st != 0 ? e_idx : cap_sel[11:2];
	always @(posedge clk) begin
		if (bt_we) bt[bt_wa] <= bt_wd;
		bt_q <= bt[bt_ra];
	end
	always @(posedge clk) begin
		bt_we <= 0;
		if (!cleared) begin bt_we <= 1; bt_wa <= clr_a[9:0]; bt_wd <= 36'd0; end
		else case (e_st)
			2'd0: if (f_wp != f_rp) begin
				f_rp <= f_rp + 1'd1;
				case (fq[f_rp[1:0]][29:28])
					2'd1: begin bt_we <= 1; bt_wa <= fq[f_rp[1:0]][27:18]; bt_wd <= 36'd0; end	// invalidate
					default: begin bt_we <= 1; bt_wa <= fq[f_rp[1:0]][27:18];	// write-back: W, P, wv, pv
						bt_wd <= {2'd0, fq[f_rp[1:0]][0], 1'b1, fq[f_rp[1:0]][0] ? fq[f_rp[1:0]][45:30] : 16'h0, fq[f_rp[1:0]][17:2]}; end	// P only if complete
				endcase
			end
			default: e_st <= 2'd0;	// (no read-modify-write in this revision)
		endcase
	end
	assign bt_closed  = closed;
	assign bt_drained = closed && !(cur_act && cur_rec) && !pipe_busy && !inv_pend && f_wp == f_rp && e_st == 0;
	// readout: status words or entry fields, registered
	reg sel_s = 0; reg [3:0] sel_n = 0; reg [1:0] sel_f = 0;
	always @(posedge clk) begin
		sel_s <= cap_sel[15]; sel_n <= cap_sel[3:0]; sel_f <= cap_sel[1:0];
		if (sel_s) case (sel_n)
			4'd0: cap_q <= {closed, bt_drained, inv_pend, e_st != 0, 4'd0, post};
			4'd1: cap_q <= n_unpaired;
			4'd2: cap_q <= n_cmp[15:0];
			4'd3: cap_q <= n_wb[15:0];
			4'd4: cap_q <= n_mis[15:0];
			4'd5: cap_q <= n_bad[15:0];
			4'd6: cap_q <= n_noref[15:0];
			default: cap_q <= 16'hB175;
		endcase
		else case (sel_f)
			2'd0: cap_q <= bt_q[15:0];	// W
			2'd1: cap_q <= bt_q[31:16];	// P
			2'd2: cap_q <= {12'd0, bt_q[35:32]};	// {0, 0, pv, wv}
			default: cap_q <= 16'h0000;
		endcase
	end
endmodule
