// System simulation of the Tang Nano 20K board top (gowin/nano20k) with
// behavioural Gowin primitives (gowin_prims_sim.v) and the SDRAM model.
// Run with gowin/sim/run_nano20k.sh. Prints boot milestones: PLL lock,
// SDRAM init, BIOS load, CPU reset release, the first video fetches,
// FifoStart (video timing start) and vsyncs, plus the CPU's first fetches.
`timescale 1ns / 1ps

module tb;
	reg clk_27 = 0;
	reg key_s2 = 0;
	reg key_s1 = 0;		// reset button (SPI_CHECK +SDRST test)
	wire uart_tx;
	reg  uart_rx = 1;

	// +CMD="T 03D4 FF18": send that command line, then "R" (restart the CPU so
	// the trigger takes effect), to uart_cmd at 115200 baud, as
	// gowin/tools/board_trace.py --cmd ... --cmd R does on the board
	string cmd, line;
	integer ci, cb;
	initial if ($value$plusargs("CMD=%s", cmd)) begin
		@(posedge dut.bios_loaded);	// clocks running; the CPU is held for the command
		line = {cmd, "\r", "R", "\r"};	// ';' separates several commands
		for (ci = 0; ci < line.len(); ci = ci + 1) if (line[ci] == ";") line[ci] = "\r";
		for (ci = 0; ci < line.len(); ci = ci + 1) begin
			uart_rx = 0; repeat (219) @(posedge dut.pclk);
			for (cb = 0; cb < 8; cb = cb + 1) begin
				uart_rx = line[ci] >> cb & 1;
				repeat (219) @(posedge dut.pclk);
			end
			uart_rx = 1; repeat (219 * 2) @(posedge dut.pclk);
		end
		$display("%t sent command \"%0s\"", $time, cmd);
	end
	// +BUSLOG: print every entry the recorder writes (frozen or not) from the
	// CPU's reset release on, as "BUS t aaaaaa dddddddd", so
	// trace_diff.py can find a board window anywhere in the run
	reg buslog = 0, bus_on = 0, cr_q = 1;
	initial buslog = $test$plusargs("BUSLOG");
	always @(posedge dut.clk_cpu) begin
		cr_q <= dut.cpu_reset;
		if (dut.cpu_reset) bus_on <= 0;
		else if (cr_q) bus_on <= buslog;
		if (bus_on && dut.tr.pop)
			$display("BUS %h %06h %08h%s", dut.tr.qd[dut.tr.qh][59:56], dut.tr.qd[dut.tr.qh][55:32],
				dut.tr.qd[dut.tr.qh][31:0], dut.tr.qd[dut.tr.qh][60] ? " *" : "");
	end
	// +SCREEN_AT=<ns>: send "S" (dump the rendered text screen as G lines)
	// at that time, without the command hold of +CMD
	integer scr_at, si, sb;
	reg [7:0] sch;
	initial if ($value$plusargs("SCREEN_AT=%d", scr_at)) begin
		#(scr_at);
		for (si = 0; si < 2; si = si + 1) begin
			sch = si == 0 ? "S" : 8'h0d;
			uart_rx = 0; repeat (219) @(posedge dut.pclk);
			for (sb = 0; sb < 8; sb = sb + 1) begin uart_rx = sch[sb]; repeat (219) @(posedge dut.pclk); end
			uart_rx = 1; repeat (219 * 2) @(posedge dut.pclk);
		end
	end
	always @(posedge dut.pclk) if (dut.uc.got) $display("%t uart_cmd got %h", $time, dut.uc.rbyte);
	reg cr_d = 0;
	always @(posedge dut.clk_cpu) begin
		cr_d <= dut.cpu_reset;
		if (dut.cpu_reset != cr_d) $display("%t cpu_reset -> %b (trigger %s %h %h %h)", $time, dut.cpu_reset,
			dut.rt_match ? "match" : "count", dut.rt_port, dut.rt_data, dut.rt_count);
	end
	always #18.5185 clk_27 = ~clk_27;

	wire        sdr_clk, sdr_cke, sdr_cs_n, sdr_cas_n, sdr_ras_n, sdr_wen_n;
	wire [31:0] sdr_dq;
	wire [10:0] sdr_a;
	wire  [1:0] sdr_ba;
	wire  [3:0] sdr_dqm;
	wire  [5:0] led;
	wire        sd_clk, sd_cmd, sd_dat3;
	reg         sd_miso = 1'b1;	// SPI_CHECK: MISO model; otherwise idle high

	nano20k_top dut (
		.clk_27(clk_27), .key_s1(key_s1), .key_s2(key_s2), .led(led), .uart_tx(uart_tx), .uart_rx(uart_rx),
		.tmds_clk_p(), .tmds_clk_n(), .tmds_d_p(), .tmds_d_n(),
		.sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat0(sd_miso), .sd_dat3(sd_dat3), .pa_en(),
		.O_sdram_clk(sdr_clk), .O_sdram_cke(sdr_cke), .O_sdram_cs_n(sdr_cs_n),
		.O_sdram_cas_n(sdr_cas_n), .O_sdram_ras_n(sdr_ras_n), .O_sdram_wen_n(sdr_wen_n),
		.IO_sdram_dq(sdr_dq), .O_sdram_addr(sdr_a), .O_sdram_ba(sdr_ba), .O_sdram_dqm(sdr_dqm)
	);

	sdram_model m (.clk(sdr_clk), .nCS(sdr_cs_n), .nRAS(sdr_ras_n), .nCAS(sdr_cas_n),
	               .nWE(sdr_wen_n), .BA(sdr_ba), .A(sdr_a), .DQ(sdr_dq), .DQM(sdr_dqm));

	// No command to wait for: don't hold the CPU at power-up (uart_cmd HOLD)
`ifndef TB_CMD
	defparam dut.uc.HOLD_BITS = 2;
