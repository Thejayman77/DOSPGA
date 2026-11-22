#!/bin/zsh
# Build the JSJ-DOSPGA SD card image: an MBR disk with one active FAT32
# partition (32 KB clusters) holding FreeDOS for an 80186 CPU, the 8086 FAT32
# kernel 2046 and the 8086 "kswap" FreeCOM 0.86. FreeDOS 1.4 Lite runs in QEMU
# as the tool system: FDISK partitions, SYS /FORCE:CHS writes the CHS FAT32
# boot sector (FreeDOS's LBA FAT32 boot sector uses 386 instructions).
#   sdcard/mkcard.sh [size_MB]      default 8192; writes sdcard/work/card.img
# Needs qemu, mtools (Homebrew), curl, plus what gowin/usb/dos/make_bundle.sh
# needs. The three FreeDOS archives are downloaded once into sdcard/downloads/
# from their official release pages and checked against the SHA-256 below.
# Copyright (C) 2026 JSJ Designs LLC. GPLv3.
set -e
P=${0:A:h}; D=$P/downloads; W=$P/work
SIZE_MB=${1:-8192}
mkdir -p $W; cd $W
fetch() {	# fetch <downloads path> <url> <sha256>
	[[ -f $D/$1 ]] || { mkdir -p ${D}/${1:h}; curl -fSL -o $D/$1.part "$2" && mv $D/$1.part $D/$1; }
	echo "$3  $D/$1" | shasum -a 256 -c --quiet || { echo "checksum mismatch: $D/$1" >&2; exit 1; }
}
fetch fd14/FD14-LiteUSB.zip https://download.freedos.org/1.4/FD14-LiteUSB.zip \
	857dcd2ebf9d3d094320154db5fb5b830acba6fb98f981a95a0ca7ab3350338b
fetch kernel/ke2046_86f32.zip https://github.com/FDOS/kernel/releases/download/ke2046/ke2046_86f32.zip \
	72bc3cf6a075cb2d91679687be3e726eff6f4dcbdd768faf958dd1b9f865c294
fetch freecom/English.zip https://github.com/FDOS/freecom/releases/download/com086/English.zip \
	42093a00286f66bf922eebd8204a3b74b429f4c6973cd960ae1ab52ce80b4bd5
rm -rf k86 fc extract tool.img card.img DOSPGA DOSLFN.COM ctm MEM.EXE
mkdir -p k86 fc extract
unzip -q -o $D/kernel/ke2046_86f32.zip -d k86
unzip -q -o $D/freecom/English.zip -d fc
unzip -q -o $D/fd14/FD14-LiteUSB.zip FD14LITE.img -d extract

# tool system: FreeDOS 1.4 Lite, installer disabled, runs \JOB.BAT then powers off
cp extract/FD14LITE.img tool.img
T="tool.img@@32256"
mmove -i "$T" ::/SETUP.BAT ::/SETUP.OLD
mmd -i "$T" ::/K86
mcopy -i "$T" k86/bin/sys.com k86/bin/kernel.sys ::/K86/
mcopy -i "$T" fc/kswap/command.com ::/K86/COMMAND.COM
mtype -i "$T" ::/FDAUTO.BAT > fdauto.bat
printf 'call \\JOB.BAT\r\nfdapm poweroff\r\n' >> fdauto.bat
mcopy -o -i "$T" fdauto.bat ::/FDAUTO.BAT
run_job() {		# run_job "dos lines..." : one QEMU boot of the tool system
	printf '@echo off\r\n%s\r\n' "$1" > job.bat
	mcopy -o -i "$T" job.bat ::/JOB.BAT
	timeout 900 qemu-system-i386 -m 32 -drive file=tool.img,format=raw,if=ide,index=0 \
		-drive file=card.img,format=raw,if=ide,index=1 -boot c -display none -no-reboot
}

