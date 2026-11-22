"""Execute the assembled BIOS against an independent four-plane VGA model.
Checks live/inverted font vectors, colors, XOR, pages, clipping, TTY and text.
"""
from pathlib import Path
import struct, sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR, UC_HOOK_INSN, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE
from unicorn.x86_const import *
image=Path(sys.argv[1]).read_bytes()
font=Path(__file__).resolve().parents[3].joinpath('186Code/BIOS/fonts/graphics8x8.bin').read_bytes()
assert len(image)==16384
assert image[0x3a6e:0x3e6e]==font[:1024]
pattern=bytes.fromhex('fbfc1e566a401f80fc4f')
assert image.count(pattern)==1
entry=0xc000+image.index(pattern)
class Machine:
 def __init__(self):
  self.u=u=Uc(UC_ARCH_X86,UC_MODE_16);u.mem_map(0,0x200000);u.mem_write(0xfc000,image)
  self.gc=[0]*9;self.gc[8]=255;self.sc=[0]*5;self.sc[2]=15
  self.gi=self.si=0;self.latches=[0]*4;self.planes=[bytearray(65536) for _ in range(4)]
  self.writes=[];self.trace=False
  u.hook_add(UC_HOOK_INTR,self.interrupt)
  u.hook_add(UC_HOOK_INSN,self.input,None,1,0,UC_X86_INS_IN)
  u.hook_add(UC_HOOK_INSN,self.output,None,1,0,UC_X86_INS_OUT)
  u.hook_add(UC_HOOK_MEM_READ,self.read,None,0xa0000,0xaffff)
  u.hook_add(UC_HOOK_MEM_WRITE,self.write,None,0xa0000,0xbffff)
 def interrupt(self,u,num,_):
  assert num==0x10,num
  sp=u.reg_read(UC_X86_REG_SP);ss=u.reg_read(UC_X86_REG_SS)
  for val in (u.reg_read(UC_X86_REG_EFLAGS)&65535,u.reg_read(UC_X86_REG_CS),u.reg_read(UC_X86_REG_IP)):
   sp=(sp-2)&65535;u.mem_write(ss*16+sp,struct.pack('<H',val))
  u.reg_write(UC_X86_REG_SP,sp);u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_IP,entry)
 def input(self,u,port,size,_):
  if port==0x3ce:return self.gi
  if port==0x3cf:return self.gc[self.gi]
  if port==0x3c4:return self.si
  if port==0x3c5:return self.sc[self.si]
  return 8 if port==0x3da else 0
 def output(self,u,port,size,value,_):
  if port in (0x3ce,0x3c4):
   if port==0x3ce:self.gi=value&15
   else:self.si=value&7
   if size==2:self.output(u,port+1,1,value>>8,None)
  elif port==0x3cf and self.gi<len(self.gc):self.gc[self.gi]=value&255
  elif port==0x3c5 and self.si<len(self.sc):self.sc[self.si]=value&255
 def read(self,u,access,address,size,value,_):
  values=[]
  for i in range(size):
   off=address+i-0xa0000
   self.latches=[p[off] for p in self.planes]
   values.append(self.latches[self.gc[4]&3])
  u.mem_write(address,bytes(values))
 def write(self,u,access,address,size,value,_):
  if self.trace:self.writes.append((address,size))
  if address>=0xb0000:return
  for i in range(size):
   off=address+i-0xa0000;cpu=(value>>(8*i))&255;rot=self.gc[3]&7
   cpu=((cpu>>rot)|(cpu<<(8-rot)))&255
   for plane in range(4):
    if not self.sc[2]&(1<<plane):continue
    src=(255 if self.gc[0]&(1<<plane) else 0) if self.gc[1]&(1<<plane) else cpu
    old=self.latches[plane];op=(self.gc[3]>>3)&3
    val=(src,src&old,src|old,src^old)[op]
    self.planes[plane][off]=old if self.gc[5]&3==1 else (val&self.gc[8])|(old&(~self.gc[8]&255))
 def word(self,addr):return struct.unpack('<H',self.u.mem_read(addr,2))[0]
 def vector(self,n):
  off,seg=struct.unpack('<HH',self.u.mem_read(n*4,4));return seg*16+off
 def call(self,ax,bx=0,cx=0,dx=0,es=0x1234,bp=0x4567,preserve=False):
  u=self.u
  regs={UC_X86_REG_AX:ax,UC_X86_REG_BX:bx,UC_X86_REG_CX:cx,UC_X86_REG_DX:dx,
   UC_X86_REG_DS:0x2222,UC_X86_REG_ES:es,UC_X86_REG_BP:bp,UC_X86_REG_SI:0x3456,UC_X86_REG_DI:0x5678}
  for r,v in regs.items():u.reg_write(r,v)
  u.reg_write(UC_X86_REG_CS,0xf000);u.reg_write(UC_X86_REG_IP,entry)
  u.reg_write(UC_X86_REG_SS,0);u.reg_write(UC_X86_REG_SP,0x8000)
  u.mem_write(0x8000,struct.pack('<HHH',0x7000,0,0x202))
  u.emu_start(0xf0000+entry,0x7000,count=2000000)
  assert u.reg_read(UC_X86_REG_IP)==0x7000,'BIOS did not return'
  assert u.reg_read(UC_X86_REG_SP)==0x8006
  if preserve:
   for r,v in regs.items():assert u.reg_read(r)==v,('register',r,v,u.reg_read(r))
 def cursor(self,page,row,col):self.u.mem_write(0x450+page*2,bytes([col,row]))
 def expected(self,old,glyph,color,start,stride,height):
  ans=[bytearray(p) for p in old]
  for line,bits in enumerate(glyph[:height]):
   off=start+line*stride
   for plane in range(4):
    fg=bits if color&(1<<plane) else 0
    ans[plane][off]=(ans[plane][off]^fg) if color&128 else fg
  return ans
 def draw_check(self,ah,char,color,page,row,col,count=1,glyph=None):
  self.cursor(page,row,col);cursor=bytes(self.u.mem_read(0x450,16))
  width=self.word(0x44a);height=self.word(0x485);rows=self.u.mem_read(0x484,1)[0]+1
  base=page*self.word(0x44c)
  if glyph is None:
   ptr=self.vector(0x43)+char*height
   glyph=bytes(self.u.mem_read(ptr,height))
  expected=[bytearray(p) for p in self.planes]
  for cell in range(min(count,rows*width-row*width-col)):
   y,x=divmod(row*width+col+cell,width)
   expected=self.expected(expected,glyph,color,base+y*height*width+x,width,height)
  saved=(self.gc[:],self.sc[:],self.gi,self.si)
  self.trace=True;self.writes=[]
  self.call((ah<<8)|char,(page<<8)|color,count,preserve=True)
  self.trace=False
  assert self.planes==expected,('pixels',ah,char,color,page,row,col,count)
  assert (self.gc,self.sc,self.gi,self.si)==saved,'graphics state changed'
  assert bytes(self.u.mem_read(0x450,16))==cursor,'AH09/0A moved cursor'
  assert all(0xa0000<=addr<0xb0000 for addr,size in self.writes),'text-memory write in graphics mode'

 def scroll_check(self,ah,lines,color,top,left,bottom,right,page):
  self.u.mem_write(0x462,bytes([page]))
  stride=self.word(0x44a);height=self.word(0x485);rows=self.u.mem_read(0x484,1)[0]+1
  base=page*self.word(0x44c);old=[bytearray(p) for p in self.planes]
  expected=[bytearray(p) for p in old]
  if top<rows and left<stride:
   bottom=min(bottom,rows-1);right=min(right,stride-1)
   if bottom>=top and right>=left:
    shift=lines*height;pixels=(bottom-top+1)*height
    for y in range(top*height,(bottom+1)*height):
     source_y=y+(shift if ah==6 else -shift)
     copy=lines!=0 and top*height<=source_y<(bottom+1)*height
     for x in range(left,right+1):
      dst=base+y*stride+x
      for plane in range(4):
       expected[plane][dst]=old[plane][base+source_y*stride+x] if copy else (255 if color&(1<<plane) else 0)
  saved=(self.gc[:],self.sc[:],self.gi,self.si)
  cursor=bytes(self.u.mem_read(0x450,16));self.trace=True;self.writes=[]
  self.call((ah<<8)|lines,color<<8,(top<<8)|left,(bottom<<8)|right,preserve=True)
  self.trace=False
  assert self.planes==expected,('scroll pixels',ah,lines,color,top,left,bottom,right,page)
  assert (self.gc,self.sc,self.gi,self.si)==saved,'scroll changed graphics state'
  assert bytes(self.u.mem_read(0x450,16))==cursor,'scroll moved cursor'
  assert all(0xa0000<=addr<0xb0000 for addr,size in self.writes),'scroll touched text memory'


