// Simulation-only model of a path constrained as a 2-cycle multicycle
// (set_multicycle_path -setup 2). Under that constraint, a register that
// captures the signal one clock after it changed may get the old value, the
// new one, or any mix of their bits. mc_slow shows the consumers exactly
// that: for one clock after `raw` changes, a random per-bit mix of the old
// and new values, then the new value. If the design really never uses such
// a signal one clock after it changes, the simulation is unaffected; if it
// does, the run diverges at the first place that relies on it.
// Inserted with `ifdef MC_CHECK (rtl/unit186.v, rtl/vga.v); see
// gowin/sim/run_nano20k_verilator.sh (MC_CHECK=1). MC_MODE=OLD / NEW make it
// deterministic: all old bits, or all new bits (the latter must match a run
// without MC_CHECK); diffing the two RAMLOG outputs shows every place where a
// consumer used a core output one clock after it changed.
`timescale 1ns / 1ps
module mc_slow #(parameter W = 1) (
	input          clk,
	input  [W-1:0] raw,
	output [W-1:0] seen
);
	reg [W-1:0] prev = 0, m = 0;
	integer k;
	always @(posedge clk) begin
		prev <= raw;
`ifdef MC_OLD
		m <= {W{1'b1}};		// deterministic: the old value for the whole clock (slow path)
`elsif MC_NEW
		m <= {W{1'b0}};		// deterministic: the new value at once (control run)
`else
		for (k = 0; k < W; k = k + 1) m[k] <= $random;
`endif
	end
	assign seen = (raw ^ prev) ? (prev & m) | (raw & ~m) : raw;
endmodule
