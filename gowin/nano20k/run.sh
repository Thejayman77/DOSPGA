#!/bin/zsh
# JSJ-DOSPGA: build Next186 for the Tang Nano 20K.
#   gowin/nano20k/run.sh          build only
#   gowin/nano20k/run.sh load     build, then load into FPGA SRAM (lost on power-off)
#   SLOW=1 gowin/nano20k/run.sh   split clocks, SDRAM 54 / CPU 27 MHz, instead of
#                                 the default single 40.5 MHz clock
#   NOHUD=1                       bypass automatic overlays; checker/LED stay active
#   WBCHECK=1                     DIAGNOSTIC: write-back -> refill checker (gowin/rtl/gw_wbcheck.v):
#                                 LED 4 = mismatch, debug strip = its counters
#   PLACE=n ROUTE=n               override Gowin's place_option / route_option
#                                 (placement experiments; see nano20k.tcl)
#   SDC_FILE=file                 use it instead of nano20k.sdc (analysis builds)
#   EXTRA_SDC=file                append it to the SDC
#   BUILD=dir                     build somewhere other than gowin/nano20k/build
#   USB_PIN_TRACE=1               DIAGNOSTIC: USB pin recorder for UOUT -DUSB_PIN_TRACE (1 BSRAM)
#   TL_SHELL=1                    tangLoader link: shell (core id 0x05), in-game menu,
#                                 master volume, F12 menu key (gowin/rtl/gw_tl_link.v);
#                                 needs USB_PROBE=1
#   TANGLOADER=dir                tangLoader checkout for its fabric/ (default ../tangLoader;
#                                 the master-volume table is used by every build)
#   GSC=file                      add a GowinSynthesis constraint file (synthesis attributes,
#                                 e.g. syn_dspstyle experiments)
#   SYN_ONLY=1                    synthesis only (no place and route, no bitstream): resources
#                                 and inference in BUILD/impl/gwsynthesis
#   BIOS_COM=file                 BIOS image (default 186Code/BIOS/BIOS_JSJ.com, built
#                                 by tools/asm/build_bios.sh; upstream: BIOS_Next186.com)
set -e
if [[ $USB_STORAGE == 1 && $USB_PROBE != 1 ]]; then
 echo "USB_STORAGE requires USB_PROBE=1" >&2; exit 2
fi
if [[ $TL_SHELL == 1 && $USB_PROBE != 1 ]]; then
 echo "TL_SHELL requires USB_PROBE=1 (the menu reads DOSPGA's own USB keyboard)" >&2; exit 2
fi
if [[ $AUDIO_PCM == 1 && $AUDIO_TONE == 1 ]]; then
 echo "Choose AUDIO_PCM or AUDIO_TONE" >&2; exit 2
fi
# Keep GW_DEBUG's RAM clear and PLL topology; remove diagnostic consumers.
if [[ $MINIMAL == 1 && ( $WBCHECK == 1 || $SHADOW == 1 || $WBPATH == 1 || $WBRAW == 1 ) ]]; then
 echo "MINIMAL cannot include diagnostic checkers or video patterns" >&2; exit 2
fi
if [[ $CACHE_SP == 1 && $SLOW == 1 ]]; then
 echo "CACHE_SP requires a common clock" >&2; exit 2
fi
if [[ $SHADOW == 1 && ( $WBPATH != 1 || $SLOW == 1 ) ]]; then
 echo "SHADOW requires WBPATH and common clock" >&2; exit 2
fi
if [[ $WBRAW == 1 && $WBPATH != 1 ]]; then
 echo "WBRAW requires WBPATH" >&2; exit 2
fi
if [[ $WBPATH == 1 && ( $WBCHECK != 1 || $SLOW == 1 ) ]]; then
 echo "WBPATH requires WBCHECK and the single-clock design" >&2; exit 2
fi
if [[ $ALTERNATE == 1 && $ADDRMIX != 1 ]]; then
 echo "ALTERNATE requires ADDRMIX" >&2; exit 2
fi
if [[ $ADDRMIX == 1 && $WBCHECK != 1 ]]; then
 echo "ADDRMIX requires WBCHECK" >&2; exit 2
fi
if [[ $DIAG37125 == 1 && $SLOW == 1 ]]; then
	echo "DIAG37125 and SLOW are mutually exclusive" >&2; exit 2
