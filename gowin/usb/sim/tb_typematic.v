`timescale 1ns/1ps
module tb_typematic;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,rv=0,cv=0,rd=0;reg [63:0] report=0;reg [7:0] command=0;
 wire [2:0] unused_leds;wire ready,dv;wire [7:0] data;
 integer cycles=0,t0,t1,t2;
 always @(posedge clk)cycles<=cycles+1;
 usb_legacy_keyboard #(.CLK_HZ(240000)) dut(clk,reset,rv,report,ready,cv,command,rd,data,dv,unused_leds);
 task cmd(input [7:0] v);begin
 @(negedge clk);command=v;cv=1;@(negedge clk);cv=0;get(8'hfa);
 end endtask
 task send(input [63:0] v);begin
 @(negedge clk);while(!ready)@(negedge clk);report=v;rv=1;
 @(negedge clk);rv=0;
 end endtask
 task get(input [7:0] expected);integer n;begin
 n=0;while(!dv && n<300000)begin @(negedge clk);n=n+1;end
 if(!dv || data!==expected)$fatal(1,"expected %x got %x valid %b",expected,data,dv);
 @(negedge clk);rd=1;@(negedge clk);rd=0;
 end endtask
 task quiet(input integer n);integer i;begin
 for(i=0;i<n;i=i+1)begin @(negedge clk);if(dv)$fatal(1,"unexpected byte %x",data);end
 end endtask
 task interval(input integer actual,input integer expected);begin
 if(actual<expected-1100 || actual>expected+1100)$fatal(1,"interval %d expected %d",actual,expected);
 end endtask
 initial begin
 repeat(5)@(negedge clk);reset=0;
 cmd(8'hf0);cmd(1);cmd(8'hf3);cmd(0); // set1, 250ms/30Hz
 send(64'h0000000000040000);get(8'h1e);t0=cycles;
 get(8'h1e);t1=cycles;interval(t1-t0,60000);
 get(8'h1e);t2=cycles;interval(t2-t1,8000);
 // Identical reports must not restart delay.
 send(64'h0000000000040000);get(8'h1e);interval(cycles-t2,8000);
 send(0);get(8'h9e);quiet(10000);
 // Slowest rate and longest delay, extended arrow repeat keeps E0 prefix.
 cmd(8'hf3);cmd(8'h7f);
 send(64'h0000000000520000);get(8'he0);get(8'h48);t0=cycles;
 get(8'he0);get(8'h48);t1=cycles;interval(t1-t0,240000);
 get(8'he0);get(8'h48);interval(cycles-t1,120000);
 send(0);get(8'he0);get(8'hc8);quiet(10000);
 // Modifiers and lock keys alone never repeat.
 cmd(8'hf3);cmd(0);
 send(64'h0000000000390002);get(8'h2a);get(8'h3a);quiet(70000);
 send(0);get(8'haa);get(8'hba);
 // New ordinary key takes over, release does not resume an older held key.
 send(64'h0000000000040000);get(8'h1e);
 send(64'h0000000005040000);get(8'h30);get(8'h30);
 send(64'h0000000000040000);get(8'hb0);quiet(70000);
 send(0);get(8'h9e);
 // Backpressure holds one byte and does not create a queue of repeats.
 send(64'h0000000000040000);get(8'h1e);
 repeat(90000)@(negedge clk);
 if(!dv || data!=8'h1e)$fatal(1,"held repeat missing");
 send(0);get(8'h1e);get(8'h9e);quiet(20000);
 // Set2 repeat is make-only; disabling scanning cancels it.
 cmd(8'hf0);cmd(2);send(64'h0000000000060000);get(8'h21);get(8'h21);
 cmd(8'hf5);quiet(70000);
 $display("PASS typematic: F3 extremes, exact intervals, identical reports, release, modifier/lock exclusion, newest key, backpressure, set2, disable");$finish;
 end
 initial begin #30000000;$fatal(1,"timeout");end
endmodule
