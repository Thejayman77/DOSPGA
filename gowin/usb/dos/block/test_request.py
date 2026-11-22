#!/usr/bin/env python3
"""Execute the actual request core with a deterministic sector backend."""
import struct
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16
from unicorn.x86_const import *

def run(command=4, start=0, count=1, huge=False, length=None, unit=0,
        buffer=(0x3000,0), absent=False, fail_on=0):
    m=Uc(UC_ARCH_X86,UC_MODE_16); m.mem_map(0,2*1024*1024)
    image=open(sys.argv[1],'rb').read();m.mem_write(0x10100,image)
    # The harness fixes data immediately after its 3-byte near jump.
    assert image[0]==0xe9
    m.mem_write(0x10107,struct.pack('<HHB',0,fail_on,int(absent)))
    packet=bytearray(30);packet[0]=length if length is not None else (30 if huge else 22)
    packet[1]=unit;packet[2]=command
    struct.pack_into('<HHHH',packet,14,buffer[1],buffer[0],count,0xffff if huge else start)
    struct.pack_into('<I',packet,26,start)
    m.mem_write(0x20000,bytes(packet))
    for r,v in ((UC_X86_REG_CS,0x1000),(UC_X86_REG_DS,0x1000),
                (UC_X86_REG_ES,0x2000),(UC_X86_REG_SS,0x1000),
                (UC_X86_REG_SP,0xfffe),(UC_X86_REG_BX,0)):
        m.reg_write(r,v)
    m.emu_start(0x10100,0x20000,count=1000000)
    assert m.mem_read(0x10000+m.reg_read(UC_X86_REG_IP)-1,1)==b'\xf4','did not finish'
    p=bytes(m.mem_read(0x20000,30));status=struct.unpack_from('<H',p,3)[0]
    done=struct.unpack_from('<H',p,18)[0]
    calls=struct.unpack('<H',m.mem_read(0x10107,2))[0]
    return m,p,status,done,calls

def expected(lba):return bytes(((lba&65535)^(lba>>16)^i)&255 for i in range(512))
n=0
for start,count,huge,buf in ((0,1,False,(0x3000,0)),(65534,3,False,(0x3000,0xfff0)),
                           (65535,2,True,(0x4000,7)),(199999,1,True,(0x3000,0)),
                           (70000,130,True,(0x3000,0xfff0))):
    m,p,status,done,calls=run(start=start,count=count,huge=huge,buffer=buf)
    assert (status,done,calls)==(0x100,count,count),(status,done,calls)
    assert bytes(m.mem_read(buf[0]*16+buf[1],count*512))==b''.join(expected(start+i) for i in range(count))
    n+=1
for kwargs,status,done,calls in ((dict(count=0),0x100,0,0),
 (dict(start=199999,count=2,huge=True),0x8108,0,0),
 (dict(start=0xffffffff,count=1,huge=True),0x8108,0,0),
 (dict(absent=True),0x8102,0,0),(dict(count=4,fail_on=3),0x810b,2,3),
 (dict(command=8),0x8100,0,0),(dict(command=9),0x8100,0,0)):
    m,p,s,d,c=run(**kwargs);assert (s,d,c)==(status,done,calls),(kwargs,s,d,c);n+=1
for kwargs,status in ((dict(unit=1),0x8101),(dict(command=99),0x8103),
 (dict(length=12),0x8105),(dict(length=21),0x8105),
 (dict(huge=True,length=29),0x8105)):
    m,p,s,d,c=run(**kwargs);assert s==status and c==0,(kwargs,s,c);n+=1
for absent,code in ((False,1),(True,255)):
    m,p,s,d,c=run(command=1,absent=absent)
    assert s==0x100 and p[14]==code and c==0;n+=1
print(f'PASS: {n} DOS block request cases (assembled 80186 code)')
