#!/usr/bin/env python3
"""Writable SYS against an independent disposable disk/USB packet model.
No real devices are opened. Exercises production assembly via DOS far calls.
"""
import argparse, struct, sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from usbfiles_model import run
from test_usbfiles import Disk
from unicorn.x86_const import *
a=argparse.ArgumentParser();a.add_argument('driver',type=Path);a.add_argument('--diagnostic',action='store_true');a.add_argument('--csw-only',action='store_true');args=a.parse_args()
image=args.driver.read_bytes();strategy,interrupt=struct.unpack_from('<HH',image,6)
n=0
class WritableDisk(Disk):
 def __init__(self,kind):super().__init__(kind);self.writes=[]
 def write(self,lba,data):
  assert len(data)==512
  self.writes.append((lba,data));self.sectors[lba]=data

def scenario(kind,mps,legacy=False,fault=None,race=None,wrap=False,midnight=False,cache=None):
 global n
 output=[]
 def bios(cpu,number):
  assert number==0x10 and cpu.reg_read(UC_X86_REG_AX)>>8==0x0e
  output.append(chr(cpu.reg_read(UC_X86_REG_AX)&255))
 disk=WritableDisk(kind);state={'byte_pio':not legacy,'driver_continuity':True};stats={}
 def execute(m):
  global n
  m.mem_write(0x10000,image)
  def call(entry):
   m.mem_write(0x8fff0,struct.pack('<HH',0,0x9000))
   for r,v in ((UC_X86_REG_CS,0x1000),(UC_X86_REG_SS,0x8000),(UC_X86_REG_SP,0xfff0),(UC_X86_REG_DS,0x3456),(UC_X86_REG_ES,0x2000),(UC_X86_REG_BX,0),(UC_X86_REG_EFLAGS,0x202)):
    m.reg_write(r,v)
   m.emu_start(0x10000+entry,0x90000,count=20000000)
   assert m.reg_read(UC_X86_REG_CS)==0x9000 and m.reg_read(UC_X86_REG_SS)==0x8000
   assert m.reg_read(UC_X86_REG_SP)==0xfff4 and m.reg_read(UC_X86_REG_DS)==0x3456
  def request(cmd,lba=100,count=1,buffer=(0x3000,0xfff7),length=30):
   p=bytearray(30);p[0]=length;p[2]=cmd
   struct.pack_into('<HHHH',p,14,buffer[1],buffer[0],count,0xffff)
   struct.pack_into('<I',p,26,lba)
   m.mem_write(0x20000,bytes(p));call(strategy);call(interrupt)
   p=bytes(m.mem_read(0x20000,30));return struct.unpack_from('<H',p,3)[0],struct.unpack_from('<H',p,18)[0]
  assert request(0)[0]==0x100
  before={k:bytes(v) for k,v in disk.sectors.items()}
  payload=bytes((i*29+i//512+13)&255 for i in range(1536))
  m.mem_write(0x3fff7,payload)
  if wrap or midnight:state['tick_origin']=(0x1800a0 if midnight else 65530)-stats['instructions']//1000
  if fault:state['fault']=fault
  if race=='mode':state['on_mode']=lambda:state.update(generation=2)
  if race=='sync':state['on_sync']=lambda:state.update(generation=2)
  if race=='packet':state['on_write_packet']=lambda size:state.update(generation=2) if size==mps else None
  if race=='completion':state['on_write']=lambda lba:state.update(generation=2)
  if race in ('second','second_protect'):state['on_write']=lambda lba:state.update(fault='write_protect' if race=='second_protect' else 'write_timeout') if len(disk.writes)==1 else None
  stats.clear()
  if cache:
   state['cache_mode']='disabled' if cache=='changed' else cache
   if cache=='changed':state['on_write']=lambda lba:state.update(cache_mode='enabled')
  result=request(9,count=3)
  if args.diagnostic and result[0]&0x8000 and fault in ('sync_fail','sync_never','mode_protect','write_timeout','write_verify_bad'):
   stage={'sync_fail':2,'sync_never':2,'mode_protect':1,'write_timeout':3,'write_verify_bad':6}[fault]
   assert f'UWRITE stage/status/phase/cdb/bytes: {stage:04X} ' in ''.join(output),(fault,output)
   assert ''.join(output).count('UWRITE stage/')==1,output
  if cache:
   if cache in ('disabled','mode10_only') and fault=='sync_unsupported':
    assert result==(0x100,3),(cache,result,stats)
    assert stats['scsi_2a']==3 and stats['scsi_28']==3,stats
    assert b''.join(disk.read(disk.start+i) for i in range(100,103))==payload
   else:
    assert result==(0x810a,0),(cache,result)
    assert len(disk.writes)==(1 if cache=='changed' else 0),stats
    assert stats.get('scsi_2a',0)==(1 if cache=='changed' else 0),stats
   n+=1;return
  if fault or race:
   if fault in ('write_ack_lost','write_ack_lost_last','mode6_unsupported','mode_page0','mode10_page0','long_sync','write_csw_silent'):
    assert result==(0x100,3),result
    assert len(disk.writes)==3 and stats['scsi_2a']==3,stats
   else:
    assert result[0]&0x8000 and result[1]==(1 if race in ('second','second_protect') else 0),(fault,race,result)
    assert stats.get('scsi_2a',0)<=(2 if race in ('second','second_protect') else 1),stats
    commands=stats.get('scsi_2a',0)
    # DOS retry must not replay a sector after an ambiguous failure.
    assert request(8)[0]&0x8000
    assert stats.get('scsi_2a',0)==commands,stats
    if fault in ('write_protect','sense_descriptor','mode_protect','mode6_unsupported_protected') or race=='second_protect':
     assert result[0]==0x8100,(fault,result)
    if fault in ('sense_short','sense_bad_format','sense_fail','mode_bad_header','mode_both_unsupported'):
     assert result[0]==0x810a,(fault,result)
    if fault in ('mode_protect','mode6_unsupported_protected','mode_bad_header','mode_both_unsupported','sync_never') or race=='mode':
     assert stats.get('scsi_2a',0)==0,stats
    if fault in ('write_protect','sense_descriptor','sense_short','sense_bad_format','sense_fail'):
     assert stats.get('scsi_03',0)==1,stats
    if fault in ('sync_never','slow_write_packets','write_csw_never'):
     assert stats.get('instructions',0)<750000,stats
    if fault in ('write_stall','write_timeout','write_protect','sync_fail') or race in ('packet','sync'):assert not disk.writes
   n+=1;return
  assert result==(0x100,3),(kind,mps,result)
  assert stats['scsi_2a']==3 and stats['scsi_35']==6 and stats['scsi_28']==3,stats
  assert [x[0] for x in disk.writes]==[disk.start+i for i in range(100,103)]
  assert b''.join(disk.read(disk.start+i) for i in range(100,103))==payload
  assert bytes(m.mem_read(0x3fff7,1536))==payload,'DOS source modified'
  for lba,data in before.items():
   if lba not in range(disk.start+100,disk.start+103):assert disk.read(lba)==data
  assert request(4,count=3)==(0x100,3)
  assert bytes(m.mem_read(0x3fff7,1536))==payload
  n+=1
  # Full bounds validation before any write, including 20-bit buffer overflow.
  for kw,code in (({'count':0},0x100),({'buffer':(0xffff,0),'count':1},0x810a),({'buffer':(0xffc0,0),'count':3},0x810a),({'lba':0xffffffff},0x8108),({'lba':100000 if kind.endswith('32') else 12000},0x8108),({'length':21},0x8105),({'length':29},0x8105)):
   previous=len(disk.writes);r=request(8,**kw)
   assert r[0]==code,(kw,r)
   assert len(disk.writes)==previous
   n+=1
  assert request(8,lba=110)==(0x100,1)
  assert disk.read(disk.start+110)==payload[:512]
  assert request(11)[0]==0x100
  n+=1
 run(b'\xf4',disk=disk,mps=mps,executor=execute,media_state=state,stats=stats,bios_interrupt=bios if args.diagnostic else None)
for fault in ('write_csw_silent','write_csw_never','write_csw_crc'):
 for mps in (8,64):scenario('mbr16',mps,fault=fault)
if args.csw_only:
 print(f'PASS {n} WRITE status timeout/CRC cases');sys.exit(0)
for kind in ('super16','mbr16','mbr32','gpt32'):
 for mps in (8,16,32,64):scenario(kind,mps)
scenario('mbr16',64,legacy=True)
for fault in ('write_ack_lost','write_ack_lost_last','write_stall','write_timeout','write_protect','write_bad_tag','write_residue','write_phase_error','write_verify_bad','sync_fail','sync_after_write_fail','mode_protect','mode6_unsupported','mode6_unsupported_protected','mode_both_unsupported','mode_bad_header','sense_descriptor','sense_short','sense_bad_format','sense_fail','long_sync','sync_never','slow_write_packets','mode_page0','mode10_page0'):
 for mps in (8,64):scenario('mbr16',mps,fault=fault)
for race in ('packet','completion','second','second_protect','sync','mode'):scenario('mbr16',64,race=race)
scenario('mbr16',64,wrap=True)
scenario('mbr16',8,fault='slow_write_packets',wrap=True)
scenario('mbr16',64,midnight=True)
scenario('mbr16',64,fault='long_sync',midnight=True)
scenario('mbr16',8,fault='slow_write_packets',midnight=True)
for cache in ('disabled','enabled','missing','unsupported','malformed','mode10_only','truncated','bad_length','descriptors','subpage','changed'):
 for mps in (8,64):scenario('gpt32',mps,fault='sync_unsupported',cache=cache)
scenario('gpt32',64,fault='sync_fail',cache='disabled')
print(f'PASS {n} writable driver cases: FAT16/32, GPT/MBR, packet sizes, far pointers, exact writes/readback, flush, no command replay, generation races')
