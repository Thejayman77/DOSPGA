"""Execute mailbox probe with independent port RAM; reject command submissions."""
import sys,binascii
from pathlib import Path
from unicorn import *
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
cross='--cross' in sys.argv
for fault in ((None,'busy','corrupt','usb_stale') if cross else (None,'busy','corrupt')):
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x100000);u.mem_write(0x10100,image)
 for r in (UC_X86_REG_CS,UC_X86_REG_DS,UC_X86_REG_ES,UC_X86_REG_SS):u.reg_write(r,0x1000)
 u.reg_write(UC_X86_REG_SP,0xfffe)
 state={'ptr':0,'writes':0,'reads':0,'exit':None,'crc':0,'checks':0};regs={};ram=bytearray(512);output=[]
 def out(cpu,port,size,value,_):
  if cross and 0x260<=port<=0x270:
   if port==0x270:
    assert value==1 and regs=={0x260:3,0x262:0,0x264:64,0x266:0x4352,0x268:0,0x26a:0,0x26c:0,0x26e:0},regs
    state['crc']=binascii.crc_hqx(bytes(64) if fault=='usb_stale' else ram[:64],0xffff);state['checks']+=1
   else:regs[port]=value
   return
  assert port in (0x276,0x278),hex(port)
  if port==0x276:state['ptr']=value&511
  else:
   ram[state['ptr']]=value&255;state['ptr']=(state['ptr']+1)&511;state['writes']+=1
 def inp(cpu,port,size,_):
  if port==0x270:return 1 if fault=='busy' else 2
  if cross and port==0x272:return state['crc']
  if cross and port==0x274:return 0
  if port==0x27a:return 1
  if port==0x27c:return 512
  if port==0x27e:return 0x4000
  assert port==0x278
  i=state['ptr'];state['ptr']=(i+1)&511;state['reads']+=1
  return ram[i] ^ (1 if fault=='corrupt' and i==17 else 0)
 def intr(cpu,n,_):
  assert n==0x21
  ax=cpu.reg_read(UC_X86_REG_AX)
  if ax>>8==0x4c:state['exit']=ax&255;cpu.emu_stop()
  elif ax>>8==9:output.append(bytes(cpu.mem_read(cpu.reg_read(UC_X86_REG_DS)*16+cpu.reg_read(UC_X86_REG_DX),160)).split(b'$',1)[0].decode())
  elif ax>>8==2:output.append(chr(cpu.reg_read(UC_X86_REG_DX)&255))
  else:raise AssertionError(hex(ax))
 u.hook_add(UC_HOOK_INSN,out,None,1,0,UC_X86_INS_OUT)
 u.hook_add(UC_HOOK_INSN,inp,None,1,0,UC_X86_INS_IN)
 u.hook_add(UC_HOOK_INTR,intr)
 u.emu_start(0x10100,0,count=1000000)
 assert state['exit']==({None:0,'busy':2,'corrupt':1,'usb_stale':1}[fault]),state
 if fault is None:assert state['writes']==state['reads']==4*(31+64+512),state
 if cross and fault is None:assert state['checks']==4,state
 if fault=='usb_stale':assert 'FAIL USB-side CRC' in ''.join(output),output
 if fault=='busy':assert state['writes']==0,state
 if fault=='corrupt':assert '0000 001F 0011 00B6 00B7' in ''.join(output),output
 print('PASS',fault,state,''.join(output).strip())
