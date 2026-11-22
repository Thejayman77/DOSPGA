`timescale 1ns/1ps
module tb_reg_io;
 reg clk=0;always #5 clk=~clk;reg rst=1,req=0,wr=0;
 reg [7:0] addr=0;reg [31:0] wdata=0;
 wire ready,done,fault;wire [31:0] rdata;
 wire awvalid,wvalid,arvalid,bready,rready;wire [31:0] awaddr,araddr,wd;wire [3:0] wstrb;
 reg awready=0,wready=0,bvalid=0,arready=0,rvalid=0;
 reg [1:0] bresp=0,rresp=0;reg [31:0] rd=0;
 usb_reg_io #(.TIMEOUT_CYCLES(32)) dut(.*);
 task start(input w);begin
  @(negedge clk);req=1;wr=w;addr=8'h20;wdata=32'h12345678;
  @(negedge clk);req=0;
 end endtask
 integer order;
 initial begin
  repeat(3) @(negedge clk);rst=0;
  for(order=0;order<2;order=order+1) begin
   start(1);repeat(3) @(negedge clk);
   if(!awvalid || !wvalid || awaddr!=32'h20 || wd!=32'h12345678)$fatal;
   if(order==0)awready=1;else wready=1;
   @(negedge clk);awready=0;wready=0;
   repeat(3) @(negedge clk);
   if(order==0 && (awvalid || !wvalid))$fatal;
   if(order==1 && (wvalid || !awvalid))$fatal;
   if(order==0)wready=1;else awready=1;
   @(negedge clk);awready=0;wready=0;
   repeat(3) @(negedge clk);bvalid=1;
   @(negedge clk);bvalid=0;if(!done || fault || !ready)$fatal;
  end
  start(0);repeat(3) @(negedge clk);arready=1;
  @(negedge clk);arready=0;repeat(3) @(negedge clk);rd=32'habcdef98;rvalid=1;
  @(negedge clk);rvalid=0;if(!done || fault || rdata!=32'habcdef98)$fatal;
  start(1);wait(done);if(!fault)$fatal;
  @(negedge clk);rst=1;@(negedge clk);rst=0;
  start(0);arready=1;@(negedge clk);arready=0;rvalid=1;rresp=2;
  @(negedge clk);rvalid=0;if(!done || !fault)$fatal;
  $display("PASS register adapter: both AW/W orders, stalled read, timeout, response error");$finish;
 end
 initial begin #20000;$fatal(1,"watchdog");end
endmodule
