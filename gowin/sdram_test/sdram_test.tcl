# gw_sh script for the SDRAM bring-up test. Argument: repository root.
set root [lindex $argv 0]

set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C

add_file -type verilog $root/gowin/rtl/gw_dvi_tx.v
add_file -type verilog $root/gowin/rtl/gw_sdram32.v
add_file -type verilog $root/gowin/sdram_test/sdram_test_top.v
add_file -type cst     $root/gowin/sdram_test/sdram_test.cst
add_file -type sdc     $root/gowin/sdram_test/sdram_test.sdc

set_option -top_module sdram_test_top
set_option -verilog_std v2001
set_option -output_base_name sdram_test
run all
