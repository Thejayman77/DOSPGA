"""Count actual BIOS instructions and mailbox work, not hardware elapsed time.
Usage: python profile_usb_boot.py BIOS.com BIOS.lst
"""
from pathlib import Path
import sys,struct,re,json
from unicorn.x86_const import *
root=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(root/'gowin/usb/dos'))
from usbfiles_model import run
from test_usbfiles import Disk
image=Path(sys.argv[1]).read_bytes();listing=Path(sys.argv[2]).read_text(errors='replace')
def sym(name):
 line=next(l for l in listing.splitlines() if l.startswith(name+' '))
 return int(re.search(r'\b([0-9A-F]+)h?\s+(?:_TEXT|USB_RAM)\b',line)[1],16)
results=[]
for count in (1,8,32):
 stats={};disk=Disk('super16')
 def execute(u):
  u.mem_write(0xfc000,image);u.mem_write(0x494,struct.pack('<H',512))
  def call(name,ax=0,cx=0,irq=False):
   for r,v in [(UC_X86_REG_CS,0xf000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x7000),(UC_X86_REG_DS,0x2000),(UC_X86_REG_ES,0x3000),(UC_X86_REG_AX,ax),(UC_X86_REG_BX,0),(UC_X86_REG_CX,cx),(UC_X86_REG_DX,0x81),(UC_X86_REG_SI,0x100),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(r,v)
   u.mem_write(0x7000,struct.pack('<HHH',0x6000,0,0x202))
   u.emu_start(0xf0000+sym(name),0x6000 if irq else 0xf6000,count=5000000)
   assert u.reg_read(UC_X86_REG_IP)==0x6000
   assert not u.reg_read(UC_X86_REG_EFLAGS)&1
  call('usb_boot_init');call('usb_boot');stats.clear()
  for lba in range(1,65,count):
   u.mem_write(0x20100,struct.pack('<BBHHHQ',16,0,count,0,0x3000,lba))
   call('int13',ax=0x4200,irq=True)
   expected=b''.join(disk.read(i) for i in range(lba,lba+count))
   assert bytes(u.mem_read(0x30000,len(expected)))==expected
 run(b'\xf4',disk=disk,executor=execute,stats=stats)
 results.append({'sectors':64,'sectors_per_bios_request':count,**stats})
print(json.dumps(results,indent=2))
