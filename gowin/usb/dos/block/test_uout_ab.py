"""Four-case diagnostic: sequence, one delay, bounded writes, recovery/abort."""
from pathlib import Path
import subprocess,sys,tempfile,re,json
from unicorn.x86_const import UC_X86_REG_AX,UC_X86_REG_DS,UC_X86_REG_DX
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from test_uout import config,original,replacement
repo=Path(__file__).resolve().parents[4];usb=repo/'gowin/usb'
DEFINES=['USB_AB_TEST','USB_PACKET_LOG','USB_TRANSACTION_TRACE','USB_RESPONSE_TRACE','USB_PIN_TRACE','USB_PIN_SEGMENTS']
def assemble(path,history,delay,lba=100,last=65535,orig=original,repl=replacement):
 config(path/'UOUTCFG.inc',lba,last,orig,repl)
 dest=path/'UOUT.COM'
 subprocess.run([str(repo/'tools/asm/bin/jwasm'),'-q','-bin',*[f'-D{x}=1' for x in DEFINES],f'-DAB_CFG_HISTORY={history}',f'-DAB_CFG_DELAY={delay}','-I'+str(path),'-I'+str(usb/'dos'),'-Fo'+str(dest),str(usb/'dos/block/UOUT.asm')],check=True)
 return dest.read_bytes()
def exercise(binary,history,delay,fault='sync_unsupported',lba=100,last=65535,orig=original,repl=replacement,inject=None):
 d=Disk('mbr32');d.last=last;d.writes=[];trace=[];output=[];exits=[];stats={};media={'cache_mode':'disabled','pin_segments':True}
 for n in range(3):d.sectors[lba+n]=orig[n*512:(n+1)*512]
 if inject=='pit_frozen':media['pit_frozen']=True
 if inject=='bad_pre_guard':d.sectors[lba]=bytes(512)
 def write(at,payload):
  d.writes.append(at);d.sectors[at]=bytes(512) if inject=='middle_wrong' else payload
  if inject=='bad_post_guard':d.sectors[lba+2]=bytes(512)
  if inject=='recovery_fail':media['control_failures']=10
 d.write=write
 def intr(cpu,n):
  assert n==0x21
  ax=cpu.reg_read(UC_X86_REG_AX)
  if ax>>8==9:output.append(bytes(cpu.mem_read(cpu.reg_read(UC_X86_REG_DS)*16+cpu.reg_read(UC_X86_REG_DX),200)).split(b'$',1)[0].decode())
  elif ax>>8==2:output.append(chr(cpu.reg_read(UC_X86_REG_DX)&255))
  elif ax>>8==0x4c:exits.append(ax&255);cpu.emu_stop()
 run(binary,disk=d,fault=fault,media_state=media,bios_interrupt=intr,packet_trace=trace,stats=stats,executor=lambda cpu:cpu.emu_start(0x10100,0,count=4000000))
 assert len(exits)==1,(fault,inject,output[-3:])
 text=''.join(output)
 cbws=[before[:31] for cmd,before,result,after in trace if cmd&3==2 and (cmd>>32)&65535==31 and before[:4]==b'USBC']
 opcodes=[b[15] for b in cbws]
 expected_exit=2 if inject in ('bad_pre_guard','bad_post_guard','recovery_fail','pit_frozen') or fault=='write_verify_bad' else 1 if inject=='middle_wrong' or fault in ('write_csw_never','write_stall','write_timeout','write_verify_bad') else 0
 assert exits==[expected_exit],(fault,inject,exits,text[-1000:])
 if inject=='bad_pre_guard':assert not d.writes and 0x2a not in opcodes
 else:
  assert opcodes.count(0x2a)==1,opcodes
  assert d.writes==([] if fault in ('write_stall','write_timeout') or inject=='pit_frozen' else [lba+1]),d.writes
  prefix=opcodes[:opcodes.index(0x2a)]
  if fault=='sync_unsupported':
   assert prefix==([0x25,0x1a,0x35,3,0x1a,0x28,0x28,0x28] if history else [0x25,0x28,0x28,0x28,0x1a,0x35,3,0x1a]),prefix
  fields=[int(x,16) for x in text.split('AB history/delay/calls/PITunits/startTick/PIT/endTick/PIT: ')[1].splitlines()[0].split()]
  assert fields[:3]==[history,delay,delay],fields
  assert fields[3]>=12028 if delay and inject!='pit_frozen' else fields[3]==0
  if expected_exit==0:assert d.read(lba+1)==repl
  if expected_exit==1:
   assert 'RECOVERED:' in text
   controls=[(cmd>>48)&65535 for cmd,_,_,_ in trace if cmd&3==0]
   assert controls[-3:]==[0xff21,0x0102,0x0102],controls
   assert opcodes[-2:]==[0x28,0x28],opcodes
  if not inject:assert d.read(lba)==orig[:512] and d.read(lba+2)==orig[1024:]
 assert ('ABORT BATCH:' in text)==(expected_exit==2)
 return {'exit':exits[0],'write_lbas':d.writes,'opcodes':opcodes,'history':history,'delay':delay,'fault':fault,'injection':inject},text
if __name__=='__main__':
 with tempfile.TemporaryDirectory() as td:
  p=Path(td);last=Disk('mbr32').last
  for history,delay in [(0,0),(0,1),(1,0),(1,1)]:
   b=assemble(p,history,delay,last=last)
   for fault,inject in [('sync_unsupported',None),('write_csw_never',None),('write_stall',None),('write_timeout',None),('write_verify_bad',None),('sync_unsupported','bad_pre_guard'),('write_csw_never','bad_post_guard'),('write_csw_never','recovery_fail'),('sync_unsupported','middle_wrong'),*([('sync_unsupported','pit_frozen')] if delay else [])]:
    record,_=exercise(b,history,delay,fault,last=last,inject=inject);print('PASS',json.dumps(record))
