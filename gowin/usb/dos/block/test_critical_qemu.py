#!/usr/bin/env python3
"""Reproduce FreeCOM Abort halt and verify Fail returns from DIR in real DOS.
Builds a disposable BIOS-only driver with a synthetic media-loss flag.
The injected flag at 0040:00F0 is emulator-only; NEVER deploy this SYS.
Uses disposable cloned boot media; does not modify the provided boot image.
"""
import argparse, pathlib, subprocess, sys, tempfile, zipfile, hashlib
import socket, time
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from test_usbfiles import Disk,w,d
p=argparse.ArgumentParser()
p.add_argument('--boot',required=True);p.add_argument('--devload',required=True)
p.add_argument('--jwasm',required=True)
p.add_argument('--action',choices=['a','f'],required=True)
a=p.parse_args()
with tempfile.TemporaryDirectory(prefix='dospga-driver-') as td:
 print('Artifacts:',td,flush=True)
 root=pathlib.Path(td);boot=root/'boot.img';diskpath=root/'usb.img'
 project=pathlib.Path(__file__).resolve().parents[4]
 source=(project/'gowin/usb/dos/block/USBMSC.asm').read_text()
 # Override the BIOS-only probe without touching production USB assembly.
 backend=(project/'gowin/usb/dos/block/bios_test_backend.inc').read_text()
 old='bios_probe_media:\n mov ax,1\n clc\n ret'
 new='bios_probe_media:\n push es\n mov ax,40h\n mov es,ax\n cmp word ptr es:[0f0h],0a55ah\n pop es\n je media_bad\n mov ax,1\n clc\n ret'
 assert backend.count(old)==1,'test instrumentation no longer matches backend'
 (root/'critical_backend.inc').write_text(backend.replace(old,new))
 (root/'USBCRIT.asm').write_text(source.replace('include bios_test_backend.inc',
  'include '+str(root/'critical_backend.inc')))
 subprocess.run([a.jwasm,'-q','-bin','-DDRIVER_BIOS_TEST',
  '-I',str(project/'gowin/usb/dos'),'-I',str(project/'gowin/usb/dos/block'),
  '-Fo'+str(root/'USBTEST.SYS'),str(root/'USBCRIT.asm')],check=True)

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
 (root/'FAULT.COM').write_bytes(bytes.fromhex('b840008ec026c706f0005aa5b8004ccd21'))
 (root/'CLEAR.COM').write_bytes(bytes.fromhex('b840008ec026c706f0000000b8004ccd21'))
 (root/'QEXIT.COM').write_bytes(bytes.fromhex('b010e6f4f4ebfd'))
 (root/'CONFIG.SYS').write_bytes(b'FILES=30\r\nBUFFERS=20\r\nLASTDRIVE=Z\r\nSHELL=C:\\COMMAND.COM C:\\ /E:1024 /P\r\n')
 (root/'AUTOEXEC.BAT').write_bytes(b'@echo off\r\nCLEAR.COM\r\nDEVLOAD /A /V /DD USBTEST.SYS > RESULT.TXT\r\nDIR /B D:\\ >> RESULT.TXT\r\nFAULT.COM\r\nECHO MEDIA FAULT ARMED\r\nDIR D:\\ \r\nECHO RETURNED > AFTER.TXT\r\nQEXIT.COM\r\n')
 img=str(boot)+'@@32256'
 for source,name in [(str(root/'USBTEST.SYS'),'USBTEST.SYS')]+[(str(root/n),n) for n in ('DEVLOAD.COM','QEXIT.COM','FAULT.COM','CLEAR.COM','CONFIG.SYS','AUTOEXEC.BAT')]:
  subprocess.run(['/opt/homebrew/bin/mcopy','-o','-i',img,source,'::'+name],check=True)
 proc=subprocess.Popen(['/opt/homebrew/bin/qemu-system-i386','-machine','pc','-m','32','-display','none','-serial','none','-debugcon',f'file:{root}/debug.txt','-monitor',f'unix:{root}/monitor,server=on,wait=off','-no-reboot','-device','isa-debug-exit,iobase=0xf4,iosize=0x04','-drive',f'file={boot},format=raw,index=0','-drive',f'file={diskpath},format=raw,index=1'],stdout=subprocess.PIPE,stderr=subprocess.PIPE)

 try:
  deadline=time.monotonic()+40
  sock=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
  while not (root/'monitor').exists() and time.monotonic()<deadline:time.sleep(.1)
  sock.connect(str(root/'monitor'));sock.settimeout(2);sock.recv(65536)
  def mon(cmd):
   sock.sendall((cmd+'\n').encode());time.sleep(.05)
   return sock.recv(65536)
  def screen():
   mon('pmemsave 0xb8000 4000 "'+str(root/'vram.bin')+'"')
   data=(root/'vram.bin').read_bytes()[::2].decode('cp437')
   return '\n'.join(data[i:i+80] for i in range(0,2000,80))
  sent=0;halted=False;last='';last_send=0
  while time.monotonic()<deadline and proc.poll() is None:
   last=screen()
   if '(A)bort' in last and (not sent or (a.action=='f' and time.monotonic()-last_send>1)):
    assert 'MEDIA FAULT ARMED' in last,'error occurred before fault injection'
    assert sent<8,'too many critical error prompts'
    mon('sendkey '+a.action);sent+=1;last_send=time.monotonic()
   if 'Cannot terminate permanent FreeCOM instance' in last:
    halted=True;break
   time.sleep(.2)
  if proc.poll() is None:proc.terminate()
  proc.wait(timeout=5)
  print('FINAL SCREEN:',last)
  assert sent,'critical error prompt never seen'
  initial=subprocess.check_output(['/opt/homebrew/bin/mtype','-i',img,'::RESULT.TXT']).upper()
  assert b'HELLO.BIN' in initial and b'EMPTY.TXT' in initial,initial
  if a.action=='a':assert halted,'Abort did not reproduce halt'
  else:
   assert proc.returncode==33,(proc.returncode,proc.stderr.read())
   after=subprocess.check_output(['/opt/homebrew/bin/mtype','-i',img,'::AFTER.TXT'])
   assert b'RETURNED' in after,after
  assert hashlib.sha256(diskpath.read_bytes()).digest()==before_hash
  print('PASS critical error action',a.action,'halted=',halted,'responses=',sent,'protected disk unchanged')
 finally:
  if proc.poll() is None:proc.kill();proc.wait()
