"""Run FBENCH's DOS file calls, checksums and failures; timing is synthetic.
Optional third argument writes the reproducible UTEST.BIN for board testing.
"""
from pathlib import Path
import random,re,struct,sys
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INTR
from unicorn.x86_const import *
data=random.Random(186).randbytes(131072)
assert (sum(struct.unpack('<65536H',data))*8)&65535==28048
if len(sys.argv)>2:Path(sys.argv[2]).write_bytes(data)
code=Path(sys.argv[1]).read_bytes()
for fault in (None,'missing','short','extra','corrupt','read_error','close_error'):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,2*1024*1024);u.mem_write(0x10100,code);u.mem_write(0x10080,b'\x02 d')
 for reg,val in ((UC_X86_REG_CS,0x1000),(UC_X86_REG_DS,0x1000),(UC_X86_REG_ES,0x1000),(UC_X86_REG_SS,0x1000),(UC_X86_REG_SP,0xfffe)):u.reg_write(reg,val)
 u.reg_write(UC_X86_REG_EFLAGS,0x202)
 state={'pos':0,'exit':None,'output':'','opens':0,'closes':0,'reads':[],'ticks':0}
 payload=data[:-1] if fault=='short' else data+b'X' if fault=='extra' else bytes([data[0]^1])+data[1:] if fault=='corrupt' else data
 def intr(m,num,_):
  assert num==0x21
  ax=m.reg_read(UC_X86_REG_AX);ah=ax>>8;ptr=m.reg_read(UC_X86_REG_DS)*16+m.reg_read(UC_X86_REG_DX);cf=0
  if ah==9:
   while (b:=m.mem_read(ptr,1)[0])!=36:state['output']+=chr(b);ptr+=1
  elif ah==2:state['output']+=chr(m.reg_read(UC_X86_REG_DX)&255)
  elif ah==0x3d:
   assert bytes(m.mem_read(ptr,13))==b'D:\\UTEST.BIN\0'
   state['pos']=0;state['opens']+=1;cf=fault=='missing';m.reg_write(UC_X86_REG_AX,2 if cf else 6)
  elif ah==0x3f:
   assert m.reg_read(UC_X86_REG_BX)==6
   count=m.reg_read(UC_X86_REG_CX);state['reads'].append(count);n=min(count,len(payload)-state['pos'])
   if n:m.mem_write(ptr,payload[state['pos']:state['pos']+n])
   state['pos']+=n;state['ticks']+=1;m.mem_write(0x46c,struct.pack('<I',state['ticks']));cf=fault=='read_error';m.reg_write(UC_X86_REG_AX,5 if cf else n)
  elif ah==0x3e:state['closes']+=1;cf=fault=='close_error'
  elif ah==0x4c:state['exit']=ax&255;m.emu_stop()
  else:raise AssertionError(hex(ax))
  m.reg_write(UC_X86_REG_EFLAGS,(m.reg_read(UC_X86_REG_EFLAGS)&~1)|int(cf))
 u.hook_add(UC_HOOK_INTR,intr);u.emu_start(0x10100,0x20000,count=20000000)
 assert state['exit']==(1 if fault else 0),(fault,state['output'])
 if fault:assert 'FAIL:' in state['output']
 else:
  assert state['opens']==state['closes']==24
  assert re.findall(r'checksum=(\d+)',state['output'])==['28048']*3
  assert state['reads']==sum(([size]*(131072//size)+[1] for size in (512,4096,16384) for _ in range(8)),[])
 print('PASS FBENCH',fault or 'three sizes / 1MiB each / known checksum / read-only')
