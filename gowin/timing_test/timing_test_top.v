// Silicon-vs-STA timing test for the Tang Nano 20K (GW2AR-18).
//
// Three chains of one kind of logic each, 32 bits wide, with a tap after
// every stage:
//   A  LUT logic: 16 stages of y ^= ror(y,1) & ~ror(y,2) (one LUT level each)
//   B  carry chains: 8 stages of y += ror(y,7) (32-bit adders)
//   C  LUT-RAM async reads (RAM16SDP4, as the Next186 cache tags use):
//      6 stages of y[4k+:4] ^= ram[k][y[4(k+1)+:4]]
// The source register changes every other clock. Each tap is captured on
// the first clock after a change (1-cycle: the test) and on the second
// (2-cycle: settled, the reference). A tap whose real delay is over one
// period captures differently and sets its sticky flag. (The compare on
// the second clock is itself a 2-cycle path, so it's valid up to twice the
// tap delay.) Same path, same
// data, so no model of the logic is needed.
//
// The clock comes from an rPLL with a dynamic feedback divider, as in the
// nano20k debug build: f = 27 * m / 8 MHz, m set over the serial port with
// "F mm" (hex; 0C = 40.5 MHz). "R" clears the flags (they also clear on
// PLL re-lock). Every ~0.25 s the board sends
//   "M mm L l A aaaa B bb C bb"   ("M*" = load on, see below)
// m = multiplier, l = PLL locked, then the failed-tap bitmaps (bit i = tap
// after stage i+1). STA's delay for each tap is in the timing report
// (report_timing lines in timing_test.sdc).
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.
module timing_test_top (
	input  clk_27,
	input  uart_rx,
	output uart_tx
);
	// ---------------- clock ----------------
	wire [5:0] dyn_m;
	wire       clk, lock;
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(7),
		.DYN_FBDIV_SEL("true"), .FBDIV_SEL(11), .DYN_ODIV_SEL("false"), .ODIV_SEL(16),
		.PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
		.CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"),
		.CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) tpll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(6'd0 - dyn_m), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
		.CLKOUT(clk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3()
	);

	// ---------------- serial commands (27 MHz) ----------------
	wire clr_27, ram_we_27, load_27;
	uart_cmd #(.DIV(234), .HOLD_BITS(2)) uc (
		.clk(clk_27), .rx(uart_rx), .trig_match(), .trig_port(), .trig_data(), .trig_count(),
		.trig_post(), .trig_bad(ram_we_27), .trig_cyc(load_27), .trig_mem(), .trig_maddr(),
		.pll_m(dyn_m), .pll_psda(), .cpu_rst(clr_27)
	);

	// ---------------- test clock domain ----------------
	reg [2:0] clr_s = 0, we_s = 0, ld_s = 0;
	reg [3:0] lk_s = 0;
	always @(posedge clk) begin
		clr_s <= {clr_s[1:0], clr_27};
		we_s  <= {we_s[1:0], ram_we_27};
		ld_s  <= {ld_s[1:0], load_27};
		lk_s  <= {lk_s[2:0], lock};
	end
	wire clr = clr_s[2] | ~lk_s[3];

	reg        ph = 0;
	reg [31:0] lfsr = 32'h1;
	reg [31:0] src = 0 /* synthesis syn_preserve = 1 */;
	always @(posedge clk) begin
		ph <= ~ph;
		lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
		if (ph) src <= lfsr;
	end

	function [31:0] ror(input [31:0] v, input integer n);
		ror = (v >> n) | (v << (32 - n));
	endfunction

	// A: LUT stages
	wire [31:0] a [0:16] /* synthesis syn_keep = 1 */;
	assign a[0] = src;
	genvar i, k;
	generate for (i = 0; i < 16; i = i + 1) begin : sa
		assign a[i+1] = a[i] ^ (ror(a[i], 1) & ~ror(a[i], 2));
	end endgenerate

	// B: adder stages
	wire [31:0] b [0:8] /* synthesis syn_keep = 1 */;
	assign b[0] = src;
	generate for (i = 0; i < 8; i = i + 1) begin : sb
		assign b[i+1] = b[i] + ror(b[i], 7);
	end endgenerate

	// C: LUT-RAM stages: 8 RAM16 x 4 per stage, read asynchronously.
	// Writable (from src, on a serial command never sent) so synthesis keeps
	// them as RAM rather than turning them into logic.
	wire [31:0] c [0:6] /* synthesis syn_keep = 1 */;
	assign c[0] = src;
	generate for (i = 0; i < 6; i = i + 1) begin : sc
		for (k = 0; k < 8; k = k + 1) begin : r
			reg [3:0] m [0:15];
			integer j;
			initial for (j = 0; j < 16; j = j + 1) m[j] = (j * 7 + i * 3 + k * 5 + 1) & 15;
			always @(posedge clk) if (we_s[2]) m[src[3:0]] <= src[7:4] ^ k[3:0];
			assign c[i+1][4*k +: 4] = c[i][4*k +: 4] ^ m[c[i][4*((k+1)%8) +: 4]];
		end
	end endgenerate

	// switchable load (serial "K" on, "N" off): LD x 32 flip-flops that
	// toggle every clock through XOR logic, to see whether supply/thermal
	// stress from a busy chip moves the failure points. XOR-folded into one
	// bit that's reported, so synthesis keeps it.
	localparam LD = 200;
	reg [31:0] ld [0:LD-1];
	reg        ld_fold = 0;
	integer    li;
	initial for (li = 0; li < LD; li = li + 1) ld[li] = 32'h9e3779b9 * (li + 1);
	reg [31:0] ld_x;
	always @(posedge clk) if (ld_s[2]) begin
		ld[0] <= ~ld[0] ^ ror(ld[LD-1], 5);
		for (li = 1; li < LD; li = li + 1) ld[li] <= ~ld[li] ^ ror(ld[li-1], 3);
	end
	always @(posedge clk) begin
		ld_x = 0;
		for (li = 0; li < LD; li = li + 1) ld_x = ld_x ^ ld[li];
		ld_fold <= ^ld_x;
	end

	// taps: 16 + 8 + 6 = 30, each captured on both clocks
	wire [32*30-1:0] taps;
	generate
		for (i = 0; i < 16; i = i + 1) begin : ta assign taps[32*i +: 32] = a[i+1]; end
		for (i = 0; i < 8; i = i + 1)  begin : tb assign taps[32*(16+i) +: 32] = b[i+1]; end
		for (i = 0; i < 6; i = i + 1)  begin : tc assign taps[32*(24+i) +: 32] = c[i+1]; end
	endgenerate

	reg [29:0] fail = 0;
	generate for (i = 0; i < 30; i = i + 1) begin : cap
		reg [31:0] t1 /* synthesis syn_preserve = 1 */;	// 1 clock after src changed
		reg        bad = 0;
		always @(posedge clk) begin
			if (!ph) t1 <= taps[32*i +: 32];	// src changed on the previous edge
			// next edge: the tap has had two clocks, i.e. it's settled
			bad <= ph && t1 != taps[32*i +: 32];
			if (clr) fail[i] <= 0;
			else if (bad) fail[i] <= 1;
		end
	end endgenerate

	// ---------------- report (27 MHz) ----------------
	reg [29:0] fail_s1 = 0, fail_s2 = 0;
	reg  [1:0] lk27 = 0;
	always @(posedge clk_27) begin
		fail_s1 <= fail; fail_s2 <= fail_s1;	// static between clears
		lk27 <= {lk27[0], lock};
	end
	reg [1:0] ldf27 = 0, lde27 = 0;
	always @(posedge clk_27) begin ldf27 <= {ldf27[0], ld_fold}; lde27 <= {lde27[0], load_27}; end
	tt_report rep (.clk(clk_27), .tx(uart_tx), .m(dyn_m), .lock(lk27[1]), .fail(fail_s2),
	               .load(lde27[1]), .fold(ldf27[1]));
