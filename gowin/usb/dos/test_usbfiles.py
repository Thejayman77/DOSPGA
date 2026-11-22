#!/usr/bin/env python3
"""Run actual 80186 USBFILES.COM with independent USB/DOS and disk fixtures."""
import struct,sys,zlib
from usbfiles_model import run

def w(b,o,v): struct.pack_into('<H',b,o,v)
def d(b,o,v): struct.pack_into('<I',b,o,v)
def q(b,o,v): struct.pack_into('<Q',b,o,v)
class Disk:
 def __init__(self,kind='gpt32',fault=None):
  self.last=199999; self.sectors={};self.kind=kind;self.fault=fault
  start=2048 if kind!='super16' else 0
  total=100000 if kind.endswith('32') else 12000
  fs32=kind.endswith('32'); reserved=32 if fs32 else 1; fatsz=800 if fs32 else 48
  rootsecs=0 if fs32 else 2; data=reserved+2*fatsz+rootsecs
  boot=bytearray(512);boot[:3]=b'\xeb\x3c\x90';boot[3:11]=b'MSDOS5.0'
  w(boot,11,512);boot[13]=1;w(boot,14,reserved);boot[16]=2;w(boot,17,0 if fs32 else 32)
  d(boot,32,total);w(boot,22,0 if fs32 else fatsz)
  if fs32:d(boot,36,fatsz);d(boot,44,2)
  boot[510:]=b'\x55\xaa';self.sectors[start]=boot
  fat=bytearray(512)
  if fs32:
   d(fat,0,0xffffff8);d(fat,4,0xffffffff);d(fat,8,0xfffffff);d(fat,12,7);d(fat,28,4);d(fat,16,0xfffffff)
  else:
   w(fat,0,0xfff8);w(fat,2,0xffff);w(fat,6,7);w(fat,14,4);w(fat,8,0xffff)
  self.sectors[start+reserved]=fat
  root=bytearray(512);root[:11]=b'HELLO   BIN';root[11]=0x20;w(root,26,3);d(root,28,1300)
  root[32:43]=b'EMPTY   TXT';root[43]=0x20
  root[64:75]=b'SUBDIR     ';root[75]=0x10;w(root,90,2)
  self.sectors[start+(data if fs32 else reserved+2*fatsz)]=root
  self.payload=bytes((i*37+11)&255 for i in range(1300))
  for i,c in enumerate((3,7,4)):
   self.sectors[start+data+c-2]=self.payload[i*512:(i+1)*512].ljust(512,b'\0')
  self.data=start+data;self.start=start
  if start:
   mbr=bytearray(512);mbr[510:]=b'\x55\xaa';mbr[450]=0xee if kind.startswith('gpt') else 0x0b if fs32 else 6
   d(mbr,454,1 if kind.startswith('gpt') else start);d(mbr,458,0xffffffff if kind.startswith('gpt') else total)
   self.sectors[0]=mbr
  if kind.startswith('gpt'):
   table=bytearray(16384)
   table[:16]=bytes.fromhex('a2a0d0ebe5b9334487c068b6b72699c7');table[16:32]=bytes(range(16))
   q(table,32,start);q(table,40,start+total-1)
   hdr=bytearray(512);hdr[:8]=b'EFI PART';d(hdr,8,0x10000);d(hdr,12,92)
   q(hdr,24,1);q(hdr,32,self.last);q(hdr,40,34);q(hdr,48,self.last-33)
   q(hdr,72,2);d(hdr,80,128);d(hdr,84,128);d(hdr,88,zlib.crc32(table));d(hdr,16,zlib.crc32(hdr[:92]))
   self.sectors[1]=hdr
   for i in range(32):self.sectors[2+i]=table[i*512:(i+1)*512]
   if fault=='header_crc':hdr[56]^=1
   if fault=='table_crc':self.sectors[2][16]^=1
  if fault=='bad_bpb':w(boot,11,4096)
  if fault=='truncated':
   (d if fs32 else w)(fat,12 if fs32 else 6,0xfffffff if fs32 else 0xffff)
  if fault=='cycle':
   (d if fs32 else w)(fat,16 if fs32 else 8,3)
  if fault=='reserved':
   (d if fs32 else w)(fat,12 if fs32 else 6,0xffffff0 if fs32 else 0xfff0)
  if fault=='bad_cluster':
   (d if fs32 else w)(fat,12 if fs32 else 6,1)
 def read(self,lba):return bytes(self.sectors.get(lba,bytes(512)))

