"""Actual BIOS USB boot + INT13 against the independent packet/mailbox model.
Usage: python test_usb_boot.py BIOS.com BIOS.lst [disk.img kernel.sys [--logical-boot-unit]]
"""
from pathlib import Path
import sys,struct,re
from unicorn import UC_HOOK_CODE
from unicorn.x86_const import *
root=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(root/'gowin/usb/dos'))
from usbfiles_model import run
from test_usbfiles import Disk
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace')
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 m=re.search(r'\b([0-9A-F]+)h?\s+(?:_TEXT|USB_RAM)\b',line)
 assert m,line
 return int(m[1],16)
N=0
for mps in (8,16,32,64):
 disk=Disk('super16');media={}
 def execute(u):
  global N
  u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',512));u.mem_write(0x475,b'\x01')
  def halt(cpu,addr,size,data):
   if bytes(cpu.mem_read(addr,1))==b'\xf4':cpu.reg_write(UC_X86_REG_IP,cpu.reg_read(UC_X86_REG_IP)+1)
  u.hook_add(UC_HOOK_CODE,halt)
  def call(name,ax=0,bx=0,cx=0,dx=0x81,ds=0x2000,es=0x3000,si=0x100,interrupt=True):
   vals={UC_X86_REG_AX:ax,UC_X86_REG_BX:bx,UC_X86_REG_CX:cx,UC_X86_REG_DX:dx,UC_X86_REG_DS:ds,UC_X86_REG_ES:es,UC_X86_REG_SI:si,UC_X86_REG_DI:0x5555,UC_X86_REG_BP:0x6666,UC_X86_REG_SS:0,UC_X86_REG_SP:0x7000,UC_X86_REG_CS:0xf000,UC_X86_REG_EFLAGS:0x202}
   for r,v in vals.items():u.reg_write(r,v)
   u.mem_write(0x7000,struct.pack('<HHH',0x6000,0 if interrupt else 0x202,0x202))
   end=0x6000 if interrupt else 0xf6000
   u.emu_start(0xf0000+sym(name),end,count=3000000)
   assert u.reg_read(UC_X86_REG_IP)==0x6000,('return',name,hex(u.reg_read(UC_X86_REG_IP)))
   if name=='int13':
    for r in (UC_X86_REG_DS,UC_X86_REG_ES,UC_X86_REG_SI,UC_X86_REG_DI,UC_X86_REG_BP):assert u.reg_read(r)==vals[r],('preserve',r)
   return u.reg_read(UC_X86_REG_AX),bool(u.reg_read(UC_X86_REG_EFLAGS)&1)
  def bios(ax,**kw):return call('int13',ax,**kw)
  call('usb_boot_init',interrupt=False)
  assert call('usb_boot',interrupt=False)[1]==False
  assert bytes(u.mem_read(0x7c00,512))==disk.read(0)
  assert u.mem_read(0x475,1)==b'\x02'
  assert u.mem_read(0xf0000+sym('ub_usb_drive'),1)==b'\x81';N+=1
  assert bios(0x4100,bx=0x55aa)==(0x3000,False)
  assert u.reg_read(UC_X86_REG_BX)==0xaa55 and u.reg_read(UC_X86_REG_CX)==1;N+=1
  assert bios(0x4100,bx=0)==(0x100,True);N+=1
  assert bios(0x0800)[1]==False and u.reg_read(UC_X86_REG_DX)==0xfe02;N+=1
  assert bios(0x1500)==(0x300,False)
  assert (u.reg_read(UC_X86_REG_CX)<<16|u.reg_read(UC_X86_REG_DX))==disk.last+1;N+=1
  u.mem_write(0x20100,struct.pack('<H',26)+b'\xcc'*30)
  assert bios(0x4800)==(0,False)
  assert struct.unpack('<Q',u.mem_read(0x20110,8))[0]==disk.last+1
  assert u.mem_read(0x2011a,6)==b'\xcc'*6;N+=1
  assert bios(0x0202,cx=1)==(2,False)
  assert bytes(u.mem_read(0x30000,1024))==disk.read(0)+disk.read(1);N+=1
  def edd(lba,count=1,off=0,seg=0x3000,size=16):
   u.mem_write(0x20100,struct.pack('<BBHHHQ',size,0,count,off,seg,lba))
   return bios(0x4200)
  assert edd(1,2)==(0,False)
  assert u.mem_read(0x20102,2)==b'\x02\x00'
  assert bytes(u.mem_read(0x30000,1024))==disk.read(1)+disk.read(2);N+=1
  # Batch boundaries, nonmultiples, maximum legal size and caller-buffer guard.
  for blocks in (7,8,9,16,32,127):
   u.mem_write(0x30000,b'\xcc'*(blocks*512+16))
   assert edd(1,blocks)==(0,False)
   assert bytes(u.mem_read(0x30000,blocks*512))==b''.join(disk.read(i) for i in range(1,blocks+1))
   assert bytes(u.mem_read(0x30000+blocks*512,16))==b'\xcc'*16
   assert struct.unpack('<H',u.mem_read(0x20102,2))[0]==blocks;N+=1
  for lba,count,off,seg,size in [(disk.last+1,1,0,0x3000,16),(disk.last,2,0,0x3000,16),(0,0,0,0x3000,16),(0,128,0,0x3000,16),(0,1,0xff00,0x3000,16),(0,1,0,0xfff0,16),(1<<32,1,0,0x3000,16),(0,1,0,0x3000,15)]:
   assert edd(lba,count,off,seg,size)[1],(lba,count,off,seg,size);N+=1
  assert bios(0x0201,cx=0)[1];N+=1
  assert bios(0x0201,cx=1,dx=0xff81)[1];N+=1
  for ax in (0x0301,0x4300):assert bios(ax)[0]>>8==3;N+=1
  assert bios(0)[1]==False;N+=1
  # SD remains drive80 even when USB boots as drive81.
  assert bios(0x1500,dx=0x80)[0]>>8==3;N+=1
  # Changed device cannot be adopted by reset or reads.
  media['generation']=2
  for ax in (0,0x0201):assert bios(ax,cx=1)[1];N+=1
  call('usb_boot_init',interrupt=False)
  assert call('usb_boot',interrupt=False)[1]==False;N+=1
  # Reject removal racing the completed sector before copying any data.
  u.mem_write(0x30000,b'\xcc'*512)
  media['on_read']=lambda lba,n:media.update(generation=3)
  assert edd(0)[1]
  assert u.mem_read(0x30000,512)==b'\xcc'*512
  assert u.mem_read(0x20102,2)==b'\0\0';N+=1
  # Replacement during batch two must keep only the first completed batch.
  media.pop('on_read');call('usb_boot_init',interrupt=False)
  assert not call('usb_boot',interrupt=False)[1]
  u.mem_write(0x30000,b'\xcc'*(17*512))
  media['on_read']=lambda lba,n:media.update(generation=4) if lba==10 else None
  assert edd(1,17)[1]
  assert u.mem_read(0x20102,2)==b'\x08\0'
  assert bytes(u.mem_read(0x30000,8*512))==b''.join(disk.read(i) for i in range(1,9))
  assert bytes(u.mem_read(0x31000,9*512))==b'\xcc'*(9*512);N+=1
 run(b'\xf4',mps=mps,disk=disk,executor=execute,media_state=media)
 print('PASS BIOS USB packet size',mps)