# card image (sparse); 1: partition (FAT32 LBA, active, standard MBR code)
dd if=/dev/zero of=card.img bs=1 count=0 seek=$(( SIZE_MB * 1048576 )) 2>/dev/null
run_job 'fdisk 2 /PRI:MAX > \R1.TXT'$'\r\n''fdisk 2 /ACTIVATE:1 >> \R1.TXT'$'\r\n''fdisk 2 /IPL >> \R1.TXT'$'\r\n''fdisk 2 /INFO >> \R1.TXT'
mtype -i "$T" ::/R1.TXT | tr -d '\r' | grep -v '^ *$'
# 2: FAT32 with 32 KB clusters (FreeDOS FORMAT has no cluster-size option)
read START NSECT <<< $(python3 -c "import struct; b=open('card.img','rb').read(512); print(*struct.unpack_from('<II', b, 446 + 8))")
[[ $START == 63 ]] || { echo "unexpected partition start $START"; exit 1; }
C="card.img@@$(( START * 512 ))"
mformat -i "$C" -F -c 64 -h 255 -s 63 -H $START -T $NSECT -v DOSPGA ::
# 3: system files and the CHS FAT32 boot sector (8086 code)
run_job '\K86\sys \K86\ D: /FORCE:CHS > \R3.TXT'
mtype -i "$T" ::/R3.TXT | tr -d '\r' | grep -v '^ *$'
# DOSPGA files (gowin/usb/dos/make_bundle.sh) into C:\DOSPGA
zsh $P/../gowin/usb/dos/make_bundle.sh $W/DOSPGA > /dev/null
mcopy -s -i "$C" $W/DOSPGA ::/
# DOSLFN long-filename driver from the FreeDOS 1.4 Lite download (not stored in this repo)
mcopy -i "$T" ::/freedos/bin/doslfn.com DOSLFN.COM
mcopy -i "$C" DOSLFN.COM ::/DOSPGA/DOSLFN.COM
# MEM, and the CuteMouse INT 33h mouse driver that SCI games need (AUTOEXEC.BAT
# loads it high), also from the FreeDOS 1.4 Lite download.
rm -rf ctm MEM.EXE; mkdir ctm
mcopy -i "$T" ::/freedos/bin/mem.exe MEM.EXE
mcopy -i "$T" ::/packages/base/ctmouse.zip ctm/
unzip -q ctm/ctmouse.zip BIN/CTMOUSE.EXE DOC/CTMOUSE/CTMOUSE.TXT -d ctm
mcopy -i "$C" MEM.EXE ctm/BIN/CTMOUSE.EXE ctm/DOC/CTMOUSE/CTMOUSE.TXT ::/DOSPGA/
# Menu 1 is the tested game setup: USE!UMBS turns the FPGA's C000-EFFF RAM into
# upper memory, DOS and the shell load there, BUFFERS=6 frees conventional RAM
# (SQ4 needs it). Menu 2 skips upper memory (also the menu for QEMU, whose VGA
# ROM sits at C000).
printf '%s\r\n' \
	'MENU 1 - DOSPGA (upper memory at C000-EFFF)' \
	'MENU 2 - Safe mode (no upper memory)' \
	'MENUDEFAULT=1,3' \
	'FILES=40' 'BUFFERS=6' 'LASTDRIVE=Z' \
	'1?DOS=UMB' '1?DOSDATA=UMB' \
	'1?DEVICE=C:\DOSPGA\USEUMBS\USE!UMBS.SYS C000-F000' \
	'1?SHELLHIGH=C:\COMMAND.COM C:\ /E:1024 /P' \
	'2?SHELL=C:\COMMAND.COM C:\ /E:1024 /P' > CONFIG.SYS
# Sound Blaster: port 220h, IRQ 7, DMA 1 (games trust BLASTER over detection).
printf '%s\r\n' '@ECHO OFF' 'PROMPT $P$G' 'PATH C:\;C:\DOSPGA' 'SET BLASTER=A220 I7 D1 H5 P330' \
	'LH C:\DOSPGA\DOSLFN.COM' 'LH C:\DOSPGA\CTMOUSE.EXE' \
	'ECHO.' 'ECHO DOSPGA - FreeDOS on a Next186 (80186) on a Tang Nano 20K' \
	'ECHO Run MOUNTR to mount a USB flash drive.' 'VER /R' > AUTOEXEC.BAT
mcopy -i "$C" CONFIG.SYS ::/CONFIG.SYS
mcopy -i "$C" AUTOEXEC.BAT ::/AUTOEXEC.BAT
mdir -a -i "$C" ::/
echo "card image: $W/card.img (partition at sector $START, $NSECT sectors)"
