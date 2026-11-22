// One test clock from the dynamic PLL. Period = the slowest test point
// (33.75 MHz), so P&R does not chase the taps; the per-tap delays are
create_clock -name clk_27 -period 37.037 [get_ports {clk_27}]
create_clock -name clk -period 29.630 [get_pins {tpll/CLKOUT}]
set_clock_groups -asynchronous -group [get_clocks {clk}] -group [get_clocks {clk_27}]
// every tap capture register: the per-tap delay table (tools/tt_sweep.py reads it)
report_timing -setup -to [get_regs {*t1_*}] -max_paths 960
