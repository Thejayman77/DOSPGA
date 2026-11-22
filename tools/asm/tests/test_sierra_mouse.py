"""Exercise actual PQ1 keyboard code and BIOS mouse ISR on production CPU/8042/PIC.
External game bytes are never bundled. The callback checks raw BIOS arguments
and rejects reentry; it is not the full CuteMouse driver. Ideal memory omits
board bus/cache stalls. --timer forces IRQ0 during an extended mouse callback.
"""
from pathlib import Path
import argparse, struct, subprocess, tempfile
root=Path(__file__).resolve().parents[3]
a=argparse.ArgumentParser()
a.add_argument('bios',type=Path)
a.add_argument('keyboard',type=Path)
a.add_argument('--timer',action='store_true')
a.add_argument('--controller',type=Path,default=root/'rtl/KB_8042.v')
args=a.parse_args()
bios=args.bios.read_bytes();driver=args.keyboard.read_bytes()
assert driver[0x163:0x165]==bytes.fromhex('e460')
assert driver[0x185:0x18b]==bytes.fromhex('9c2eff1e7a00')
entries={}
for n in (8,9,0x15,0x16,0x74):
 sig=b'\xc7\x06'+struct.pack('<H',n*4)
 assert bios.count(sig)==1,(n,bios.count(sig))
 entries[n]=struct.unpack_from('<H',bios,bios.index(sig)+4)[0]
