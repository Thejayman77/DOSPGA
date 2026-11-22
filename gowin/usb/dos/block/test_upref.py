"""Production readiness probe: non-modifying SCSI only; exact failure diagnostics."""
from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from unicorn import UC_HOOK_INTR
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
cache_modes=iter(('disabled','enabled','missing','unsupported','malformed','mode10_only'))
for fault,want,code in [(None,'SYNC: synchronous cache command passed.',0),('mode_protect','MODE failed: status=0000  phase=0003  sense(valid/key/ASC/ASCQ)=0001 0007 0027 0000',1),('mode_both_unsupported','MODE failed: status=FE01',1),('mode_bad_header','MODE failed: status=FF21',1),('sync_fail','SYNC failed: status=FE01',1),('mode6_unsupported','SYNC: synchronous cache command passed.',0)]+[('sync_unsupported','CACHE6',1)]*6:
 stats={};output=[];exitcodes=[];media={}
 if fault=='sync_unsupported':media['cache_mode']=next(cache_modes)
 def execute(u):
  def capture(cpu,n,_):
   if n!=0x21:return
   ax=cpu.reg_read(UC_X86_REG_AX)
   if ax>>8==9:output.append(bytes(cpu.mem_read(cpu.reg_read(UC_X86_REG_DS)*16+cpu.reg_read(UC_X86_REG_DX),512)).split(b'$',1)[0].decode('ascii'))
   elif ax>>8==2:output.append(chr(cpu.reg_read(UC_X86_REG_DX)&255))
   elif ax>>8==0x4c:exitcodes.append(ax&255)
  u.hook_add(UC_HOOK_INTR,capture)
  u.reg_write(UC_X86_REG_EFLAGS,0x202)
  u.emu_start(0x10100,0,count=3000000)
 run(image,disk=Disk('mbr32'),fault=fault,executor=execute,stats=stats,media_state=media)
 text=''.join(output)
 assert want in text,(fault,text)
 if fault=='sync_unsupported':
  assert stats.get('scsi_1a',0)==2 and stats.get('scsi_5a',0)==1,stats
  assert 'CACHE10' in text and '0005 0020 0000' in text,text
 assert exitcodes==[code],(fault,exitcodes)
 assert not stats.get('scsi_2a',0),stats
 print('PASS probe',fault,repr(text))
