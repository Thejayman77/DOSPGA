`timescale 1ns/1ps
module tb_storage_cpu;
 reg rst=1,cclk=0,uclk=0;always #11 cclk=~cclk;always #7 uclk=~uclk;
 reg io_read=0,io_write=0;reg [3:0] io_addr=0;reg [15:0] io_wdata=0;
 wire [15:0] io_rdata;wire command_valid,active;wire [127:0] usb_command;
 reg accept=0,finish=0,cancel=0,ubuf_write=0;reg [31:0] usb_result=0;
 reg [8:0] ubuf_addr=0;reg [7:0] ubuf_wdata=0;wire [7:0] ubuf_rdata;
 integer i;reg [15:0] value;
 usb_storage_cpu dut(.*);
 task wr(input [3:0] a,input [15:0] d);
 begin @(negedge cclk);io_addr=a;io_wdata=d;io_write=1;
 @(negedge cclk);io_write=0;end endtask
 task rd(input [3:0] a,output [15:0] d);
 begin @(negedge cclk);io_addr=a;io_read=1;d=io_rdata;
 // Combinational register mux must settle before sampling.
 #1;d=io_rdata;@(negedge cclk);io_read=0;end endtask
 initial begin
 repeat(5)@(negedge cclk);rst=0;
 rd(13,value);if(value!==1)$fatal(1,"version");
 rd(14,value);if(value!==512)$fatal(1,"buffer size");
 rd(15,value);if(value!==16'he003)$fatal(1,"continuity reset");
 wr(15,0);rd(15,value);if(value!==16'he003)$fatal(1,"bad cookie cleared continuity");
 wr(15,16'hb105);rd(15,value);if(value!==16'he002)$fatal(1,"idle continuity clear");
 wr(15,16'hd105);rd(15,value);if(value!==16'he001)$fatal(1,"driver clear must dirty BIOS");
 wr(15,16'hb105);rd(15,value);if(value!==16'he002)$fatal(1,"BIOS clear must dirty driver");
 wr(11,0);for(i=0;i<512;i=i+1)wr(12,i^8'hc7);
 rd(11,value);if(value!==0)$fatal(1,"pointer wrap");
 for(i=0;i<512;i=i+1)begin rd(12,value);if(value!==((i^8'hc7)&255))$fatal(1,"CPU buffer byte %d %h",i,value);end
 for(i=0;i<8;i=i+1)wr(i,16'h1200+i);
 wr(8,1);rd(8,value);if(value[0]!==1)$fatal(1,"busy");
 rd(15,value);if(value!==16'he003)$fatal(1,"submission did not dirty continuity");
 wr(15,16'hb105);rd(15,value);if(value!==16'he003)$fatal(1,"busy continuity clear accepted");
 wr(15,16'hd105);rd(15,value);if(value!==16'he003)$fatal(1,"busy driver clear accepted");
 wait(command_valid);
 if(usb_command!==128'h12071206120512041203120212011200)$fatal(1,"command word order");
 wr(0,16'hffff);wr(8,1);wr(11,17);wr(12,99);
 rd(11,value);if(value!==0)$fatal(1,"busy pointer changed");
 if(usb_command[15:0]!==16'h1200)$fatal(1,"busy command altered");
 @(negedge uclk);accept=1;@(negedge uclk);accept=0;
 for(i=0;i<512;i=i+1)begin
 @(negedge uclk);ubuf_addr=i;@(negedge uclk);
 if(ubuf_rdata!==((i^8'hc7)&255))$fatal(1,"USB buffer byte %d",i);
 end
 @(negedge uclk);finish=1;usb_result=32'h12345678;
 @(negedge uclk);finish=0;
 repeat(8)@(negedge cclk);
 rd(8,value);if(value!==2)$fatal(1,"status %h",value);
 rd(9,value);if(value!==16'h5678)$fatal(1,"result low");
 rd(10,value);if(value!==16'h1234)$fatal(1,"result high");
 rd(15,value);if(value!==16'he003)$fatal(1,"completion lost dirty state");
 wr(8,2);rd(8,value);if(value!==0)$fatal(1,"ack");
 wr(15,16'hb105);rd(15,value);if(value!==16'he002)$fatal(1,"clear after success");
 wr(8,1);wait(command_valid);
 if(usb_command[15:0]!==16'hffff)$fatal(1,"next staging missing");
 @(negedge uclk);cancel=1;
 repeat(8)@(negedge cclk);
 rd(8,value);if(value!==2)$fatal(1,"cancel status");
 rd(10,value);if(value!==16'h0030)$fatal(1,"cancel result");
 rd(15,value);if(value!==16'he003)$fatal(1,"cancel lost continuity invalidation");
 // A completion coincident with the clear must win (including cancel).
 force dut.completed=1'b1;
 wr(15,16'hb105);
 release dut.completed;
 rd(15,value);if(value!==16'he003)$fatal(1,"completion/clear priority");
 wr(15,16'hb105);rd(15,value);if(value!==16'he002)$fatal(1,"final clear");
 force dut.completed=1'b1;
 wr(15,16'hd105);
 release dut.completed;
 rd(15,value);if(value!==16'he003)$fatal(1,"driver completion/clear priority");
 wr(15,16'hd105);rd(15,value);if(value!==16'he001)$fatal(1,"driver final clear");
 rst=1;repeat(3)@(negedge cclk);rst=0;
 rd(15,value);if(value!==16'he003)$fatal(1,"reset retained clean continuity");
 $display("PASS storage CPU continuity: reset/submit/complete/cancel dirty, idle-only magic clear");
 $display("PASS storage CPU registers: sector streaming, wrap, busy isolation, staging, completion and cancel");$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
