`timescale 1ns/1ps
module tb_dma8237_ch1;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,io_wr=0,io_rd=0,drq=0,ack=0;reg[7:0]port=0,din=0;
 wire[7:0]dout;wire req;wire[23:0]address;
 dma8237_ch1 d(.*);
 task wr(input[7:0]p,v);begin @(negedge clk);port=p;din=v;io_wr=1;@(negedge clk);io_wr=0;end endtask
 task rd(input[7:0]p,v);begin @(negedge clk);port=p;#1;if(dout!==v)$fatal(1,"port %h: %h != %h",p,dout,v);io_rd=1;@(negedge clk);io_rd=0;end endtask
 task take(input[23:0]a);begin @(negedge clk);if(!req||address!==a)$fatal(1,"req/address %b %h expected %h",req,address,a);ack=1;@(negedge clk);ack=0;end endtask
 initial begin
  repeat(2)@(negedge clk);reset=0;drq=1;if(req)$fatal;
  wr(12,0);wr(2,8'hfe);wr(2,8'hff);wr(3,2);wr(3,0);wr(8'h83,8'h12);wr(11,8'h49);wr(10,1);
  take(24'h12fffe);take(24'h12ffff);take(24'h120000);
  if(req)$fatal(1,"terminal count did not mask");rd(8,8'h22);rd(8,8'h20);
  wr(12,0);rd(2,1);rd(2,0);rd(3,255);rd(3,255);
  // Auto-init, decrement, two bytes, repeats same physical page.
  wr(12,0);wr(2,0);wr(2,0);wr(3,1);wr(3,0);wr(11,8'h79);wr(10,1);
  take(24'h120000);take(24'h12ffff);take(24'h120000);take(24'h12ffff);
  wr(8,4);if(req)$fatal;wr(8,0);if(!req)$fatal;
  wr(13,0);if(req)$fatal;
  $display("PASS DMA1: mask, byte flipflop, address/count reads, TC, page wrap, auto-init, decrement, disable/reset");$finish;
 end
endmodule