`endif
	// PIX_PH=<ns>: start the pixel PLL that much later, shifting the pixel
	// clock domain against the CPU/SDRAM clock (the board's phase is unknown)
`ifdef PIX_PH
	defparam dut.vpll.START_NS = `PIX_PH;
`endif

	// Cache fills: the SDRAM side may write the cache only while the
	// controller is reading a line in (STATE 111/100/101). A write in any
	// other state lands in whatever line the CPU is using.
	integer spurious = 0;
	always @(posedge dut.clk_sdr)
		if (dut.sys_inst.cache_ctl.cache_write_data && (dut.sys_inst.cache_ctl.STATE == 3'b000 || dut.sys_inst.cache_ctl.STATE == 3'b011)) begin
			spurious = spurious + 1;
			if (spurious <= 10)
				$display("%t SPURIOUS cache fill write: STATE %b lowaddr %h ack %b crw %b", $time,
					dut.sys_inst.cache_ctl.STATE, dut.sys_inst.cache_ctl.lowaddr, dut.sys_inst.sys_cmd_ack, dut.sys_inst.crw);
		end

	// shorter SDRAM power-up wait (the real one is 200 us)
	defparam dut.sys_inst.SDR.INIT_WAIT = 2000;

	// +ZEROTAGS: start the cache's tag array at 0 instead of the RTL's start
	// values. An experiment only: the board does NOT start this way (all 192
	// LUT-RAM copies of cache_addr in the Gowin netlist carry the RTL's
	// values; blocks that are all zero just have no INIT parameter). With
	// zeroed tags the BIOS screen is corrupted, so the start values matter.
	genvar zw;
	generate for (zw=0; zw<4; zw=zw+1) begin: zero_tag_bank
		integer zt;
		initial if ($test$plusargs("ZEROTAGS")) begin
			#1;
			for (zt=0; zt<32; zt=zt+1) dut.sys_inst.cache_ctl.gen1[zw].tags[zt] = 0;
			if (zw == 0) $display("cache tags zeroed (diagnostic override)");
		end
	end endgenerate

	// Gowin registers power up at 0; Icarus starts uninitialised regs at X.
	// Match the silicon for the ones the SoC leaves without a start value.
	initial begin
		dut.sys_inst.vga_addr = 0; dut.sys_inst.vga_addr_r = 0; dut.sys_inst.cga_addr = 0; dut.sys_inst.cga_addr_r = 0;
		dut.sys_inst.cache_ctl.vga_addr_r = 0;
	end

	// milestones
	`define S dut.sys_inst
	reg seen_lock = 0, seen_init = 0, seen_bios = 0, seen_run = 0, seen_fifo = 0;
	integer vga_cmds = 0, wr_cmds = 0, rd_cmds = 0, vsyncs = 0, fetches = 0;
	reg [1:0] ack_d = 0;
	reg vs_d = 0;
	always @(posedge dut.clk_sdr) begin
		ack_d <= `S.sys_cmd_ack;
		if (ack_d == 0 && `S.sys_cmd_ack == 2'b10) vga_cmds = vga_cmds + 1;
		if (ack_d == 0 && `S.sys_cmd_ack == 2'b01) wr_cmds = wr_cmds + 1;
		if (ack_d == 0 && `S.sys_cmd_ack == 2'b11) rd_cmds = rd_cmds + 1;
		if (!seen_init && `S.SDR.init_done) begin seen_init = 1; $display("%t SDRAM init done", $time); end
	end
	always @(posedge dut.pclk) begin
		vs_d <= `S.VGA_VSYNC;
		if (`S.VGA_VSYNC && !vs_d) begin
			vsyncs = vsyncs + 1;
			if (vsyncs <= 5) $display("%t vsync %0d (lines last frame %0d)", $time, vsyncs, dut.lines);
		end
	end
	always @(posedge dut.clk_cpu)
		if (seen_run && `S.MREQ && `S.CPU_CE && !`S.WR && fetches < 12) begin
			fetches = fetches + 1;
			$display("%t CPU mem read %05h", $time, `S.ADDR);
		end
	// BIOS progress: I/O writes (first 3000, palette/font loads skipped)
	integer outs = 0;
	always @(posedge dut.clk_cpu)
		if (`S.IORQ && `S.CPU_CE && `S.WR && outs < 3000
		    && `S.PORT_ADDR != 16'h03c9 && `S.PORT_ADDR != 16'h03cb && `S.PORT_ADDR != 16'h03c8) begin
			outs = outs + 1;
			$display("%t OUT %04h <- %04h%s", $time, `S.PORT_ADDR, `S.CPU_DOUT, `S.WORD ? " (word)" : "");
		end
	always @(posedge clk_27) begin
		if (!seen_lock && dut.locked) begin seen_lock = 1; $display("%t PLLs locked", $time); end
		if (!seen_bios && dut.bios_loaded) begin
			seen_bios = 1;
			$display("%t BIOS loaded (%0d write bursts)", $time, wr_cmds);
		end
		if (!seen_run && seen_bios && !dut.cpu_reset) begin
			seen_run = 1;
			$display("%t CPU reset released; skipping the SoC's 2^18-cycle reset delay", $time);
			`S.rstcount = 19'h3fff0;
		end
		if (!seen_fifo && `S.FifoStart) begin seen_fifo = 1; $display("%t FifoStart (video timing starts)", $time); end
	end

	// Frame grab: from the SNAP_FRAME-th vsync, write the next frame as it
	// enters the DVI encoder (de_q/rgb_q) to frame.ppm in the run directory.
`ifndef SNAP_FRAME
`define SNAP_FRAME 20
`endif
	integer fd = 0, px = 0, ln = 0, snap_state = 0, nonblack = 0;
	reg de_qd = 0, vs_qd = 0;
	always @(posedge dut.pclk) begin
		de_qd <= dut.de_q;
		vs_qd <= dut.vga_vs;
		if (snap_state == 0 && vsyncs >= `SNAP_FRAME && dut.vga_vs && !vs_qd) begin
			snap_state = 1; px = 0; ln = 0;
			fd = $fopen("frame.raw", "wb");
		end else if (snap_state == 1) begin
			if (dut.de_q) begin
				$fwrite(fd, "%c%c%c", dut.rgb_q[23:16], dut.rgb_q[15:8], dut.rgb_q[7:0]);
				px = px + 1;
				if (dut.rgb_q != 0) nonblack = nonblack + 1;
			end
			if (!dut.de_q && de_qd) ln = ln + 1;
			if (dut.vga_vs && !vs_qd) begin
				$fclose(fd); snap_state = 2;
				$display("%t frame grabbed: %0d lines, %0d pixels, %0d non-black", $time, ln, px, nonblack);
			end
		end
	end

	// Bus trace: when the recorder freezes, print it in screen order (the
	// format bus_trace.v draws), then press S2 and grab the trace screen to
	// tframe.raw (640x480, raw RGB).
	integer tk, tfd = 0, tpx = 0, tstate = 0;
	reg [9:0] tidx;
	reg [59:0] tent;
	always @(posedge dut.tr_frozen) begin
		$display("%t TRACE frozen (trigger entry marked *)", $time);
		for (tk = 0; tk < 960; tk = tk + 1) begin	// the 4 pages: from 16 before the trigger
			tidx = dut.tr.trig_idx - 10'd16 + tk;
			tent = dut.tr.ring[tidx];
			$display("TRACE %3d %h %06h %08h%s", tk, tent[59:56], tent[55:32], tent[31:0],
			         tidx == dut.tr.trig_idx ? " *" : "");
		end
