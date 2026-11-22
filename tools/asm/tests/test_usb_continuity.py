"""Check reset elision, foreign-client recovery, failures and legacy hardware.
The real BIOS executes against the packet model; RTL latch is tested separately.
"""
from pathlib import Path
import sys,re,struct
from unicorn.x86_const import *
root=Path(__file__).resolve().parents[3];sys.path.insert(0,str(root/'gowin/usb/dos'))
from usbfiles_model import run
from test_usbfiles import Disk
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace')
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 return int(re.search(r'\b([0-9A-F]+)h?\s+(?:_TEXT|USB_RAM)\b',line)[1],16)
for mps in (8,16,32,64):
 for capability,byte_pio in ((False,False),(True,False),(True,True)):
  media={'continuity':capability,'byte_pio':byte_pio};stats={};disk=Disk('super16')
  def execute(u):
   u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',512))
   def call(name,ax=0,irq=False):
    for r,v in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x2000),(UC_X86_REG_ES,0x3000),(UC_X86_REG_AX,ax),(UC_X86_REG_BX,0),(UC_X86_REG_CX,0),(UC_X86_REG_DX,0x81),(UC_X86_REG_SI,0x100),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
    u.mem_write(0x7000,struct.pack('<HHH',0x6000,0,0x202))
    u.emu_start(0xf0000+sym(name),0x6000 if irq else 0xf6000,count=3000000)
    assert u.reg_read(UC_X86_REG_IP)==0x6000
    return bool(u.reg_read(UC_X86_REG_EFLAGS)&1)
   def read(expected_controls,fail=False):
    stats.clear();u.mem_write(0x30000,b'\xcc'*4096)
    u.mem_write(0x20100,struct.pack('<BBHHHQ',16,0,8,0,0x3000,1))
    assert call('int13',0x4200,True)==fail,(mps,capability,media,stats)
    assert stats.get('control',0)==expected_controls,(expected_controls,stats)
    if fail:
     assert u.mem_read(0x30000,4096)==b'\xcc'*4096
     assert u.mem_read(0x20102,2)==b'\0\0'
    else:assert bytes(u.mem_read(0x30000,4096))==b''.join(disk.read(i) for i in range(1,9))
   assert not call('usb_boot_init');assert not call('usb_boot')
   fast=0 if capability else 4
   read(4);read(fast);read(fast)
   # Another raw client can reset BOT and discard the BIOS's saved toggles.
   media['external_use']=True;read(4);read(fast)
   for fault in ('bad_tag','short_data','data_timeout_persistent'):
    media['fault']=fault;read(fast,True)
    media['fault']=None;read(4);read(fast)
   # Replacement is never silently adopted even with clean continuity.
   media['generation']=2;read(0,True)
   media['generation']=1;read(4)
   media['ready']=False;read(0,True)
   media['ready']=True;read(4)
   # Explicit INT13 reset remains a real reset; next read stays conservative.
   stats.clear();assert not call('int13',0,True);assert stats['control']==4
   read(4);read(fast)
  run(b'\xf4',mps=mps,disk=disk,executor=execute,media_state=media,stats=stats)
  print('PASS continuity mps',mps,'capability',capability,'byte_pio',byte_pio,': foreign client, faults, media changes, explicit reset, verified data')
