"""Execute assembled SD boot control flow with modeled command/block responses.
The SPI byte routines are modeled; this does not test physical SD signal timing.
Usage: test_sd_boot_init.py BIOS.com BIOS.lst
"""
from pathlib import Path
import re,struct,sys
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16,UC_HOOK_CODE,UC_HOOK_INSN
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace')
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 return int(re.search(r'\b([0-9A-F]+)h?\s+_TEXT\b',line)[1],16)
addresses={0xf0000+sym(n):n for n in ('sdrb','sdcmd','sdcmd8T','sdrblk','sdresp')}
def case(fail=None,transient=False,idle=False):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(0xfc000,image)
 saved={UC_X86_REG_BX:0x1234,UC_X86_REG_CX:0x5678,UC_X86_REG_DX:0x9abc,UC_X86_REG_DS:0x1111,UC_X86_REG_SI:0x2222,UC_X86_REG_DI:0x3333}
 for reg,val in saved.items():u.reg_write(reg,val)
 u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_SS,0);u.reg_write(UC_X86_REG_SP,0x7000);u.reg_write(UC_X86_REG_EFLAGS,2)
 u.mem_write(0x7000,struct.pack('<H',0x6000))
 attempts=0;last=0;polls=0;selects=[];speed=False;speed_commands=[];startup=0
 def out(cpu,port,size,value,_):
  nonlocal speed,startup
  assert port==0x3da and size==2
  if value in (0x5240,0x5241):
   speed=bool(value&1);speed_commands.append(value)
   if speed:
    assert last==9 and not selects[-1] and startup>=11
   else:startup=0
  selects.append(value>>8&1)
 def code(cpu,addr,size,_):
  nonlocal attempts,last,polls,startup
  name=addresses.get(addr)
  if not name:return
  assert not speed, "SPI init routine ran at fast speed"
  active=not transient or attempts==1
  if name in ('sdcmd','sdcmd8T'):
   last=u.mem_read(u.reg_read(UC_X86_REG_DS)*16+u.reg_read(UC_X86_REG_SI),1)[0]&63
   if last==0:attempts+=1
   active=not transient or attempts==1
   if last==41:polls+=1
   response=1 if last in (0,8,55) or (last==41 and idle) else 0
   if fail==last and active:response=0xff
   u.reg_write(UC_X86_REG_AX,response<<8);u.reg_write(UC_X86_REG_CX,0);u.reg_write(UC_X86_REG_SI,1)
  elif name=='sdrb':
   startup+=1
   u.reg_write(UC_X86_REG_AX,0xff00)
  elif name=='sdresp':u.reg_write(UC_X86_REG_AX,(0xff if fail=='token' and active else 0xfe)<<8)
  else:
   count=u.reg_read(UC_X86_REG_CX);di=u.reg_read(UC_X86_REG_DI)
   if last==8:data=bytes([0,0,1,0 if fail=='echo' and active else 0xaa])
   elif last==58:data=bytes([0 if fail=='ccs' and active else 0x40,0,0,0])
   else:
    assert last==9
    data=bytearray(18);data[0]=0x40;data[8:10]=struct.pack('>H',16383)
   assert len(data)==count,(last,count)
   u.mem_write(u.reg_read(UC_X86_REG_DS)*16+di,bytes(data))
   u.reg_write(UC_X86_REG_DI,di+count);u.reg_write(UC_X86_REG_CX,0)
  sp=u.reg_read(UC_X86_REG_SP);ip=struct.unpack('<H',u.mem_read(sp,2))[0]
  u.reg_write(UC_X86_REG_SP,sp+2);u.reg_write(UC_X86_REG_IP,ip)
 u.hook_add(UC_HOOK_CODE,code);u.hook_add(UC_HOOK_INSN,out,None,1,0,UC_X86_INS_OUT)
 u.emu_start(0xf0000+sym('sdinit'),0xf6000,count=3000000)
 assert u.reg_read(UC_X86_REG_IP)==0x6000,'initialization did not terminate'
 assert u.reg_read(UC_X86_REG_SP)==0x7002
 for reg,val in saved.items():assert u.reg_read(reg)==val,(reg,val,u.reg_read(reg))
 success=(fail is None and not idle) or transient
 assert u.reg_read(UC_X86_REG_AX)==(16384 if success else 0)
 assert attempts==(2 if transient else 1 if success else 8),(fail,attempts)
 assert selects==[v for _ in range(attempts) for v in (0,1,0)]+([0] if success else []),selects
 assert speed_commands==[0x5240]*attempts+([0x5241] if success else [])
 assert speed==success
 if idle:assert polls==8*4096,polls
case()
for fail in (0,8,55,41,58,9,'echo','ccs','token'):
 case(fail);case(fail,transient=True)
case(idle=True)
print('PASS SD boot: normal capacity; 9 transient/permanent failure paths; 8 retries; bounded ACMD41; CS sequencing and registers/stack preserved')