def suite(binary):
 n=0
 for kind in ('gpt32','mbr32','mbr16','super16'):
  for mps in (8,64):
   disk=Disk(kind)
   for args in ('','HELLO.BIN','empty.txt','MISSING.BIN'):
    rc,out,data,deleted,reads,name=run(binary,mps,disk=disk,args=args)
    if args=='MISSING.BIN':assert rc==1 and 'not found' in out,(kind,args,out)
    else:
     assert rc==0,(kind,args,out)
     if args=='HELLO.BIN':assert data==disk.payload and name=='C:\\HELLO.BIN',(kind,len(data),out)
     elif args:assert data==b''
     else:assert 'HELLO' in out and 'Root listing complete' in out,out
    assert not deleted
    n+=1;print('PASS',kind,mps,args or 'list')
 for fault in ('header_crc','table_crc','bad_bpb','truncated','bad_cluster','cycle','reserved'):
  disk=Disk('gpt32',fault)
  rc,out,data,deleted,reads,name=run(binary,disk=disk,args='HELLO.BIN')
  assert rc==1,(fault,out)
  assert data==b'',(fault,data)
  assert deleted==(fault in ('truncated','bad_cluster','cycle','reserved')),(fault,deleted)
  n+=1;print('PASS fault',fault)
 for existing,dos_fault in ((True,None),(False,'full')):
  rc,out,data,deleted,reads,name=run(binary,disk=Disk(),args='HELLO.BIN',existing=existing,dos_fault=dos_fault)
  assert rc==1 and not data and deleted==(not existing),(existing,dos_fault,out)
  n+=1;print('PASS DOS',existing,dos_fault)
 for fault in ('nak','duplicate','maxlun_stall','short_data','bad_tag','bulk_stall','disconnect','timeout','residue','csw_stall','data_stall','response_timeout','data_timeout_once','data_crc_once','out_timeout_once','data_timeout_persistent','out_ack_lost','recovery_fail'):
  rc,out,data,deleted,reads,name=run(binary,disk=Disk(),args='HELLO.BIN',fault=fault)
  if fault=='response_timeout':
   assert 'USB transport failed: 0019' in out and '0020 0001 0025' in out and 'Mailbox command:' in out,out
  good=fault in ('nak','duplicate','maxlun_stall','csw_stall','data_stall','data_timeout_once','data_crc_once','out_timeout_once','out_ack_lost')
  assert rc==(0 if good else 1),(fault,out)
  assert data==(Disk().payload if good else b''),(fault,out)
  n+=1;print('PASS transport',fault)
 for name in ('CON','con.txt','PRN','AUX.BIN','NUL','COM1','COM9.TXT','LPT1','LPT9.BIN'):
  rc,out,data,deleted,reads,dest=run(binary,disk=Disk(),args=name)
  assert rc==1 and 'Usage:' in out and not data and not deleted,(name,out)
  n+=1
 # Relocate the partition above 16-bit LBA range and cross FAT-sector boundaries.
 for variant in ('high_lba','fat_sector','active_fat','efi_before_data'):
  disk=Disk('mbr32' if variant!='efi_before_data' else 'gpt32')
  if variant=='high_lba':
   delta=65536
   disk.sectors={k+delta if k>=disk.start else k:v for k,v in disk.sectors.items()}
   d(disk.sectors[0],454,disk.start+delta)
  elif variant=='fat_sector':
   root=disk.sectors[disk.data];w(root,26,131)
   fat2=bytearray(512);d(fat2,12,135);d(fat2,28,132);d(fat2,16,0xfffffff)
   disk.sectors[disk.start+33]=fat2
   for old,new in ((3,131),(7,135),(4,132)):
    disk.sectors[disk.data+new-2]=disk.sectors[disk.data+old-2]
  elif variant=='active_fat':
   w(disk.sectors[disk.start],40,0x81)
   disk.sectors[disk.start+832]=disk.sectors.pop(disk.start+32)
  else:
   table=bytearray().join(disk.sectors[2+i] for i in range(32))
   table[128:256]=table[:128]
   table[:16]=bytes.fromhex('28732ac11ff8d211ba4b00a0c93ec93b')
   # Invalid EFI volume must not prevent selecting the valid basic-data entry.
   q(table,32,34);q(table,40,100)
   hdr=disk.sectors[1];d(hdr,88,zlib.crc32(table));d(hdr,16,0);d(hdr,16,zlib.crc32(hdr[:92]))
   for i in range(32):disk.sectors[2+i]=table[i*512:(i+1)*512]
  rc,out,data,deleted,reads,name=run(binary,disk=disk,args='HELLO.BIN')
  assert rc==0 and data==disk.payload and not deleted,(variant,out)
  n+=1;print('PASS layout',variant)
 # Destination validation must reject corruption after successful DOS writes.
 for fault in ('corrupt','truncate','extend','reopen','read_error','close_read','short_reads'):
  disk=Disk()
  rc,out,data,deleted,reads,name=run(binary,disk=disk,args='HELLO.BIN',dos_fault=fault)
  if fault=='short_reads':
   assert rc==0 and data==disk.payload and not deleted and 'CRC32 verified' in out,(fault,out)
  else:
   assert rc==1 and deleted and not data and 'COPY PASS' not in out,(fault,out)
   if fault in ('corrupt','truncate','extend'): assert 'readback mismatch' in out,out
  n+=1;print('PASS destination verification',fault)
 # Cross the 16-bit size boundary and end with one partial sector.
 disk=Disk('mbr32')
 disk.payload=bytes((i*29+(i>>8))&255 for i in range(65537))
 d(disk.sectors[disk.data],28,len(disk.payload))
 count=(len(disk.payload)+511)//512
 for i in range(count):
  c=3+i
  fat_lba=disk.start+32+c//128
  if fat_lba not in disk.sectors: disk.sectors[fat_lba]=bytearray(512)
  d(disk.sectors[fat_lba],(c%128)*4,c+1 if i+1<count else 0xfffffff)
  disk.sectors[disk.data+c-2]=disk.payload[i*512:(i+1)*512].ljust(512,b'\0')
 rc,out,data,deleted,reads,name=run(binary,disk=disk,args='HELLO.BIN')
 assert rc==0 and data==disk.payload and not deleted and 'CRC32 verified' in out,out
 n+=1;print('PASS destination 65537-byte boundary')
 print(n,'cases passed')
if __name__=='__main__':suite(open(sys.argv[1],'rb').read())
