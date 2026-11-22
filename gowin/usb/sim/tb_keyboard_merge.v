`timescale 1ns/1ps
module tb_keyboard_merge;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,valid=0,report_ready=0;reg [2:0] source=0;reg [63:0] data=0;
 wire ready,report_valid;wire [63:0] report;
 usb_keyboard_merge dut(.*);
 task put(input [2:0] s,input [63:0] d);
 begin wait(ready);@(negedge clk);source=s;data=d;valid=1;@(negedge clk);valid=0;end endtask
 task expect_report(input [63:0] d);
 begin wait(report_valid);#1;if(report!==d)$fatal(1,"merge expected %x got %x",d,report);
 repeat(4)begin @(posedge clk);#1;if(report!==d || !report_valid || ready)$fatal(1,"backpressure lost report");end
 @(negedge clk);report_ready=1;@(negedge clk);report_ready=0;
 end endtask
 initial begin
 repeat(3)@(negedge clk);rst=0;
 put(0,64'h0000000000040002);expect_report(64'h0000000000040002);
 put(7,64'h0000000000050001);expect_report(64'h0000000005040003);
 put(0,0);expect_report(64'h0000000000050001);
 put(1,64'h0000000000050000);expect_report(64'h0000000000050001);
 put(7,0);expect_report(64'h0000000000050000); // shared key stays pressed
 put(1,64'h0101010101010000);repeat(70)@(negedge clk);
 if(report_valid || !ready)$fatal(1,"rollover must preserve old report");
 put(0,64'h0b0a090807060000);expect_report(64'h0101010101010000); // 7 distinct keys
 put(1,0);expect_report(64'h0b0a090807060000);
 put(0,0);expect_report(0);
 put(7,64'h0000000000050001);expect_report(64'h0000000000050001);
 @(negedge clk);rst=1;repeat(3)@(negedge clk);rst=0;
 put(0,64'h0000000000040002);expect_report(64'h0000000000040002); // old RAM contents must stay invalid
 put(0,0);expect_report(0);
 $display("PASS keyboard merge: independent releases, modifiers, deduplication, rollover, >6 keys, backpressure, zero release");$finish;
 end
 initial begin #100000;$fatal(1,"merge timeout");end
endmodule
