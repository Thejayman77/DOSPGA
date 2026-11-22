// Unit test for gowin/nano20k/bus_trace.v's recorder (Verilator):
//   run with gowin/sim/trace_unit/run.sh
// Drives synthetic bus traffic and checks every recorded entry: memory reads
// get the data returned on the next CE clock, writes keep their mask and
// data, raw WR/IORQ during a memory cycle don't change its type, memory and
// I/O in the same clock are both recorded (memory first), back-to-back
// commits don't drop a pending I/O entry, only accepted I/O writes count
// towards the trigger. Ends with $fatal on any mismatch.
`timescale 1ns / 1ps
module tb_bus_trace;
	reg clk = 0;
	always #5 clk = ~clk;
	reg rst = 1, cpu_ce = 0, mem_ce = 0, mreq = 0, iorq = 0, wr = 0;
	reg [3:0] wmask = 0;
	reg [20:0] addr = 0;
	reg [31:0] din = 0, dout = 0;
	reg [15:0] port = 0, iodout = 0;
	wire frozen;
	bus_trace #(.TRIG_OUT(3), .POST(4)) dut (
		.clk_cpu(clk), .rst(rst), .cpu_ce(cpu_ce), .mem_ce(mem_ce), .mreq(mreq), .iorq(iorq), .wr(wr),
		.wmask(wmask), .addr(addr), .din(din), .dout(dout), .port(port), .iodout(iodout), .iodin(16'd0), .frozen(frozen),
		.mflags(2'b00), .use_rt(1'b0), .rt_match(1'b0), .rt_port(16'd0), .rt_data(16'd0), .rt_count(16'd0), .rt_post(11'd0), .rt_bad(1'b0), .rt_cyc(1'b0), .rt_mem(1'b0), .rt_in(1'b0), .rt_time(1'b0), .rt_tmr(12'd0), .rt_inport(16'd0), .rt_maddr(20'd0), .rt_wm(1'b0), .rt_wdata(16'd0), .bad(1'b0), .cyc_vec(56'd0),
		.pclk(clk), .px(10'd0), .py(10'd0), .page(2'd0), .rgb(),
		.dump_sel(1'b0), .dump_addr(10'd0), .dump_q(), .trig_idx_o(), .wptr_o()
	);

	reg [59:0] expv [0:31];
	integer nexp = 0;
	task want(input [3:0] t, input [23:0] a, input [31:0] d);
		begin expv[nexp] = {t, a, d}; nexp = nexp + 1; end
	endtask
	task idle; begin mem_ce <= 1; cpu_ce <= 0; mreq <= 0; iorq <= 0; wr <= 0; wmask <= 0; @(posedge clk); end endtask

	integer i, trig_at;
	initial begin
		repeat (3) @(posedge clk); rst <= 0; @(posedge clk);
		// 1. memory read: data arrives on the next CE clock
		mem_ce <= 1; mreq <= 1; wmask <= 0; addr <= 21'h0F123; @(posedge clk);
		mreq <= 0; din <= 32'hCAFEF00D; @(posedge clk);
		want(4'h8, 24'h00F123, 32'hCAFEF00D);
		// 2. partial write with raw IORQ high (must stay a memory write)
		mreq <= 1; iorq <= 1; wr <= 1; cpu_ce <= 0; wmask <= 4'b0011; addr <= 21'h00400; dout <= 32'h11223344; @(posedge clk);
		mreq <= 0; iorq <= 0; wr <= 0; @(posedge clk);
		want(4'hC, 24'h300400, 32'h11223344);
		// 3. memory read and I/O write in the same clock (I/O write #1)
		mreq <= 1; wmask <= 0; addr <= 21'h0F200; cpu_ce <= 1; iorq <= 1; wr <= 1; port <= 16'h0080; iodout <= 16'h0015; @(posedge clk);
		mreq <= 0; cpu_ce <= 0; iorq <= 0; wr <= 0; din <= 32'h55AA55AA; @(posedge clk);
		want(4'h8, 24'h00F200, 32'h55AA55AA);
		want(4'h6, 24'h000080, 32'h00000015);
		// 4. back-to-back memory reads with an I/O write (#2) in the middle
		mreq <= 1; addr <= 21'h0F300; @(posedge clk);
		din <= 32'h00000001; addr <= 21'h0F304; cpu_ce <= 1; iorq <= 1; wr <= 1; port <= 16'h03D4; iodout <= 16'h1234; @(posedge clk);
		cpu_ce <= 0; iorq <= 0; wr <= 0; din <= 32'h00000002; addr <= 21'h0F308; @(posedge clk);
		mreq <= 0; din <= 32'h00000003; @(posedge clk);
		want(4'h8, 24'h00F300, 32'h00000001);
		want(4'h8, 24'h00F304, 32'h00000002);	// same clock as I/O #2: memory first
		want(4'h6, 24'h0003D4, 32'h00001234);
		want(4'h8, 24'h00F308, 32'h00000003);
		// 5. raw WR+IORQ without CPU_CE: not an accepted I/O write
		iorq <= 1; wr <= 1; cpu_ce <= 0; @(posedge clk); iorq <= 0; wr <= 0; @(posedge clk);
		// 6. I/O read, then I/O write #3 = trigger
		cpu_ce <= 1; iorq <= 1; wr <= 0; port <= 16'h0060; @(posedge clk); cpu_ce <= 0; iorq <= 0; @(posedge clk);
		want(4'h4, 24'h000060, 32'h00000000);
		cpu_ce <= 1; iorq <= 1; wr <= 1; port <= 16'h0021; iodout <= 16'h00FF; @(posedge clk); cpu_ce <= 0; iorq <= 0; wr <= 0;
		trig_at = nexp;
		want(4'h6, 24'h000021, 32'h000000FF);
		// 7. POST entries after the trigger, then the ring freezes
		for (i = 0; i < 6; i = i + 1) begin
			mreq <= 1; addr <= 21'h01000 + 4 * i; @(posedge clk); mreq <= 0; din <= 32'hA0 + i; @(posedge clk);
			if (i < 4) want(4'h8, 24'h001000 + 4 * i, 32'hA0 + i);
		end
		repeat (4) @(posedge clk);
		if (!frozen) $fatal(1, "not frozen after POST entries");
		if (dut.trig_idx != trig_at) $fatal(1, "trigger at entry %0d, expected %0d", dut.trig_idx, trig_at);
		if (dut.wptr != nexp) $fatal(1, "%0d entries recorded, expected %0d", dut.wptr, nexp);
		for (i = 0; i < nexp; i = i + 1)
			if (dut.ring[i] !== expv[i]) $fatal(1, "entry %0d: got %h, expected %h", i, dut.ring[i], expv[i]);
		$display("PASS: %0d entries, trigger at %0d, frozen", nexp, dut.trig_idx);
		$finish;
	end
endmodule
