// 27 MHz board oscillator.
create_clock -name clk_27 -period 37.037 [get_ports {clk_27}]
// Gowin derives the PLL outputs itself, but SDC can only name clocks it
// creates, so declare the ones referenced below.
create_generated_clock -name mclk -source [get_ports {clk_27}] -master_clock clk_27 -multiply_by 3 -divide_by 2 [get_pins {mpll/CLKOUT}]
create_generated_clock -name sclk -source [get_ports {clk_27}] -master_clock clk_27 -multiply_by 14 -divide_by 3 [get_pins {vpll/CLKOUT}]
create_generated_clock -name pclk -source [get_pins {vpll/CLKOUT}] -master_clock sclk -divide_by 5 [get_pins {pdiv/CLKOUT}]

// Serialiser RESET: released once after lock (see hdmi_test.sdc).
set_false_path -to [get_pins {dvi/ch*.ser10/RESET}]

// The video and SDRAM PLLs share the oscillator, but the design only
// passes slow-changing status from one to the other through 2-FF syncs.
set_clock_groups -asynchronous -group [get_clocks {mclk}] -group [get_clocks {sclk pclk}]
