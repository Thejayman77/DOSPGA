`timescale 1ns/1ps
module tb_pic_cascade;
 reg clk=0;always #5 clk=~clk;
 reg RST=1,CS=0,A=0,WR=0,slave=0,IACK=0;reg[7:0]din=0,I=0;
 wire[7:0]dout,ivect;wire INT;
 PIC_8259 d(.clk(clk),.RST(RST),.CS(CS),.A(A),.WR(WR),.slave(slave),.IACK(IACK),.din(din),.I(I),.dout(dout),.ivect(ivect),.INT(INT));
 task wr(input s,input a,input[7:0]v);begin @(negedge clk);slave=s;A=a;din=v;CS=1;WR=1;@(negedge clk);CS=0;WR=0;end endtask
 task accept(input[7:0]v);integer n;begin
 n=0;while(!INT && n<20)begin @(negedge clk);n=n+1;end
 if(!INT)$fatal(1,"missing vector %h",v);
 @(negedge clk);if(ivect!==v)$fatal(1,"vector %h != %h",ivect,v);IACK=1;@(negedge clk);IACK=0;
 end endtask
 task edge_irq(input[7:0]bits);begin @(negedge clk);I=bits;repeat(5)@(negedge clk);I=0;repeat(4)@(negedge clk);end endtask
 task pulse(input[7:0]bits,input[7:0]v);begin edge_irq(bits);accept(v);end endtask
 task quiet;begin repeat(6)@(negedge clk);if(INT)$fatal(1,"interrupt leaked: %h",ivect);end endtask
 task state(input s,input[7:0]expected);begin wr(s,0,8'h0b);#1;if(dout!==expected)$fatal(1,"ISR slave=%b expected%h got%h",s,expected,dout);end endtask
 task restart;begin RST=1;I=0;repeat(3)@(negedge clk);RST=0;wr(0,1,0);wr(1,1,0);end endtask
 integer order,k;
 reg[7:0]bits,vec,smask;
 initial begin
 // Every slave source nested in sound; either EOI order must retain IRQ7.
 for(k=2;k<=5;k=k+1)begin
 case(k)2:begin vec=8'h70;smask=1;end 3:begin vec=8'h74;smask=16;end 4:begin vec=8'h76;smask=64;end 5:begin vec=8'h77;smask=128;end endcase
 for(order=0;order<2;order=order+1)begin
 restart;bits=1<<k;pulse(8'h80,8'h0f);pulse(bits,vec);
 state(0,8'h84);state(1,smask);
 edge_irq(8'h80);quiet;
 if(order==0)begin wr(1,0,8'h20);state(0,8'h84);wr(0,0,8'h20);end
 else begin wr(0,0,8'h20);state(1,smask);wr(1,0,8'h20);end
 state(0,8'h80);state(1,0);quiet;
 wr(0,0,8'h20);accept(8'h0f);state(0,8'h80);
 end end
 // Timer/keyboard may preempt the cascade. Normal fully nested mode blocks
 // other slave requests until master's cascade EOI, even a higher slave IRQ.
 restart;pulse(8'h80,8'h0f);pulse(8'h08,8'h74);
 pulse(8'h02,8'h09);pulse(8'h01,8'h08);state(0,8'h87);
 wr(0,0,8'h20);state(0,8'h86);wr(0,0,8'h20);state(0,8'h84);
 edge_irq(8'h04);quiet;wr(1,0,8'h20);quiet;wr(0,0,8'h20);accept(8'h70);
 state(0,8'h84);state(1,1);
 // Specific master EOI must name the hardware IRQ, not highest ISR bit.
 restart;pulse(8'h80,8'h0f);pulse(8'h01,8'h08);
 wr(0,0,8'h67);state(0,1);wr(0,0,8'h63);state(0,1);wr(0,0,8'h60);state(0,0);
 restart;pulse(8'h80,8'h0f);pulse(8'h08,8'h74);
 wr(1,0,8'h60);state(1,16); // wrong slave target is a no-op
 wr(1,0,8'h64);state(1,0);state(0,8'h84);
 wr(0,0,8'h62);state(0,8'h80);wr(0,0,8'h67);state(0,0);
 // Mask master cascade: request remains visible/pending but not delivered.
 restart;wr(0,1,4);edge_irq(8'h08);quiet;
 wr(0,0,8'h0a);#1;if(dout!==4)$fatal(1,"master IRR omitted cascade");
 wr(1,0,8'h0a);#1;if(dout!==16)$fatal(1,"slave pending bit lost");
 wr(0,1,0);accept(8'h74);
 // Read-selection commands must not affect the other controller.
 wr(0,0,8'h0b);wr(1,0,8'h0a);slave=0;#1;if(dout!==4)$fatal(1,"OCW3 read selectors coupled");
 slave=1;#1;if(dout!==0)$fatal(1,"slave IRR unexpectedly ISR");
 // Slave mask prevents cascade request until unmasked; preserve pending edge.
 restart;wr(1,1,16);edge_irq(8'h08);quiet;
 wr(0,0,8'h0a);#1;if(dout!==0)$fatal(1,"masked slave asserts cascade");
 wr(1,1,0);accept(8'h74);
 // Abandoned cascaded/nested state is drained by existing warm-boot EOIs.
 pulse(8'h02,8'h09);pulse(8'h01,8'h08);wr(0,1,255);wr(1,1,255);
 repeat(8)begin wr(1,0,8'h20);wr(0,0,8'h20);end
 state(0,0);state(1,0);wr(0,1,0);wr(1,1,0);pulse(8'h80,8'h0f);
 $display("PASS PIC cascade: four slave IRQs, both EOI orders, nested sound/timer/keyboard, specific EOI, masks, independent readback and warm cleanup");$finish;
 end
 initial begin #100000;$fatal(1,"watchdog");end
endmodule
