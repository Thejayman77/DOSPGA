`timescale 1ns/1ps
module tb_pic_sb;
 reg clk=0;always #5 clk=~clk;
 reg RST=1,CS=0,A=0,WR=0,slave=0,IACK=0;reg[7:0]din=0,I=0;
 wire[7:0]dout,ivect;wire INT;
 PIC_8259 d(.clk(clk),.RST(RST),.CS(CS),.A(A),.WR(WR),.slave(slave),.IACK(IACK),.din(din),.I(I),.dout(dout),.ivect(ivect),.INT(INT));
 task wr(input a,input[7:0]v);begin @(negedge clk);A=a;din=v;CS=1;WR=1;@(negedge clk);CS=0;WR=0;end endtask
 task accept(input[7:0]v);begin wait(INT);@(negedge clk);if(ivect!==v)$fatal(1,"vector %h != %h",ivect,v);IACK=1;@(negedge clk);IACK=0;end endtask
 initial begin
  repeat(3)@(negedge clk);RST=0;
  I=128;repeat(5)@(negedge clk);if(INT)$fatal(1,"mask ignored");
  wr(1,8'h7e);accept(15);
  wr(0,8'h0b);A=0;#1;if(dout!==128)$fatal(1,"ISR %h",dout);
  I=0;repeat(5)@(negedge clk);I=128;repeat(5)@(negedge clk);if(INT)$fatal(1,"missing EOI not respected");
  I=129;accept(8);wr(0,8'h20);repeat(5)@(negedge clk);if(INT)$fatal(1,"EOI cleared IRQ7 before timer");
  wr(0,8'h20);accept(15);I=0;wr(0,8'h20);
  $display("PASS PIC IRQ7: masking, pending edge, vector, ISR, timer preemption, ordered EOI");$finish;
 end
 initial begin #10000 $fatal(1,"timeout");end
endmodule
