"""DOS ABI model for counter output and timed-copy tools, with failure cases."""
import struct,sys
from pathlib import Path
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INTR
from unicorn.x86_const import *
def run(path,args,mode='ok',payload=bytes((i*17)&255 for i in range(70013)),timer=False):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x100000);u.mem_write(0x10100,Path(path).read_bytes());u.mem_write(0x10080,bytes([len(args)])+args.encode()+b'\r')
 for r in (UC_X86_REG_CS,UC_X86_REG_DS,UC_X86_REG_ES,UC_X86_REG_SS):u.reg_write(r,0x1000)
 u.reg_write(UC_X86_REG_SP,0xfffe)
 output=[];data=bytearray();pos=0;exitcode=None;times=0;names=[]
 def string(addr):
  b=bytearray()
  while (v:=bytes(u.mem_read(addr,1)))!=b'\0':b.extend(v);addr+=1
  return b.decode()
 def intr(m,n,user):
  nonlocal pos,exitcode,times
  ax=m.reg_read(UC_X86_REG_AX);ah=ax>>8;dx=m.reg_read(UC_X86_REG_DX);cx=m.reg_read(UC_X86_REG_CX);addr=m.reg_read(UC_X86_REG_DS)*16+dx
  m.reg_write(UC_X86_REG_EFLAGS,m.reg_read(UC_X86_REG_EFLAGS)&~1)
  def fail():m.reg_write(UC_X86_REG_AX,5);m.reg_write(UC_X86_REG_EFLAGS,m.reg_read(UC_X86_REG_EFLAGS)|1)
  if n==0x1a:
   ticks=(0x1800a0 if mode=='midnight' else 100) if times==0 else (20 if mode=='midnight' else 200);times+=1
   m.reg_write(UC_X86_REG_CX,ticks>>16);m.reg_write(UC_X86_REG_DX,ticks&65535);return
  assert n==0x21,(n,hex(ax))
  if ah==9:
   while (v:=bytes(m.mem_read(addr,1)))!=b'$':output.append(v.decode());addr+=1
  elif ah==2:output.append(chr(dx&255))
  elif ah==0x4c:exitcode=ax&255;m.emu_stop()
  elif ax==0x4404:
   assert cx==46 and m.reg_read(UC_X86_REG_BX)&255==4
   if mode=='fail':fail()
   else:
    b=b'URD1'+struct.pack('<HH',46,1)+struct.pack('<19H',*range(19));m.mem_write(addr,b);m.reg_write(UC_X86_REG_AX,len(b))
  elif ah in (0x3d,0x5b):
   name=string(addr);names.append(name)
   if mode=='exists' and ah==0x5b:fail()
   else:m.reg_write(UC_X86_REG_AX,5 if len(names)==1 else 6)
  elif ah==0x3f:
   if mode=='readfail':fail();return
   b=payload[pos:pos+min(cx,137 if mode=='shortreads' else cx)];pos+=len(b);m.mem_write(addr,b);m.reg_write(UC_X86_REG_AX,len(b))
  elif ah==0x40:
   size=cx-1 if mode=='shortwrite' else cx;data.extend(bytes(m.mem_read(addr,size)));m.reg_write(UC_X86_REG_AX,size)
  elif ah==0x3e:pass
  else:raise AssertionError(hex(ax))
 u.hook_add(UC_HOOK_INTR,intr);u.emu_start(0x10100,0xfffff,count=10000000)
 assert exitcode is not None
 return exitcode,''.join(output),bytes(data),names
stat,copy=sys.argv[1:]
s,o,_,_=run(stat,' D');assert s==0 and 'CRC errors: 0000' in o and 'Last port recovery result: 0012' in o and 'Reserved' not in o
assert run(stat,' D','fail')[0]==1
for mode in ('ok','midnight','shortreads'):
 for dest in ('NUL','C:\\NEW.BIN'):
  s,o,data,names=run(copy,' D:\\GAME\\FILE.DAT '+dest,mode)
  assert s==0 and len(data)==70013 and data==bytes((i*17)&255 for i in range(70013)),(s,o,len(data))
  assert ('00000024' if mode=='midnight' else '00000064') in o,o
for mode in ('exists','readfail','shortwrite'):assert run(copy,' D:\\FILE C:\\NEW',mode)[0]==1
assert run(copy,' C:\\FILE NUL')[0]==1
print('PASS 12 counter/timed-copy tool cases')
