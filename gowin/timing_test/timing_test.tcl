# gw_sh script for the silicon-vs-STA timing test. Argument: repository root.
set root [lindex $argv 0]

set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C

add_file -type verilog $root/gowin/nano20k/uart_dump.v
add_file -type verilog $root/gowin/timing_test/timing_test_top.v
add_file -type cst     $root/gowin/timing_test/timing_test.cst
add_file -type sdc     $root/gowin/timing_test/timing_test.sdc

set_option -top_module timing_test_top
set_option -verilog_std v2001
set_option -output_base_name timing_test
set_option -place_option 2
set_option -timing_driven 1
run all
