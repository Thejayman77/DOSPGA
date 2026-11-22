// Unit test of the write-back -> refill checker (gowin/rtl/gw_wbcheck.v) in
// SDRAM_32bit (gowin/rtl/gw_sdram32.v, GW_WBCHECK) against the SDRAM model.
// gowin/sim/wbcheck_unit/run.sh. 40.5 MHz, SDRAM clock 18.52 ns (270 deg)
// after the controller clock, rd_lat 0, as the SoC.
// Every case states its expected counter changes; the test prints PASS only
// if all of them hold. +TRACE prints every observed W/R beat of case 0.
`timescale 1ns / 1ps

module tb;
	reg clk = 0;
	always #12.3455 clk = ~clk;	// 40.5 MHz
	reg sdram_clk = 0;
	always @(clk) sdram_clk <= #18.518 clk;	// PSDA 12: 270 deg (transport delay)

	reg  [1:0] cmd = 0;
	reg [22:0] addr = 0;
	reg [15:0] din = 0;
	reg        src = 0;
	wire [15:0] dout;
	wire rd_valid, wr_valid, init_done;
	wire [1:0] ack;
	reg  rst = 1;
	reg  mark = 0;	// tracker freeze
	// port-A samples as the cache gives them: for a cache write-back (src), the
	// clock after each odd word is presented, dword wcnt>>1 = {odd word, even word}
	reg        p_v = 0, p_en = 0, p_skip = 0;
	reg  [3:0] p_idx = 0;
	reg [31:0] p_dw = 0;
	reg [15:0] p_even = 0;
	wire nCS, nRAS, nCAS, nWE, cke;
	wire [1:0] ba; wire [10:0] a; wire [31:0] dq; wire [3:0] dqm;
	wire mis, cleared; wire [9:0] mis_line;
	wire [23:0] n_wb, n_cmp, n_mis, n_noref, n_inv, n_bad;

	SDRAM_32bit #(.INIT_WAIT(2000)) dut (
		.sys_CLK(clk), .reset(rst), .rd_lat(1'b0), .init_done(init_done),
		.dbg_stream(1'b0), .dbg_beat_valid(), .dbg_beat(),
		.sys_CMD(cmd), .sys_ADDR(addr), .sys_DIN(din), .sys_DOUT(dout),
		.sys_rd_data_valid(rd_valid), .sys_wr_data_valid(wr_valid), .sys_cmd_ack(ack),
		.sdr_CKE(cke), .sdr_nCS(nCS), .sdr_nRAS(nRAS), .sdr_nCAS(nCAS), .sdr_nWE(nWE),
		.sdr_BA(ba), .sdr_A(a), .sdr_DQ(dq), .sdr_DQM(dqm),
		.sys_src(src), .wbc_mis(mis), .wbc_cleared(cleared), .wbc_mis_line(mis_line),
		.wbc_n_wb(n_wb), .wbc_n_cmp(n_cmp), .wbc_n_mis(n_mis), .wbc_n_noref(n_noref),
		.wbc_n_inv(n_inv), .wbc_n_bad(n_bad),
		.wbc_mark_fail(mark), .wbc_cap_sel(16'h8000), .wbc_cap_q(),
		.wbc_p_v(p_v), .wbc_p_idx(p_idx), .wbc_p_dw(p_dw)
	);
	sdram_model m (.clk(sdram_clk), .nCS(nCS), .nRAS(nRAS), .nCAS(nCAS), .nWE(nWE),
	               .BA(ba), .A(a), .DQ(dq), .DQM(dqm));

	// distinct data in every word: address, seed and word index
	reg [15:0] seed = 0;
	function [15:0] pat(input [20:0] ua, input [5:0] n, input [15:0] sd);
		pat = {ua[11:4], 2'b00, n} ^ sd ^ {n, 10'h2a5} ^ (n[2] ? 16'h0020 : 16'h0);	// bit 5 of odd words varies by beat
	endfunction

	// write data: the word for each wr_valid cycle, two cycles later
	reg [5:0] wcnt = 0, rcnt = 0;
	reg [20:0] base = 0;
	reg [15:0] dn, xor_word = 0;
	reg  [5:0] xor_at = 0;
	reg        xor_en = 0;
	integer data_errs = 0;
	reg [15:0] rd_seed = 0;
	always @(posedge clk) begin
		if (wr_valid) wcnt <= wcnt + 1;
		dn  <= pat(base, wcnt, seed) ^ ((xor_en && wcnt == xor_at) ? xor_word : 16'h0);
		din <= dn;
		p_v <= 0;
		if (wr_valid && !wcnt[0]) p_even <= pat(base, wcnt, seed);
		if (wr_valid && wcnt[0] && p_en && !(p_skip && wcnt == 6'd7)) begin
			p_v <= 1; p_idx <= wcnt[4:1]; p_dw <= {pat(base, wcnt, seed), p_even};
		end
		if (rd_valid) begin
			rcnt <= rcnt + 1;
			if (dout !== pat(base, rcnt, rd_seed)) data_errs = data_errs + 1;
		end
	end

	reg trace = 0;
	always @(posedge clk) if (trace) begin
		if (dut.wbc.cur_beat && dut.wbc.cur_cmd == 2'b01) $display("W beat %0d: %h", dut.wbc.cur_n, dut.wbc.wdata);
		if (dut.wbc.cur_beat && dut.wbc.cur_cmd == 2'b11) $display("R beat %0d: %h", dut.wbc.cur_n, dut.wbc.rdata);
		if (dut.wbc.d_v) $display("CRC %s line %h: %h", dut.wbc.d_cmd == 2'b01 ? "W" : "R", dut.wbc.d_idx, dut.wbc.d_crc);
	end

	task burst(input [1:0] c, input s, input [20:0] ua);
		begin
			@(posedge clk); base <= ua; addr <= {2'b00, ua}; cmd <= c; src <= s; wcnt <= 0; rcnt <= 0;
			while (ack == 0) @(posedge clk);
			cmd <= 0; src <= 0;
			while (ack != 0 || rd_valid) @(posedge clk);
			repeat (12) @(posedge clk);
		end
	endtask
	function [20:0] L(input [16:0] line); L = {line, 4'b0000}; endfunction

	integer fails = 0;
	reg [23:0] w0, c0, m0, r0, i0, b0;
	task snap; begin w0 = n_wb; c0 = n_cmp; m0 = n_mis; r0 = n_noref; i0 = n_inv; b0 = n_bad; end endtask
	task expect(input [8*80-1:0] name, input integer dw, dc, dm, dr, di, db);
		begin
			if (n_wb - w0 != dw || n_cmp - c0 != dc || n_mis - m0 != dm || n_noref - r0 != dr || n_inv - i0 != di || n_bad - b0 != db) begin
				$display("FAIL %0s: d(wb cmp mis noref inv bad) = %0d %0d %0d %0d %0d %0d, expected %0d %0d %0d %0d %0d %0d",
				         name, n_wb - w0, n_cmp - c0, n_mis - m0, n_noref - r0, n_inv - i0, n_bad - b0, dw, dc, dm, dr, di, db);
				fails = fails + 1;
			end else
				$display("ok   %0s: d(wb cmp mis noref inv bad) = %0d %0d %0d %0d %0d %0d", name,
				         n_wb - w0, n_cmp - c0, n_mis - m0, n_noref - r0, n_inv - i0, n_bad - b0);
		end
	endtask

	// beat[21] of each of the line's 16 words as stored in the SDRAM model now
	function [15:0] sbits(input [16:0] line);
		integer j;
		for (j = 0; j < 16; j = j + 1) sbits[j] = m.mem[{line, 4'b0000} + j][21];
	endfunction
	integer k, k2, k3;
	reg [15:0] bt_s;
	reg frz_acc = 1;
	task bt_expect(input [8*80-1:0] name, input [9:0] idx, input wv, pv, input [15:0] w, pp);
		reg [35:0] e;
		begin
			repeat (8) @(posedge clk); e = dut.wbc.bt[idx];
			if (e[32] !== wv || e[33] !== pv || (wv && e[15:0] !== w) || (pv && e[31:16] !== pp) || (!pv && e[31:16] !== 16'h0) || (!wv && e !== 36'd0) || e[35:34] !== 2'b00) begin
				$display("FAIL %0s: entry W %h P %h wv %b pv %b; expected W %h P %h wv %b pv %b", name,
				         e[15:0], e[31:16], e[32], e[33], w, pp, wv, pv);
				fails = fails + 1;
			end else
				$display("ok   %0s: entry W %h P %h wv %b pv %b", name, e[15:0], e[31:16], e[32], e[33]);
		end
	endtask
	task burst_fast(input [1:0] c, input s, input [20:0] ua);	// no idle clocks afterwards
		begin
			@(posedge clk); base <= ua; addr <= {2'b00, ua}; cmd <= c; src <= s; wcnt <= 0; rcnt <= 0;
			while (ack == 0) @(posedge clk);
			cmd <= 0; src <= 0;
			while (ack != 0) @(posedge clk);
		end
	endtask
	initial begin
		if ($test$plusargs("FREEZE_CMP")) frz_acc = 0;
		rst = 1; repeat (4) @(posedge clk); rst = 0;
		wait (init_done);
		if (!cleared) begin $display("FAIL: table not cleared before init_done"); fails = fails + 1; end
		// background in the redirect target row 0x7F0 (case 5): known, different data
		seed = 16'h1111; burst(2'b01, 1'b0, {11'h7F0, 2'b00, 8'h50});

		// 0. smoke: write-back of line 0x805 then refill; beats printed
		trace = $test$plusargs("TRACE");
		snap; seed = 16'h0805; rd_seed = 16'h0805;
		burst(2'b01, 1'b1, L(17'h805)); burst(2'b11, 1'b0, L(17'h805));
		trace = 0;
		expect("0 write-back then refill", 1, 1, 0, 0, 0, 0);
		// 1. VGA read (command 10) of a region line: ignored
		snap; burst(2'b10, 1'b0, L(17'h805) + 3); expect("1 VGA read ignored", 0, 0, 0, 0, 0, 0);
		// 2. (A) flip a stored bit of the line after its write-back
		snap; seed = 16'h0806; burst(2'b01, 1'b1, L(17'h806));
		m.mem[L(17'h806) + 5] = m.mem[L(17'h806) + 5] ^ 32'h8;
		burst(2'b11, 1'b0, L(17'h806));
		expect("2 A: stored bit flipped -> mismatch", 1, 1, 1, 0, 0, 0);
		if (!(mis && mis_line == 10'h006)) begin $display("FAIL 2: first-mismatch latch line %h mis %b", mis_line, mis); fails = fails + 1; end
		// 3. first and last beat: flip beat 0, then beat 15
		snap; seed = 16'h0807; burst(2'b01, 1'b1, L(17'h807));
		m.mem[L(17'h807) + 0] = m.mem[L(17'h807) + 0] ^ 32'h80000000;
		burst(2'b11, 1'b0, L(17'h807));
		seed = 16'h0808; burst(2'b01, 1'b1, L(17'h808));
		m.mem[L(17'h808) + 15] = m.mem[L(17'h808) + 15] ^ 32'h1;
		burst(2'b11, 1'b0, L(17'h808));
		expect("3 beat 0 and beat 15 flips -> 2 mismatches", 2, 2, 2, 0, 0, 0);
		if (mis_line != 10'h006) begin $display("FAIL 3: first-mismatch latch moved to %h", mis_line); fails = fails + 1; end
		// 4. (B) one corrupted read beat, then a clean refill of the same line
		snap; seed = 16'h0809; burst(2'b01, 1'b1, L(17'h809));
		m.inj_rd_addr = L(17'h809) + 7; m.inj_rd_xor = 32'h00010000;
		burst(2'b11, 1'b0, L(17'h809)); burst(2'b11, 1'b0, L(17'h809));
		expect("4 B: read beat corrupted -> 1 mismatch, then clean", 1, 2, 1, 0, 0, 0);
		// 5. (C) a write-back stored at another row: the intended row keeps
		//    its older, different data
		snap; seed = 16'h080A; burst(2'b01, 1'b1, L(17'h80A));
		m.redir_en = 1; m.redir_from = L(17'h80A) >> 10; m.redir_to = 11'h7F0;
		seed = 16'h0A80; burst(2'b01, 1'b1, L(17'h80A));
		m.redir_en = 0;
		burst(2'b11, 1'b0, L(17'h80A));
		expect("5 C: write-back to the wrong row -> mismatch", 2, 1, 1, 0, 0, 0);
		if (m.redirected != 16) begin $display("FAIL 5: %0d beats redirected, expected 16", m.redirected); fails = fails + 1; end
		// 6. (F) another writer (source 0) after a valid write-back: entry invalid
		snap; seed = 16'h080B; burst(2'b01, 1'b1, L(17'h80B));
		seed = 16'h0B08; burst(2'b01, 1'b0, L(17'h80B));
		burst(2'b11, 1'b0, L(17'h80B));
		expect("6 F: non-cache write invalidates -> no reference", 1, 0, 0, 1, 1, 0);
		// 7. (D) corruption before W (in the data handed to the controller):
		//    the CRC is of the corrupted data, the refill matches it
		snap; seed = 16'h080C; rd_seed = 16'h080C; xor_en = 1; xor_at = 9; xor_word = 16'h0400;
		k = data_errs; burst(2'b01, 1'b1, L(17'h80C)); xor_en = 0;
		burst(2'b11, 1'b0, L(17'h80C));
		expect("7 D: error before W -> no mismatch", 1, 1, 0, 0, 0, 0);
		if (data_errs - k != 1) begin $display("FAIL 7: client saw %0d wrong words, expected 1", data_errs - k); fails = fails + 1; end
		// 8. lines outside the region are ignored
		snap; seed = 16'h040F; burst(2'b01, 1'b1, L(17'h40F)); burst(2'b11, 1'b0, L(17'h40F));
		burst(2'b01, 1'b1, L(17'hC00)); burst(2'b11, 1'b0, L(17'hC00));
		expect("8 outside the region ignored", 0, 0, 0, 0, 0, 0);
		// 9. a region refill not aligned to a line: anomaly, not compared
		snap; burst(2'b11, 1'b0, L(17'h805) + 8);
		expect("9 misaligned region refill -> bad", 0, 0, 0, 0, 0, 1);
		// 10. a region line refilled with no write-back since the clear
		snap; burst(2'b11, 1'b0, L(17'h8FF));
		expect("10 never written -> no reference", 0, 0, 0, 1, 0, 0);
		// 11. aborted write-back: controller reset in the middle of the burst.
		//     The entry was invalidated at the start; nothing is stored.
		snap; seed = 16'h080E; burst(2'b01, 1'b1, L(17'h80E));	// valid entry first
		seed = 16'h0E80;
		@(posedge clk); base <= L(17'h80E); addr <= {2'b00, L(17'h80E)}; cmd <= 2'b01; src <= 1; wcnt <= 0;
		while (ack == 0) @(posedge clk);
		cmd <= 0; src <= 0;
		repeat (20) @(posedge clk);	// some WRITEs issued
		rst = 1; repeat (2) @(posedge clk); rst = 0;
		wait (init_done); repeat (4) @(posedge clk);
		burst(2'b11, 1'b0, L(17'h80E));	// first command after the abort: flagged (previous incomplete)
		expect("11 aborted write-back -> no reference (+1 bad for the cut transaction)", 1, 0, 0, 1, 0, 1);

		// ---- lane-2 bit-5 tracker, port-A revision: W (controller beat) and P (cache port A) ----
		p_en = 1;
		// 12. write-back: W = P = the stored bits, beats 0..15 distinguishable
		seed = 16'h08A0; burst(2'b01, 1'b1, L(17'h8A0));
		bt_expect("12 write-back: W = P", 10'h0A0, 1, 1, sbits(17'h8A0), sbits(17'h8A0));
		bt_s = sbits(17'h8A0);
		if (bt_s == 16'h0000 || bt_s == 16'hffff || bt_s[0] == bt_s[15]) begin
			$display("FAIL 12: bit pattern %h does not tell beat 0 from beat 15", bt_s); fails = fails + 1; end
		// 13. a port-A sample missing (dword 3): W valid, P not
		p_skip = 1; seed = 16'h08A1; burst(2'b01, 1'b1, L(17'h8A1)); p_skip = 0;
		bt_expect("13 a P sample missing -> pv 0", 10'h0A1, 1, 0, sbits(17'h8A1), 16'h0);
		// 14. a new write invalidates at acceptance (before its beats), then sets W/P
		@(posedge clk); base <= L(17'h8A0); addr <= {2'b00, L(17'h8A0)}; cmd <= 2'b01; src <= 1; wcnt <= 0; seed = 16'h0A08;
		while (ack == 0) @(posedge clk);
		cmd <= 0; src <= 0; repeat (6) @(posedge clk);
		if (dut.wbc.bt[10'h0A0] !== 36'd0) begin $display("FAIL 14: entry %h not invalid during the write", dut.wbc.bt[10'h0A0]); fails = fails + 1; end
		while (ack != 0) @(posedge clk); repeat (12) @(posedge clk);
		bt_expect("14 new write: invalid at acceptance, then W/P", 10'h0A0, 1, 1, sbits(17'h8A0), sbits(17'h8A0));
		// 15. another writer (no port-A samples) leaves the entry invalid
		p_en = 0; seed = 16'h1A08; burst(2'b01, 1'b0, L(17'h8A0)); p_en = 1;
		bt_expect("15 other writer -> invalid", 10'h0A0, 0, 0, 16'h0, 16'h0);
		// 16. the aborted write-back of case 11 left its entry invalid
		bt_expect("16 aborted write (case 11)", 10'h00E, 0, 0, 16'h0, 16'h0);
		// 17. error between P and W: the data handed to the controller differs from
		//     port A in word 17 (odd word of dword 8), bit 5: W bit 8 flips, P does not
		seed = 16'h08A2; xor_en = 1; xor_at = 17; xor_word = 16'h0020;
		burst(2'b01, 1'b1, L(17'h8A2)); xor_en = 0;
		bt_expect("17 between P and W: W differs at beat 8", 10'h0A2, 1, 1, sbits(17'h8A2), sbits(17'h8A2) ^ 16'h0100);
		// 18. back-to-back write-backs of one line: the second one stands
		seed = 16'h08A3; burst_fast(2'b01, 1'b1, L(17'h8A3)); seed = 16'h3A80; burst_fast(2'b01, 1'b1, L(17'h8A3)); repeat (12) @(posedge clk);
		bt_expect("18 back-to-back write-backs", 10'h0A3, 1, 1, sbits(17'h8A3), sbits(17'h8A3));
		if (n_bad - b0 != 1) begin $display("FAIL tracker: anomalies %0d since case 11 (expected only case 11's)", n_bad - b0); fails = fails + 1; end
		// 19. freeze (sticky, so last): FREEZE=ACC closes on the clock a write-back
		//     of line 0x8A4 is accepted, FREEZE=CMP on the clock its completion reaches
		//     the queue; both must still be stored; a write-back accepted after the
		//     close must change nothing; drained only when all is applied
		seed = 16'h08A4;
		@(posedge clk); base <= L(17'h8A4); addr <= {2'b00, L(17'h8A4)}; cmd <= 2'b01; src <= 1; wcnt <= 0;
		if (frz_acc) begin while (!dut.wbc.acc) @(negedge clk); mark = 1; @(posedge clk); #1 mark = 0; end
		while (ack == 0) @(posedge clk);
		cmd <= 0; src <= 0;
		if (!frz_acc) begin while (!(dut.wbc.d_v && dut.wbc.d_rec)) @(negedge clk); mark = 1; @(posedge clk); #1 mark = 0; end
		if (!dut.wbc.closed) begin $display("FAIL 19: not closed"); fails = fails + 1; end
		while (!dut.wbc.bt_drained) @(posedge clk);
		while (ack != 0) @(posedge clk);
		bt_expect(frz_acc ? "19 ACC: accepted with the freeze, still stored" : "19 CMP: completing at the freeze, still stored",
		          10'h0A4, 1, 1, sbits(17'h8A4), sbits(17'h8A4));
		k = sbits(17'h8A4);
		seed = 16'h4A80; burst(2'b01, 1'b1, L(17'h8A4));
		bt_expect("19 after the close: unchanged", 10'h0A4, 1, 1, k[15:0], k[15:0]);
		if (dut.wbc.post != 1) begin $display("FAIL 19: post %0d, expected 1", dut.wbc.post); fails = fails + 1; end

		$display("summary: wb %0d cmp %0d mis %0d noref %0d inv %0d bad %0d; first mismatch line %h; client data errors %0d; model protocol errors %0d",
		         n_wb, n_cmp, n_mis, n_noref, n_inv, n_bad, mis_line, data_errs, m.errors);
		if (fails == 0 && m.errors == 2) $display("PASS");	// the 2 model errors: case 11's reset mid-burst (WRITE with DQM set)
		else $display("FAIL (%0d cases, %0d model errors)", fails, m.errors);
		$finish;
	end
	initial begin #50_000_000 $display("TIMEOUT"); $finish; end
endmodule
