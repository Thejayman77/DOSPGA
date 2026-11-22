#!/usr/bin/env python3
"""Real FreeDOS ABI/FAT32 mount test using a BIOS-only backend, never FPGA USB.
Uses disposable cloned boot media; does not modify the provided boot image.
"""
import argparse, pathlib, struct, subprocess, sys, tempfile, zipfile, hashlib
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from test_usbfiles import Disk,w,d
p=argparse.ArgumentParser()
p.add_argument('--boot',required=True);p.add_argument('--driver',required=True)
p.add_argument('--test',required=True);p.add_argument('--devload',required=True)
a=p.parse_args()
with tempfile.TemporaryDirectory(prefix='dospga-driver-') as td:
 print('Artifacts:',td,flush=True)
 root=pathlib.Path(td);boot=root/'boot.img';diskpath=root/'usb.img'
 subprocess.run(['cp','-c',a.boot,str(boot)],check=True)
 disk=Disk('gpt32');b=disk.sectors[disk.start]
 b[21]=0xf8;w(b,24,63);w(b,26,16);d(b,28,disk.start)
 w(b,48,1);w(b,50,6);b[64]=0x80;b[66]=0x29;d(b,67,0x12345678)
 b[71:82]=b'USBTEST    ';b[82:90]=b'FAT32   '
 fs=bytearray(512);d(fs,0,0x41615252);d(fs,484,0x61417272)
 d(fs,488,0xffffffff);d(fs,492,0xffffffff);d(fs,508,0xaa550000)
 disk.sectors[disk.start+1]=fs;disk.sectors[disk.start+6]=b
 disk.sectors[disk.start+832]=disk.sectors[disk.start+32]
 with diskpath.open('wb') as f:
  f.truncate(200000*512)
  for lba,data in disk.sectors.items():f.seek(lba*512);f.write(data)
 before_hash=hashlib.sha256(diskpath.read_bytes()).digest()
 if zipfile.is_zipfile(a.devload):
  with zipfile.ZipFile(a.devload) as z:(root/'DEVLOAD.COM').write_bytes(z.read('bin/devload.com'))
 else:
  (root/'DEVLOAD.COM').write_bytes(pathlib.Path(a.devload).read_bytes())
 (root/'QEXIT.COM').write_bytes(bytes.fromhex('b010e6f4f4ebfd'))
 (root/'CONFIG.SYS').write_bytes(b'FILES=30\r\nBUFFERS=20\r\nLASTDRIVE=Z\r\nSHELL=C:\\COMMAND.COM C:\\ /E:1024 /P\r\n')
 (root/'AUTOEXEC.BAT').write_bytes(b'@echo off\r\nDEVLOAD /A /V /DD USBTEST.SYS > RESULT.TXT\r\nDIR D:\\ >> RESULT.TXT\r\nDOSTEST >> RESULT.TXT\r\nQEXIT.COM\r\n')
 img=str(boot)+'@@32256'
 for source,name in [(a.driver,'USBTEST.SYS'),(a.test,'DOSTEST.COM')]+[(str(root/n),n) for n in ('DEVLOAD.COM','QEXIT.COM','CONFIG.SYS','AUTOEXEC.BAT')]:
  subprocess.run(['/opt/homebrew/bin/mcopy','-o','-i',img,source,'::'+name],check=True)
 r=subprocess.run(['/opt/homebrew/bin/qemu-system-i386','-machine','pc','-m','32','-display','none','-serial','none','-debugcon',f'file:{root}/debug.txt','-monitor',f'unix:{root}/monitor,server=on,wait=off','-no-reboot','-device','isa-debug-exit,iobase=0xf4,iosize=0x04','-drive',f'file={boot},format=raw,index=0','-drive',f'file={diskpath},format=raw,index=1'],timeout=90,capture_output=True)
 out=subprocess.run(['/opt/homebrew/bin/mtype','-i',img,'::RESULT.TXT'],check=True,capture_output=True).stdout.decode('cp437')
 print(out)
 assert r.returncode==33,(r.returncode,r.stderr)
 assert 'DOS BLOCK PASS' in out and 'DOS BLOCK FAIL' not in out,out
 assert 'I' in (root/'debug.txt').read_text(), 'write request never reached driver'
 assert hashlib.sha256(diskpath.read_bytes()).digest()==before_hash, 'protected disk changed'
 print('PASS real FreeDOS runtime mount, fragmented read, write protection, unchanged data')
