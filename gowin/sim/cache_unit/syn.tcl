set root [lindex $argv 0]
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C
add_file -type verilog $root/gowin/nano20k/build/gw_init.v
add_file -type verilog $root/gowin/rtl/gw_ram.v
add_file -type verilog $root/rtl/cache_controller.sv
set_option -top_module cache_controller
set_option -verilog_std sysv2017
set_option -output_base_name cc
run syn