asm="""cpu 186
bits 16
org 0x1000
cli
xor ax,ax
mov ds,ax
mov es,ax
mov ss,ax
mov sp,0x7000
mov word [0x41a],0x1e
mov word [0x41c],0x1e
mov word [0x480],0x1e
mov word [0x482],0x3e
mov byte [0x496],0x10
mov byte [0x410],4
mov bx,callback
mov ax,0xc207
int 0x15
jc bad
; Standard restart pointer must not disturb private mouse state.
mov word [0x467],0xffff
mov word [0x469],0xffff
mov word [0x70],noop
mov word [0x72],0
mov al,0x60
out 0x64,al
mov al,0
out 0x60,al
mov al,0xd4
out 0x64,al
mov al,0xf4
out 0x60,al
ack:
in al,0x64
test al,1
jz ack
in al,0x60
; Interrupt each packet position with a real BIOS Get Type command.
; Both motion bytes are FA, so a stale byte must not impersonate an ACK.
xor di,di
command_case:
mov ax,di
out 0xe3,ax
mov bp,di
partial:
call available
test bp,bp
jz identify
int 0x74
dec bp
jmp partial
identify:
mov ax,0xc204
int 0x15
jc bad
cmp bh,0
jne bad
in al,0x64
test al,1
jnz bad
inc di
cmp di,3
jb command_case
mov word [0x54],noop
mov word [0x56],0
; Drain pending ACK edge before unmasking.
mov cx,100
settle: loop settle
mov al,0x20
out 0xa0,al
out 0x20,al
mov al,0x60
out 0x64,al
mov al,3
out 0x60,al
mov al,0
out 0x21,al
out 0xa1,al
out 0xe1,al
sti
waitdone: cmp word [0x8000],2
jb waitdone
mov ax,0x600d
out 0xe0,ax
hlt
available:
in al,0x64
and al,0x21
cmp al,0x21
jne available
ret
noop: iret
callback:
push bp
mov bp,sp
inc word [cs:0x8002]
cmp word [cs:0x8002],1
jne bad
mov ax,[ss:bp+12]
mov ah,[ss:bp+10]
out 0xe2,ax
TIMERDELAY
cmp word [ss:bp+8],0xfe
jne bad
inc word [cs:0x8000]
dec word [cs:0x8002]
pop bp
retf
bad: mov ax,0xbad
out 0xe0,ax
hlt
"""
tb=r'''
`timescale 1ns/1ps
module tb;
reg clk=0,rst=1,ce=0;always #5 clk=~clk;
always @(negedge clk)ce<=~ce;
reg [7:0] mem[0:1048575];
wire [20:0] addr,ia;wire [15:0] pa,dout,pout,din;
wire mreq,iorq,wr,wordio,halt,inta,intr;
wire [47:0] instr={mem[(ia+5)&20'hfffff],mem[(ia+4)&20'hfffff],mem[(ia+3)&20'hfffff],mem[(ia+2)&20'hfffff],mem[(ia+1)&20'hfffff],mem[ia&20'hfffff]};
wire ksel=pa==16'h60 || pa==16'h64;
wire picsel=pa==16'h20 || pa==16'h21 || pa==16'ha0 || pa==16'ha1;
wire [7:0] kd,pd,ivect;wire ki,mi,mready,kready;
reg [23:0] mr=0;reg mv=0;reg [63:0] kr=0;reg kv=0;reg ti=0;
assign din=inta ? {8'b0,ivect} : iorq ? {8'b0,(ksel?kd:picsel?pd:8'b0)} : {mem[(addr+1)&20'hfffff],mem[addr&20'hfffff]};
Next186_CPU cpu(.CLK(clk),.CE(ce),.RST(rst),.INTR(intr),.NMI(1'b0),.FAKE286(1'b0),.ADDR(addr),.PORT_ADDR(pa),.DIN(din),.DOUT(dout),.POUT(pout),.MREQ(mreq),.IORQ(iorq),.WR(wr),.WORD(wordio),.IADDR(ia),.INSTR(instr),.HALT(halt),.INTA(inta));

KB_Mouse_8042 kb(.clk(clk),.usb_reset(rst),.usb_mouse_report(mr),.usb_mouse_valid(mv),.usb_mouse_ready(mready),.usb_report(kr),.usb_valid(kv),.usb_ready(kready),.usb_leds(),.CS(ce&&iorq&&ksel),.WR(wr),.cmd(pa[2]),.din(pout[7:0]),.dout(kd),.I_KB(ki),.I_MOUSE(mi),.CPU_RST(),.PS2_CLK1_I(1'b1),.PS2_CLK2_I(1'b1),.PS2_DATA1_I(1'b1),.PS2_DATA2_I(1'b1),.PS2_CLK1_O(),.PS2_CLK2_O(),.PS2_DATA1_O(),.PS2_DATA2_O());
PIC_8259 pic(.clk(clk),.RST(rst),.CS(ce&&iorq&&picsel),.A(pa[0]),.WR(wr),.din(pout[7:0]),.slave(pa[7]),.dout(pd),.ivect(ivect),.INT(intr),.IACK(inta&&ce),.I({4'b0,mi,1'b0,ki,ti}));
integer command_cases=0; reg command_report=0;
integer i, callbacks=0, timer_irqs=0; reg armed=0; integer reads=0;
initial begin
for(i=0;i<1048576;i=i+1)mem[i]=0;
$readmemh("program.hex",mem,4096,4096+PROGLAST);
$readmemh("driver.hex",mem,65536,65536+DRIVERLAST);
$readmemh("bios.hex",mem,20'hfc000,20'hfffff);
VECTORS
mem[20'hffff0]=8'hea;mem[20'hffff1]=0;mem[20'hffff2]=8'h10;mem[20'hffff3]=0;mem[20'hffff4]=0;
repeat(12)@(negedge clk);rst=0;
end
always @(posedge clk)if(!rst)begin
 if(ce&&inta&&ivect==8'h08)timer_irqs<=timer_irqs+1;
 if(ce&&mreq&&wr)begin mem[addr&20'hfffff]<=dout[7:0];if(wordio)mem[(addr+1)&20'hfffff]<=dout[15:8];end
 if(ce&&iorq&&wr&&pa==16'he1)armed<=1;
 if(ce&&iorq&&wr&&pa==16'he3)begin command_report<=!command_report;command_cases<=command_cases+1;end
 if(ce&&iorq&&!wr&&pa==16'h60&&armed)begin
 $display("READ60 %02x aux=%b IP=%h",kd,kb.MOBF,cpu.IP);reads<=reads+1;
 end
 if(ce&&iorq&&wr&&pa==16'he2)begin
 $display("CALLBACK %04x",pout);callbacks<=callbacks+1;
 if(pout!==16'h0328)$fatal(1,"corrupt callback packet: %h",pout);
 end
 if(ce&&iorq&&wr&&pa==16'he0)begin
 if(pout!==16'h600d || callbacks!=2 || timer_irqs!=TIMERCOUNT || command_cases!=3)$fatal(1,"incomplete: AX=%h callbacks=%d",pout,callbacks);
 $display("PASS actual BIOS + Next186/8042/PIC: three command interruptions with FA motion; two intact, non-reentrant mouse callbacks (timer IRQs=%0d)",timer_irqs);$finish;
 end
end
initial begin
 repeat(3)begin
 @(command_report);@(negedge clk);while(!mready)@(negedge clk);
 mr=24'h06fa00;mv=1;@(negedge clk);mv=0;
 end
 wait(armed);
 // Keyboard IRQ hook consumes its byte, then the mouse becomes pending
 // before the chained BIOS reads port 60h a second time.
 @(negedge clk);while(!kready)@(negedge clk);kr=64'h0000000000040000;kv=1;
 @(negedge clk);kv=0;
 wait(ce&&iorq&&!wr&&pa==16'h60);
 @(negedge clk);mr=24'h020300;mv=1;
 @(negedge clk);while(!mready)@(negedge clk);mv=0;
 repeat(500000)@(negedge clk);
 mr=24'h020300;mv=1;@(negedge clk);while(!mready)@(negedge clk);mv=0;
end
initial begin #100000000;$fatal(1,"timeout IP=%h callbacks=%d counter=%d size=%h ptr=%h%h%h%h",cpu.IP,callbacks,mem[20'h467],mem[20'h468],mem[20'h4a4],mem[20'h4a3],mem[20'h4a2],mem[20'h4a1]);end
endmodule
'''

