"""Guarded direct-write tool, production assembly against independent USB model."""
import sys,subprocess,tempfile
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from unicorn.x86_const import *
repo=Path(__file__).resolve().parents[4]
original=bytes((i*37+(i>>8)+17)&255 for i in range(1536))
replacement=bytes((i*23+(i>>6)+91)&255 for i in range(512))
def config(path,lba,last,original,replacement):
 def db(name,b):return name+' label byte\n'+'\n'.join(' db '+','.join(str(x) for x in b[i:i+32]) for i in range(0,len(b),32))+'\n'
 path.write_text(f'TARGET_LO equ {lba&65535}\nTARGET_HI equ {lba>>16}\nTARGET_LAST_LO equ {last&65535}\nTARGET_LAST_HI equ {last>>16}\n'+db('original',original)+db('replacement',replacement)+db('final_image',original[:512]+replacement+original[1024:]))
if __name__=='__main__':
 with tempfile.TemporaryDirectory() as td:
  p=Path(td);d=Disk('mbr32');config(p/'UOUTCFG.inc',100,d.last,original,replacement)
  pin_segments = '--pin-segments' in sys.argv
  pin_trace = '--pin-trace' in sys.argv or pin_segments
  response_trace = '--response-trace' in sys.argv or pin_trace
  transaction_trace = '--transaction-trace' in sys.argv or response_trace
  logging = '--log' in sys.argv or transaction_trace
  defines=['-DUSB_TX_PACE=1'] if '--paced' in sys.argv else []
  if pin_segments: defines.append('-DUSB_PIN_SEGMENTS=1')
  if pin_trace: defines.append('-DUSB_PIN_TRACE=1')
  if response_trace: defines.append('-DUSB_RESPONSE_TRACE=1')
  if transaction_trace: defines.append('-DUSB_TRANSACTION_TRACE=1')
  if logging: defines.append('-DUSB_PACKET_LOG=1')
  subprocess.run([str(repo/'tools/asm/bin/jwasm'),'-q','-bin',*defines,'-I'+str(p),'-I'+str(repo/'gowin/usb/dos'),'-Fo'+str(p/'UOUT.COM'),str(Path(__file__).with_name('UOUT.asm'))],check=True)
  binary=(p/'UOUT.COM').read_bytes()
  for fault in (None,'wrong_guard','write_csw_silent','write_csw_never','sync_unsupported','write_verify_bad','tx_verify_corrupt','tx_wire_bad','tx_trace_unsupported',*(['pin_legacy'] if pin_segments else []),*(['pin_unsupported'] if pin_trace else []),*(['transaction_bad_response','response_unsupported'] if response_trace else []),*(['transaction_unsupported'] if transaction_trace else []),*(['write_nak_once','write_stall','write_timeout'] if logging else [])):
   d=Disk('mbr32');writes=[];stats={};output=[];exits=[]
   for n in range(3):d.sectors[100+n]=original[n*512:(n+1)*512]
   if fault=='wrong_guard':d.sectors[100]=bytes(512)
   def write(lba,b):writes.append(lba);d.sectors[lba]=b
   d.write=write;d.writes=writes
   def intr(cpu,n):
    assert n==0x21
    ax=cpu.reg_read(UC_X86_REG_AX)
    if ax>>8==9:output.append(bytes(cpu.mem_read(cpu.reg_read(UC_X86_REG_DS)*16+cpu.reg_read(UC_X86_REG_DX),200)).split(b'$',1)[0].decode())
    elif ax>>8==2:output.append(chr(cpu.reg_read(UC_X86_REG_DX)&255))
    elif ax>>8==0x4c:exits.append(ax&255);cpu.emu_stop()
   run(binary,disk=d,fault=None if fault=='wrong_guard' else fault,media_state={'cache_mode':'disabled','pin_segments':pin_segments},bios_interrupt=intr,stats=stats,executor=lambda cpu: cpu.emu_start(0x10100,0,count=3000000))
   good=fault in (None,'write_csw_silent','sync_unsupported','write_nak_once','transaction_bad_response')
   assert exits==[0 if good else 1],(fault,exits,output)
   assert writes==([] if fault in ('wrong_guard','tx_verify_corrupt','tx_wire_bad','tx_trace_unsupported','write_stall','write_timeout','transaction_unsupported','response_unsupported','pin_unsupported','pin_legacy') else [101]),(fault,writes)
   assert d.read(102)==original[1024:]
   if fault!='wrong_guard':assert d.read(100)==original[:512]
   if good:assert d.read(101)==replacement
   text=''.join(output)
   if logging:
    import re
    lines=text.splitlines()
    header=lines.index('phase/op toggle/ep len startTick/PIT endTick/PIT status actual')
    rows=[[int(w,16) for w in line.split()] for line in lines[header+1:] if re.fullmatch(r'(?:[0-9A-F]{4} ){9}',line)]
    if fault not in ('wrong_guard','tx_wire_bad','tx_trace_unsupported','transaction_unsupported','response_unsupported','pin_unsupported','pin_legacy'):
     assert rows and rows[0][0]==0x102 and rows[0][2]==31,(fault,rows)
     cbw_text=text.split('WRITE CBW (31 byte values):')[1].split('phase/op')[0]
     cbw=bytes(int(w,16) for w in cbw_text.split())
     assert len(cbw)==31 and cbw[:4]==b'USBC' and cbw[8:15]==bytes([0,2,0,0,0,0,10]) and cbw[15]==0x2a
     assert int.from_bytes(cbw[17:21],'big')==101 and cbw[22:24]==bytes([0,1])
    if good:
     data=[row for row in rows if row[0]==0x202 and row[7]==0]
     assert len(data)==8 and all(row[8]==64 for row in data),(fault,rows)
     assert all((a[1]^b[1])==0x100 for a,b in zip(data,data[1:]))
    if fault=='write_nak_once':
     nak=next(i for i,r in enumerate(rows) if r[7]==0x100)
     assert rows[nak][1:3]==rows[nak+1][1:3] and rows[nak+1][7]==0
    if fault in ('write_stall','write_timeout'):
     assert any(r[7]==(0x1e if fault=='write_stall' else 0x19) for r in rows)
     assert 'Dropped; endpoint query status/length/value: 0000 0000 0002 '+('0001' if fault=='write_stall' else '0000') in text
    if fault=='write_csw_never':
     assert len(rows)==32 and not text.split('Dropped; endpoint query status/length/value: ')[1].startswith('0000')
   if transaction_trace:
    trace_rows=[[int(w,16) for w in line.split()] for line in text.split('UTMI OUT rows:')[1].split('Pin capture query status/state:')[0].splitlines() if re.fullmatch(r'(?:[0-9A-F]{4} ){'+str(8 if response_trace else 7)+'}',line)]
    assert len(trace_rows)==len(rows),(fault,trace_rows,rows)
    sequences=[]
    for row,tr in zip(rows,trace_rows):
     if row[0]&255 != 2:
      assert tr==[0]*(8 if response_trace else 7)
      continue
     assert tr[0]==0 and tr[1]==0x5e1 and tr[2]>>8==(0x4b if row[1]>>8 else 0xc3)
     assert tr[3]==row[2]
     assert tr[5]=={0:0x7fd2,0x100:0x7f5a,0x1e:0x7f1e,0x19:0xbf00}[row[7]],(fault,tr,row)
     if response_trace:assert tr[7]==(2 if fault=='transaction_bad_response' else 0 if row[7]==0x19 else 1)
     sequences.append(tr[6])
    assert len(sequences)==len(set(sequences))
   if pin_trace:
    assert 'Pin capture query status/state:' in text
    if good:
     raw=text.split('Pin samples: 1024 words, eight chronological 2-bit DP/DN samples per word, LSB first')[1].split('Dropped;')[0]
     words=[int(w,16) for w in raw.split()]
     assert words==[i^0x5a5a for i in range(1024)]
   print('PASS',fault,text.strip() if not logging else 'recorder assertions passed')