print('PASS',N,'USB boot/INT13 cases')

# Failed USB discovery/capacity/boot checks must retain the SD mapping.
for case in ('absent','no_host','no_signature','blank_mbr','gpt_stub','gpt_hybrid','non512','cap16','bad_tag','csw_fail','timeout'):
 disk=Disk('super16');media={}
 if case=='absent':media['ready']=False
 if case=='no_host':media['version']=0
 if case=='no_signature':disk.sectors[0][510:]=b'\0\0'
 if case=='blank_mbr':disk.sectors[0][:2]=b'\0\0'
 if case in ('gpt_stub','gpt_hybrid'):
  disk.sectors[0][:3]=b'\xfa\xeb\xfe' # nonbooting x86 stub with valid55AA
  slot=0 if case=='gpt_stub' else 3
  disk.sectors[0][446+16*slot+4]=0xee
  struct.pack_into('<II',disk.sectors[0],446+16*slot+8,1,0xffffffff)
  if case=='gpt_hybrid':disk.sectors[0][446]=0x80;disk.sectors[0][450]=0x0b
 def fallback(u):
  u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',512))
  def wake(cpu,addr,size,data):
   if bytes(cpu.mem_read(addr,1))==b'\xf4':cpu.reg_write(UC_X86_REG_IP,cpu.reg_read(UC_X86_REG_IP)+1)
  u.hook_add(UC_HOOK_CODE,wake)
  for name in ('usb_boot_init','usb_boot'):
   for reg,val in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x40),(UC_X86_REG_ES,0x40),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(reg,val)
   u.mem_write(0x7000,struct.pack('<H',0x6000))
   u.emu_start(0xf0000+sym(name),0xf6000,count=3000000)
   assert u.reg_read(UC_X86_REG_IP)==0x6000,(case,name)
  assert u.reg_read(UC_X86_REG_EFLAGS)&1,case
  assert u.mem_read(0xf0000+sym('ub_active'),1)==b'\0'
  assert u.mem_read(0xf0000+sym('ub_usb_drive'),1)==b'\x81'
  assert u.mem_read(0x475,1)==b'\x01'
 run(b'\xf4',disk=disk,executor=fallback,media_state=media,fault=case if case in ('non512','cap16','bad_tag','csw_fail','timeout') else None)
 print('PASS SD fallback',case)