endmodule

// "M mm L l A aaaa B bb C bb\r\n" every ~0.25 s, 115200 baud from 27 MHz
module tt_report (
	input        clk,
	output reg   tx = 1,
	input  [5:0] m,
	input        lock,
	input [29:0] fail,
	input        load,
	input        fold
);
	localparam DIV = 234, N = 27;
	function [7:0] hx(input [3:0] n);
		hx = n < 10 ? 8'h30 + n : 8'h41 + n - 10;
	endfunction
	reg [29:0] f;
	reg  [5:0] lm;
	reg        ll, ll2, lf;
	reg  [4:0] ci = 0;
	reg  [7:0] ch;
	always @(*) case (ci)
		0: ch = "M"; 2: ch = hx({2'b00, lm[5:4]}); 3: ch = hx(lm[3:0]);
		5: ch = "L"; 7: ch = ll ? "1" : "0";
		9: ch = "A"; 11: ch = hx(f[15:12]); 12: ch = hx(f[11:8]); 13: ch = hx(f[7:4]); 14: ch = hx(f[3:0]);
		16: ch = "B"; 18: ch = hx(f[23:20]); 19: ch = hx(f[19:16]);
		21: ch = "C"; 23: ch = hx({2'b00, f[29:28]}); 24: ch = hx(f[27:24]);
		1: ch = ll2 ? "*" : " ";	// load on
		4: ch = lf ? "." : " ";
		25: ch = 8'h0d; 26: ch = 8'h0a;
		default: ch = 8'h20;
	endcase
	reg [22:0] tmr = 0;
	reg  [7:0] div = 0;
	reg  [3:0] bitn = 0;
	reg  [9:0] sh = 10'h3ff;
	reg        busy = 0, line = 0;
	always @(posedge clk) begin
		if (tmr != 0) tmr <= tmr - 1'd1;
		if (!busy) begin
			if (!line && tmr == 0) begin
				line <= 1; ci <= 0; f <= fail; lm <= m; ll <= lock; ll2 <= load; lf <= fold; tmr <= 23'd6_750_000;
			end else if (line) begin
				sh <= {1'b1, ch, 1'b0}; busy <= 1; bitn <= 0; div <= 0;
			end
		end else if (div == DIV - 1) begin
			div <= 0;
			tx <= sh[0]; sh <= {1'b1, sh[9:1]};
			if (bitn == 4'd10) begin
				busy <= 0; tx <= 1;
				if (ci == N - 1) line <= 0; else ci <= ci + 1'd1;
			end
			bitn <= bitn + 1'd1;
		end else
			div <= div + 1'd1;
	end
endmodule