`ifndef TB_NO_S2
		#1_000_000 key_s2 = 1;		// one press: trace page 0
		#15_000_000 key_s2 = 0;
		#20_000_000 tstate = 1;
`endif
	end
	always @(posedge dut.pclk)
		if (tstate == 1 && dut.fh == 0 && dut.fv == 0) begin
			tstate = 2; tpx = 0; tfd = $fopen("tframe.raw", "wb");
		end else if (tstate == 2) begin
			if (dut.de_q) begin
				$fwrite(tfd, "%c%c%c", dut.rgb_q[23:16], dut.rgb_q[15:8], dut.rgb_q[7:0]);
				tpx = tpx + 1;
			end
			if (tpx == 640 * 480) begin
				$fclose(tfd); tstate = 3;
				$display("%t trace screen grabbed", $time);
			end
		end

	// UART receiver for the board's telemetry (uart_dump.v, 115200 from pclk
	// / 219): prints each received line as "UART <line>".
	integer ub = 0, ucnt = 0, ubit = 0;
	reg [7:0] ubyte;
	string uline = "";
	integer ulen = 0;
	always @(posedge dut.pclk) begin
		if (ub == 0) begin
			if (!uart_tx) begin ub = 1; ucnt = 219 + 109; ubit = 0; end	// to mid data bit 0
		end else begin
			ucnt = ucnt - 1;
			if (ucnt == 0) begin
				if (ubit < 8) begin
					ubyte[ubit] = uart_tx; ubit = ubit + 1; ucnt = 219;
				end else begin
					ub = 0;
					if (ubyte == 8'h0a) begin
						$display("UART %0s", uline);
						ulen = 0; uline = "";
					end else if (ubyte != 8'h0d && ulen < 100) begin
						uline = {uline, string'(ubyte)}; ulen = ulen + 1;
					end
				end
			end
		end
	end

	reg [31:0] t_us = 0;
	always #500000 begin
		t_us = t_us + 500;
		$display("%t [%0d us] cmds: vga %0d, cache rd %0d, wr %0d; fifo words %0d; s_prog_empty %b fifo_req %b fifo_fill %b vga_in_cache %b; ack %b st %0d",
		         $time, t_us, vga_cmds, rd_cmds, wr_cmds, `S.fifo_wr_used_words, `S.s_prog_empty,
		         `S.fifo_req, `S.fifo_fill, `S.vga_in_cache, `S.sys_cmd_ack, `S.SDR.st);
	end

	initial begin
		#400_000;
		$display("PROBE CPU_CE %b cache_ce %b io_ready %b MREQ %b IORQ %b ADDR %h rstcount %h BTN_RESET %b HALT %b",
		         `S.CPU_CE, `S.cache_ce, `S.io_ready, `S.MREQ, `S.IORQ, `S.ADDR, `S.rstcount, `S.BTN_RESET, `S.HALT);
		$display("PROBE vga_addr %h cga_addr %h linecnt %b modecomp %b vga_ddr_row_col_adr %h vga_addr_r %h",
		         `S.vga_addr, `S.cga_addr, `S.linecnt, `S.modecomp, `S.vga_ddr_row_col_adr, `S.cache_ctl.vga_addr_r);
		$display("PROBE cache STATE %b ce %b flushreq %b flushcount %h ddr_rd %b ddr_wr %b",
		         `S.cache_ctl.STATE, `S.cache_ctl.ce, `S.cache_ctl.flushreq, `S.cache_ctl.flushcount, `S.cache_ctl.ddr_rd, `S.cache_ctl.ddr_wr);
		$display("PROBE vsync %b hsync %b blank %b vblank %b hcount %0d vcount %0d htotal %h vtotal %h vde %h hde %h FifoStart %b",
		         `S.VGA_VSYNC, `S.VGA_HSYNC, `S.VGA_BLANK, `S.VGA_VBLANK, `S.hcount, `S.vcount, `S.crt.htotal, `S.vtotal, `S.vde, `S.hde, `S.FifoStart);
`ifndef SIM_NS
`define SIM_NS 8_000_000
`endif
		#(`SIM_NS - 400_000);
		$display("I/O writes: %0d, vsyncs: %0d, HALT %b", outs, vsyncs, `S.HALT);
		$display("model protocol errors: %0d", m.errors);
		$display("spurious cache fill writes: %0d", spurious);
		$finish;
	end

`ifdef RAMLOG
	// +RAMLOG (RAMLOG=1): every enabled cache RAM port-B edge after the CPU
	// leaves reset, as "RAM cycle mask addr data" (data only for writes): the
	// values the RAM consumes at that edge. Compare MC_MODE=OLD and NEW runs.
	integer rl_cyc = 0;
	always @(posedge dut.clk_sdr) begin
		if (dut.cpu_reset) rl_cyc <= 0; else rl_cyc <= rl_cyc + 1;
		if (!dut.cpu_reset && dut.sys_inst.cache_ctl.cache_mem.enable_b)
			$display("RAM %0d %h %03h %h", rl_cyc, dut.sys_inst.cache_ctl.cache_mem.byteena_b,
				dut.sys_inst.cache_ctl.cache_mem.address_b,
				dut.sys_inst.cache_ctl.cache_mem.byteena_b != 0 ? dut.sys_inst.cache_ctl.cache_mem.data_b : 32'h0);
	end
`endif
`ifdef MC_PROBE
	integer mcd = 0, mcc = 0;
	always @(posedge dut.clk_sdr) if (!dut.cpu_reset) begin
		mcc <= mcc + 1;
		if (dut.sys_inst.CPUUnit.mcs.seen !== dut.sys_inst.CPUUnit.mcs.raw) mcd <= mcd + 1;
		if (mcc == 200000) $display("MC_PROBE: %0d of %0d clocks had seen != raw", mcd, mcc);
	end
`endif
`ifdef CC_EVENTS
	// CC_EVENTS=1: cache controller coverage. Counts port-B accesses, dirty
	// write-backs (STATE 000 -> 011), clean refills (000 -> 100 without a
	// flush) and VGA flush passes (r_flush rising).
	integer ev_wb = 0, ev_fill = 0, ev_flush = 0, ev_acc = 0;
	reg [2:0] ev_st = 0; reg ev_rf = 0;
	reg ev_lines = 0; initial ev_lines = $test$plusargs("CC_LINES");
	always @(posedge dut.clk_sdr) begin
		ev_st <= dut.sys_inst.cache_ctl.STATE; ev_rf <= dut.sys_inst.cache_ctl.r_flush;
		if (ev_st == 3'b000 && dut.sys_inst.cache_ctl.STATE == 3'b011) ev_wb <= ev_wb + 1;
		// +CC_LINES: print every refill / write-back start with its line addresses
		if (ev_lines && ev_st == 3'b000 && dut.sys_inst.cache_ctl.STATE != 3'b000)
			$display("CCL %0t st %b->%b hiaddr %h index %h r_flush %b dirty %b", $time, ev_st, dut.sys_inst.cache_ctl.STATE,
				dut.sys_inst.cache_ctl.hiaddr, dut.sys_inst.cache_ctl.index, dut.sys_inst.cache_ctl.r_flush, dut.sys_inst.cache_ctl.dirty);
		if (ev_st == 3'b000 && dut.sys_inst.cache_ctl.STATE == 3'b100 && !dut.sys_inst.cache_ctl.r_flush) ev_fill <= ev_fill + 1;
		if (!ev_rf && dut.sys_inst.cache_ctl.r_flush) ev_flush <= ev_flush + 1;
		if (dut.sys_inst.cache_ctl.cache_mem.enable_b) ev_acc <= ev_acc + 1;
	end
	final $display("CC_EVENTS: port-B accesses %0d, dirty write-backs %0d, clean refills %0d, VGA flush passes %0d",
		ev_acc, ev_wb, ev_fill, ev_flush);
`endif
`ifdef SPI_CHECK
	// SPI_CHECK=1: SD SPI interface check (no card protocol). MISO model: while
	// CS is low, shift out byte k = k ^ 5Ah, MSB first, changing on SCK falling
	// edges (SPI mode 0); MISO = 1 while CS is high. Monitor on the pins:
	// one SCK pulse per accepted byte OUT 3DAh and none for word OUTs (chip
	// select), SCK high/low/period, MOSI setup/hold around each rising edge,
	// the bytes sent while CS is low, and every word IN 3DAh against the byte
	// the master should have received (MISO at the last 8 rising edges).
	// +SDRST: press the reset button in the middle of a bit transfer and check
	// that the stall releases (sd_busy clears) and the CPU restarts.
	reg  [7:0] sm_k = 0, sm_cur = 8'h5a, sm_exp = 8'hff;
	integer    sm_bit = 0;
`ifndef SD_INIT_MODEL
	always @(negedge sd_dat3) begin sm_bit = 0; sm_cur = sm_k ^ 8'h5a; sd_miso = sm_cur[7]; end
	always @(posedge sd_dat3) sd_miso = 1'b1;
	always @(negedge sd_clk) if (!sd_dat3) begin
		sm_bit = sm_bit + 1;
		if (sm_bit == 8) begin sm_bit = 0; sm_k = sm_k + 1'd1; sm_cur = sm_k ^ 8'h5a; end
		sd_miso = sm_cur[7 - sm_bit];
	end
`else
	// SDMODEL=1: an SPI-mode SDHC card that answers initialization like the
	// board's 64 GB card: CMD0 -> 01, CMD8 -> 01 000001AA, CMD55/ACMD41 -> busy
	// twice then ready, CMD58 -> 00 C0FF8000 (CCS set), CMD9 -> 00, FE, CSD v2
	// with C_SIZE 1DCFF (122112 x 512 KB, as the real card), CMD17 -> 00, FE,
	// the sector from sdcard/work/card.img (+SDIMG=path), 2 CRC bytes; CMD12,
	// CMD16 -> 00; others -> 04 (illegal). One FF byte before every response.
	// Bytes are aligned to 8 SCK pulses after CS goes low (the master's bytes).
	// CMD18 -> 00, then FE + sector + CRC for consecutive sectors until CMD12;
	// CMD12 -> stuff byte, 00 (R1), two busy bytes (00), then FFh.
	// Fault injection (count = CMD17/CMD18 commands received, from 1):
	//   +SDFAIL=n  the n-th read gets no answer and the card stays silent
	//              (MISO high, no responses) until it receives CMD0; then it is
	//              an idle card again (needs CMD8 / ACMD41 / CMD58)
	//   +SDDEAD=n  the same, but CMD0 never brings it back
	// The card's output queue is cleared when CS goes high (simplification).
	byte unsigned sq[$];
	byte unsigned csd[16] = '{8'h40, 8'h0e, 8'h00, 8'h32, 8'h5b, 8'h59, 8'h00, 8'h01, 8'hdc, 8'hff, 8'h7f, 8'h80, 8'h0a, 8'h40, 8'h00, 8'h01};
	reg  [7:0] sr_rx = 8'hff, sdc[0:5];
	integer    rx_bits = 0, cmd_n = 0, sd_fd = 0, acmd = 0, a41 = 0, ki, n_cmds = 0;
	string     sd_img;
	initial begin
		if (!$value$plusargs("SDIMG=%s", sd_img)) sd_img = "../sdcard/work/card.img";
		sd_fd = $fopen(sd_img, "rb");
		$display("SDMODEL: card image %s %s", sd_img, sd_fd ? "open" : "NOT FOUND (CMD17 returns zeros)");
	end
	integer    n_rd = 0, fail_at = 0, dead_at = 0, silent = 0, dead = 0, mb = 0;
	reg [31:0] mb_lba = 0;
	initial begin
		if (!$value$plusargs("SDFAIL=%d", fail_at)) fail_at = 0;
		if (!$value$plusargs("SDDEAD=%d", dead_at)) dead_at = 0;
		if (fail_at || dead_at) $display("SDMODEL: fault injection: %s at read %0d", dead_at ? "dead" : "silent until CMD0", dead_at ? dead_at : fail_at);
	end
	task automatic sd_block(input [31:0] lba);
		sq.push_back(8'hfe);
		if (sd_fd) void'($fseek(sd_fd, lba * 512, 0));
		for (ki = 0; ki < 512; ki = ki + 1) sq.push_back(sd_fd ? $fgetc(sd_fd) : 8'h00);
		sq.push_back(8'h00); sq.push_back(8'h00);
	endtask
	task automatic sd_respond;
		reg [31:0] arg; reg [7:0] c;
		c = sdc[0] & 8'h3f; arg = {sdc[1], sdc[2], sdc[3], sdc[4]};
		n_cmds = n_cmds + 1;
		if (c == 17 || c == 18) begin
			n_rd = n_rd + 1;
			if (!silent && (n_rd == fail_at || n_rd == dead_at)) begin
				silent = 1; dead = (n_rd == dead_at); mb = 0;
				$display("%t SDMODEL: FAULT: read %0d (CMD%0d arg %h) gets no answer; card %s", $time, n_rd, c, arg,
					dead ? "dead" : "silent until CMD0");
			end
		end
		if (silent) begin
			if (!dead && c == 0 && !acmd) begin
				silent = 0; a41 = 0; mb = 0;
				$display("%t SDMODEL: CMD0 while silent: card idle again", $time);
			end else begin
				if (n_cmds <= 400) $display("%t SDMODEL: (silent) %s%0d arg %h ignored", $time, acmd ? "ACMD" : "CMD", c, arg);
				acmd = 0;
				return;
			end
		end
		if (n_cmds <= 400) $display("%t SDMODEL: %s%0d arg %h", $time, acmd ? "ACMD" : "CMD", c, arg);
		sq.push_back(8'hff);
		if (acmd && c == 41) begin
			a41 = a41 + 1; sq.push_back(a41 <= 2 ? 8'h01 : 8'h00);
		end else case (c)
			0:  sq.push_back(8'h01);
			8:  begin sq.push_back(8'h01); sq.push_back(8'h00); sq.push_back(8'h00); sq.push_back(8'h01); sq.push_back(8'haa); end
			55: sq.push_back(a41 > 2 ? 8'h00 : 8'h01);
			58: begin sq.push_back(8'h00); sq.push_back(8'hc0); sq.push_back(8'hff); sq.push_back(8'h80); sq.push_back(8'h00); end
			9:  begin
				sq.push_back(8'h00); sq.push_back(8'hff); sq.push_back(8'hfe);
				for (ki = 0; ki < 16; ki = ki + 1) sq.push_back(csd[ki]);
				sq.push_back(8'h00); sq.push_back(8'h00);
			end
			17: begin sq.push_back(8'h00); sq.push_back(8'hff); sd_block(arg); end
			18: begin sq.push_back(8'h00); sq.push_back(8'hff); sd_block(arg); mb = 1; mb_lba = arg + 1; end
			12: begin mb = 0; sq.delete(); sq.push_back(8'hff); sq.push_back(8'h00); sq.push_back(8'h00); sq.push_back(8'h00); end
			16: sq.push_back(8'h00);
			default: sq.push_back(8'h04);
		endcase
		acmd = (c == 55);
	endtask
	always @(negedge sd_dat3) begin sm_bit = 0; rx_bits = 0; cmd_n = 0; sm_cur = sq.size() ? sq.pop_front() : 8'hff; sd_miso = sm_cur[7]; end
	always @(posedge sd_dat3) begin sd_miso = 1'b1; sq.delete(); end
	always @(posedge sd_clk) if (!sd_dat3) begin
		sr_rx = {sr_rx[6:0], sd_cmd}; rx_bits = rx_bits + 1;
		if (rx_bits == 8) begin
			rx_bits = 0;
			if (cmd_n > 0 || sr_rx[7:6] == 2'b01) begin
				sdc[cmd_n] = sr_rx; cmd_n = cmd_n + 1;
				if (cmd_n == 6) begin cmd_n = 0; sd_respond; end
			end
		end
	end
	always @(negedge sd_clk) if (!sd_dat3) begin
		sm_bit = sm_bit + 1;
		if (sm_bit == 8) begin
			sm_bit = 0;
			if (mb && sq.size() == 0) begin sq.push_back(8'hff); sd_block(mb_lba); mb_lba = mb_lba + 1; end
			sm_cur = sq.size() ? sq.pop_front() : 8'hff;
		end
		sd_miso = sm_cur[7 - sm_bit];
	end
	// the BIOS SD failure record and reset counters (F000:FFC0-FFD7, bus
	// addresses 0FFFC0-0FFFD7): every CPU write to them, from the recorder
	reg [59:0] rq_e;
	always @(posedge dut.clk_cpu) if (dut.tr.pop) begin
		rq_e = dut.tr.qd[dut.tr.qh][59:0];
		if (rq_e[59:58] == 2'b11 && rq_e[51:32] >= 20'hfffc0 && rq_e[51:32] < 20'hfffd8)
			$display("%t SDREC: write %h mask %h data %h", $time, rq_e[51:32], rq_e[55:52], rq_e[31:0]);
	end
`endif
	realtime   t_rise = 0, t_fall = 0, t_mosi = 0, t_prise = -1;
	realtime   mn_hi = 1e18, mx_hi = 0, mn_lo = 1e18, mn_per = 1e18, mn_su = 1e18, mn_ho = 1e18;
	integer    n_rise = 0, n_bout = 0, n_wout = 0, n_in = 0, n_inbad = 0, n_tx = 0, n_cmdb = 0;
	integer    n_su0 = 0, n_ho0 = 0;
	reg        ho_open = 0, sck_since_wout = 0;
	reg  [7:0] tx_sh = 0; integer tx_n = 0;
	always @(posedge sd_clk) begin
		n_rise = n_rise + 1;
		if (t_prise >= 0 && $realtime - t_prise < mn_per) mn_per = $realtime - t_prise;
		if (n_rise > 1 && $realtime - t_fall < mn_lo) mn_lo = $realtime - t_fall;
		if ($realtime - t_mosi < mn_su) mn_su = $realtime - t_mosi;
		if ($realtime - t_mosi == 0) n_su0 = n_su0 + 1;
		t_prise = $realtime; t_rise = $realtime; ho_open = 1;
		sm_exp = {sm_exp[6:0], sd_dat3 ? 1'b1 : sd_miso};
		if (!sd_dat3) begin
			tx_sh = {tx_sh[6:0], sd_cmd}; tx_n = tx_n + 1;
			if (tx_n == 8) begin
				tx_n = 0; n_cmdb = n_cmdb + 1;
				if (n_cmdb <= 48) $display("%t SPI tx byte %0d: %h", $time, n_cmdb, tx_sh);
			end
		end
	end
	always @(negedge sd_clk) begin
		if ($realtime - t_rise < mn_hi) mn_hi = $realtime - t_rise;
		if ($realtime - t_rise > mx_hi) mx_hi = $realtime - t_rise;
		t_fall = $realtime;
	end
	always @(sd_cmd) begin
		if (ho_open) begin
			if ($realtime - t_rise < mn_ho) mn_ho = $realtime - t_rise;
			if ($realtime - t_rise == 0) n_ho0 = n_ho0 + 1;
			ho_open = 0;
		end
		t_mosi = $realtime;
	end
	always @(negedge sd_dat3) tx_n = 0;
	// accepted port-3DAh accesses (the CPU side of the interface)
	wire sp_acc = dut.sys_inst.IORQ & dut.sys_inst.CPU_CE & dut.sys_inst.INPUT_STATUS_OE;
	always @(posedge dut.clk_cpu) if (sp_acc) begin
		if (dut.sys_inst.WR && !dut.sys_inst.WORD) n_bout = n_bout + 1;
		if (dut.sys_inst.WR && dut.sys_inst.WORD) n_wout = n_wout + 1;
		if (!dut.sys_inst.WR && dut.sys_inst.WORD) begin
			n_in = n_in + 1;
			if (dut.sys_inst.PORT_IN[15:8] !== sm_exp) begin
				n_inbad = n_inbad + 1;
				if (n_inbad <= 10) $display("%t SPI IN 3DAh: AH %h, expected %h", $time, dut.sys_inst.PORT_IN[15:8], sm_exp);
			end
		end
	end
	final begin
		$display("SPI_CHECK: byte OUTs %0d, SCK pulses %0d (%s), word OUTs %0d, word INs %0d, IN mismatches %0d, bytes sent with CS low %0d",
			n_bout, n_rise, n_bout == n_rise ? "one per OUT" : "MISMATCH", n_wout, n_in, n_inbad, n_cmdb);
		$display("SPI_CHECK: SCK high min %0.1f max %0.1f ns, low min %0.1f ns, period min %0.1f ns (%0.1f kHz max)",
			mn_hi, mx_hi, mn_lo, mn_per, 1e6 / mn_per);
		$display("SPI_CHECK: MOSI setup before SCK rise min %0.1f ns (%0d rises with a MOSI change at the same instant), hold after rise min %0.1f ns (%0d at the same instant)",
			mn_su, n_su0, mn_ho, n_ho0);
	end
`ifdef SPI_RST_TEST
	// +SDRST: reset in the middle of the first bit transfer after 100 ms
	integer rst_done = 0; time t_rq;
	always @(posedge dut.clk_cpu) if (rst_done == 0 && $time > 100_000_000 && dut.sys_inst.sd_busy && dut.sys_inst.sd_cnt == 7'd30) begin
		rst_done = 1; t_rq = $time; key_s1 = 1;
		$display("%t SDRST: reset pressed during a bit (sd_busy %b sd_hi %b sd_cnt %0d)", $time, dut.sys_inst.sd_busy, dut.sys_inst.sd_hi, dut.sys_inst.sd_cnt);
	end
	always @(posedge dut.clk_cpu) if (rst_done == 1 && !dut.sys_inst.sd_busy) begin
		rst_done = 2; $display("%t SDRST: sd_busy cleared %0d ns after the press (SCK %b, CS_n %b)", $time, $time - t_rq, sd_clk, sd_dat3);
	end
	always @(posedge dut.clk_cpu) if (rst_done == 2 && $time > t_rq + 2_000_000) begin rst_done = 3; key_s1 = 0; $display("%t SDRST: reset released", $time); end
	always @(posedge dut.clk_cpu) if (rst_done == 3 && dut.sys_inst.rstcount[18]) begin
		rst_done = 4; $display("%t SDRST: CPU out of reset again (rstcount complete)", $time);
	end
	always @(posedge dut.clk_cpu) if (rst_done == 4 && dut.sys_inst.IORQ && dut.sys_inst.CPU_CE && dut.sys_inst.WR) begin
		rst_done = 5; $display("%t SDRST: CPU running again (first OUT after the restart: port %h)", $time, dut.sys_inst.PORT_ADDR);
	end
	final $display("SDRST: reached stage %0d of 5 (5 = stall released, CPU restarted and executing)", rst_done);
`endif
`endif
	// JSJ memory test (BIOS_JSJ_MEMTEST.com): print every OUT 0E0h; with
	// MTINJECT=1, when the test announces its phase-3 verify (OUT 0E0h <- 0031h,
	// first time), flip bit 18 (lane 2) of the SDRAM word holding its unique
	// value 5EEDC0DE, so the test must report 2000:888A exp 5EED got 5EE9.
	integer mt_k, mt_done = 0;
	always @(posedge dut.clk_cpu) if (dut.sys_inst.IORQ && dut.sys_inst.CPU_CE && dut.sys_inst.WR && dut.sys_inst.PORT_ADDR == 16'h00e0) begin
		$display("%t MEMTEST OUT E0 <- %h", $time, dut.sys_inst.CPU_DOUT);
`ifdef MT_INJECT
		if (dut.sys_inst.CPU_DOUT == 16'h0031 && !mt_done) begin
			mt_done = 1;
			for (mt_k = 0; mt_k < (1 << 21); mt_k = mt_k + 1)
				if (m.mem[mt_k] == 32'h5eedc0de) begin
					m.mem[mt_k] = m.mem[mt_k] ^ 32'h00040000;
					$display("%t MTINJECT: SDRAM word %0h: 5eedc0de -> %h", $time, mt_k, m.mem[mt_k]);
				end
		end
`endif
	end
`ifdef GW_WBCHECK
	// write-back -> refill checker: measured coverage per memory-test
	// iteration (counted from phase 3's start, OUT 0E0h <- 0030h, which every
	// iteration has, also with the MTP3 BIOS), and the
	// checker's counters and first mismatch at the end
	integer wbc_it = -1, wbc_i, wbc_nw, wbc_nc;
	reg [1:0] wbc_seen [0:1023];	// bit 0 written back, bit 1 compared, this iteration
	task wbc_cov;
		begin
			wbc_nw = 0; wbc_nc = 0;
			for (wbc_i = 0; wbc_i < 1024; wbc_i = wbc_i + 1) begin
				wbc_nw = wbc_nw + wbc_seen[wbc_i][0]; wbc_nc = wbc_nc + wbc_seen[wbc_i][1];
				wbc_seen[wbc_i] = 0;
			end
			if (wbc_it >= 0) $display("WBC iteration %0d: region lines written back %0d/1024, compared %0d/1024", wbc_it, wbc_nw, wbc_nc);
		end
	endtask
	initial for (wbc_i = 0; wbc_i < 1024; wbc_i = wbc_i + 1) wbc_seen[wbc_i] = 0;
	always @(posedge dut.clk_cpu) if (dut.sys_inst.IORQ && dut.sys_inst.CPU_CE && dut.sys_inst.WR && dut.sys_inst.PORT_ADDR == 16'h00e0 && dut.sys_inst.CPU_DOUT == 16'h0030) begin
		wbc_cov; wbc_it = wbc_it + 1;
	end
	always @(posedge dut.sys_inst.SDR.sys_CLK) begin
		if (dut.sys_inst.SDR.wbc.d_v && dut.sys_inst.SDR.wbc.d_reg && dut.sys_inst.SDR.wbc.d_al && dut.sys_inst.SDR.wbc.d_cmd == 2'b01 && dut.sys_inst.SDR.wbc.d_src)
			wbc_seen[dut.sys_inst.SDR.wbc.d_idx][0] = 1;
		if (dut.sys_inst.SDR.wbc.q_v && dut.sys_inst.SDR.wbc.t_q[32])
			wbc_seen[dut.sys_inst.SDR.wbc.q_idx][1] = 1;
		if (dut.sys_inst.SDR.wbc.q_v && dut.sys_inst.SDR.wbc.t_q[32] && dut.sys_inst.SDR.wbc.t_q[31:0] != dut.sys_inst.SDR.wbc.q_crc)
			$display("%t WBC MISMATCH line %h (SDRAM line %h): stored %h refill %h", $time,
			         dut.sys_inst.SDR.wbc.q_idx, {7'd2, dut.sys_inst.SDR.wbc.q_idx}, dut.sys_inst.SDR.wbc.t_q[31:0], dut.sys_inst.SDR.wbc.q_crc);
	end
	// lane-2 bit-5 tracker: freeze/drain, the failing line's transfers, paired
	// coverage at each verify end, injections at +INJADDR (offset in 2000:)
	`define WC dut.sys_inst.SDR.wbc
	integer bt_inj = -1, bt_line = -1, bt_beat = 0, bt_k, bt_np, bt_after = 0, bt_lastR = 0, bt_n30 = 0, bt_n31 = 0;
	reg [8*8-1:0] capinj = 0;
	reg bt_drn_seen = 0;
	initial begin
		if (!$value$plusargs("CAPINJ=%s", capinj)) capinj = 0;
		if ($value$plusargs("INJADDR=%h", bt_inj)) begin bt_line = bt_inj >> 6; bt_beat = (bt_inj >> 2) & 15; end
	end
	always @(posedge dut.sys_inst.SDR.sys_CLK) begin
		if (`WC.mark_fail && !`WC.closed) $display("%t BT CLOSED (cur_act %b cur_rec %b, pipe %b, inv_pend %b, queue %0d, seq %0d)", $time,
		         `WC.cur_act, `WC.cur_rec, `WC.pipe_busy, `WC.inv_pend, `WC.f_n, `WC.e_st);
		if (`WC.bt_drained && !bt_drn_seen) begin bt_drn_seen = 1; $display("%t BT DRAINED", $time); end
		if (bt_line >= 0 && `WC.acc && `WC.acc_in && `WC.acc_idx == bt_line[9:0] && `WC.acc_cmd != 2'b10) begin
			$display("%t BT line %h: %s accepted%s", $time, bt_line, `WC.acc_cmd == 2'b01 ? "write" : "refill", `WC.closed ? " (after close)" : "");
			if (`WC.acc_cmd == 2'b11 && !`WC.closed) begin bt_lastR = $time; bt_after = 0; end
			else if (!`WC.closed) bt_after = bt_after + 1;
		end
		if (bt_line >= 0 && `WC.bt_we && `WC.bt_wa == bt_line[9:0])
			$display("%t BT entry %h <= W %h P %h wv %b pv %b", $time, bt_line, `WC.bt_wd[15:0], `WC.bt_wd[31:16], `WC.bt_wd[32], `WC.bt_wd[33]);
	end
	// alignment: every beat of every cache write-back, the full port-A dword (P
	// point) against the beat the controller issues (W point); forwarding off
	reg [31:0] al_p [0:15];
	reg [15:0] al_have = 0;
	integer al_cmp = 0, al_diff = 0, al_nop = 0, al_fwd = 0, al_shown = 0;
	always @(posedge dut.sys_inst.SDR.sys_CLK) begin
		if (`WC.acc) al_have = 0;
		if (`WC.p_v) begin
			al_p[`WC.p_idx] = `WC.p_dw; al_have[`WC.p_idx] = 1;
			if (dut.sys_inst.cache_ctl.cache_mem.lane[0].ram.wr_a || dut.sys_inst.cache_ctl.cache_mem.lane[1].ram.wr_a ||
			    dut.sys_inst.cache_ctl.cache_mem.lane[2].ram.wr_a || dut.sys_inst.cache_ctl.cache_mem.lane[3].ram.wr_a) al_fwd = al_fwd + 1;
		end
		if (`WC.cur_act && `WC.cur_cmd == 2'b01 && `WC.cur_src && `WC.wbeat) begin
			if (!al_have[`WC.cur_n[3:0]]) al_nop = al_nop + 1;
			else begin
				al_cmp = al_cmp + 1;
				if (al_p[`WC.cur_n[3:0]] !== `WC.wdata) begin
					al_diff = al_diff + 1;
					if (al_diff <= 5) $display("%t ALIGN: line %h beat %0d: P %h W %h", $time, `WC.cur_idx, `WC.cur_n, al_p[`WC.cur_n[3:0]], `WC.wdata);
				end
			end
			if (bt_line >= 0 && `WC.cur_reg && `WC.cur_idx == bt_line[9:0] && al_shown < 32) begin
				al_shown = al_shown + 1;
				$display("%t ALIGN line %h beat %0d: P %h W %h", $time, `WC.cur_idx, `WC.cur_n, al_p[`WC.cur_n[3:0]], `WC.wdata);
			end
		end
	end
	final $display("ALIGN: %0d write-back beats compared, %0d differ, %0d without a port-A sample, %0d port-A samples with forwarding active",
	               al_cmp, al_diff, al_nop, al_fwd);
	always @(posedge dut.clk_cpu) if (dut.sys_inst.IORQ && dut.sys_inst.CPU_CE && dut.sys_inst.WR && dut.sys_inst.PORT_ADDR == 16'h00e0) begin
		if (dut.sys_inst.CPU_DOUT == 16'h0030) bt_n30 = bt_n30 + 1;	// iteration n starts: bt_n30 = n + 1
		if (dut.sys_inst.CPU_DOUT == 16'h0031) bt_n31 = bt_n31 + 1;
		if (dut.sys_inst.CPU_DOUT == 16'h0040) begin
			bt_np = 0;
			for (bt_k = 0; bt_k < 1024; bt_k = bt_k + 1) if (`WC.bt[bt_k][33:32] == 2'b11) bt_np = bt_np + 1;
			$display("%t BT coverage at verify end: %0d/1024 lines with a paired write-back and refill", $time, bt_np);
		end
		if (dut.sys_inst.CPU_DOUT == 16'h0bf0 && bt_line >= 0)
			$display("%t BT freeze marker: transfers of line %h accepted after its last refill (at %0t) and before the freeze: %0d", $time, bt_line, bt_lastR, bt_after);
`ifdef SIM_CAPINJ
		// iteration 1, at its phase-3 start: W (beat issued by the controller,
		// between P and W) or B (the CPU's write into the cache, before P)
		if (bt_line >= 0 && capinj == "W" && dut.sys_inst.CPU_DOUT == 16'h0030 && bt_n30 == 2) begin
			dut.sys_inst.SDR.inj_idx = bt_line[9:0]; dut.sys_inst.SDR.inj_beat = bt_beat[3:0]; dut.sys_inst.SDR.inj_w_arm = 1;
			$display("%t CAPINJ armed: W on line %h beat %0d", $time, bt_line, bt_beat);
		end
		if (bt_line >= 0 && capinj == "B" && dut.sys_inst.CPU_DOUT == 16'h0030 && bt_n30 == 2) begin
			dut.sys_inst.cache_ctl.inj_b_addr = 25'h20000 + bt_inj; dut.sys_inst.cache_ctl.inj_b_arm = 1;
			$display("%t CAPINJ armed: B on the CPU write of 2000:%h", $time, bt_inj);
		end
`endif
	end
	final begin
		$display("WBC (partial) iteration %0d so far:", wbc_it); wbc_cov;
		$display("WBC counters: wb %0d cmp %0d mis %0d noref %0d inv %0d bad %0d cleared %b; first mismatch line %h exp %h act %h",
		         dut.sys_inst.SDR.wbc.n_wb, dut.sys_inst.SDR.wbc.n_cmp, dut.sys_inst.SDR.wbc.n_mis, dut.sys_inst.SDR.wbc.n_noref,
		         dut.sys_inst.SDR.wbc.n_inv, dut.sys_inst.SDR.wbc.n_bad, dut.sys_inst.SDR.wbc.cleared,
		         dut.sys_inst.SDR.wbc.mis_line, dut.sys_inst.SDR.wbc.mis_exp, dut.sys_inst.SDR.wbc.mis_act);
	end
`endif
	// text rows 22-24 (B800:0DC0-0F9F, bus 0B8DC0-0B8F9F) rebuilt from the
	// CPU's writes, printed at the end (memory-test progress and black box)
	reg [7:0] tr_txt [0:1999];
	integer   tr_i, tr_k;
	reg [59:0] tr_e;
	initial for (tr_i = 0; tr_i < 2000; tr_i = tr_i + 1) tr_txt[tr_i] = 8'h20;
	always @(posedge dut.clk_cpu) if (dut.tr.pop) begin
		tr_e = dut.tr.qd[dut.tr.qh][59:0];
		if (tr_e[59:58] == 2'b11 && tr_e[51:32] >= 20'hb8000 && tr_e[51:32] < 20'hb8fa0)
			for (tr_k = 0; tr_k < 4; tr_k = tr_k + 1)
				if (tr_e[52 + tr_k] && (((tr_e[51:32] & 20'hffffc) + tr_k - 20'hb8000) % 2 == 0))
					tr_txt[((tr_e[51:32] & 20'hffffc) + tr_k - 20'hb8000) / 2] = tr_e[8*tr_k +: 8];
	end
	final begin
		string row;
		for (tr_i = 0; tr_i < 25; tr_i = tr_i + 1) if (tr_i < 8 || tr_i >= 22) begin
			row = "";
			for (tr_k = 0; tr_k < 80; tr_k = tr_k + 1) row = {row, string'(tr_txt[tr_i*80 + tr_k])};
			$display("TEXTROW %0d |%s|", tr_i, row);
		end
	end
`ifdef GW_CACHE_SHADOW
 always @(posedge dut.clk_cpu)begin
  if(dut.sys_inst.cache_ctl.cache_mem.shadow_ready &&
    (dut.sys_inst.cache_ctl.cache_mem.shadow_report[254] || dut.sys_inst.cache_ctl.cache_mem.shadow_report[251]))
   $fatal(1,"SHADOW event %h",dut.sys_inst.cache_ctl.cache_mem.shadow_report);
 end
 final begin
  $display("SHADOW reads=%0d collision=%b",dut.sys_inst.cache_ctl.cache_mem.shadow.reads,dut.sys_inst.cache_ctl.cache_mem.shadow.collision);
  if(dut.sys_inst.cache_ctl.cache_mem.shadow.reads==0)$fatal(1,"SHADOW zero coverage");
 end
`endif
`ifdef GW_WBRAW
 integer rawtap_samples=0;
 always @(posedge dut.clk_cpu) if(dut.sys_inst.cache_ctl.wbp_rd) begin
  rawtap_samples=rawtap_samples+1;
  if(dut.sys_inst.cache_ctl.cache_raw_A !== dut.sys_inst.cache_ctl.cache_QA)
   $fatal(1,"RAW TAP: forwarded output differs during clean write-back");
 end
 final begin
  $display("RAW TAP clean read samples %0d",rawtap_samples);
  if(rawtap_samples==0)$fatal(1,"RAW TAP zero coverage");
 end
`endif
`ifdef GW_WBPATH
 integer wp_starts=0,wp_i,wp_lines,wp_checks=0;
 reg [1023:0] wp_covered=0;
 always @(posedge dut.sys_inst.SDR.sys_CLK)begin
  if(dut.sys_inst.SDR.pathcheck.pattern_event && dut.sys_inst.SDR.pathcheck.wn==15)
   wp_covered[dut.sys_inst.SDR.pathcheck.line_q[9:0]]=1;
  if(dut.sys_inst.wbc_e0 && dut.sys_inst.CPU_DOUT==16'h0030)begin
   if(wp_starts==2 && $test$plusargs("WBPATH_STOP_AFTER_TWO"))begin
    if(wp_checks!=2)$fatal(1,"WBPATH missing qualified iterations");
    $display("WBPATH two qualified iterations complete");$finish;
   end
   wp_starts=wp_starts+1;wp_covered=0;
  end
  if(dut.sys_inst.wbc_e0 && dut.sys_inst.CPU_DOUT==16'h0031)begin
   wp_lines=0;for(wp_i=0;wp_i<1024;wp_i=wp_i+1)wp_lines=wp_lines+wp_covered[wp_i];
   $display("WBPATH iteration%0d covered lines%0d/1024 pattern beats%0d uncovered transfers%0d coverage_bad%b",
     wp_starts-1,wp_lines,dut.sys_inst.SDR.pathcheck.pattern_compared,
     dut.sys_inst.SDR.pathcheck.uncovered,dut.sys_inst.cache_ctl.pattern_coverage.bad);
   if(wp_lines!=1024 || dut.sys_inst.cache_ctl.pattern_coverage.bad)$fatal(1,"WBPATH incomplete pattern coverage");
   wp_checks=wp_checks+1;
  end
  if(dut.sys_inst.SDR.pathcheck.first || dut.sys_inst.SDR.pathcheck.anomaly)
   $fatal(1,"WBPATH early error kind%0d line%h beat%h P1%h P2%h W%h expected%h anomaly%b",
    dut.sys_inst.SDR.pathcheck.first_kind,dut.sys_inst.SDR.pathcheck.first_line,dut.sys_inst.SDR.pathcheck.first_beat,
    dut.sys_inst.SDR.pathcheck.first_p1,dut.sys_inst.SDR.pathcheck.first_p2,dut.sys_inst.SDR.pathcheck.first_w,
    dut.sys_inst.SDR.pathcheck.first_expected,dut.sys_inst.SDR.pathcheck.anomaly);
 end
 integer wp_fd=0;string wp_name;
 initial if($value$plusargs("WBPATH_TRACE=%s",wp_name)) wp_fd=$fopen(wp_name,"w");
 always @(posedge dut.sys_inst.SDR.sys_CLK) if(wp_fd)
  $fdisplay(wp_fd,"%h %h %h %h %h %h %h %h %h %h %h %h",
   dut.sys_inst.SDR.wbc_acc,dut.sys_inst.SDR.sys_CMD,dut.sys_inst.SDR.sys_src,dut.sys_inst.SDR.sys_ADDR[20:4],
   dut.sys_inst.SDR.wpath_v,dut.sys_inst.SDR.wpath_half,dut.sys_inst.SDR.wpath_idx,dut.sys_inst.SDR.wpath_dw,
   dut.sys_inst.SDR.wpath_unsafe,dut.sys_inst.SDR.odv[2] && dut.sys_inst.SDR.wpair,dut.sys_inst.SDR.w_beat,dut.sys_inst.SDR.wbc_mark_fail);
 final begin
  $display("WBPATH pairs=%0d compared=%0d pair_errors=%0d delivery_errors=%0d anomaly=%b highwater=%0d",
   dut.sys_inst.SDR.pathcheck.pairs,dut.sys_inst.SDR.pathcheck.compared,
   dut.sys_inst.SDR.pathcheck.pair_errors,dut.sys_inst.SDR.pathcheck.delivery_errors,
   dut.sys_inst.SDR.pathcheck.anomaly,dut.sys_inst.SDR.pathcheck.highwater);
  if(dut.sys_inst.SDR.pathcheck.anomaly || dut.sys_inst.SDR.pathcheck.first)
   $fatal(1,"WBPATH clean system mismatch/anomaly");
  if(dut.sys_inst.SDR.pathcheck.compared==0) $fatal(1,"WBPATH zero coverage");
 end
`endif
endmodule
