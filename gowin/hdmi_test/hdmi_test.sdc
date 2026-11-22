// 27 MHz board oscillator. Gowin derives the PLL (126 MHz) and CLKDIV
// (25.2 MHz) clocks from it.
create_clock -name clk_27 -period 37.037 [get_ports {clk_27}]

// The serialisers' RESET is asynchronous and only released once after PLL
// lock; Gowin's own DVI IP drives it the same way. Releasing in different
// serial-clock cycles would at worst skew channels by a bit time, which
// DVI receivers deskew. Don't time it against the 126 MHz clock.
set_false_path -to [get_pins {dvi/ch*.ser10/RESET}]
