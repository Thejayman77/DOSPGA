#!/usr/bin/env python3
"""P1 emulator check: DEVLOAD /H puts the USB block driver in an upper memory
block (USE!UMBS) and the driver still mounts and reads from there.

Uses an APFS clone of the real card image (sdcard/work/card.img) with a
QEMU-only CONFIG.SYS: USE!UMBS on D000-E000 (QEMU VGA BIOS is at C000 and SeaBIOS keeps data in E000;
the board uses C000-F000). The driver is the BIOS-backed test build
(-DDRIVER_BIOS_TEST, emulator only); a FAT32 fixture disk is drive 1.
Records MEM /C before and after the load. Never modifies card.img.

  python3 gowin/usb/dos/block/test_umb_qemu.py --card sdcard/work/card.img \
      --jwasm tools/asm/bin/jwasm --mem sdcard/work/MEM.EXE
"""
import argparse
import hashlib
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from test_usbfiles import Disk, w, d  # noqa: E402

p = argparse.ArgumentParser()
p.add_argument('--card', required=True)
p.add_argument('--jwasm', required=True)
p.add_argument('--mem', required=True, help='FreeDOS MEM.EXE')
p.add_argument('--keep', action='store_true', help='print the artifacts dir and keep it')
a = p.parse_args()

td = tempfile.mkdtemp(prefix='dospga-umb-')
root = pathlib.Path(td)
print('Artifacts:', td, flush=True)
boot = root / 'card.img'
subprocess.run(['cp', '-c', a.card, str(boot)], check=True)
img = str(boot) + '@@32256'

# Emulator-only driver and DOS test program.
inc = ['-I', str(HERE.parent), '-I', str(HERE)]
subprocess.run([a.jwasm, '-q', '-bin', '-DDRIVER_BIOS_TEST', *inc, '-Fo' + str(root / 'USBTEST.SYS'),
                str(HERE / 'USBMSC.asm')], check=True)
subprocess.run([a.jwasm, '-q', '-bin', *inc, '-Fo' + str(root / 'DOSTEST.COM'),
                str(HERE / 'test_dos.asm')], check=True)
subprocess.run([a.jwasm, '-q', '-bin', '-Fo' + str(root / 'PAMRW.SYS'), str(HERE / 'test_pamrw.asm')], check=True)

# Same FAT32 fixture as test_qemu.py.
disk = Disk('gpt32')
b = disk.sectors[disk.start]
b[21] = 0xf8; w(b, 24, 63); w(b, 26, 16); d(b, 28, disk.start)
w(b, 48, 1); w(b, 50, 6); b[64] = 0x80; b[66] = 0x29; d(b, 67, 0x12345678)
b[71:82] = b'USBTEST    '; b[82:90] = b'FAT32   '
fs = bytearray(512); d(fs, 0, 0x41615252); d(fs, 484, 0x61417272)
d(fs, 488, 0xffffffff); d(fs, 492, 0xffffffff); d(fs, 508, 0xaa550000)
disk.sectors[disk.start + 1] = fs; disk.sectors[disk.start + 6] = b
disk.sectors[disk.start + 832] = disk.sectors[disk.start + 32]
usb = root / 'usb.img'
with usb.open('wb') as f:
    f.truncate(200000 * 512)
    for lba, data in disk.sectors.items():
        f.seek(lba * 512); f.write(data)
usb_hash = hashlib.sha256(usb.read_bytes()).digest()

(root / 'QEXIT.COM').write_bytes(bytes.fromhex('b010e6f4f4ebfd'))
(root / 'CONFIG.SYS').write_bytes(
    b'FILES=40\r\nBUFFERS=6\r\nLASTDRIVE=Z\r\nDOS=UMB\r\nDOSDATA=UMB\r\n'
    b'DEVICE=C:\\PAMRW.SYS\r\n'
    b'DEVICE=C:\\DOSPGA\\USEUMBS\\USE!UMBS.SYS D000-E000\r\n'
    b'SHELLHIGH=C:\\COMMAND.COM C:\\ /E:1024 /P\r\n')
(root / 'AUTOEXEC.BAT').write_bytes(
    b'@echo off\r\nPATH C:\\;C:\\DOSPGA\r\n'
    b'MEM /C > RESULT.TXT\r\n'
    b'echo ===LOAD=== >> RESULT.TXT\r\n'
    b'C:\\DOSPGA\\DEVLD86 /H /A /V /DD C:\\USBTEST.SYS >> RESULT.TXT\r\n'
    b'echo ===AFTER=== >> RESULT.TXT\r\n'
    b'MEM /C >> RESULT.TXT\r\n'
    b'echo ===DIR=== >> RESULT.TXT\r\n'
    b'DIR D:\\ >> RESULT.TXT\r\n'
    b'DOSTEST >> RESULT.TXT\r\n'
    b'QEXIT.COM\r\n')
for name in ('USBTEST.SYS', 'DOSTEST.COM', 'PAMRW.SYS', 'QEXIT.COM', 'CONFIG.SYS', 'AUTOEXEC.BAT'):
    subprocess.run(['mcopy', '-o', '-i', img, str(root / name), '::' + name], check=True)
subprocess.run(['mcopy', '-o', '-i', img, a.mem, '::MEM.EXE'], check=True)

r = subprocess.run(['qemu-system-i386', '-machine', 'pc', '-m', '32', '-display', 'none', '-serial', 'none',
                    '-debugcon', f'file:{root}/debug.txt', '-monitor', 'none', '-no-reboot',
                    '-device', 'isa-debug-exit,iobase=0xf4,iosize=0x04',
                    '-drive', f'file={boot},format=raw,index=0', '-drive', f'file={usb},format=raw,index=1'],
                   timeout=180, capture_output=True)
out = subprocess.run(['mtype', '-i', img, '::RESULT.TXT'], check=True, capture_output=True).stdout.decode('cp437')
print(out)

before, rest = out.split('===LOAD===', 1)
load, rest = rest.split('===AFTER===', 1)
after = rest.split('===DIR===', 1)[0]


def umb_used(memtxt, name):
    m = re.search(name + r'\s+[\d,]+\s+\(\d+K\)\s+([\d,]+)\s+\(\d+K\)\s+([\d,]+)', memtxt)
    return (int(m.group(1).replace(',', '')), int(m.group(2).replace(',', ''))) if m else None


def conv_free(memtxt):
    m = re.search(r'Largest executable program size\s+\S+\s+\(([\d,]+) bytes\)', memtxt)
    return int(m.group(1).replace(',', '')) if m else None


fb, fa = conv_free(before), conv_free(after)
print(f'largest executable program: before {fb} bytes, after {fa} bytes')
drv = umb_used(after, 'USBTEST')
print('USBTEST (conventional, upper):', drv)
assert drv and drv[0] == 0 and drv[1] > 0, 'MEM does not show the driver in upper memory'
assert r.returncode == 33, (r.returncode, r.stderr[-500:])
assert 'DOS BLOCK PASS' in out and 'DOS BLOCK FAIL' not in out, 'driver did not mount/read from UMB'
assert hashlib.sha256(usb.read_bytes()).digest() == usb_hash, 'protected disk changed'
assert fb and fa and fb - fa < 1024, f'conventional memory dropped {fb - fa} bytes: driver not in UMB'
print('PASS: DEVLOAD /H loaded the driver into UMB; conventional memory unchanged; mount/read OK')
if not a.keep:
    subprocess.run(['rm', '-rf', td])
