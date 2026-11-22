#!/usr/bin/env python3
"""Real DOS create/copy/rename/delete/remount on disposable FAT16/32 disks.
BIOS-only backend exercises DOS filesystem semantics, not physical USB.
"""
import argparse, pathlib, subprocess, sys, tempfile, hashlib, socket, time, struct
sys.path.insert(0,str(pathlib.Path(__file__).resolve().parents[1]))
from test_usbfiles import Disk,w,d
p=argparse.ArgumentParser()
for arg in ('boot','driver','devload','test'):p.add_argument('--'+arg,required=True,type=pathlib.Path)
p.add_argument('--counter-tool',type=pathlib.Path)
a=p.parse_args()
for kind in ('gpt16','gpt32'):
 with tempfile.TemporaryDirectory(prefix='dospga-write-dos-') as td:
  root=pathlib.Path(td);boot=root/'boot.img';usb=root/'usb.img'
  subprocess.run(['cp','-c',str(a.boot),str(boot)],check=True)
  disk=Disk(kind);b=disk.sectors[disk.start];fs32=kind.endswith('32')
  b[21]=0xf8;w(b,24,63);w(b,26,16);d(b,28,disk.start)
  if fs32:
   w(b,48,1);w(b,50,6);b[64]=0x80;b[66]=0x29;d(b,67,0x12345678)
   b[71:82]=b'USBTEST    ';b[82:90]=b'FAT32   '
   fs=bytearray(512);d(fs,0,0x41615252);d(fs,484,0x61417272);d(fs,488,100000-32-1600-4);d(fs,492,5);d(fs,508,0xaa550000)
   disk.sectors[disk.start+1]=fs;disk.sectors[disk.start+6]=bytes(b)
  else:
   b[36]=0x80;b[38]=0x29;d(b,39,0x12345678);b[43:54]=b'USBTEST    ';b[54:62]=b'FAT16   '
  reserved=32 if fs32 else 1;fatsz=800 if fs32 else 48
  disk.sectors[disk.start+reserved+fatsz]=bytes(disk.sectors[disk.start+reserved])
  with usb.open('wb') as f:
   f.truncate(200000*512)
   for lba,data in disk.sectors.items():f.seek(lba*512);f.write(data)
  before=usb.read_bytes();payload=bytes((i*37+(i>>8)+7)&255 for i in range(70013))
  (root/'PATTERN.BIN').write_bytes(payload)
  (root/'QEXIT.COM').write_bytes(bytes.fromhex('b010e6f4f4ebfd'))
  (root/'CONFIG.SYS').write_bytes(b'FILES=30\r\nBUFFERS=20\r\nLASTDRIVE=Z\r\nSHELL=C:\\COMMAND.COM C:\\ /E:1024 /P\r\n')
  img=str(boot)+'@@32256';uimg=str(usb)+'@@'+str(disk.start*512)
  def put(src,name):subprocess.run(['/opt/homebrew/bin/mcopy','-o','-i',img,str(src),'::'+name],check=True)
  for src,name in ((a.driver,'USBTEST.SYS'),(a.test,'WTEST.COM'),(a.devload,'DEVLOAD.COM'),(root/'PATTERN.BIN','PATTERN.BIN'),(root/'QEXIT.COM','QEXIT.COM'),(root/'CONFIG.SYS','CONFIG.SYS')):put(src,name)
  if a.counter_tool:put(a.counter_tool,'USTAT.COM')
  for phase in (1,2):
   lines=['@echo off','DEVLOAD /A /V /DD USBTEST.SYS > RESULT.TXT']
   if phase==1:
    lines+=['WTEST D >> RESULT.TXT','WTEST D >> RESULT.TXT']
    lines+=['COPY C:\\PATTERN.BIN D:\\ROUND.BIN >> RESULT.TXT','COPY D:\\ROUND.BIN C:\\BACK.BIN >> RESULT.TXT','REN D:\\ROUND.BIN KEEP.BIN','MD D:\\WRTEST','COPY C:\\PATTERN.BIN D:\\WRTEST\\DELETE.BIN >> RESULT.TXT','DEL D:\\WRTEST\\DELETE.BIN','RD D:\\WRTEST']
   else:lines+=['COPY D:\\KEEP.BIN C:\\SECOND.BIN >> RESULT.TXT']
   if a.counter_tool:lines+=['USTAT D >> RESULT.TXT']
   lines+=['QEXIT.COM']
   (root/'AUTOEXEC.BAT').write_bytes(('\r\n'.join(lines)+'\r\n').encode());put(root/'AUTOEXEC.BAT','AUTOEXEC.BAT')
   proc=subprocess.Popen(['/opt/homebrew/bin/qemu-system-i386','-machine','pc','-m','32','-display','none','-serial','none','-monitor',f'unix:{root}/monitor,server=on,wait=off','-debugcon',f'file:{root}/debug{phase}.txt','-no-reboot','-device','isa-debug-exit,iobase=0xf4,iosize=0x04','-drive',f'file={boot},format=raw,index=0','-drive',f'file={usb},format=raw,index=1'],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
   try: stdout,stderr=proc.communicate(timeout=45)
   except subprocess.TimeoutExpired:
    with socket.socket(socket.AF_UNIX) as sock:
     sock.connect(str(root/'monitor'));sock.recv(4096);sock.sendall(b'pmemsave 0xb8000 4000 /tmp/usb-write-vga.bin\n');time.sleep(0.2)
    proc.kill();proc.communicate()
    v=pathlib.Path('/tmp/usb-write-vga.bin').read_bytes();print('\n'.join(v[i:i+160:2].decode('cp437') for i in range(0,4000,160)),flush=True)
    raise
   r=proc
   out=subprocess.check_output(['/opt/homebrew/bin/mtype','-i',img,'::RESULT.TXT']).decode('cp437')
   print(kind,phase,out,flush=True);assert r.returncode==33,(r.returncode,stderr)
   if a.counter_tool:assert 'CRC errors: 0000' in out and 'First failure valid: 0000' in out,out
   if phase==1:assert 'PASS: USBWTEST.BIN' in out and 'Not created: file already exists' in out,out
   returned=subprocess.check_output(['/opt/homebrew/bin/mtype','-i',img,'::'+('BACK.BIN' if phase==1 else 'SECOND.BIN')])
   assert returned==payload,'DOS readback differs'
  assert subprocess.check_output(['/opt/homebrew/bin/mtype','-i',uimg,'::KEEP.BIN'])==payload
  assert subprocess.check_output(['/opt/homebrew/bin/mtype','-i',uimg,'::USBWTEST.BIN'])==payload
  assert subprocess.check_output(['/opt/homebrew/bin/mtype','-i',uimg,'::HELLO.BIN'])==disk.payload
  names=subprocess.check_output(['/opt/homebrew/bin/mdir','-b','-i',uimg,'::']).decode()
  assert 'ROUND' not in names and 'WRTEST' not in names,names
  after=usb.read_bytes();end=(disk.start+(100000 if fs32 else 12000))*512
  assert before[:disk.start*512]==after[:disk.start*512] and before[end:]==after[end:],'outside partition modified'
  f1=(disk.start+reserved)*512;f2=f1+fatsz*512
  assert after[f1:f2]==after[f2:f2+fatsz*512],'FAT mirrors differ'
  if fs32:
   clusters=100000-reserved-2*fatsz
   free=sum(struct.unpack_from('<I',after,f1+cluster*4)[0]&0x0fffffff==0 for cluster in range(2,clusters+2))
   hint=struct.unpack_from('<I',after,(disk.start+1)*512+488)[0]
   assert hint==free,('stale FSInfo free count',hint,free)
   next_free=struct.unpack_from('<I',after,(disk.start+1)*512+492)[0]
   assert next_free==0xffffffff or 2<=next_free<clusters+2,('FSInfo allocation hint out of range',next_free)
   print('PASS FAT32 FSInfo free count agrees with independent FAT scan:',free,flush=True)
  print('PASS',kind,'real DOS 70,013-byte copy, rename, delete, fresh mount, independent readback, matching FATs and partition guards',hashlib.sha256(payload).hexdigest(),flush=True)
