"""Execute SQ4 driver buffered SOL playback on Next186/DSP/DMA/PIC.
Uses a minimal DOS read/absolute-seek shim and ideal memory, not the game interpreter
or real disk/cache timing. Optional --audio tests first uncompressed SOL resource.
No game bytes stored in the repository."""
from pathlib import Path
import argparse, hashlib, subprocess, tempfile, struct
root = Path(__file__).resolve().parents[3]
a = argparse.ArgumentParser()
a.add_argument('driver', type=Path)
a.add_argument('--audio', type=Path, help='Optional RESOURCE.AUD; test first uncompressed 8-bit SOL resource')
a.add_argument('--monitor', action='store_true', help='Chain the real SQ4MON IRQ observer during playback')
a.add_argument('--single-cycle-diagnostic', action='store_true', help='Change only auto-init capability flag assignment to zero; test the driver single-cycle path')
a.add_argument('--dsp', type=Path, default=root/'rtl/sb_dsp_dma.v')
args = a.parse_args()
driver = args.driver.read_bytes()
if args.audio:
 raw=args.audio.read_bytes()
 assert raw[:6]==bytes.fromhex('8d0b534f4c00') and raw[8]==0
 sample_len=int.from_bytes(raw[9:13],'little')
 assert 0<sample_len<0x40000
 audio=raw[:13+sample_len]
 assert len(audio)==13+sample_len
