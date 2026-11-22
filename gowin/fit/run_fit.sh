#!/bin/zsh
# Fit test: synthesize + place & route the Next186 SoC for the Tang Nano 20K
# (GW2AR-18) with Gowin's command-line tools, then print the utilization
# and timing summaries. Usage: gowin/fit/run_fit.sh
set -e
ROOT=${0:A:h:h:h}
IDE=${GOWIN_IDE:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA/IDE}
BUILD=$ROOT/gowin/fit/build

rm -rf $BUILD && mkdir -p $BUILD
cd $BUILD

# Memory init files: $readmemh resolves relative names against the run dir.
python3 $ROOT/tools/mif2hex.py $ROOT/rtl/cache_bootload.mif cache_bootload --lanes 4 --depth 2048
python3 $ROOT/tools/mif2hex.py $ROOT/rtl/font.mif font.hex
cp $ROOT/rtl/egapal.mem $ROOT/rtl/eg_inc.mem .

# Absolute paths to the init files for $readmemh (see gowin/rtl/gw_ram.v).
{
	for i in 0 1 2 3; do echo "\`define GW_HEX_CACHE$i \"$BUILD/cache_bootload$i.hex\""; done
	echo "\`define GW_HEX_FONT \"$BUILD/font.hex\""
	echo "\`define GW_HEX_BIOS \"$BUILD/bios.hex\""
} > gw_init.v

export DYLD_LIBRARY_PATH=$IDE/lib DYLD_FRAMEWORK_PATH=$IDE/lib
$IDE/bin/gw_sh $ROOT/gowin/fit/fit.tcl $ROOT 2>&1 | tee gw_sh.log