# Optional real disk image: execute its MBR + 80186 FreeDOS FAT32 boot sector
# through this BIOS and the USB packet model, stopping at the kernel entry.
if len(sys.argv)>3:
 class ImageDisk:
  def __init__(self,path):
   self.f=open(path,'rb');self.last=Path(path).stat().st_size//512-1;self.reads=[]
  def read(self,lba):
   self.reads.append(lba);self.f.seek(lba*512);return self.f.read(512)
 disk=ImageDisk(sys.argv[3]);reached=False
 def interrupt(cpu,num):
  if num==0x10:
   assert cpu.reg_read(UC_X86_REG_AX)>>8==0x0e
   return
  assert num==0x13,('unexpected boot interrupt',num)
  sp=cpu.reg_read(UC_X86_REG_SP);ss=cpu.reg_read(UC_X86_REG_SS)
  for val in (cpu.reg_read(UC_X86_REG_EFLAGS)&65535,cpu.reg_read(UC_X86_REG_CS),cpu.reg_read(UC_X86_REG_IP)):
   sp=(sp-2)&65535;cpu.mem_write(ss*16+sp,struct.pack('<H',val))
  cpu.reg_write(UC_X86_REG_SP,sp);cpu.reg_write(UC_X86_REG_CS,0xf000);cpu.reg_write(UC_X86_REG_IP,sym('int13'))
 def execute_boot(u):
  global reached
  u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',sd_size))
  for r,v in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x40),(UC_X86_REG_ES,0x40),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
  u.mem_write(0x7000,struct.pack('<H',0x6000))
  u.emu_start(0xf0000+sym('usb_boot_init'),0xf6000,count=10000)
  def stop_kernel(cpu,addr,size,data):
   global reached
   if cpu.reg_read(UC_X86_REG_CS)==0x60 and cpu.reg_read(UC_X86_REG_IP)==0:
    reached=True;cpu.emu_stop()
  u.hook_add(UC_HOOK_CODE,stop_kernel)
  u.emu_start(0xf0000+sym('int19'),0x100000,count=20000000)
  assert reached,('kernel not reached',hex(u.reg_read(UC_X86_REG_CS)),hex(u.reg_read(UC_X86_REG_IP)))
  kernel=Path(sys.argv[4]).read_bytes()
  assert bytes(u.mem_read(0x600,len(kernel)))==kernel,'loaded kernel differs'
  assert u.reg_read(UC_X86_REG_DX)&255==(0x81 if sd_size else 0x80)
  if "--logical-boot-unit" in sys.argv:
   assert u.reg_read(UC_X86_REG_BX)&255==(3 if sd_size else 2),"FreeDOS startup would select the wrong drive"
 for sd_size in (16384,0):
  reached=False;disk.reads=[]
  run(b'\xf4',disk=disk,executor=execute_boot,bios_interrupt=interrupt)
  print('PASS real MBR + FreeDOS boot sector loaded exact kernel via USB INT13; SD size',sd_size,';',len(disk.reads),'sector reads')
