// Zero-delay gate-level simulation of a Gowin-synthesized Nano 20K top
// (impl/gwsynthesis/nano20k.vg) with Gowin's primitive models: tests the
// netlist's logic, independent of placement and timing. Only the board's
// pins are used: 27 MHz clock, SDRAM model, and the BL616 serial port
// (commands in, telemetry out, printed as "UART <line>").
//   gowin/sim/run_gate.sh NETLIST [sim_ns]   (+CMD="..." commands, ';'-separated)
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.
`timescale 1ns / 1ps
module tb_gate;
	reg clk_27 = 0;
	always #18.5185 clk_27 = ~clk_27;

	wire        sdr_clk, sdr_cke, sdr_cs_n, sdr_cas_n, sdr_ras_n, sdr_wen_n;
	wire [31:0] sdr_dq;
	wire [10:0] sdr_a;
	wire  [1:0] sdr_ba;
	wire  [3:0] sdr_dqm;
	wire  [5:0] led;
	wire        uart_tx;
	reg         uart_rx = 1;

	// Gowin's flip-flop models read GSR.GSRO (global set/reset) from an
	// instance named GSR in the testbench; inactive (GSRI = 1) so they run.
	GSR GSR (.GSRI(1'b1));

	nano20k_top dut (
		.clk_27(clk_27), .key_s1(1'b0), .key_s2(1'b0), .led(led), .uart_tx(uart_tx), .uart_rx(uart_rx),
		.tmds_clk_p(), .tmds_clk_n(), .tmds_d_p(), .tmds_d_n(),
		.sd_clk(), .sd_cmd(), .sd_dat0(1'b1), .sd_dat3(), .pa_en(),
		.O_sdram_clk(sdr_clk), .O_sdram_cke(sdr_cke), .O_sdram_cs_n(sdr_cs_n),
		.O_sdram_cas_n(sdr_cas_n), .O_sdram_ras_n(sdr_ras_n), .O_sdram_wen_n(sdr_wen_n),
		.IO_sdram_dq(sdr_dq), .O_sdram_addr(sdr_a), .O_sdram_ba(sdr_ba), .O_sdram_dqm(sdr_dqm)
	);
	sdram_model m (.clk(sdr_clk), .nCS(sdr_cs_n), .nRAS(sdr_ras_n), .nCAS(sdr_cas_n),
	               .nWE(sdr_wen_n), .BA(sdr_ba), .A(sdr_a), .DQ(sdr_dq), .DQM(sdr_dqm));

	// ---- serial: 115200 8N1, by time ----
	localparam real BIT = 1.0e9 / 115200.0;
	string cmd, line;
	integer ci, cb;
	initial begin
		if (!$value$plusargs("CMD=%s", cmd)) cmd = "";
		#1_000_000;		// PLLs locked, receiver running; the CPU is held until R
		line = {cmd, "\r", "R", "\r"};
		for (ci = 0; ci < line.len(); ci = ci + 1) if (line[ci] == ";") line[ci] = "\r";
		for (ci = 0; ci < line.len(); ci = ci + 1) begin
			uart_rx = 0; #(BIT);
			for (cb = 0; cb < 8; cb = cb + 1) begin uart_rx = line[ci] >> cb & 1; #(BIT); end
			uart_rx = 1; #(2 * BIT);
		end
		$display("%t sent \"%0s\" + R", $time, cmd);
	end

	reg  [7:0] ub;
	string ul = "";
	integer ulen = 0, k;
	always @(negedge uart_tx) begin
		#(BIT * 1.5);
		for (k = 0; k < 8; k = k + 1) begin ub[k] = uart_tx; #(BIT); end
		if (ub == 8'h0a) begin
			$display("UART %0s", ul); $fflush;
			ulen = 0; ul = "";
		end else if (ub != 8'h0d && ulen < 100) begin
			ul = {ul, string'(ub)}; ulen = ulen + 1;
		end
	end

	// ---- bus transactions, from the bus recorder's ring-RAM write port ----
	// (tr/ring_ring_0_{0..3}_s: SDPB, port A writes one 60-bit entry per CEA
	// clock; bus_trace.v format). With a trigger that never fires (CMD "C
	// FFFF") the recorder never freezes, so this sees every entry.
	// BUS lines for the first BUSLOG_MS ms (default 40) for comparison with
	// the RTL simulation; the shadow check (as gowin/tools/shadow_check.py)
	// runs for the whole run and prints every mismatch (first 50).
	wire [59:0] ent = {dut.tr.ring_ring_0_3_s.DI[11:0], dut.tr.ring_ring_0_2_s.DI[15:0],
	                   dut.tr.ring_ring_0_1_s.DI[15:0], dut.tr.ring_ring_0_0_s.DI[15:0]};
	wire        ent_we = dut.tr.ring_ring_0_0_s.CEA;
	integer buslog_ms = 40, nent = 0, nbad = 0, nreads = 0, kk;
	integer n81e = 0;
	reg     want_rd = 0;
	byte unsigned sh [int];
	int          shn [int];
	initial if (!$value$plusargs("BUSLOG_MS=%d", buslog_ms)) buslog_ms = 40;
	always @(posedge dut.clk_sdr) if (ent_we) begin : bus
		reg [3:0] t; reg [23:0] a; reg [31:0] d; reg [19:0] wa;
		t = ent[59:56]; a = ent[55:32]; d = ent[31:0];
		nent = nent + 1;
		if ($time < buslog_ms * 64'd1000000) $display("BUS %h %06h %08h", t, a, d);
		wa = {a[19:2], 2'b00};
		// the dispAX INT 10h return address: pushes of D81E/D81C to 0:03F6 and
		// the next read of word 0:03F4 after each one
		if (wa == 20'h003F4 && t[3:2] == 2'b11 && a[23:22] == 2'b11 &&
		    (d[31:16] == 16'hD81E || d[31:16] == 16'hD81C)) begin
			if (d[31:16] == 16'hD81E) n81e = n81e + 1;
			if (n81e <= 20 || d[31:16] == 16'hD81C)
				$display("%t SEQ entry %0d: push %h to 0:03F6 (D81E pushes so far %0d)", $time, nent, d[31:16], n81e);
			want_rd = 1; $fflush;
		end else if (wa == 20'h003F4 && t[3:2] == 2'b10 && want_rd) begin
			if (n81e <= 20) $display("%t SEQ entry %0d: read word 0:03F4 = %h (return IP %h)", $time, nent, d, d[31:16]);
			want_rd = 0; $fflush;
		end
		if (t[3:2] == 2'b11) begin
			for (kk = 0; kk < 4; kk = kk + 1) if (a[20 + kk]) begin sh[wa + kk] = d[8*kk +: 8]; shn[wa + kk] = nent; end
		end else if (t[3:2] == 2'b10) begin
			nreads = nreads + 1;
			for (kk = 0; kk < 4; kk = kk + 1)
				if (sh.exists(wa + kk) && sh[wa + kk] != d[8*kk +: 8]) begin
					nbad = nbad + 1;
					if (nbad <= 50) $display("%t MISMATCH entry %0d: byte %05h read %02h, last written %02h at entry %0d",
						$time, nent, wa + kk, d[8*kk +: 8], sh[wa + kk], shn[wa + kk]);
					$fflush;
				end
		end else if (t == 4'h6 && a[15:0] >= 16'h80 && a[15:0] <= 16'h8f) begin
			sh.delete(); shn.delete();
		end
	end
	final $display("shadow check: %0d entries, %0d reads, %0d mismatched bytes; D81E return-address pushes: %0d", nent, nreads, nbad, n81e);

	// clocks and PLL lock (nets of the netlist's top module)
	integer n_sdr = 0, n_pix = 0;
	always @(posedge dut.clk_sdr) n_sdr = n_sdr + 1;
	always @(posedge dut.pclk) n_pix = n_pix + 1;
	integer n_tx = 0;
	always @(uart_tx) n_tx = n_tx + 1;
	initial begin
		#200_000; $display("%t mlock %b vlock %b  clk_sdr edges %0d  pclk edges %0d  uart_tx %b", $time, dut.mlock, dut.vlock, n_sdr, n_pix, uart_tx);
		repeat (10) begin
			#1_000_000;
			$display("%t SDR st %h  bl req_d %b addr_x %h addr %h clr %b loaded %b  mrst_sr %b", $time,
				dut.sys_inst.SDR.st, dut.bl.req_d, dut.bl.bios_addr_x_Z, dut.bl.bios_addr_Z, dut.bios_clr, dut.bios_loaded, dut.mrst_sr);
		end
		forever begin
			#10_000_000;
			$display("%t bios_loaded %b bios_clr %b cpu_reset %b  uart_tx toggles %0d  bus entries %0d", $time,
				dut.bios_loaded, dut.bios_clr, dut.cpu_reset, n_tx, nent);
		end
	end

	reg [31:0] t_ms = 0;
	integer last_nent = 0;
	always #100_000_000 begin
		t_ms = t_ms + 100;
		$display("--- %0d ms  bus entries %0d  reads %0d  mismatches %0d", t_ms, nent, nreads, nbad);
		if (nent == last_nent && t_ms > 100)
			$display("WARNING: no bus entries in the last 100 ms (recorder frozen or CPU stopped): results after this are not covered");
		last_nent = nent;
		$fflush;
	end
	initial begin
`ifdef SIM_NS
		#(`SIM_NS);
`else
		#(2_600_000_000.0);
`endif
		$finish;
	end
endmodule
