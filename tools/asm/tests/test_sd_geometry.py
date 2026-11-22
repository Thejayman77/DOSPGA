"""Execute INT13/AH08; absent SD must return not-ready, never divide fault."""
from pathlib import Path
import struct,sys,re
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INTR
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
sig=b"\xc7\x06"+struct.pack("<H",0x13*4)
# Locate POST's installation, before later code temporarily replaces INT13.
assert image[:0x300].count(sig)==1
entry=struct.unpack_from("<H",image,image[:0x300].index(sig)+4)[0]
def run(size,drive=0x80):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(0xfc000,image)
 u.mem_write(0x494,struct.pack('<H',size));u.mem_write(0x7000,struct.pack('<HHH',0x6000,0,0x202))
 for r,v in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x1234),(UC_X86_REG_AX,0x0800),(UC_X86_REG_DX,drive),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
 traps=[]
 def trap(cpu,n,_):traps.append(n);cpu.emu_stop()
 u.hook_add(UC_HOOK_INTR,trap)
 u.emu_start(0xf0000+entry,0x6000,count=1000)
 return u,traps
if '--expect-divide' in sys.argv:
 u,t=run(0);assert t==[0],t
 print('REPRODUCED accepted BIOS: HDSize=0 causes divide exception in INT13/AH08')
else:
 for size in (0,1,15,16,64,512,8192,16384,32768,65535):
  u,t=run(size);assert not t,(size,t)
  assert u.reg_read(UC_X86_REG_IP)==0x6000
  assert u.reg_read(UC_X86_REG_DS)==0x1234
  ah=u.reg_read(UC_X86_REG_AX)>>8;cf=u.reg_read(UC_X86_REG_EFLAGS)&1
  assert (ah,cf)==((0xaa,1) if size==0 else (0,0)),(size,ah,cf)
  if size:
   cyl=min((((size*1024-30)//(63*255))-1)&0xffff,0x3fe)
   cx=((cyl&255)<<8)|((cyl>>2)&0xc0)|63
   assert u.reg_read(UC_X86_REG_CX)==cx
   assert u.reg_read(UC_X86_REG_DX)==0xfe01
 u,t=run(512,0x82);assert not t and u.reg_read(UC_X86_REG_EFLAGS)&1
 print('PASS SD geometry: zero size returns AH=AA/CF=1; valid geometry preserved; invalid drive rejected')
