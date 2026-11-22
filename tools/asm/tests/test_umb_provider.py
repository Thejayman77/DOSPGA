"""Exercise an external USE!UMBS v2.5 binary with DOS services modeled.
Checks the board-specific C000-F000 range; this is not a full DOS boot test.
"""
from pathlib import Path
import sys
import struct
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INTR
from unicorn.x86_const import *
b=Path(sys.argv[1]).read_bytes()
def run(arg):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x110000);u.mem_write(0x20000,b)
 u.mem_write(0xb0000,b'\xa5'*0x10000);u.mem_write(0xc0000,b'\x99'*0x30000);u.mem_write(0xf0000,b'\x5a'*0x10000)
 u.mem_write(0x8000,b'USEUMB.SYS '+arg+b'\r\n')
 req=bytearray(32);req[0]=32;req[18:22]=struct.pack('<HH',0x8000,0);u.mem_write(0x7000,bytes(req))
 msgs=[];hooked=False
 def intr(m,n,_):
  nonlocal hooked
  ax=m.reg_read(UC_X86_REG_AX)
  if n==0x21:
   if ax>>8==9:
    p=m.reg_read(UC_X86_REG_DS)*16+m.reg_read(UC_X86_REG_DX)
    msgs.append(bytes(m.mem_read(p,200)).split(b'$')[0]);return
   if ax==0x352f:
    off,seg=struct.unpack('<HH',m.mem_read(0xbc,4));m.reg_write(UC_X86_REG_BX,off);m.reg_write(UC_X86_REG_ES,seg);return
   if ax==0x252f:
    m.mem_write(0xbc,struct.pack('<HH',m.reg_read(UC_X86_REG_DX),m.reg_read(UC_X86_REG_DS)));hooked=True;return
  if n==0x2f and not hooked:return
  raise AssertionError((n,hex(ax)))
 u.hook_add(UC_HOOK_INTR,intr)
 def call(off,seg=0x2000,iret=False,**regs):
  vals={UC_X86_REG_CS:seg,UC_X86_REG_IP:off,UC_X86_REG_SS:0,UC_X86_REG_SP:0x6000,UC_X86_REG_DS:0,UC_X86_REG_ES:0,UC_X86_REG_BX:0x7000,UC_X86_REG_EFLAGS:0x202}
  for name,val in regs.items():vals[globals()['UC_X86_REG_'+name]]=val
  for reg,val in vals.items():u.reg_write(reg,val)
  u.mem_write(0x6000,struct.pack('<HHH',0x5000,0,0x202))
  u.emu_start(seg*16+off,0x5000,count=3000000)
  assert u.reg_read(UC_X86_REG_IP)==0x5000
  return {name:u.reg_read(globals()['UC_X86_REG_'+name]) for name in ['AX','BX','DX','ES']}
 call(struct.unpack_from('<H',b,6)[0]);call(struct.unpack_from('<H',b,8)[0])
 assert bytes(u.mem_read(0xb0000,65536))==b'\xa5'*65536
 assert bytes(u.mem_read(0xf0000,65536))==b'\x5a'*65536
 if arg==b'C000-F000':
  assert hooked and b'Installed!' in b''.join(msgs)
  assert bytes(u.mem_read(0xc0000,0x30000))==bytes(0x30000)
  off,seg=struct.unpack('<HH',u.mem_read(0xbc,4))
  state=call(off,seg,iret=True,AX=0x4310);entry=state['BX'];entryseg=state['ES']
  s=call(entry,entryseg,AX=0x1000,DX=0xffff)
  assert s['AX']==0 and s['BX']&255==0xb0 and s['DX']==0x3000,s
  s=call(entry,entryseg,AX=0x1000,DX=0x3000)
  assert s['AX']==1 and s['BX']==0xc000 and s['DX']==0x3000,s
  s=call(entry,entryseg,AX=0x1000,DX=1)
  assert s['AX']==0 and s['BX']&255==0xb1,s
  end,seg=struct.unpack('<HH',u.mem_read(0x700e,4));print('PASS USEUMB: 192KiB C000-EFFF, BIOS/VGA guards, oversized/exact/exhausted allocations; resident',end,'bytes')
 else:
  assert not hooked and b'Invalid Command Line' in b''.join(msgs)
  print('PASS USEUMB rejects',arg.decode())
run(b'C000-F000');run(b'9000-A000');run(b'F000-C000');run(b'')