else:
 sample_len=40000
 audio=bytes.fromhex('8d0b534f4c00112b00')+sample_len.to_bytes(4,'little')+bytes((i*13+(i//256)*17)&255 for i in range(sample_len))
# Entry dispatch and probe signatures guard against testing an unrelated layout.
assert hashlib.sha256(driver).hexdigest() == '6b9b70acc50743a9594071285d9fe94156dbc601d7215ea4243a8f8fe17c1a9b'
if args.single_cycle_diagnostic:
 assert driver[0x2035:0x203b]==bytes.fromhex('2ec6064b0001')
 patched=bytearray(driver);patched[0x203a]=0;driver=bytes(patched)
asm = '''cpu 186
bits 16
org 0x1000
cli
xor ax,ax
mov ds,ax
mov ss,ax
mov sp,0x7000
mov ax,0x1000
mov es,ax
mov word [0x84],dos21
mov word [0x86],0
mov si,0x7100
xor ax,ax
sti
call 0x1000:0
or ax,ax
jz fail
mov dx,0x1000
mov es,dx
cmp byte [es:0x57],7
jne fail
mov si,0x7100
mov word [si],0
mov word [si+2],0xffff
mov word [si+4],0
mov word [si+6],0
mov word [si+8],SAMPLELOW
mov word [si+10],SAMPLEHIGH
mov word [si+12],0
mov word [si+14],0x2000
mov word [si+16],32768
mov word [si+18],0
mov ax,9
call 0x1000:0
mov ax,11
call 0x1000:0
mov bx,1024
next_wait:
mov cx,65535
wait_done:
push bx
push cx
mov ax,1
call 0x1000:0
mov si,0x7400
mov ax,13
call 0x1000:0
pop cx
pop bx
mov dx,0x1000
mov es,dx
cmp byte [es:0x67],1
je playback_done
loop wait_done
dec bx
jnz next_wait
jmp fail
playback_done:
mov ax,0x600d
jmp done
fail: mov ax,0xbad
done: mov dx,0xe0
out dx,ax
hlt
; Minimal DOS file read/absolute seek shim, backed by a synthetic SOL file.
; No interpreter or real disk timing is modeled.
dos21:
push bp
mov bp,sp
and word [ss:bp+6],0xfffe
cmp ah,0x62
je psp
cmp ah,0x34
je indos
cmp ax,0x5d06
je criterr
cmp ah,0x42
je seek
cmp ah,0x3f
je read
dos_fail:
mov ax,0xbad
out 0xe0,ax
hlt
psp:
mov bx,0x8000
pop bp
iret
indos:
push ax
xor ax,ax
mov es,ax
pop ax
mov bx,0x7200
pop bp
iret
criterr:
xor ax,ax
mov ds,ax
mov si,0x7200
pop bp
iret
seek:
cmp al,0
jne dos_fail
mov [cs:filepos],dx
mov [cs:filepos+2],cx
mov ax,dx
mov dx,cx
pop bp
iret
read:
push ds
push es
push si
push di
push cx
mov ax,ds
mov es,ax
mov di,dx
mov ax,[cs:filepos+2]
push cx
mov cl,12
shl ax,cl
pop cx
add ax,0x3000
mov ds,ax
mov si,[cs:filepos]
cld
jcxz read_done
read_byte:
movsb
or si,si
jnz read_next
mov ax,ds
add ax,0x1000
mov ds,ax
inc word [cs:filepos+2]
read_next:
loop read_byte
read_done:
mov [cs:filepos],si
pop ax
pop di
pop si
pop es
pop ds
pop bp
iret
filepos dd 0
'''
# No interpretation of the game's detection logic: execute its actual bytes.
tb = r'''
`timescale 1ns/1ps
module tb;
reg clk=0,rst=1,ce=0;always #5 clk=~clk;
always @(negedge clk)ce<=~ce;
reg [7:0] mem[0:1048575];
wire [20:0] addr,ia;wire [15:0] pa,dout,pout,din;
wire mreq,iorq,wr,wordio,halt,inta,intr;
wire [47:0] instr={mem[(ia+5)&20'hfffff],mem[(ia+4)&20'hfffff],mem[(ia+3)&20'hfffff],mem[(ia+2)&20'hfffff],mem[(ia+1)&20'hfffff],mem[ia&20'hfffff]};
wire sbsel=pa[15:4]==12'h022;
wire dmasel=!wordio && (pa==2 || pa==3 || (pa>=8 && pa<=15) || pa==16'h83);
wire picsel=(pa==16'h20 || pa==16'h21 || pa==16'ha0 || pa==16'ha1);
wire [7:0] sbdata,dmadata,picdata,ivect;
wire signed [15:0] pcm;wire unsupported,drq,irq,req;
wire [23:0] dmaaddr;
assign din=inta ? {8'b0,ivect} : iorq ? {8'b0,(sbsel ? sbdata : dmasel ? dmadata : picsel ? picdata : 8'b0)} : {mem[(addr+1)&20'hfffff],mem[addr&20'hfffff]};
Next186_CPU cpu(.CLK(clk),.CE(ce),.RST(rst),.INTR(intr),.NMI(1'b0),.FAKE286(1'b0),.ADDR(addr),.PORT_ADDR(pa),.DIN(din),.DOUT(dout),.POUT(pout),.MREQ(mreq),.IORQ(iorq),.WR(wr),.WORD(wordio),.IADDR(ia),.INSTR(instr),.HALT(halt),.INTA(inta));
sb_dsp_dma #(.CPU_HZ(40500000)) dsp(.clk(clk),.reset(rst),.io_wr(ce&&iorq&&wr&&sbsel&&!wordio),.io_rd(ce&&iorq&&!wr&&sbsel&&!wordio),.port_offset(pa[3:0]),.din(pout[7:0]),.dout(sbdata),.pcm(pcm),.unsupported(unsupported),.drq(drq),.dma_ack(req),.dma_data(mem[dmaaddr&20'hfffff]),.irq(irq));
dma8237_ch1 dma(.clk(clk),.reset(rst),.io_wr(ce&&iorq&&wr&&dmasel),.io_rd(ce&&iorq&&!wr&&dmasel),.port(pa[7:0]),.din(pout[7:0]),.dout(dmadata),.drq(drq),.req(req),.address(dmaaddr),.ack(req));
PIC_8259 pic(.clk(clk),.RST(rst),.CS(ce&&iorq&&picsel),.A(pa[0]),.WR(wr),.din(pout[7:0]),.slave(pa[7]),.dout(picdata),.ivect(ivect),.INT(intr),.IACK(inta&&ce),.I({irq,7'b0}));
integer i, transfers=0, interrupts=0;
initial begin
for(i=0;i<1048576;i=i+1)mem[i]=0;
MONINIT
mem[20'h8002c]=0;mem[20'h8002d]=8'h90;
$readmemh("env.hex",mem,589824,589824+ENVLAST);
$readmemh("program.hex",mem,4096,PROGLAST);
$readmemh("driver.hex",mem,65536,65536+8748);
$readmemh("audio.hex",mem,196608,196608+AUDLAST);
mem[20'hffff0]=8'hea;mem[20'hffff1]=0;mem[20'hffff2]=8'h10;mem[20'hffff3]=0;mem[20'hffff4]=0;
repeat(12)@(negedge clk);rst=0;
end
always @(posedge clk)if(!rst)begin
 if(req)begin
 if(SINGLEMODE && dsp.auto_mode)$fatal(1,"diagnostic unexpectedly used auto-init");
 if(transfers<SAMPLELEN)begin
  if(mem[dmaaddr]!==mem[20'h3000d+transfers])$fatal(1,"stream sample %d addr=%h data=%h",transfers,dmaaddr,mem[dmaaddr]);
 end
 transfers<=transfers+1;
 end
 if(ce&&inta)interrupts<=interrupts+1;
 if(ce&&mreq&&wr)begin mem[addr&20'hfffff]<=dout[7:0];if(wordio)mem[(addr+1)&20'hfffff]<=dout[15:8];end
 if(ce&&iorq&&wr&&pa==16'he0)begin
 if(pout!==16'h600d)$fatal(1,"Driver failed: result=%h DMA=%d IRQ=%d flag=%h",cpu.DI,transfers,interrupts,mem[20'h10067]);
 if(transfers<SAMPLELEN || interrupts<2)$fatal(1,"IRQ probe incomplete DMA=%d IRQ=%d",transfers,interrupts);
 MONCHECK
 if(unsupported || 1'b0)$fatal(1,"unsupported command or speaker disabled");
 $display("PASS actual SQ4 AUDBLAST full init and buffered SOL playback: DMA=%d IRQ=%d",transfers,interrupts);$finish;
 end
end
initial begin #3000000000;$fatal(1,"timeout IP=%h",cpu.IP);end
endmodule
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp)
 moninit='';moncheck=''
 if args.monitor:
  monsrc=(root/'gowin/audio/dos/sq4mon.asm').read_text()+'\ndw timer,old1c,records\n'
  (p/'mon.asm').write_text(monsrc)
  subprocess.run(['/opt/homebrew/bin/nasm','-f','bin',str(p/'mon.asm'),'-o',str(p/'mon.com')],check=True)
  mon=(p/'mon.com').read_bytes();timer,old1c,records=struct.unpack('<3H',mon[-6:])
  (p/'monitor.hex').write_text('\n'.join(f'{v:02x}' for v in mon)+'\n')
  asm=asm.replace('mov bx,1024',f'mov ax,0xc100\nmov es,ax\nmov word [es:{old1c}],monitor_return\nmov word [es:{old1c+2}],0\npushf\ncall 0xc100:{timer}\nmov bx,1024')
  asm+='\nmonitor_return: iret\n'
  moninit=f'$readmemh("monitor.hex",mem,{0xc1100},{0xc1100+len(mon)-1});'
  moncheck=f'if ({{mem[{0xc1000+records+5}],mem[{0xc1000+records+4}]}} != interrupts) $fatal(1,"monitor missed IRQs");'
 (p/'program.asm').write_text(asm.replace('SAMPLELOW',str(sample_len&65535)).replace('SAMPLEHIGH',str(sample_len>>16)))
 subprocess.run(['/opt/homebrew/bin/nasm','-f','bin','-o',str(p/'program.bin'),str(p/'program.asm')],check=True)
 b=(p/'program.bin').read_bytes()
 for name,data in [('program',b),('driver',driver),('audio',audio),('env',b'BLASTER=A220 I7 D1 H5 P330\0\0')]:
  (p/(name+'.hex')).write_text('\n'.join(f'{v:02x}' for v in data)+'\n')
 (p/'tb.v').write_text(tb.replace('MONINIT',moninit).replace('MONCHECK',moncheck).replace('PROGLAST',str(4096+len(b)-1)).replace('AUDLAST',str(len(audio)-1)).replace('SAMPLELEN',str(sample_len)).replace('SINGLEMODE',str(int(args.single_cycle_diagnostic))).replace('ENVLAST',str(len(b'BLASTER=A220 I7 D1 H5 P330\0\0')-1)))
 sources=[p/'tb.v',*sorted((root/'rtl/Next186').glob('Next186_*.v')),args.dsp,root/'rtl/dma8237_ch1.v',root/'rtl/PIC_8259.v']
 result=subprocess.run(['/opt/homebrew/bin/verilator','--binary','--timing','-Wno-fatal','--top-module','tb','--Mdir',str(p/'obj'),*map(str,sources)],capture_output=True,text=True)
 if result.returncode: raise RuntimeError(result.stdout+result.stderr)
 print('Driver SHA256:',hashlib.sha256(driver).hexdigest(), 'single-cycle diagnostic:', args.single_cycle_diagnostic,flush=True)
 subprocess.run([str(p/'obj/Vtb')],cwd=p,check=True,timeout=200)
