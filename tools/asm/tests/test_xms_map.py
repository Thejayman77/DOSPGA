"""Execute INT15 AH88/AH87 against the Nano20K 8MiB segment map.
Private physical RAM backs the two movable CPU windows used by real BIOS code.
"""
from pathlib import Path
import re,struct,sys
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_INSN,UC_HOOK_MEM_READ,UC_HOOK_MEM_WRITE
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace')
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 return int(re.search(r'\b([0-9A-F]+)h?\s+_TEXT\b',line)[1],16)
u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(0xfc000,image)
ram=bytearray(8*1024*1024);mapping={1:1,2:2};selected=[]
for bank in range(128):ram[bank*65536:(bank+1)*65536]=bytes([bank])*65536
initial=bytes(ram)
def out(m,port,size,value,_):
 assert size==2 and port in (0x81,0x82),(port,size,value)
 # SDRAM ignores physical bank bits above the 8MiB capacity.
 mapping[port-0x80]=value&127;selected.append(value)
def inp(m,port,size,_):
 assert size==2 and port in (0x81,0x82)
 return mapping[port-0x80]
def read(m,access,addr,size,value,_):
 off=mapping[addr>>16]*65536+(addr&65535);m.mem_write(addr,bytes(ram[off:off+size]))
def write(m,access,addr,size,value,_):
 off=mapping[addr>>16]*65536+(addr&65535);ram[off:off+size]=value.to_bytes(size,'little')
u.hook_add(UC_HOOK_INSN,out,None,1,0,UC_X86_INS_OUT);u.hook_add(UC_HOOK_INSN,inp,None,1,0,UC_X86_INS_IN)
u.hook_add(UC_HOOK_MEM_READ,read,None,0x10000,0x2ffff);u.hook_add(UC_HOOK_MEM_WRITE,write,None,0x10000,0x2ffff)
def call(ax,cx=0):
 for reg,value in ((UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x6000),(UC_X86_REG_ES,0x6000),(UC_X86_REG_SI,0x100),(UC_X86_REG_AX,ax),(UC_X86_REG_CX,cx),(UC_X86_REG_EFLAGS,0x202)):u.reg_write(reg,value)
 u.mem_write(0x7000,struct.pack('<HHH',0x6000,0,0x202));u.emu_start(0xf0000+sym('int15'),0x6000,count=2000000)
 assert u.reg_read(UC_X86_REG_IP)==0x6000
 assert not u.reg_read(UC_X86_REG_EFLAGS)&1
 return u.reg_read(UC_X86_REG_AX)
size=call(0x8800);assert size==6784,('advertised KiB',size,'expected',6784)
def copy(src,dst,count):
 table=bytearray(48)
 for pos,addr in ((0x10,src),(0x18,dst)):
  table[pos:pos+8]=struct.pack('<HHBBBB',0xffff,addr&65535,(addr>>16)&255,0x93,0,(addr>>24)&255)
 u.mem_write(0x60100,bytes(table));call(0x8700,count//2)
 assert mapping=={1:1,2:2},mapping
# Every advertised 64KiB logical XMS bank must be unique and non-reserved.
for logical in range(0x10,0x7a):
 payload=bytes((logical*13+i)&255 for i in range(64));ram[0x70000:0x70040]=payload
 copy(0x70000,logical*65536+0x100,64)
 assert ram[(logical+6)*65536+0x100:(logical+6)*65536+0x140]==payload
 copy(logical*65536+0x100,0x80000,64);assert ram[0x80000:0x80040]==payload
# Exercise IncSeg and the highest advertised byte, not merely SetSeg.
for start in (0x10fff0,0x78fff0,0x79ffc0):
 count=64;payload=bytes((start+i*7)&255 for i in range(count));ram[0x70000:0x70000+count]=payload
 copy(0x70000,start,count);copy(start,0x80000,count);assert ram[0x80000:0x80000+count]==payload
# Only conventional source/destination banks and actual extended banks changed.
for bank in list(range(7))+list(range(9,0x16)):
 assert ram[bank*65536:(bank+1)*65536]==initial[bank*65536:(bank+1)*65536],('reserved bank changed',bank)
assert max(selected)<128
# BIOS itself changes only its documented temporary stack words.
after=bytearray(u.mem_read(0xfc000,16384));before=bytearray(image)
for name in ('savess','savesp'):
 n=4 if name=='savesp' else 2;off=sym(name)-0xc000;after[off:off+n]=before[off:off+n]
assert after==before,'BIOS code/font/workspace changed'
print('PASS: AH88=6784KiB; all106 XMS banks distinct, boundary/highest-byte copies, reserved RAM/VGA/BIOS preserved, mappings restored')
