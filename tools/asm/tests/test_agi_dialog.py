"""Replay supplied SQ1/SQ2 AGI dialog glyph routines through the real BIOS.
Usage: python test_agi_dialog.py BIOS.com TestGames
Requires Unicorn. Uses the games' own loaders; no game bytes are bundled.
Checks normal/inverted glyph pixels and INT43 restoration in EGA mode0D.
"""
from pathlib import Path
import hashlib,importlib.util,struct,sys
from unicorn import Uc,UC_ARCH_X86,UC_MODE_16
from unicorn.x86_const import *
helper=Path(__file__).with_name('test_graphics_text.py')
spec=importlib.util.spec_from_file_location('graphics_model',helper)
model=importlib.util.module_from_spec(spec);spec.loader.exec_module(model)
root=Path(sys.argv[2])

def decode(game,loadername):
 loader=(game/loadername).read_bytes();raw=(game/'AGI').read_bytes()
 assert loader[0x7fc:0x800]==bytes.fromhex('8b1e7303'),'unsupported loader'
 u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x100000)
 u.mem_write(0x10100,loader);u.mem_write(0x20000,raw)
 u.mem_write(0x10371,struct.pack('<HH',0x2000,(len(raw)+15)//16))
 for reg,val in [(UC_X86_REG_CS,0x1000),(UC_X86_REG_DS,0x1000),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x8000)]:u.reg_write(reg,val)
 u.mem_write(0x8000,struct.pack('<H',0x7000))
 u.emu_start(0x108fc,0x17000,count=2000000)
 assert u.reg_read(UC_X86_REG_IP)==0x7000
 exe=bytes(u.mem_read(0x20000,len(raw)));assert exe[:2]==b'MZ'
 h=struct.unpack_from('<14H',exe);code=bytearray(exe[h[4]*16:]);base=0x2000
 assert code[0x29f6:0x29fe]==bytes.fromhex('5657558bec83ec02')
 for i in range(h[3]):
  off,seg=struct.unpack_from('<HH',exe,h[12]+4*i);a=seg*16+off
  struct.pack_into('<H',code,a,(struct.unpack_from('<H',code,a)[0]+base)&65535)
 return bytes(code)

for name,loader,dsrel,modeoff,stateoff,glyphoff in [
 ('sq1','SQ.COM',0x9f5,0x1128,0x174d,0xe9e),
 ('sq2','SIERRA.COM',0xa01,0x1130,0x1757,0xea6)]:
 game=root/name;code=decode(game,loader);base=0x2000;ds=base+dsrel
 print(name,'AGI SHA256',hashlib.sha256((game/'AGI').read_bytes()).hexdigest())
 for inverted in [False,True]:
  for ch in b'Ag ?':
   m=model.Machine();m.call(0xd);u=m.u;u.mem_write(base*16,code)
   u.mem_write(ds*16,(game/'AGIDATA.OVL').read_bytes())
   for off,val in [(modeoff,3),(stateoff,0),(0x5d1,0x8f if inverted else 15),(glyphoff-2,0)]:u.mem_write(ds*16+off,struct.pack('<H',val))
   m.cursor(0,7,2);before=[bytearray(x) for x in m.planes];vector=bytes(u.mem_read(0x10c,4))
   for reg,val in [(UC_X86_REG_CS,base),(UC_X86_REG_DS,ds),(UC_X86_REG_ES,ds),(UC_X86_REG_SS,0),(UC_X86_REG_SP,0x8000),(UC_X86_REG_EFLAGS,0x202)]:u.reg_write(reg,val)
   u.mem_write(0x8000,struct.pack('<HH',0x7000,ch))
   u.emu_start(base*16+0x29f6,base*16+0x7000,count=100000)
   assert u.reg_read(UC_X86_REG_IP)==0x7000
   glyph=bytes(x^(255 if inverted else 0) for x in model.font[ch*8:ch*8+8])
   if inverted:assert bytes(u.mem_read(ds*16+glyphoff,8))==glyph,'game generated wrong glyph'
   expected=m.expected(before,glyph,15,7*8*40+2,40,8)
   assert m.planes==expected,(name,chr(ch),'inverted' if inverted else 'normal','wrong dialog pixels')
   assert bytes(u.mem_read(0x10c,4))==vector,'font pointer not restored'
 print('PASS',name,'actual interpreter: four normal and four inverted glyphs; pixels and vector restoration')
