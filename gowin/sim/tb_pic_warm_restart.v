`timescale 1ns/1ps
module tb_pic_warm_restart;
 reg clk=0;always #5 clk=~clk;
 reg RST=1,CS=0,A=0,WR=0,slave=0,IACK=0;reg[7:0]din=0,I=0;
 wire[7:0]dout,ivect;wire INT;
 PIC_8259 d(.clk(clk),.RST(RST),.CS(CS),.A(A),.WR(WR),.slave(slave),.IACK(IACK),.din(din),.I(I),.dout(dout),.ivect(ivect),.INT(INT));
 task wr(input a,input[7:0]v);begin @(negedge clk);A=a;din=v;CS=1;WR=1;@(negedge clk);CS=0;WR=0;end endtask
 task accept(input[7:0]v);begin wait(INT);@(negedge clk);if(ivect!==v)$fatal(1,"vector %h != %h",ivect,v);IACK=1;@(negedge clk);IACK=0;end endtask
 initial begin
  repeat(3)@(negedge clk);RST=0;
  wr(1,0);I=128;accept(15);I=0;
  repeat(5)@(negedge clk);I=2;accept(9);I=0;
  // Ctrl-Alt-Delete abandons nested keyboard and audio handlers.
  // Current BIOS only masks then unmasks the PIC during warm POST.
  wr(1,255);repeat(5)@(negedge clk);wr(1,0);
  I=128;repeat(8)@(negedge clk);
  if(INT)$fatal(1,"expected stale ISR to block new audio IRQ");
  wr(0,8'h0b);A=0;#1;
  if(dout!==8'h82)$fatal(1,"expected stale keyboard+audio ISR, got %h",dout);
  // Timer polling can clear keyboard ISR while audio remains stranded.
  wr(0,8'h20);A=0;#1;
  if(dout!==8'h80)$fatal(1,"expected stranded audio ISR, got %h",dout);
  repeat(8)@(negedge clk);if(INT)$fatal(1,"audio unexpectedly unblocked");
  // New boot cleanup: mask both controllers and drain all ISR levels.
  wr(1,255);slave=1;wr(1,255);slave=0;
  repeat(8)begin slave=1;wr(0,8'h20);slave=0;wr(0,8'h20);end
  A=0;#1;if(dout!==0)$fatal(1,"startup left stale ISR %h",dout);
  wr(1,0);accept(15);
  $display("PASS warm restart cleanup: warm mask/unmask retains nested keyboard/audio ISR; keyboard EOI alone leaves audio blocked");$finish;
 end
 initial begin #10000 $fatal(1,"timeout");end
endmodule