fi
ROOT=${0:A:h:h:h}
GOWIN=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}
IDE=$GOWIN/IDE
BUILD=${BUILD:-$ROOT/gowin/nano20k/build}
TL=${TANGLOADER:-$ROOT/../tangLoader}
TL=${TL:A}
[[ -f $TL/fabric/shell/tl_shell.v && -f $TL/fabric/audio/tl_audio_gain.v ]] || { echo "tangLoader fabric not found at $TL (set TANGLOADER)" >&2; exit 2; }

rm -rf $BUILD && mkdir -p $BUILD
cd $BUILD

# Memory init files: $readmemh resolves relative names against the run dir.
python3 $ROOT/tools/mif2hex.py $ROOT/rtl/cache_bootload.mif cache_bootload --lanes 4 --depth 2048
python3 $ROOT/tools/mif2hex.py $ROOT/rtl/font.mif font.hex
cp $ROOT/rtl/egapal.mem $ROOT/rtl/eg_inc.mem .
# BIOS: 16 KB image as 8192 little-endian 16-bit words
python3 -c "
import sys
b = open(sys.argv[1], 'rb').read()
assert len(b) == 16384, len(b)
open('bios.hex', 'w').write(''.join('%04X\n' % (b[i] | b[i+1] << 8) for i in range(0, len(b), 2)))
" ${BIOS_COM:-$ROOT/186Code/BIOS/BIOS_JSJ.com}

# Replica memory has complemented data at address XOR 0x400.
if [[ $SHADOW == 1 ]]; then
 python3 - <<'SHADOWPY'
from pathlib import Path
for k in range(4):
 a=[int(x,16) for x in Path(f'cache_bootload{k}.hex').read_text().split()]
 assert len(a)==2048
 Path(f'shadow{k}.hex').write_text(''.join(f'{a[i^0x400]^255:02x}\n' for i in range(2048)))
SHADOWPY
fi
# Absolute paths to the init files for $readmemh (see gowin/rtl/gw_ram.v).
{
	for i in 0 1 2 3; do echo "\`define GW_HEX_CACHE$i \"$BUILD/cache_bootload$i.hex\""; done
	echo "\`define GW_HEX_FONT \"$BUILD/font.hex\""
	echo "\`define GW_HEX_BIOS \"$BUILD/bios.hex\""
	if [[ $SLOW == 1 ]]; then echo "\`define GW_SLOW"; fi
	if [[ $WBCHECK == 1 ]]; then echo "\`define GW_WBCHECK"; fi
	if [[ $NOHUD == 1 ]]; then echo "\`define GW_NO_HUD"; fi
	if [[ $MINIMAL == 1 ]]; then echo "\`define GW_MINIMAL"; echo "\`define GW_NO_HUD"; fi
	if [[ $USB_PROBE == 1 ]]; then echo '`define GW_USB_PROBE'; fi
	if [[ $USB_STORAGE == 1 ]]; then echo '`define GW_USB_STORAGE'; fi
	if [[ $USB_HUB_ONLY == 1 ]]; then echo '`define GW_USB_HUB_ONLY'; fi
	if [[ $USB_PIN_TRACE == 1 ]]; then echo '`define GW_USB_PIN_TRACE'; fi
	if [[ $SB_DMA == 1 ]]; then echo '`define GW_SB_DMA'; fi
	if [[ $SB_DIRECT == 1 ]]; then echo '`define GW_SB_DIRECT'; fi
	if [[ $AUDIO_PCM == 1 ]]; then echo '`define GW_AUDIO_PCM'; fi
	if [[ $AUDIO_TONE == 1 ]]; then echo '`define GW_AUDIO_TONE'; fi
	if [[ $VIDEO_PATTERN == 1 ]]; then echo "\`define GW_VIDEO_PATTERN"; fi
	if [[ $WBPATH == 1 ]]; then echo "\`define GW_WBPATH"; fi
	if [[ $WBRAW == 1 ]]; then echo "\`define GW_WBRAW"; fi
	if [[ $CACHE_SP == 1 ]]; then echo "\`define GW_CACHE_SP"; fi
	if [[ $SHADOW == 1 ]]; then
	 echo "\`define GW_CACHE_SHADOW"
	 for i in 0 1 2 3; do echo "\`define GW_HEX_SHADOW$i \"$BUILD/shadow$i.hex\""; done
	fi
	if [[ $ADDRMIX == 1 ]]; then echo "\`define GW_MTADDRMIX"; fi
	if [[ $ALTERNATE == 1 ]]; then echo "\`define GW_MTALTERNATE"; fi
	if [[ $DIAG37125 == 1 ]]; then echo "\`define GW_DIAG37125"; fi
	if [[ $TL_SHELL == 1 ]]; then echo '`define GW_TL_SHELL'; echo "\`define TL_FONT_HEX \"$TL/fabric/osd/font8x16.hex\""; fi
} > gw_init.v
# Clock constraints for the chosen config: in nano20k.sdc the split-clock
# lines are commented out with an @SPLIT tag, and each single-clock line
# follows an @SINGLE comment line.
if [[ $SLOW == 1 ]]; then
	sed -e '/@SINGLE/{N;d;}' -e 's#^// @SPLIT ##' $ROOT/gowin/nano20k/nano20k.sdc > nano20k.sdc
