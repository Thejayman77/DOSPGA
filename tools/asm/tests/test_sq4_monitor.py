"""Check SQ4 monitor hook recognition, chaining, state capture and preservation.
Requires NASM and Unicorn; no game files needed."""
from pathlib import Path
import subprocess,tempfile,struct
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INSN
from unicorn.x86_const import *
root=Path(__file__).resolve().parents[3]
names='timer irq_hook mux records state driver old1c old2f oldirq first_irq last_irq'.split()
with tempfile.TemporaryDirectory() as t:
 p=Path(t);src=(root/'gowin/audio/dos/sq4mon.asm').read_text()
 (p/'test.asm').write_text(src+'\ndw '+','.join(names)+'\n')
 subprocess.run(['/opt/homebrew/bin/nasm','-f','bin',str(p/'test.asm'),'-o',str(p/'test.com')],check=True)
 raw=(p/'test.com').read_bytes();sym=dict(zip(names,struct.unpack('<'+'H'*len(names),raw[-2*len(names):])))
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x100000);base=0xc1000;seg=base//16
 u.mem_write(base+0x100,raw)
 def word(addr,v):u.mem_write(addr,struct.pack('<H',v))
 def far(addr,off,segment):u.mem_write(addr,struct.pack('<HH',off,segment))
 far(base+sym['old1c'],0x7000,0);u.mem_write(0x7000,b'\xcf')
 far(base+sym['old2f'],0x7100,0);u.mem_write(0x7100,b'\xcf')
 # A recognized driver layout with a stub chained handler after recognition.
 u.mem_write(0x10000,b'\xe9\x27\x0c');u.mem_write(0x10f3a,b'\x1e\x52');far(0x3c,0xf3a,0x1000)
 for off,value in [(0x57,7),(0x67,0),(0x5d,1),(0x52,0x100),(0x5f,1),(0x77,0),(0x79,16384),(0x75,16384),(0xa3,7232)]:word(0x10000+off,value)
 writes=[];selector=[0xa]
 def out(uc,port,size,value,data):
  assert port==0x20 and value in (0xa,0xb),(port,value)
  selector[0]=value;writes.append((port,value))
 def inp(uc,port,size,data):
  assert port in (0x20,0x21)
  return 0x7c if port==0x21 else (0x80 if selector[0]==0xb else 0x01)
 u.hook_add(UC_HOOK_INSN,out,None,1,0,UC_X86_INS_OUT);u.hook_add(UC_HOOK_INSN,inp,None,1,0,UC_X86_INS_IN)
 regs=[UC_X86_REG_AX,UC_X86_REG_BX,UC_X86_REG_CX,UC_X86_REG_DX,UC_X86_REG_SI,UC_X86_REG_DI,UC_X86_REG_BP,UC_X86_REG_DS,UC_X86_REG_ES]
 def run(name):
  for i,r in enumerate(regs):u.reg_write(r,0x100+i*17)
  u.reg_write(UC_X86_REG_CS,seg);u.reg_write(UC_X86_REG_SS,0);u.reg_write(UC_X86_REG_SP,0x8000);u.reg_write(UC_X86_REG_EFLAGS,0x246)
  u.mem_write(0x8000,struct.pack('<HHH',0x7200,0,0x246))
  before=[u.reg_read(r) for r in regs]
  u.emu_start(base+sym[name],0x7200,count=10000)
  assert u.reg_read(UC_X86_REG_IP)==0x7200
  assert [u.reg_read(r) for r in regs]==before,name+' register corruption'
  assert u.reg_read(UC_X86_REG_EFLAGS)&0xffff==0x246
  assert u.reg_read(UC_X86_REG_SP)==0x8006
 run('timer')
 assert struct.unpack('<HH',u.mem_read(0x3c,4))==(sym['irq_hook'],seg)
 assert struct.unpack('<4H',u.mem_read(base+sym['records'],8))==(1,1,0,0x1000)
 assert struct.unpack('<12H',u.mem_read(base+sym['state'],24))==(0x7c,0x80,1,7,0,1,0x100,1,0,16384,16384,7232)
 assert writes==[(0x20,0xb),(0x20,0xa)]
 # Simulate real handler preserving CPU state and returning via IRET.
 u.mem_write(0x10f3a,bytes.fromhex('2eff060090cf'))
 run('irq_hook');run('irq_hook')
 assert struct.unpack('<H',u.mem_read(0x19000,2))[0]==2
 assert struct.unpack('<5H',u.mem_read(base+sym['first_irq'],10))==(1,0,16384,0x100,0x100)
 assert struct.unpack('<5H',u.mem_read(base+sym['last_irq'],10))==(2,0,16384,0x100,0x100)
 run('timer');assert struct.unpack('<H',u.mem_read(base+sym['records']+2,2))[0]==1
 # Driver removal must retain last snapshot and leave unrelated handler alone.
 far(0x3c,0x1234,0x2000);before=bytes(u.mem_read(base+sym['state'],24));run('timer')
 assert bytes(u.mem_read(base+sym['state'],24))==before
 assert struct.unpack('<HH',u.mem_read(0x3c,4))==(0x1234,0x2000)
 print('PASS UMB-resident monitor: recognized handler only, hook once, IRQ chaining, snapshots, registers/flags/stack preserved, removal retains evidence; no DMA/mask/EOI writes')
