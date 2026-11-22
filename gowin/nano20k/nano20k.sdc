// JSJ-DOSPGA on the Tang Nano 20K. All clocks come from the 27 MHz
// oscillator through two rPLLs (see nano20k_top.v).
create_clock -name clk_27 -period 37.037 [get_ports {clk_27}]
create_generated_clock -name sclk -source [get_ports {clk_27}] -master_clock clk_27 -multiply_by 14 -divide_by 3 [get_pins {vpll/CLKOUTD}]
create_generated_clock -name pclk -source [get_pins {vpll/CLKOUTD}] -master_clock sclk -divide_by 5 [get_pins {pdiv/CLKOUT}]
create_generated_clock -name usb_preclk -source [get_ports {clk_27}] -master_clock clk_27 -multiply_by 56 -divide_by 9 [get_pins {vpll/CLKOUTD3}]
create_generated_clock -name clk_usb -source [get_pins {vpll/CLKOUTD3}] -master_clock usb_preclk -multiply_by 2 -divide_by 7 [get_pins {udiv/CLKOUT}]

// CPU + SDRAM clock. clk_cpu is a create_clock on the PLL pin, not a
// generated clock: Gowin STA silently ignores set_multicycle_path on
// generated clocks (the CPU multicycles below matched no paths otherwise).
// Default build: one 40.5 MHz clock for the CPU and the SDRAM side, so every
// CPU<->memory path is timed. Lines tagged @SPLIT are the SLOW=1 build
// (SDRAM 54 / CPU 27 via CLKDIV); run.sh swaps them in.
// @SINGLE (next line; removed for SLOW=1)
create_clock -name clk_cpu -period 24.691 [get_pins {mpll/CLKOUT}]
// @SPLIT create_clock -name clk_cpu -period 37.037 [get_pins {cdiv/CLKOUT}]
// @SPLIT create_generated_clock -name clk_sdr  -source [get_ports {clk_27}] -master_clock clk_27 -multiply_by 2 [get_pins {mpll/CLKOUT}]

// The pixel, USB (also the MPU-401 baud clock) and crystal clocks are unrelated to the CPU clock; the SoC
// crosses to them through FIFOs and handshakes.
// SLOW=1 (split): CPU and SDRAM are locked 2:1 like MiST's 50/100 MHz and,
// as in mist/Next186_MiST.sdc, the crossings between them are untimed. Gowin
// can't model the CLKDIV/PLL latency to time them (it starts generated
// clocks at the divider pin with zero latency). On the board the 81/40.5
// split config failed in a placement-dependent way, which is why the
// default build is single-clock.
// @SINGLE (next line; removed for SLOW=1)
set_clock_groups -asynchronous -group [get_clocks {clk_cpu}] -group [get_clocks {pclk sclk}] -group [get_clocks {clk_usb usb_preclk}] -group [get_clocks {clk_27}]
// @SPLIT set_clock_groups -asynchronous -group [get_clocks {clk_cpu}] -group [get_clocks {clk_sdr}] -group [get_clocks {pclk sclk}] -group [get_clocks {clk_usb usb_preclk}] -group [get_clocks {clk_27}]

// Serialiser RESET: released once after lock (see hdmi_test.sdc).
set_false_path -to [get_pins {dvi/ch*.ser10/RESET}]

// Next186's 2T bus interface gives CPU paths two clocks (see gowin/fit/fit.sdc).
// Valid only for registers that change on the CPU clock enable. There used
// to be a matching rule for block-RAM DO pins inside the core; it was wrong:
// GowinSynthesis built the opcode decoder as a pROM clocked every cycle, so
// its DO changed every clock. The core now has no block RAM
// (syn_romstyle "logic" in rtl/Next186/Next186_CPU.v), and the rule is gone.
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -setup -start 2
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -hold -start 1

// ...except into the segment mapper's read-back register: seg_map samples
// map[PORT_ADDR] into cpurdata on every clock, and a fast port read takes it
// on the next CPU enable, so PORT_ADDR -> cpurdata has ONE clock (rtl/
// cache_controller.sv says so; mist/Next186_MiST.sdc lines 53-54 carry the
// same override). It was missing here; found in review.
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -to [get_regs {sys_inst/seg_mapper/cpurdata*}] -setup -start 1
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -to [get_regs {sys_inst/seg_mapper/cpurdata*}] -hold -start 0
report_timing -setup -to [get_regs {sys_inst/seg_mapper/cpurdata*}] -max_paths 3

// VGA sequencer registers (3C4/3C5; reg 4 picks planar/chained addressing)
// feed the cache address. They change only on an OUT, and the CPU's next
// memory access is at least one 2-clock bus cycle later. MiST's Cyclone
// meets this in one clock; the GW2AR needs the second.
set_multicycle_path -from [get_regs {sys_inst/sc/*}] -setup -start 2
set_multicycle_path -from [get_regs {sys_inst/sc/*}] -hold -start 1

// Run-time trace trigger (uart_cmd, pclk) -> bus_trace (clk_cpu): static
// during the ~1 ms CPU reset in which it is sampled.
set_false_path -from [get_regs {uc/trig_*}]
