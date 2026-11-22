"""Replay real 8042/PIC port-read traces through LSL1's handler and our BIOS.
Usage: python test_agi_keyboard.py BIOS.com LSL1_folder trace [expected_arrow_count]
Uses the supplied game's own loader to decode AGI; no game bytes are bundled.
This audit targets the provided interpreter layout, checked by opcode signatures.
"""
from pathlib import Path
from collections import deque
import struct, sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR, UC_HOOK_INSN
from unicorn.x86_const import *
bios=Path(sys.argv[1]).read_bytes();game=Path(sys.argv[2]);trace=Path(sys.argv[3]).read_text().splitlines()
expected=int(sys.argv[4]) if len(sys.argv)>4 else 1
loader=(game/'SIERRA.COM').read_bytes();raw=(game/'AGI').read_bytes()
assert loader[0x775:0x779]==bytes.fromhex('8b1e7503'),'unsupported loader'
d=Uc(UC_ARCH_X86,UC_MODE_16);d.mem_map(0,0x100000)
d.mem_write(0x10100,loader);d.mem_write(0x20000,raw)
d.mem_write(0x10373,struct.pack('<HH',0x2000,(len(raw)+15)//16))
for reg,val in [(UC_X86_REG_CS,0x1000),(UC_X86_REG_DS,0x1000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x8000)]:d.reg_write(reg,val)
d.mem_write(0x8000,struct.pack('<H',0x7000));d.emu_start(0x10875,0x17000,count=1000000)
assert d.reg_read(UC_X86_REG_IP)==0x7000
exe=bytes(d.mem_read(0x20000,len(raw)));assert exe[:2]==b'MZ'
h=struct.unpack_from('<14H',exe);code=bytearray(exe[h[4]*16:]);base=0x2000
assert code[0x5e48:0x5e58]==bytes.fromhex('fb1e50b8b6098ed8b402cd168ae0e460'),'unsupported AGI handler'
assert code[0x5ec9:0x5ed1]==bytes.fromhex('589cff1e61171fcf')
for i in range(h[3]):
 off,seg=struct.unpack_from('<HH',exe,h[12]+4*i);p=seg*16+off
 struct.pack_into('<H',code,p,(struct.unpack_from('<H',code,p)[0]+base)&65535)
entries={}
for n in (9,0x16):
 sig=b'\xc7\x06'+struct.pack('<H',n*4);assert bios.count(sig)==1
 entries[n]=struct.unpack_from('<H',bios,bios.index(sig)+4)[0]
reads=deque()
def setup():
 global u
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(base*16,bytes(code));u.mem_write(0xfc000,bios)
 u.mem_write(0x41a,struct.pack('<HH',0x1e,0x1e));u.mem_write(0x480,struct.pack('<HH',0x1e,0x3e));u.mem_write(0x496,b'\x10\x00')
 u.mem_write((base+0x9b6)*16+0x1761,struct.pack('<HH',entries[9],0xf000))
 u.hook_add(UC_HOOK_INTR,intr);u.hook_add(UC_HOOK_INSN,inp,None,1,0,UC_X86_INS_IN)
 u.hook_add(UC_HOOK_INSN,lambda *a:None,None,1,0,UC_X86_INS_OUT)
def inp(cpu,port,size,data):
 assert port==0x60,(port,size)
 return reads.popleft()
def intr(cpu,n,data):
 if n==0x15:return
 assert n==0x16,n
 sp=cpu.reg_read(UC_X86_REG_SP)
 for val in (cpu.reg_read(UC_X86_REG_EFLAGS)&65535,cpu.reg_read(UC_X86_REG_CS),cpu.reg_read(UC_X86_REG_IP)):
  sp=(sp-2)&65535;cpu.mem_write(sp,struct.pack('<H',val))
 cpu.reg_write(UC_X86_REG_SP,sp);cpu.reg_write(UC_X86_REG_CS,0xf000);cpu.reg_write(UC_X86_REG_IP,entries[n])
def irq(a,b):
 reads.extend((a,b))
 for reg,val in [(UC_X86_REG_CS,base),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x8000),(UC_X86_REG_EFLAGS,2)]:u.reg_write(reg,val)
 u.mem_write(0x8000,struct.pack('<HHH',0x7000,0,0x202))
 u.emu_start(base*16+0x5e48,0x7000,count=10000)
 assert u.reg_read(UC_X86_REG_IP)==0x7000 and not reads
count=0
for line in trace:
 fields=line.split()
 if line.startswith('KEY '):
  usage=int(fields[1],16);setup()
 elif line.startswith('IRQ60 '):irq(int(fields[1],16),int(fields[2],16))
 elif line=='ENDKEY':
  head,tail=struct.unpack('<HH',u.mem_read(0x41a,4));keys=struct.unpack('<'+'H'*((tail-head)//2),u.mem_read(0x400+head,tail-head))
  key={0x4f:0x4d00,0x50:0x4b00,0x51:0x5000,0x52:0x4800,4:0x1e61}[usage]
  assert keys==(key,)*(1 if usage==4 else expected),(usage,keys)
  print(f'PASS actual AGI + BIOS: usage {usage:02X}, {len(keys)} event(s) per press/release')
  count+=1
assert count==5 and 'DONE' in trace
