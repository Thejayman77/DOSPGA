#!/usr/bin/env python3
"""Real FreeDOS media-change/cache/BPB recovery on disposable cloned media.
BIOS-only backend plus emulator-only 0040:F0 generation; never deploy this SYS.
"""
import argparse, hashlib, pathlib, struct, subprocess, sys, tempfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from test_usbfiles import Disk, w, d

p=argparse.ArgumentParser()
p.add_argument('--boot', required=True)
p.add_argument('--devload', required=True)
p.add_argument('--jwasm', required=True)
a=p.parse_args()
project=pathlib.Path(__file__).resolve().parents[4]
block=project/'gowin/usb/dos/block'
def run(*args, **kw):
    return subprocess.run(list(map(str,args)),check=True,**kw)
with tempfile.TemporaryDirectory(prefix='dospga-recovery-') as td:
    root=pathlib.Path(td); boot=root/'boot.img'
    run('cp','-c',a.boot,boot)
    images=[]; hashes=[]
    for kind in ('gpt32','gpt16'):
        disk=Disk(kind); b=disk.sectors[disk.start]
        b[21]=0xf8;w(b,24,63);w(b,26,16);d(b,28,disk.start)
        if kind=='gpt32':
            w(b,48,1);w(b,50,6);b[64]=0x80;b[66]=0x29;d(b,67,0x12345678)
            b[71:82]=b'FIRST      ';b[82:90]=b'FAT32   '
            fs=bytearray(512);d(fs,0,0x41615252);d(fs,484,0x61417272)
            d(fs,488,0xffffffff);d(fs,492,0xffffffff);d(fs,508,0xaa550000)
            disk.sectors[disk.start+1]=fs;disk.sectors[disk.start+6]=b
            disk.sectors[disk.start+832]=disk.sectors[disk.start+32]
        else:
            b[36]=0x80;b[38]=0x29;d(b,39,0x87654321)
            b[43:54]=b'SECOND     ';b[54:62]=b'FAT16   '
            directory=disk.sectors[disk.start+97]
            directory[:11]=b'SECOND  BIN'
            payload=bytes((i*17+99)&255 for i in range(1300))
            for i,c in enumerate((3,7,4)):
                disk.sectors[disk.data+c-2]=payload[i*512:(i+1)*512].ljust(512,b'\0')
            disk.sectors[disk.start+49]=disk.sectors[disk.start+1]
        img=root/(kind+'.img')
        with img.open('wb') as f:
            f.truncate(200000*512)
            for lba,data in disk.sectors.items():f.seek(lba*512);f.write(data)
        images.append(img);hashes.append(hashlib.sha256(img.read_bytes()).digest())
    backend=(block/'bios_test_backend.inc').read_text()
    backend=backend.replace(' mov ax,1\n clc\n ret',
        ' push es\n mov ax,40h\n mov es,ax\n mov ax,es:[0f0h]\n pop es\n test ax,ax\n jz media_bad\n clc\n ret',1)
    backend=backend.replace(' mov dl,81h', ''' push es
 mov ax,40h
 mov es,ax
 mov ax,es:[0f0h]
 pop es
 mov dl,81h
 cmp ax,3
 jne recovery_disk_selected
 inc dl
recovery_disk_selected:
 mov ah,42h''')
    (root/'backend.inc').write_text(backend)
    source=(block/'USBMSC.asm').read_text().replace('include bios_test_backend.inc','include '+str(root/'backend.inc'))
    (root/'driver.asm').write_text(source)
    def assemble(source, output, *flags):
        run(a.jwasm,'-q','-bin',*flags,'-I',project/'gowin/usb/dos','-I',block,'-Fo'+str(output),source)
    assemble(root/'driver.asm',root/'USBTEST.SYS','-DDRIVER_BIOS_TEST')
    test=(block/'test_dos.asm').read_text()
    assemble(block/'test_dos.asm',root/'FIRST.COM')
    (root/'second.asm').write_text(test.replace('HELLO.BIN','SECOND.BIN').replace('mov al,11','mov al,99').replace('add al,37','add al,17'))
    assemble(root/'second.asm',root/'SECOND.COM')
    absent='''.186
.model tiny
.code
org 100h
start:
 mov ax,2524h
 mov dx,offset critical
 int 21h
 mov ax,3d00h
 mov dx,offset filename
 int 21h
 jnc bad
 mov dx,offset good
 jmp done
bad:
 mov dx,offset failure
done:
 mov ah,9
 int 21h
 mov ax,4c00h
 int 21h
critical:
 mov al,3
 iret
filename db 'D:\\HELLO.BIN',0
good db 'ABSENT PASS',13,10,'$'
failure db 'ABSENT FAIL',13,10,'$'
end start
'''
    (root/'absent.asm').write_text(absent);assemble(root/'absent.asm',root/'ABSENT.COM')
    for gen in range(5):
        (root/f'MEDIA{gen}.COM').write_bytes(bytes.fromhex('b840008ec026c706f000')+struct.pack('<H',gen)+bytes.fromhex('b8004ccd21'))
    (root/'DEVLD86.COM').write_bytes(pathlib.Path(a.devload).read_bytes())
    (root/'QEXIT.COM').write_bytes(bytes.fromhex('b010e6f4f4ebfd'))
    (root/'CONFIG.SYS').write_bytes(b'FILES=30\r\nBUFFERS=20\r\nLASTDRIVE=Z\r\nSHELL=C:\\COMMAND.COM C:\\ /E:1024 /P\r\n')
    commands=['@echo off','MEDIA1','DEVLD86 /A /V /DD USBTEST.SYS > RESULT.TXT',
      'DIR /B D:\\ > BEFORE.TXT','FIRST >> RESULT.TXT',
      'MEDIA0','ABSENT >> RESULT.TXT','MEDIA2','FIRST >> RESULT.TXT',
      'MEDIA3','DIR /B D:\\ > CHANGED.TXT','SECOND >> RESULT.TXT',
      'MEDIA4','DIR /B D:\\ > BACK.TXT','FIRST >> RESULT.TXT','QEXIT.COM']
    (root/'AUTOEXEC.BAT').write_bytes(('\r\n'.join(commands)+'\r\n').encode())
    image=str(boot)+'@@32256'
    for f in root.iterdir():
        if f.suffix.upper() in ('.COM','.SYS','.BAT'):run('/opt/homebrew/bin/mcopy','-o','-i',image,f,'::'+f.name)
    cmd=['/opt/homebrew/bin/qemu-system-i386','-machine','pc','-m','32','-display','none','-serial','none','-monitor','none',
      '-debugcon',f'file:{root}/debug.txt','-no-reboot','-device','isa-debug-exit,iobase=0xf4,iosize=0x04']
    for i,img in enumerate([boot]+images):cmd+=['-drive',f'file={img},format=raw,index={i}']
    q=subprocess.run(cmd,timeout=60,capture_output=True)
    def read(name):return subprocess.check_output(['/opt/homebrew/bin/mtype','-i',image,'::'+name]).decode('cp437')
    result=read('RESULT.TXT');print(result)
    assert q.returncode==33,(q.returncode,q.stderr)
    assert result.count('DOS BLOCK PASS')==4 and 'FAIL' not in result,result
    assert 'ABSENT PASS' in result
    before,changed,back=[read(name).upper() for name in ('BEFORE.TXT','CHANGED.TXT','BACK.TXT')]
    assert 'HELLO.BIN' in before and 'SECOND.BIN' not in before,before
    assert 'SECOND.BIN' in changed and 'HELLO.BIN' not in changed,changed
    assert 'HELLO.BIN' in back and 'SECOND.BIN' not in back,back
    assert 'I' in (root/'debug.txt').read_text(),'write request did not reach driver'
    for img,sha in zip(images,hashes):assert hashlib.sha256(img.read_bytes()).digest()==sha
    print('PASS real FreeDOS removal, same-media return, FAT32/FAT16 replacement, cache invalidation, fresh file checksums, write protection; both disks unchanged')
