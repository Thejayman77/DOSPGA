"""Execute REP INSB/OUTSB on the actual Next186 core and USB mailbox RTL.
The test uses an ideal instruction/data memory and the production SoC decode;
CPU enable alternates as on the board. Mailbox RAM keeps its real latency.
"""
from pathlib import Path
import re,subprocess,tempfile
root=Path(__file__).resolve().parents[3]
asm='''cpu 186
bits 16
org 0
cli
cld
xor ax,ax
mov ds,ax
mov es,ax
mov ss,ax
mov sp,0x7000
mov dx,0x27e
in ax,dx
cmp ax,0xe003
jne fail
'''
for count in (0,1,13,31,64,512,515):
 for start in (0,509):
  # Fill >512 intentionally wraps; input must match the final mailbox image.
  asm+=f'''
mov dx,0x276
mov ax,{start}
out dx,ax
mov si,0x8000
mov cx,{count}
mov dx,0x278
rep outsb
cmp si,0x8000+{count}
jne fail
cmp cx,0
jne fail
mov dx,0x276
in ax,dx
cmp ax,({start}+{count}) & 511
jne fail
mov ax,{start}
out dx,ax
; Byte access to the pointer register must be ignored.
mov al,99
out dx,al
mov di,0x9001
mov cx,{count}
mov dx,0x278
rep insb
cmp di,0x9001+{count}
jne fail
cmp cx,0
jne fail
'''
  if count:
   asm+='mov si,0x8000\nmov di,0x9001\n'
   if count>512:
    asm+='add si,512\nmov cx,3\nrepe cmpsb\njne fail\nmov si,0x8003\n'
   asm+=f'mov cx,{count-3 if count>512 else count}\nrepe cmpsb\njne fail\n'
asm+='''
; Legacy word accesses still transfer exactly one low byte each.
mov dx,0x276
xor ax,ax
out dx,ax
mov dx,0x278
mov ax,0xab34
out dx,ax
mov ax,0xcd56
out dx,ax
mov dx,0x276
xor ax,ax
out dx,ax
mov dx,0x278
in ax,dx
cmp ax,0x34
jne fail
in ax,dx
cmp ax,0x56
jne fail
mov ax,0x600d
jmp done
fail: mov ax,0xbad
 done: mov dx,0xe0
out dx,ax
hlt
'''
asm=asm.replace('jne fail', 'je short $+5\njmp near fail')
expr=re.search(r'wire usb_storage_sel=(.*);', (root/'rtl/ddr_186.v').read_text())[1]
tb=r'''
`timescale 1ns/1ps
module tb;
reg clk=0,uclk=0,rst=1,ce=0;always #5 clk=~clk;always #7 uclk=~uclk;
always @(negedge clk)ce<=~ce;
wire [20:0] addr,ia;wire [15:0] PORT_ADDR,dout,pout,din,rdata;
wire mreq,iorq,wr,WORD,halt;
reg [7:0] mem[0:65535];wire [47:0] instr={mem[(ia+5)&16'hffff],mem[(ia+4)&16'hffff],mem[(ia+3)&16'hffff],mem[(ia+2)&16'hffff],mem[(ia+1)&16'hffff],mem[ia&16'hffff]};
wire sel=DECODE;
assign din=iorq?(sel?rdata:16'b0):{mem[(addr+1)&16'hffff],mem[addr&16'hffff]};
Next186_CPU cpu(.CLK(clk),.CE(ce),.RST(rst),.INTR(1'b0),.NMI(1'b0),.FAKE286(1'b0),.ADDR(addr),.PORT_ADDR(PORT_ADDR),.DIN(din),.DOUT(dout),.POUT(pout),.MREQ(mreq),.IORQ(iorq),.WR(wr),.WORD(WORD),.IADDR(ia),.INSTR(instr),.HALT(halt));
usb_storage_cpu usb(.rst(rst),.cclk(clk),.uclk(uclk),.io_addr(PORT_ADDR[4:1]),.io_wdata(pout),.io_rdata(rdata),.io_read(ce&&iorq&&!wr&&sel),.io_write(ce&&iorq&&wr&&sel),.accept(1'b0),.finish(1'b0),.cancel(1'b0),.usb_result(32'b0),.ubuf_addr(9'b0),.ubuf_write(1'b0),.ubuf_wdata(8'b0));
integer i;
initial begin
for(i=0;i<65536;i=i+1)mem[i]=0;
$readmemh("program.hex",mem,0,PROGLAST);
mem[16'hfff0]=8'hea;mem[16'hfff1]=0;mem[16'hfff2]=0;mem[16'hfff3]=0;mem[16'hfff4]=0;
for(i=0;i<1024;i=i+1)mem[16'h8000+i]=(i*37+(i>>8)*19)^8'hc7;
repeat(12)@(negedge clk);rst=0;
end
always @(posedge clk)if(ce&&!rst)begin
 if(mreq&&wr)begin mem[addr&16'hffff]<=dout[7:0];if(WORD)mem[(addr+1)&16'hffff]<=dout[15:8];end
 if(iorq&&wr&&PORT_ADDR==16'he0)begin
 if(pout!==16'h600d)$fatal(1,"CPU string I/O failed at IP %h SI %h DI %h AX %h",cpu.IP,cpu.SI,cpu.DI,cpu.AX);
 $display("PASS Next186 REP byte I/O: zero/odd/packet/sector lengths, wrap, SI/DI/CX, ignored byte register writes, legacy word data");$finish;
 end
end
initial begin #3000000;$fatal(1,"timeout IP=%h",cpu.IP);end
endmodule
'''.replace('DECODE',expr)
with tempfile.TemporaryDirectory() as tmp:
 p=Path(tmp);(p/'program.asm').write_text(asm)
 subprocess.run(['/opt/homebrew/bin/nasm','-f','bin','-o',str(p/'program.bin'),str(p/'program.asm')],check=True)
 b=(p/'program.bin').read_bytes();(p/'program.hex').write_text('\n'.join(f'{v:02x}' for v in b)+'\n');(p/'tb.v').write_text(tb.replace('PROGLAST',str(len(b)-1)))
 sources=[p/'tb.v',*sorted((root/'rtl/Next186').glob('Next186_*.v')),*[root/'gowin/usb/rtl'/s for s in ('usb_storage_cpu.v','usb_storage_mailbox.v')]]
 build=subprocess.run(['/opt/homebrew/bin/verilator','--binary','--timing','-Wno-fatal','--top-module','tb','--Mdir',str(p/'obj'),*map(str,sources)],capture_output=True,text=True)
 if build.returncode: raise RuntimeError(build.stdout+build.stderr)
 subprocess.run([str(p/'obj/Vtb')],cwd=p,check=True,timeout=30)
