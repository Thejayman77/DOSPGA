`timescale 1ns/1ps
module tb_pin_trace;
 reg clk=0;always #10 clk=~clk;
 reg rst=1,arm=0,trigger=0;reg [1:0] pins=2;
 reg [9:0] read_index=0;wire [15:0] read_word,status;
 usb_pin_trace dut(.*);
 reg [1:0] prev0=2,prev1=2;reg [1:0] expected[0:8191];integer observed=0,cycle=0,i,j,round_no;
 reg [15:0] want;
 always @(negedge clk)begin cycle=cycle+1;pins=(cycle^(cycle>>3))&3;end
 always @(posedge clk)begin
 if(dut.active && !rst && !arm)begin expected[observed]=prev1;observed=observed+1;end
 prev1=prev0;prev0=pins;
 end
 initial begin
 repeat(5)@(negedge clk);rst=0;trigger=1;repeat(4)@(negedge clk);trigger=0;
 if(status!==16'ha800)$fatal(1,"unarmed trigger captured");
 for(round_no=0;round_no<2;round_no=round_no+1)begin
 observed=0;arm=1;@(negedge clk);arm=0;repeat(4)@(negedge clk);
 if(status!==16'ha801)$fatal(1,"arm state");
 trigger=1;@(negedge clk);trigger=0;
 wait(status==16'ha804);@(negedge clk);
 if(observed!=8192)$fatal(1,"sample count %0d",observed);
 // Triggers after completion must not overwrite the capture.
 trigger=1;repeat(4)@(negedge clk);trigger=0;
 for(i=0;i<1024;i=i+1)begin
 read_index=i;repeat(2)@(negedge clk);want=0;
 for(j=0;j<8;j=j+1)want[j*2+:2]=expected[i*8+j];
 if(read_word!==want)$fatal(1,"sample packing/read word%0d got%h expected%h",i,read_word,want);
 end
 end
 rst=1;@(negedge clk);if(status!==16'ha800)$fatal(1,"reset state");
 $display("PASS pin trace: unarmed isolation,8192 samples,two-stage input sync,packing,freeze,rearm,reset");$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
