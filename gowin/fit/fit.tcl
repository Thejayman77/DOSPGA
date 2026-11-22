# gw_sh script for the fit test. Argument: repository root.
set root [lindex $argv 0]

set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C

# Gowin replacements for the Altera RAM/FIFO wrappers
add_file -type verilog $root/gowin/fit/build/gw_init.v
add_file -type verilog $root/gowin/rtl/gw_ram.v
add_file -type verilog $root/gowin/rtl/gw_fifo.v

# Next186 SoC, unmodified (minus the Altera wrappers and the DE2-115 top)
set skip {DE2-115Main.v cache.v sr_font.v DAC_SRAM.v instrmem.v datamem16.v q16.v sndfifo.v fifo.v qdsp.v}
foreach f [concat [glob $root/rtl/*.v] [glob $root/rtl/*.sv] [glob $root/rtl/Next186/*.v]] {
	if {[lsearch -exact $skip [file tail $f]] < 0} {
		add_file -type verilog $f
	}
}
foreach f [glob $root/rtl/jtopl/hdl/jtopl*.v] {
	if {![string match *jtopll* $f]} { add_file -type verilog $f }
}
foreach f [concat [glob $root/rtl/sn76489/*.vhd] [glob $root/rtl/uart/*.vhd]] {
	add_file -type vhdl $f
}

add_file -type verilog $root/gowin/fit/fit_top.v
add_file -type sdc $root/gowin/fit/fit.sdc

set_option -top_module fit_top
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
set_option -output_base_name fit
set_option -print_all_synthesis_warning 1

run all
