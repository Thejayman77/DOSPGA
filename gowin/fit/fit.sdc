// Fit-test clocks at the MiST frequencies (mist/cyc3/dcm*.v).
create_clock -name clk_sdr -period 10.000 [get_ports {clk_sdr}]
create_clock -name clk_cpu -period 20.000 [get_ports {clk_cpu}]
create_clock -name clk_dsp -period 20.000 [get_ports {clk_dsp}]
create_clock -name clk_25  -period 40.000 [get_ports {clk_25}]
create_clock -name clk_14m -period 67.817 [get_ports {clk_14m}]
create_clock -name clk_mpu -period 333.333 [get_ports {clk_mpu}]

// Clock relationships as declared in mist/Next186_MiST.sdc: cpu and dsp are
// related (same PLL output frequency); the SoC crosses between cpu/dsp and
// the SDRAM clock, the 25 MHz VGA clock and the serial clocks through FIFOs
// and handshakes.
set_clock_groups -asynchronous -group [get_clocks {clk_cpu clk_dsp}] -group [get_clocks {clk_sdr}] -group [get_clocks {clk_25}] -group [get_clocks {clk_14m}] -group [get_clocks {clk_mpu}]

// Next186's 2T bus interface gives CPU paths two clocks (mist SDC lines
// "set_multicycle_path -from CPUUnit|cpu* -setup 2").
// Gowin's '*' doesn't cross '/', so list each hierarchy level (REGS, ALU...).
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -setup -start 2
set_multicycle_path -from [get_regs {sys_inst/CPUUnit/cpu/* sys_inst/CPUUnit/cpu/*/*}] -hold -start 1
// On Gowin the CPU's decode ROM (ICODE) maps to BSRAM, whose outputs aren't
// registers, so cover them explicitly. Quartus keeps them under cpu|*.
set_multicycle_path -from [get_pins {sys_inst/CPUUnit/cpu/*/DO[*]}] -setup -start 2
set_multicycle_path -from [get_pins {sys_inst/CPUUnit/cpu/*/DO[*]}] -hold -start 1
