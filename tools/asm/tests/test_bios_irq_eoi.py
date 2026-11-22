"""BIOS default hardware-IRQ handlers (INT 0Ch/0Fh/76h/77h) on Next186 CPU RTL +
production PIC_8259 + production sb_dsp_dma.

Executes the assembled BIOS_JSJ handler bytes at their real F000 addresses.
Cases: (1) stale IRQ7 - DSP raises IRQ, line acknowledged/dropped before the CPU
takes it (PIC keeps the edge-latched request), delivered to the BIOS INT 0Fh;
(2-4) COM1 IR4, IDE IR14, IR15 into the BIOS handlers; (5) withdrawn request
(spurious vector 0Fh with nothing in service); (6) a later SB IRQ still reaches
a driver handler. After every case master+slave ISR must be zero and OCW3 must
be back on IRR reads.
--defint points the vectors at the old bare-IRET defint instead: negative
control, must FAIL (IRQ7 stays in service)."""
from pathlib import Path
import argparse, re, subprocess, tempfile
root = Path(__file__).resolve().parents[3]
a = argparse.ArgumentParser()
a.add_argument('--defint', action='store_true', help='negative control: vectors -> bare IRET defint')
args = a.parse_args()
bios_dir = root/'186Code/BIOS'
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    (p/'wrap.asm').write_text(f'OPTION NOKEYWORD:<PAUSE>\ninclude {bios_dir/"BIOS_JSJ.asm"}\n')
    r = subprocess.run([str(root/'tools/asm/bin/jwasm'), '-q', '-bin', '-Fo', str(p/'bios.com'),
                        f'-Fl={p/"bios.lst"}', f'-Fw={p/"w.err"}', str(p/'wrap.asm')],
                       cwd=bios_dir, capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stdout + r.stderr)
    bios = (p/'bios.com').read_bytes(); assert len(bios) == 16384
    shipped = (bios_dir/'BIOS_JSJ.com').read_bytes()
    assert bios == shipped, 'BIOS_JSJ.com is stale: run tools/asm/build_bios.sh'
    lst = (p/'bios.lst').read_text(errors='replace')
    def sym(name):
        m = re.search(r'^\s*' + name + r'\s[ .]*\s(?:P|L) Near\s+([0-9A-F]{4})', lst, re.M) or \
            re.search(r'^\s*' + name + r'\s[ .]*\sL Near\s+([0-9A-F]{4})h', lst, re.M)
        assert m, name
        return int(m.group(1), 16)
    names = ['jsj_irq4', 'jsj_irq7', 'jsj_irq14', 'jsj_irq15']
    addr = {n: sym(n) for n in names}
    defint = sym('defint')
    if args.defint: addr = {n: defint for n in names}
    asm = f'''bits 16
org 0x1000
cli
xor ax,ax
mov ds,ax
mov ss,ax
mov sp,0x0f00
mov word [0x0f*4],{addr['jsj_irq7']}
mov word [0x0f*4+2],0xf000
mov word [0x0c*4],{addr['jsj_irq4']}
mov word [0x0c*4+2],0xf000
mov word [0x76*4],{addr['jsj_irq14']}
mov word [0x76*4+2],0xf000
mov word [0x77*4],{addr['jsj_irq15']}
mov word [0x77*4+2],0xf000
xor al,al
out 0x21,al
out 0xa1,al
; case 1: stale IRQ7, DSP line dropped before the CPU takes it
mov dx,0x22c
mov al,0xf2
out dx,al
mov dx,0x22e
in al,dx
mov ax,0x1234
sti
nop
nop
nop
nop
cli
cmp ax,0x1234
jne fail
call report
; cases 2-4: COM1 (I6 -> 0Ch), IDE0 (I4 -> 76h), IDE1 (I5 -> 77h)
mov al,0x40
call pulse
call report
mov al,0x10
call pulse
call report
mov al,0x20
call pulse
call report
; case 5: INT latched for IRQ7, then masked before acknowledge -> vector 0Fh, nothing in service
mov dx,0x22c
mov al,0xf2
out dx,al
mov dx,0x22e
in al,dx
nop
nop
mov al,0x80
out 0x21,al
sti
nop
nop
nop
nop
cli
call report
; case 6: a driver owns INT 0Fh; IRQ7 must still be deliverable
mov word [0x0f*4],drv
mov word [0x0f*4+2],0
xor al,al
out 0x21,al
mov dx,0x22c
mov al,0xf2
out dx,al
sti
mov cx,400
spin: loop spin
cli
cmp word [count],0
je fail
call report
mov ax,0x600d
out 0xe0,ax
hlt
fail:
mov ax,0x0bad
out 0xe0,ax
hlt
drv:
push ax
push dx
inc word [cs:count]
mov dx,0x22e
in al,dx
mov al,0x20
out 0x20,al
pop dx
pop ax
iret
pulse:
out 0xe4,al
xor al,al
out 0xe4,al
sti
nop
nop
nop
nop
cli
ret
report:
out 0xe6,al
mov al,0x0b
out 0x20,al
out 0xa0,al
in al,0x20
mov ah,al
in al,0xa0
out 0xe2,ax
mov al,0x0a
out 0x20,al
out 0xa0,al
ret
count dw 0
'''
    (p/'prog.asm').write_text(asm)
    subprocess.run(['/opt/homebrew/bin/nasm', '-f', 'bin', '-o', str(p/'prog.bin'), str(p/'prog.asm')], check=True)
    prog = (p/'prog.bin').read_bytes()
    (p/'prog.hex').write_text('\n'.join(f'{v:02x}' for v in prog) + '\n')
    (p/'bios.hex').write_text('\n'.join(f'{v:02x}' for v in bios) + '\n')
    tb = r'''
`timescale 1ns/1ps
module tb;
reg clk=0,rst=1,ce=0;always #5 clk=~clk;
always @(negedge clk)ce<=~ce;
reg [7:0] mem[0:1048575];
reg [6:0] src=0;
wire [20:0] addr,ia;wire [15:0] pa,dout,pout,din;
wire mreq,iorq,wr,wordio,halt,inta,intr;
wire [47:0] instr={mem[(ia+5)&20'hfffff],mem[(ia+4)&20'hfffff],mem[(ia+3)&20'hfffff],mem[(ia+2)&20'hfffff],mem[(ia+1)&20'hfffff],mem[ia&20'hfffff]};
wire sbsel=pa[15:4]==12'h022;
wire picsel=(pa==16'h20 || pa==16'h21 || pa==16'ha0 || pa==16'ha1);
wire [7:0] sbdata,picdata,ivect;
wire signed [15:0] pcm;wire unsupported,drq,irq;
assign din=inta ? {8'b0,ivect} : iorq ? {8'b0,(sbsel ? sbdata : picsel ? picdata : 8'b0)} : {mem[(addr+1)&20'hfffff],mem[addr&20'hfffff]};
Next186_CPU cpu(.CLK(clk),.CE(ce),.RST(rst),.INTR(intr),.NMI(1'b0),.FAKE286(1'b0),.ADDR(addr),.PORT_ADDR(pa),.DIN(din),.DOUT(dout),.POUT(pout),.MREQ(mreq),.IORQ(iorq),.WR(wr),.WORD(wordio),.IADDR(ia),.INSTR(instr),.HALT(halt),.INTA(inta));
sb_dsp_dma #(.CPU_HZ(40500000)) dsp(.clk(clk),.reset(rst),.io_wr(ce&&iorq&&wr&&sbsel&&!wordio),.io_rd(ce&&iorq&&!wr&&sbsel&&!wordio),.port_offset(pa[3:0]),.din(pout[7:0]),.dout(sbdata),.pcm(pcm),.unsupported(unsupported),.drq(drq),.dma_ack(1'b0),.dma_data(8'h80),.irq(irq));
PIC_8259 pic(.clk(clk),.RST(rst),.CS(ce&&iorq&&picsel),.A(pa[0]),.WR(wr),.din(pout[7:0]),.slave(pa[7]),.dout(picdata),.ivect(ivect),.INT(intr),.IACK(inta&&ce),.I({irq,src}));
integer i, reports=0, bios_irq7=0, v0c=0, v76=0, v77=0, v0f=0, spurious=0;
initial begin
for(i=0;i<1048576;i=i+1)mem[i]=0;
$readmemh("bios.hex",mem,20'hfc000,20'hfffff);
$readmemh("prog.hex",mem,4096,PROGLAST);
mem[20'hffff0]=8'hea;mem[20'hffff1]=0;mem[20'hffff2]=8'h10;mem[20'hffff3]=0;mem[20'hffff4]=0;
repeat(12)@(negedge clk);rst=0;
end
always @(posedge clk)if(!rst)begin
 if(ce&&inta&&pic.INT&&pic.IRQ==8'h00)spurious<=spurious+1;
 if(ce&&inta)case(ivect)8'h0c:v0c<=v0c+1;8'h76:v76<=v76+1;8'h77:v77<=v77+1;8'h0f:v0f<=v0f+1;default:;endcase
 if(ce&&mreq&&wr)begin mem[addr&20'hfffff]<=dout[7:0];if(wordio)mem[(addr+1)&20'hfffff]<=dout[15:8];end
 if(ce&&iorq&&wr&&pa==16'he4)src<=pout[6:0];
 if(ce&&iorq&&wr&&pa==16'he6)begin
  if(pic.RIS_m!==1'b0 || pic.RIS_s!==1'b0)$fatal(1,"FAIL report %0d: OCW3 left on ISR reads",reports);
 end
 if(ce&&iorq&&wr&&pa==16'he2)begin
  $display("report %0d: master ISR %h slave ISR %h (ISR=%b cascade=%b)",reports+1,pout[15:8],pout[7:0],pic.ISR,pic.cascade_ISR);
  if(pout!==16'h0000 || pic.ISR!==8'h00 || pic.cascade_ISR!==1'b0)$fatal(1,"FAIL case %0d: level left in service",reports+1);
  reports<=reports+1;
 end
 if(ce&&iorq&&wr&&pa==16'he0)begin
  if(pout!==16'h600d)$fatal(1,"FAIL program result %h",pout);
  if(reports!=6)$fatal(1,"FAIL reports=%0d",reports);
  if(v0c!=1||v76!=1||v77!=1||v0f<3||spurious!=1)$fatal(1,"FAIL vectors 0C=%0d 76=%0d 77=%0d 0F=%0d spurious=%0d",v0c,v76,v77,v0f,spurious);
  $display("PASS BIOS IRQ EOI handlers: 6 cases, vectors 0C=%0d 76=%0d 77=%0d 0F=%0d, withdrawn-request acks=%0d",v0c,v76,v77,v0f,spurious);$finish;
 end
end
initial begin #20000000;$fatal(1,"timeout IP=%h",cpu.IP);end
endmodule
'''.replace('PROGLAST', str(4096 + len(prog) - 1))
    (p/'tb.v').write_text(tb)
    sources = [p/'tb.v', *sorted((root/'rtl/Next186').glob('Next186_*.v')), root/'rtl/sb_dsp_dma.v', root/'rtl/PIC_8259.v']
    r = subprocess.run(['/opt/homebrew/bin/verilator', '--binary', '--timing', '-Wno-fatal', '--top-module', 'tb',
                        '--Mdir', str(p/'obj'), *map(str, sources)], capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stdout + r.stderr)
    r = subprocess.run([str(p/'obj/Vtb')], cwd=p, capture_output=True, text=True)
    print(f'handlers: ' + ' '.join(f'{n}=F000:{v:04X}' for n, v in addr.items()))
    print(r.stdout.strip()); print(r.stderr.strip()) if r.returncode else None
    raise SystemExit(r.returncode)