else
	cp ${SDC_FILE:-$ROOT/gowin/nano20k/nano20k.sdc} nano20k.sdc
fi
if [[ $DIAG37125 == 1 ]]; then
	python3 - <<'SDCPY'
from pathlib import Path
p = Path('nano20k.sdc')
s = p.read_text()
a = 'create_clock -name clk_cpu -period 24.691 [get_pins {mpll/CLKOUT}]'
assert s.count(a) == 1, 'unexpected CPU clock constraint'
p.write_text(s.replace(a, a.replace('24.691', '26.936')))
SDCPY
fi
# Minimal builds have no uart_cmd trigger registers to constrain.
if [[ $MINIMAL == 1 ]]; then
 python3 - <<'MINSDC'
from pathlib import Path
p=Path('nano20k.sdc')
s=p.read_text()
line='set_false_path -from [get_regs {uc/trig_*}]'
assert s.count(line)==1
p.write_text(s.replace(line, '// MINIMAL: uart_cmd absent; no trigger crossing'))
MINSDC
fi
# EXTRA_SDC=file: append extra constraint/report lines (e.g. report_timing)
if [[ -n $EXTRA_SDC ]]; then cat $EXTRA_SDC >> nano20k.sdc; fi
# Always list the worst setup and hold paths: a report_timing line in the SDC
# replaces Gowin's default path lists, so without these a violation can reach
# review with its endpoint unknown (capture build 9983f1b, 2026-11-15).
printf '\n// added by run.sh: general worst-path reports\nreport_timing -setup -max_paths 25 -max_common_paths 1\nreport_timing -hold -max_paths 25 -max_common_paths 1\n' >> nano20k.sdc

export DYLD_LIBRARY_PATH=$IDE/lib DYLD_FRAMEWORK_PATH=$IDE/lib
# The Tcl reads the generated files from $BUILD; place/route overrides go
# into a copy of the script.
sed -e "s#\$root/gowin/nano20k/build/#$BUILD/#g" $ROOT/gowin/nano20k/nano20k.tcl > nano20k.tcl
if [[ -n $PLACE ]]; then sed -i '' "s/^set_option -place_option .*/set_option -place_option $PLACE/" nano20k.tcl; fi
if [[ -n $GSC ]]; then cp $GSC extra.gsc; { grep -v '^run ' nano20k.tcl; echo "add_file -type gsc $BUILD/extra.gsc"; grep '^run ' nano20k.tcl; } > nano20k.tcl.new; mv nano20k.tcl.new nano20k.tcl; fi
if [[ $SYN_ONLY == 1 ]]; then sed -i '' 's/^run all$/run syn/' nano20k.tcl; grep -q '^run syn$' nano20k.tcl; fi
if [[ -n $ROUTE ]]; then sed -i '' "s/^set_option -route_option .*/set_option -route_option $ROUTE/" nano20k.tcl; fi
$IDE/bin/gw_sh nano20k.tcl $ROOT $TL ${TL_SHELL:-0} 2>&1 | tee gw_sh.log
GW_RC=${pipestatus[1]}; echo "gw_sh exit status $GW_RC" | tee -a gw_sh.log
(( GW_RC == 0 )) || exit $GW_RC

if [[ $SYN_ONLY == 1 ]]; then exit 0; fi
FS=$BUILD/impl/pnr/nano20k.fs
[[ -f $FS ]] || { echo "no bitstream: $FS"; exit 1; }
if [[ $1 == load ]]; then
	cd $GOWIN/Programmer/bin
	./programmer_cli --device GW2AR-18C --run 2 --fsFile $FS | tr '\r' '\n' | grep -v Programing
fi
