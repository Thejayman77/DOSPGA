#!/bin/zsh
# Silicon-vs-STA timing test (results over the USB serial port).
#   gowin/timing_test/run.sh          build only
#   gowin/timing_test/run.sh load     build, then load into FPGA SRAM (lost on power-off)
set -e
ROOT=${0:A:h:h:h}
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
IDE=$GOWIN/IDE
BUILD=$ROOT/gowin/timing_test/build

rm -rf $BUILD && mkdir -p $BUILD
cd $BUILD
export DYLD_LIBRARY_PATH=$IDE/lib DYLD_FRAMEWORK_PATH=$IDE/lib
$IDE/bin/gw_sh $ROOT/gowin/timing_test/timing_test.tcl $ROOT 2>&1 | tee gw_sh.log

FS=$BUILD/impl/pnr/timing_test.fs
[[ -f $FS ]] || { echo "no bitstream: $FS"; exit 1; }
if [[ $1 == load ]]; then
	cd $GOWIN/Programmer/bin
	./programmer_cli --device GW2AR-18C --run 2 --fsFile $FS | tr '\r' '\n' | grep -v Programing
fi
