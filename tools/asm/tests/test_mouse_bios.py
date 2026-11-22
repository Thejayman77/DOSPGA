"""Run the assembled mouse ISR: candidate headers, all movement bytes, ownership.
Unicorn models byte input only; test_sierra_mouse.py covers real CPU/8042 commands.
"""
from pathlib import Path
import struct, sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
sig=b"\xc7\x06"+struct.pack("<H",0x74*4)
assert image.count(sig)==1
entry=struct.unpack_from("<H",image,image.index(sig)+4)[0]
u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(0xfc000,image)
# Callback emits a marker with the original BIOS argument stack intact.
u.mem_write(0x7100,bytes.fromhex("e6e2cb"))
u.mem_write(0xfffe0,struct.pack("<HH",0x7100,0))
u.mem_write(0x467,b"\xff"*4)
u.mem_write(0x4a1,b"\xff"*7)
status=0x21;value=0;reads=0;packets=[];eois=[]
def inp(cpu,port,size,_):
 global reads
 if port==0x64:return status
 assert port==0x60,port
 reads+=1;return value
def out(cpu,port,size,val,_):
 if port==0xe2:
  sp=cpu.reg_read(UC_X86_REG_SP)
  fourth,y,x,header=struct.unpack("<HHHH",cpu.mem_read(sp+4,8))
  packets.append((header,x,y,fourth))
 else:
  assert port in (0x20,0xa0) and val==0x20,(port,val)
  eois.append(port)
u.hook_add(UC_HOOK_INSN,inp,None,1,0,UC_X86_INS_IN)
u.hook_add(UC_HOOK_INSN,out,None,1,0,UC_X86_INS_OUT)
def feed(byte,st=0x21):
 global value,status
 value=byte;status=st
 u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_IP,entry)
 u.reg_write(UC_X86_REG_SS,0);u.reg_write(UC_X86_REG_SP,0x6ff0)
 u.reg_write(UC_X86_REG_DS,0x1234);u.reg_write(UC_X86_REG_EFLAGS,2)
 u.mem_write(0x6ff0,struct.pack("<HHH",0x7000,0,2))
 before=len(eois)
 u.emu_start(0xf0000+entry,0x7000,count=1000)
 assert u.reg_read(UC_X86_REG_CS)==0 and u.reg_read(UC_X86_REG_IP)==0x7000
 assert u.reg_read(UC_X86_REG_DS)==0x1234
 assert eois[before:]==[0xa0,0x20]
# Stale IRQs and keyboard/controller output must not consume a byte.
for st in (0,1,0x20):feed(8,st)
assert reads==0 and not packets
for byte in range(256):
 if not byte&8:
  feed(byte)
  assert u.mem_read(0xfffe7,1)==b"\0" and not packets
# Every header and movement byte value remains legal in its proper position.
for header in range(256):
 if header&8:
  for x in range(256):
   y=255-x;feed(header);feed(x);feed(y)
   assert packets[-1]==(header,x,y,0),packets[-1]
assert len(packets)==32768
# Four-byte framing uses the same buffer and preserves arbitrary fourth data.
u.mem_write(0xfffe8,b"\1")
for fourth in range(256):
 feed(8);feed(0xfa);feed(0);feed(fourth)
 assert packets[-1]==(8,0xfa,0,fourth)
assert u.mem_read(0x467,4)==b"\xff"*4
assert u.mem_read(0x4a1,7)==b"\xff"*7
print("PASS assembled mouse ISR: stale IRQ ownership, 128 rejected headers, 32768 legal packets, 256 four-byte packets, BDA isolation")

# Execute the warm-boot initialization routine on dirty private RAM.
post=bytes.fromhex("2ec706d2ff0000")
assert image.count(post)==1
u.mem_write(0xfffe0,b"\xff"*9)
u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_SS,0)
u.reg_write(UC_X86_REG_SP,0x6ff0);u.mem_write(0x6ff0,struct.pack("<H",0x7000))
u.emu_start(0xfc000+image.index(post),0xf7000,count=1000)
assert u.reg_read(UC_X86_REG_IP)==0x7000
assert u.mem_read(0xfffe0,4)==b"\0"*4
assert u.mem_read(0xfffe7,2)==b"\0"*2
print("PASS warm-boot mouse callback, counter and size cleared")
