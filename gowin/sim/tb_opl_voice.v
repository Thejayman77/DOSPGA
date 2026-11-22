`timescale 1ns/1ps
// Unit check of the AUDTEST voice on the actual JTOPL2 core.
// SIMULATION initializes the core's free-running counters.
module tb_opl_voice;
parameter LOUD=1;
reg clk=0; always #12.345679 clk=~clk;
reg rst=1,cen=0; integer frac=0;
always @(posedge clk) begin cen<=0; if(frac+358>=4050)begin cen<=1;frac<=frac+358-4050;end else frac<=frac+358;end
reg [7:0]din=0;reg addr=0,cs=1,wr=1; wire signed [15:0]snd;wire sample;wire[7:0]dout;
jtopl2 dut(.rst(rst),.clk(clk),.cen(cen),.din(din),.dout(dout),.addr(addr),.cs_n(cs),.wr_n(wr),.irq_n(),.snd(snd),.sample(sample));
task put(input a,input[7:0]d);begin @(negedge clk);addr=a;din=d;cs=0;wr=0;@(negedge clk);cs=1;wr=1;end endtask
task regwr(input[7:0]r,input[7:0]d);begin put(0,r);repeat(240)@(negedge clk);put(1,d);repeat(1600)@(negedge clk);end endtask
integer i,peak=0,nonzero=0;
always @(posedge clk) if(!rst) begin if(snd>peak)peak=snd;if(snd< -peak)peak=-snd;if(snd!=0)nonzero=nonzero+1;end
initial begin repeat(2000)@(negedge clk);rst=0;
for(i=0;i<256;i=i+1)regwr(i,0);
regwr('h20,'h21);regwr('h23,'h21);regwr('h40,'h20);regwr('h43,LOUD ? 'h08 : 'h18);regwr('h60,'hf2);regwr('h63,'hf2);regwr('h80,'h24);regwr('h83,LOUD ? 'h04 : 'h24);regwr('hc0,0);regwr('ha0,'h57);regwr('hb0,'h31);
repeat(500000)@(negedge clk);
$display("OPL peak=%0d nonzero_clocks=%0d",peak,nonzero);if(peak==0 || (^snd === 1'bx))$fatal(1,"silent/unknown");$finish;end
endmodule
