# gw_sh script for the Tang Nano 20K board top. Arguments: repository root,
# tangLoader root, 1 for the tangLoader link (TL_SHELL).
set root [lindex $argv 0]
set tl [lindex $argv 1]
set tl_shell [lindex $argv 2]

set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C

# Gowin replacements for the Altera RAM/FIFO wrappers
add_file -type verilog $root/gowin/rtl/gw_defines.v
add_file -type verilog $root/gowin/nano20k/build/gw_init.v
add_file -type verilog $root/gowin/rtl/gw_ram.v
add_file -type verilog $root/gowin/rtl/gw_i2s_tx.v
add_file -type verilog $root/gowin/rtl/gw_audio_tone.v
add_file -type verilog $root/gowin/rtl/gw_audio_pcm.v
add_file -type verilog $root/gowin/rtl/gw_fifo.v
add_file -type verilog $root/gowin/rtl/gw_sdram32.v
add_file -type verilog $root/gowin/rtl/gw_memtest_writecheck.v
add_file -type verilog $root/gowin/rtl/gw_fail_report.v
add_file -type verilog $root/gowin/rtl/gw_wbpath.v
add_file -type verilog $root/gowin/rtl/gw_cache_shadow.v
add_file -type verilog $root/gowin/rtl/gw_wbcheck.v	;# used with GW_WBCHECK only
add_file -type verilog $root/gowin/rtl/gw_dvi_tx.v

# tangLoader platform fabric (../tangLoader): the master-volume table always;
# the shell, menu window, volume register and hotkey with TL_SHELL
add_file -type verilog $tl/fabric/audio/tl_audio_gain.v
add_file -type verilog $tl/fabric/reset/tl_reset.v
if {$tl_shell == 1} {
 foreach f {fabric/shell/tl_shell.v fabric/shell/tl_stream_cdc.v fabric/osd/tl_osd.v
            fabric/audio/tl_audio_ctl.v fabric/hotkeys/tl_hotkeys.v} {
  add_file -type verilog $tl/$f
 }
 add_file -type verilog $root/gowin/rtl/gw_tl_link.v
}

# USB host sources, pinned upstream versions (see gowin/usb/README.md).
foreach f [concat [glob $root/gowin/usb/vendor/host/*.v] [glob $root/gowin/usb/vendor/phy/*.v] [glob $root/gowin/usb/rtl/*.v]] {
 add_file -type verilog $f
}

# Next186 SoC (ddr_186.v picks gw_sdram32.v via GW_SDRAM32), minus the Altera
# wrappers, the 16-bit SDRAM controller and the DE2-115 top
set skip {DE2-115Main.v sdram.v cache.v sr_font.v DAC_SRAM.v instrmem.v datamem16.v q16.v sndfifo.v fifo.v qdsp.v}
foreach f [concat [glob $root/rtl/*.v] [glob $root/rtl/*.sv] [glob $root/rtl/Next186/*.v]] {
	if {[lsearch -exact $skip [file tail $f]] < 0} {
		add_file -type verilog $f
	}
}
# jtopl (upstream, unchanged). gowin/rtl/gw_jtopl_sh.v (block-RAM delay lines)
# is a rejected experiment kept as evidence (resource pass, step 2): to
# reconsider it, skip jtopl_sh.v and jtopl_sh_rst.v here and add that file.
foreach f [glob $root/rtl/jtopl/hdl/jtopl*.v] {
	if {![string match *jtopll* $f]} { add_file -type verilog $f }
}
foreach f [concat [glob $root/rtl/sn76489/*.vhd] [glob $root/rtl/uart/*.vhd]] {
	add_file -type vhdl $f
}

add_file -type verilog $root/gowin/nano20k/bus_trace.v
add_file -type verilog $root/gowin/nano20k/uart_dump.v
add_file -type verilog $root/gowin/nano20k/nano20k_top.v
add_file -type cst $root/gowin/nano20k/nano20k.cst
add_file -type sdc $root/gowin/nano20k/build/nano20k.sdc	;# copied/adjusted by run.sh

# Header audio pins 54-56 share the slave-SPI configuration function.
set_option -use_sspi_as_gpio 1
set_option -top_module nano20k_top
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
set_option -output_base_name nano20k
set_option -print_all_synthesis_warning 1
# The CPU domain closes with little margin; default placement favours
# compile speed.
set_option -timing_driven 1
set_option -place_option 2
set_option -route_option 1
set_option -replicate_resources 1

set_option -gen_posp 1
run all
