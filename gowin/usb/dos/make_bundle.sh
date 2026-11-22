#!/bin/zsh
# Build the DOS files for C:\DOSPGA on the SD card (sdcard/mkcard.sh copies them).
#   gowin/usb/dos/make_bundle.sh [output-dir]     (default gowin/usb/dos/bundle)
# Needs tools/asm/bin/jwasm (tools/asm/README.md), nasm and curl. DEVLOAD 3.25
# (GPL-2.0-or-later) is downloaded once into sdcard/downloads/ and rebuilt for
# the 80186 by block/build_devload.py, which keeps its source and license.
set -e
ROOT=${0:A:h:h:h:h}
OUT=${1:-$ROOT/gowin/usb/dos/bundle}
J=$ROOT/tools/asm/bin/jwasm
D=$ROOT/sdcard/downloads/devload
mkdir -p $OUT $D
cd $ROOT
$J -q -bin -DUSB_WRITES -I gowin/usb/dos -I gowin/usb/dos/block -Fo$OUT/UREAD.SYS gowin/usb/dos/block/USBMSC.asm
$J -q -bin -Fo$OUT/USTAT.COM gowin/usb/dos/block/USTAT.asm
[[ -f $D/devload.zip ]] || curl -fsSL -o $D/devload.zip \
	https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/repositories/1.1/base/devload.zip
python3 gowin/usb/dos/block/build_devload.py $D/devload.zip $OUT > /dev/null
rm -f $OUT/DEVLD86.LST
cp gowin/usb/dos/block/MOUNTR.BAT $OUT/
cp gowin/video/dos/VIDTEST.COM $OUT/
# USE!UMBS v2.5 upper-memory driver (github.com/skiselev/use_umbs): v2.0 by Marco
# van Zwetselaar (public domain), rewritten by Krister Nordvall, who states no
# license, so it is downloaded here, not stored in this repository or released.
# Kept as its complete archive in USEUMBS\ as the original author asks. The FPGA has
# ordinary RAM at C000-EFFF: CONFIG.SYS loads it with C000-F000 (exclusive end).
U=$ROOT/sdcard/downloads/useumbs
UC=6d02919bcc333acb01b44acf6e9b740ecd09cd02		# tag v2.5
mkdir -p $U $OUT/USEUMBS
for f in 'USE!UMBS.SYS' 'USE!UMBS.ASM' 'USE!UMBS.TXT' 'TEST!UMB.EXE' 'README.TXT'; do
	[[ -f $U/$f ]] || curl -fsSL -o "$U/$f" "https://raw.githubusercontent.com/skiselev/use_umbs/$UC/$f"
	cp "$U/$f" $OUT/USEUMBS/
done
echo "1de40a01ba6604071d2d6278f54c5c7c6c6f19e6e209179440424401513204ba  $OUT/USEUMBS/USE!UMBS.SYS" | shasum -a 256 -c --quiet
ls -lR $OUT
