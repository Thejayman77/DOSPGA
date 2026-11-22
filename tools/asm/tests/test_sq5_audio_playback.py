"""Execute SQ5 driver hardware probe and 512-byte memory playback on Next186/DSP/DMA/PIC.
No game bytes stored. Ideal memory; no DOS file streaming or board timing."""
from pathlib import Path
import argparse, hashlib, subprocess, tempfile
root = Path(__file__).resolve().parents[3]
a = argparse.ArgumentParser()
a.add_argument('driver', type=Path)
a.add_argument('--dsp', type=Path, default=root/'rtl/sb_dsp_dma.v')
args = a.parse_args()
driver = args.driver.read_bytes()
# Entry dispatch and probe signatures guard against testing an unrelated layout.
assert hashlib.sha256(driver).hexdigest() == 'b1155643f5368025d9ba899c84c4f067cff5d5ef28efdf9dc8c5dc1bac522e1a'
asm = '''cpu 186
bits 16
org 0
cli
xor ax,ax
mov ds,ax
mov ss,ax
mov sp,0x7000
mov ax,0x1000
mov es,ax
mov dx,0x220
mov bp,2
again:
sti
mov dx,0x220
call 0x1000:0x169b
mov di,ax
or ax,ax
jnz fail
cmp byte [es:0x38],1
jne fail
cmp byte [es:0x4f],0
jne fail
dec bp
jnz again
; Exercise actual entry3 single-cycle playback and its installed ISR.
mov byte [es:0x54],1
mov si,0x7100
mov word [si],0
mov word [si+2],11025
mov word [si+4],0
mov word [si+6],0x2000
mov word [si+8],512
mov ax,3
call 0x1000:0
mov bx,16
next_wait:
mov cx,65535
wait_done:
cmp byte [es:0x54],1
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
$readmemh("program.hex",mem,0,PROGLAST);
$readmemh("driver.hex",mem,65536,65536+6515);
for(i=0;i<512;i=i+1)mem[20'h20000+i]=i&255;
mem[20'hffff0]=8'hea;mem[20'hffff1]=0;mem[20'hffff2]=0;mem[20'hffff3]=0;mem[20'hffff4]=0;
repeat(12)@(negedge clk);rst=0;
end
always @(posedge clk)if(!rst)begin
 if(req)begin
 if(transfers>=2)begin
  if(dmaaddr!==24'h020000+(transfers-2))$fatal(1,"sample address %h",dmaaddr);
  if(mem[dmaaddr]!==((transfers-2)&255))$fatal(1,"sample data");
 end
 transfers<=transfers+1;
 end
 if(ce&&inta)interrupts<=interrupts+1;
 if(ce&&mreq&&wr)begin mem[addr&20'hfffff]<=dout[7:0];if(wordio)mem[(addr+1)&20'hfffff]<=dout[15:8];end
 if(ce&&iorq&&wr&&pa==16'he0)begin
 if(pout!==16'h600d)$fatal(1,"Driver failed: result=%h DMA=%d IRQ=%d flag=%h",cpu.DI,transfers,interrupts,mem[20'h10045]);
 if(transfers!=514 || interrupts!=3)$fatal(1,"IRQ probe incomplete DMA=%d IRQ=%d",transfers,interrupts);
 if(unsupported || !dsp.speaker)$fatal(1,"unsupported command or speaker disabled");
 $display("PASS actual SQ5 AUDBLAST: twice executed reset/E0/version/DMA1/IRQ7/speaker probe; 512-byte playback/IRQ completion passed; file-streaming not tested");$finish;
 end
end
initial begin #100000000;$fatal(1,"timeout IP=%h",cpu.IP);end
endmodule
'''
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);(p/'program.asm').write_text(asm)
 subprocess.run(['/opt/homebrew/bin/nasm','-f','bin','-o',str(p/'program.bin'),str(p/'program.asm')],check=True)
 b=(p/'program.bin').read_bytes()
 for name,data in [('program',b),('driver',driver)]:
  (p/(name+'.hex')).write_text('\n'.join(f'{v:02x}' for v in data)+'\n')
 (p/'tb.v').write_text(tb.replace('PROGLAST',str(len(b)-1)))
 sources=[p/'tb.v',*sorted((root/'rtl/Next186').glob('Next186_*.v')),args.dsp,root/'rtl/dma8237_ch1.v',root/'rtl/PIC_8259.v']
 result=subprocess.run(['/opt/homebrew/bin/verilator','--binary','--timing','-Wno-fatal','--top-module','tb','--Mdir',str(p/'obj'),*map(str,sources)],capture_output=True,text=True)
 if result.returncode: raise RuntimeError(result.stdout+result.stderr)
 print('Driver SHA256:',hashlib.sha256(driver).hexdigest(),flush=True)
 subprocess.run([str(p/'obj/Vtb')],cwd=p,check=True,timeout=60)
