"""Execute delivered SYS: packet retries, one read replay, and identity rejection."""
import struct,sys,zlib
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes();strategy,interrupt=struct.unpack_from('<HH',image,6)
def case(kind,code,nerrors,change=None,persistent=False,lost_ack=False):
 disk=Disk(kind);state={'driver_continuity':True};stats={}
 def execute(m):
  m.mem_write(0x10000,image)
  def req(cmd,start=0,count=1):
   p=bytearray(30);p[0]=30;p[2]=cmd
   struct.pack_into('<HHHH',p,14,0,0x3000,count,0xffff);struct.pack_into('<I',p,26,start)
   m.mem_write(0x20000,bytes(p))
   for entry in (strategy,interrupt):
    m.mem_write(0x8fff0,struct.pack('<HH',0,0x9000))
    for r,v in ((UC_X86_REG_CS,0x1000),(UC_X86_REG_SS,0x8000),(UC_X86_REG_SP,0xfff0),(UC_X86_REG_DS,0x3456),(UC_X86_REG_ES,0x2000),(UC_X86_REG_BX,0),(UC_X86_REG_EFLAGS,0x202)):
     m.reg_write(r,v)
    m.emu_start(0x10000+entry,0x90000,count=30000000)
    assert m.reg_read(UC_X86_REG_CS)==0x9000,'no return'
   p=bytes(m.mem_read(0x20000,30));return struct.unpack_from('<H',p,3)[0],struct.unpack_from('<H',p,18)[0]
  assert req(0)[0]==0x100
  # Arm only after mount, midway through a multi-packet READ.
  state['packet_inject']={'code':code,'left':100 if persistent else 0 if lost_ack else nerrors,'remaining':4096-64}
  if lost_ack:state.update(fault='out_ack_lost',lost_ack_code=code)
  def reset():
   if change in ('serial','bpb'):
    b=bytearray(disk.read(disk.start));b[(67 if kind=='gpt32' else 39) if change=='serial' else 3]^=1;disk.sectors[disk.start]=bytes(b)
   elif change=='gone':state['ready']=False
   elif change=='partition':
    # Valid partition moved by one sector, with identical VBR bytes.
    disk.sectors[disk.start+1]=bytes(disk.read(disk.start))
    if kind=='fat16':
     b=bytearray(disk.read(0));struct.pack_into('<I',b,454,disk.start+1);disk.sectors[0]=bytes(b)
    else:
     table=bytearray(b''.join(bytes(disk.read(i)) for i in range(2,34)))
     struct.pack_into('<Q',table,32,disk.start+1);struct.pack_into('<Q',table,40,disk.start+100000)
     for i in range(32):disk.sectors[2+i]=bytes(table[i*512:(i+1)*512])
     b=bytearray(disk.read(1));struct.pack_into('<I',b,88,zlib.crc32(table));struct.pack_into('<I',b,16,0);struct.pack_into('<I',b,16,zlib.crc32(b[:92]));disk.sectors[1]=bytes(b)
   elif change=='validation_fault':state['packet_inject']['left']=100
  state['on_port_reset']=reset
  m.mem_write(0x30000,b'\xa5'*4096)
  status,count=req(4,0,8)
  fail=bool(change or persistent)
  assert status==(0x8102 if fail else 0x100),(kind,code,change,status,count)
  assert count==(0 if fail else 8),(status,count)
  data=bytes(m.mem_read(0x30000,4096))
  assert data==(b'\xa5'*4096 if fail else b''.join(disk.read(disk.start+i) for i in range(8)))
  if nerrors<=3 and not persistent:assert state.get('port_resets',0)==0
  elif not fail:assert state['port_resets']==1
  if fail:
   before=stats.get('bulk_in',0);assert req(4,0,8)==(0x8102,0);assert stats.get('bulk_in',0)==before
  assert req(3,count=46)[0]==0x100
  diag=bytes(m.mem_read(0x30000,46));assert diag[:4]==b'URD1'
  words=struct.unpack('<23H',diag)
  assert words[13]==1 and words[14]==code,(words,code)
  if not fail and nerrors>3:assert words[10:12]==(1,1),words
  print('PASS',kind,hex(code),nerrors,change,'persistent',persistent,'resets',state.get('port_resets',0))
 run(b'',disk=disk,executor=execute,media_state=state,stats=stats)
for kind in ('fat16','gpt32'):
 for code in (0x12,0x14,0x15,0x19):
  case(kind,code,1);case(kind,code,4)
 for change in ('serial','bpb','gone','partition','validation_fault'):case(kind,0x15,4,change)
 case(kind,0x15,4,persistent=True)
case('fat16',0x14,1,lost_ack=True)
print('PASS 29 read recovery cases')