if args.timer:
 asm=asm.replace('TIMERDELAY','push cx\npush dx\nmov dx,8\nouter: mov cx,0xffff\ndelay: loop delay\ndec dx\njnz outer\npop dx\npop cx')
 start=tb.index(' // Keyboard IRQ hook')
 end=tb.index('end\ninitial begin #100000000',start)
 tb=tb[:start]+"""
 @(negedge clk);mr=24'h020300;mv=1;@(negedge clk);mv=0;
 wait(callbacks==1);
 @(negedge clk);mr=24'h020300;mv=1;@(negedge clk);mv=0;
 wait(mi);
 @(negedge clk);ti=1;repeat(12)@(negedge clk);ti=0;
"""+tb[end:]
else:
 asm=asm.replace('TIMERDELAY','')
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);(p/'program.asm').write_text(asm)
 subprocess.run(['/opt/homebrew/bin/nasm','-f','bin','-o',str(p/'program.bin'),str(p/'program.asm')],check=True)
 b=(p/'program.bin').read_bytes()
 for name,data in [('program',b),('driver',driver),('bios',bios)]:
  (p/(name+'.hex')).write_text('\n'.join(f'{v:02x}' for v in data)+'\n')
 vectors=[]
 for n,off in entries.items():
  seg=0xf000
  if n==9:off,seg=0x15b,0x1000
  for j,v in enumerate(struct.pack('<HH',off,seg)):vectors.append(f"mem[{n*4+j}]=8'h{v:02x};")
 for j,v in enumerate(struct.pack('<HH',entries[9],0xf000)):vectors.append(f"mem[{0x1007a+j}]=8'h{v:02x};")
 (p/'tb.v').write_text(tb.replace('PROGLAST',str(len(b)-1)).replace('DRIVERLAST',str(len(driver)-1)).replace('VECTORS','\n'.join(vectors)).replace('TIMERCOUNT',str(int(args.timer))))
 sources=[p/'tb.v',*sorted((root/'rtl/Next186').glob('Next186_*.v')),args.controller,root/'rtl/PIC_8259.v',root/'gowin/usb/rtl/usb_legacy_keyboard.v',root/'gowin/usb/rtl/usb_legacy_mouse.v']
 result=subprocess.run(['/opt/homebrew/bin/verilator','--binary','--timing','-DGW_USB_PROBE','-Wno-fatal','--top-module','tb','--Mdir',str(p/'obj'),*map(str,sources)],capture_output=True,text=True)
 if result.returncode:raise RuntimeError(result.stdout+result.stderr)
 subprocess.run([str(p/'obj/Vtb')],cwd=p,check=True,timeout=60)