def main():
 n=0
 for mode,width,height_px,page_size,page in ((0xd,40,200,8192,1),(0xe,80,200,16384,1),(0x10,80,350,32768,1),(0x12,80,480,40960,0)):
  m=Machine();m.call(mode)
  assert m.word(0x44a)==width and m.word(0x485)==8
  assert m.word(0x44c)==page_size
  assert m.u.mem_read(0x484,1)[0]==height_px//8-1
  ptr=m.vector(0x43)
  assert 0xfc000<=ptr and ptr+2048<=0x100000
  assert bytes(m.u.mem_read(ptr,2048))==font
  assert m.vector(0x1f)==ptr+1024
  m.call(0x1130,0x0300)
  assert m.u.reg_read(UC_X86_REG_ES)*16+m.u.reg_read(UC_X86_REG_BP)==ptr
  # Non-default saved state exercises write-mode setup, plane mask and restore.
  m.gc=[5,3,6,0x1b,2,9,0,15,0x35];m.sc[2]=5;m.gi=4;m.si=1
  for p in range(4):m.planes[p][:]=bytes([0x96^(p*17)])*65536
  for color in (0,1,6,15,0x87):
   m.draw_check(9,ord('A'),color,page,2,3,count=3);n+=1
  m.draw_check(10,0xdb,12,page,4,5);n+=1
  m.draw_check(9,ord('B'),14,page,5,width-1,count=3);n+=1
  # Clipped at page bottom, and zero count does nothing.
  m.draw_check(9,ord('C'),7,page,height_px//8-1,width-1,count=4);n+=1
  m.draw_check(9,ord('C'),7,page,1,2,count=0);n+=1
  # AGI-style redirection to inverted RAM glyphs must take effect immediately.
  inverted=bytes(x^255 for x in font);m.u.mem_write(0x60000,inverted)
  m.u.mem_write(0x43*4,struct.pack('<HH',0,0x6000))
  m.draw_check(9,ord('A'),15,page,7,2,count=2);n+=1
  # Planar extended characters must ignore an unrelated INT1F vector.
  m.u.mem_write(0x61000,bytes([0x55])*1024)
  m.u.mem_write(0x1f*4,struct.pack('<HH',0,0x6100))
  m.draw_check(9,0x80,9,page,8,2);n+=1
  # TTY must keep BL foreground and advance the active-page cursor.
  m.u.mem_write(0x462,bytes([page]));m.cursor(page,9,2)
  old=[bytearray(p) for p in m.planes]
  glyph=inverted[ord('A')*8:ord('A')*8+8]
  expected=m.expected(old,glyph,10,page*page_size+9*8*width+2,width,8)
  m.call(0x0e41,10)
  assert m.planes==expected,('TTY color',mode)
  assert bytes(m.u.mem_read(0x450+page*2,2))==bytes([3,9]);n+=1
  # AX1121 custom-height font and zero-height rejection use real BIOS dispatch.
  custom=bytes((i*19+3)&255 for i in range(256*14))
  m.u.mem_write(0x62000,custom)
  m.call(0x1121,cx=14,es=0x6200,bp=0)
  assert m.word(0x485)==14 and m.vector(0x43)==0x62000
  m.draw_check(9,ord('Q'),11,0,2,3,glyph=custom[ord('Q')*14:ord('Q')*14+14]);n+=1
  m.call(0x1121,cx=0,es=0x6300,bp=0)
  assert m.word(0x485)==14 and m.vector(0x43)==0x62000;n+=1
  print(f'PASS planar mode {mode:02X}: fonts, pixels, XOR, state, page, repeats/wrap/clip, inverted/extended RAM fonts, TTY')
 # Text mode remains text memory, including AH0A preserving attributes.
 m=Machine();m.call(3);assert m.word(0x485)==16
 m.cursor(0,1,2);m.call(0x0941,0x1e,2,preserve=True)
 assert bytes(m.u.mem_read(0xb8000+164,4))==b'A\x1eA\x1e'
 m.call(0x0a42,0,1,preserve=True);assert bytes(m.u.mem_read(0xb8000+164,2))==b'B\x1e'
 print(f'PASS {n} planar cases plus text-mode regression; conventional FA6E font preserved')

 scroll_cases=0
 for mode,width,rows,page in ((0xd,40,25,1),(0xe,80,25,1),(0x10,80,43,1),(0x12,80,60,0)):
  m=Machine();m.call(mode)
  m.gc=[5,3,6,0x1b,2,9,0,15,0x35];m.sc[2]=5;m.gi=4;m.si=1
  for ah,lines,color,rect in [(6,0,15,(0,0,0,width-1)),(6,0,0,(22,0,24,39)),
      (6,0,4,(5,7,5,7)),(6,1,3,(3,4,8,17)),(7,1,10,(3,4,8,17)),
      (6,3,0,(3,4,8,17)),(7,3,15,(3,4,8,17)),(7,0,6,(1,2,4,13)),
      (6,255,1,(1,2,4,13)),(7,255,2,(1,2,4,13)),(6,0,0,(8,9,3,4)),
      (6,0,7,(rows-1,width-2,255,255)),(6,1,15,(rows,0,255,255))]:
   for plane in range(4):m.planes[plane][:]=bytes(((i*13+(i//width)*7+plane*51)&255) for i in range(65536))
   m.scroll_check(ah,lines,color,*rect,page);scroll_cases+=1
  # TTY newline at bottom must scroll active planar page with black fill.
  for plane in range(4):m.planes[plane][:]=bytes(((i*11+plane*37)&255) for i in range(65536))
  m.u.mem_write(0x462,bytes([page]));m.cursor(page,rows-1,5)
  old=[bytearray(p) for p in m.planes];expected=[bytearray(p) for p in old];base=page*m.word(0x44c)
  for plane in range(4):
   expected[plane][base:base+(rows-1)*8*width]=old[plane][base+8*width:base+rows*8*width]
   expected[plane][base+(rows-1)*8*width:base+rows*8*width]=bytes(8*width)
  m.call(0x0e0a,9)
  assert m.planes==expected,('TTY scroll',mode)
  assert bytes(m.u.mem_read(0x450+page*2,2))==bytes([5,rows-1]);scroll_cases+=1
  print(f'PASS mode {mode:02X} clear/scroll rectangles, overlap directions, clipping, active page, state preservation and TTY bottom scrolling')
 print(f'PASS {scroll_cases} planar clear/scroll cases')

if __name__ == "__main__":
 main()
