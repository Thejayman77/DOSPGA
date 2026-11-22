"""Run actual UBENCH.COM through assembled BIOS and independent USB model."""
from pathlib import Path
import sys,re,struct
from unicorn.x86_const import *
root=Path(__file__).resolve().parents[3];sys.path.insert(0,str(root/'gowin/usb/dos'))
from usbfiles_model import run
from test_usbfiles import Disk
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace');binary=Path(sys.argv[3]).read_bytes()
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 return int(re.search(r'\b([0-9A-F]+)h?\s+(?:_TEXT|USB_RAM)\b',line)[1],16)
output=[];exitcode=None

def interrupt(u,num):
 global exitcode
 if num==0x21:
  ax=u.reg_read(UC_X86_REG_AX)
  if ax>>8==9:
   ptr=u.reg_read(UC_X86_REG_DS)*16+u.reg_read(UC_X86_REG_DX)
   while (b:=u.mem_read(ptr,1)[0])!=36:output.append(chr(b));ptr+=1
  elif ax>>8==2:output.append(chr(u.reg_read(UC_X86_REG_DX)&255))
  elif ax>>8==0x4c:exitcode=ax&255;u.emu_stop()
  else:raise AssertionError(hex(ax))
  return
 assert num==0x13
 sp=u.reg_read(UC_X86_REG_SP);ss=u.reg_read(UC_X86_REG_SS)
 for val in (u.reg_read(UC_X86_REG_EFLAGS)&65535,u.reg_read(UC_X86_REG_CS),u.reg_read(UC_X86_REG_IP)):
  sp=(sp-2)&65535;u.mem_write(ss*16+sp,struct.pack('<H',val))
 u.reg_write(UC_X86_REG_SP,sp);u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_IP,sym('int13'))
def execute(u):
 u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',512))
 for name in ('usb_boot_init','usb_boot'):
  for r,v in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
  u.mem_write(0x7000,struct.pack('<H',0x6000));u.emu_start(0xf0000+sym(name),0xf6000,count=3000000)
  assert not u.reg_read(UC_X86_REG_EFLAGS)&1
 for r,v in [(UC_X86_REG_CS,0x1000),(UC_X86_REG_DS,0x1000),(UC_X86_REG_ES,0x1000),(UC_X86_REG_SS,0x1000),(UC_X86_REG_SP,0xfffe),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
 u.emu_start(0x10100,0x20000,count=15000000)
 assert exitcode==0,''.join(output)
run(binary,disk=Disk('super16'),executor=execute,bios_interrupt=interrupt)
text=''.join(output);checks=re.findall('checksum=(\\d+)',text)
assert len(checks)==3 and len(set(checks))==1,text
assert 'PASS: all three checksums match.' in text
print('PASS benchmark against actual BIOS; identical data across1/8/32 sector requests (model ticks are not hardware timing)')
