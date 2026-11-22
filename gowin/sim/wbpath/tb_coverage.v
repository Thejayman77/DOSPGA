`timescale 1ns/1ps
module tb_coverage;
 reg clk=0;always #5 clk=~clk;
 reg e0=0,en=0;reg[15:0]ed=0;reg[3:0]mask=0;reg[24:0]addr=0;reg[31:0]data=0;
 wire[34:0]meta;
 gw_pattern_coverage d(clk,e0,ed,en,mask,addr,data,meta);
 task start;begin @(negedge clk);e0=1;ed=16'h0030;@(negedge clk);e0=0;end endtask
 task wr(input integer index,input[1:0]m,input[15:0]v);begin
  @(negedge clk);en=1;addr=25'h20000+index*2;
  mask=index[0]?{m,2'b00}:{2'b00,m};data={v,v};
  @(negedge clk);en=0;
 end endtask
 integer i;
 initial begin
  start;wr(0,1,16'h1234);
  if(meta[15:0]!=0)$fatal(1,"partial promoted");
  wr(0,1,16'h1234);wr(0,2,16'h1234);wr(0,2,16'h1234);
  if(meta[15:0]!=1 || !meta[34])$fatal(1,"duplicate/byte merge");
  for(i=1;i<32;i=i+1)wr(i,3,i);
  if(meta[15:5]!=1)$fatal(1,"line coverage");
  wr(33,3,0);if(meta[34])$fatal(1,"skip accepted");
  start; if(!meta[34] || meta[15:0]!=0 || meta[31:16]!=1)$fatal(1,"new generation");
  wr(0,3,0);wr(1,3,0);wr(0,3,0);
  if(meta[34])$fatal(1,"old overwrite accepted");
  $display("PASS coverage partial bytes, duplicate enables, full line, skip, generation reset, old overwrite");$finish;
 end
endmodule
module tb_sentinels;
 reg clk=0;always #5 clk=~clk;
 reg e0=0,en=0;reg[15:0]ed=0;reg[3:0]mask=0;reg[24:0]addr=0;reg[31:0]data=0;
 wire[34:0]meta;
 gw_pattern_coverage d(clk,e0,ed,en,mask,addr,data,meta);
 task wr(input integer index,input[15:0]v);begin
  @(negedge clk);en=1;addr=25'h20000+index*2;mask=index[0]?12:3;data={v,v};
  @(negedge clk);en=0;
 end endtask
 integer i;
 initial begin
  @(negedge clk);e0=1;ed=16'h0030;@(negedge clk);e0=0;
  for(i=0;i<32768;i=i+1)wr(i,i);
  if(!meta[34] || meta[15:0]!=16'h8000 || meta[33:32]!=0)$fatal(1,"full fill");
  wr(16'h4444,16'hc0de);if(!meta[34] || meta[33:32]!=1)$fatal(1,"first sentinel");
  wr(16'h4445,16'h5eed);if(!meta[34] || meta[33:32]!=3)$fatal(1,"second sentinel");
  wr(16'h4445,16'h5eed);if(!meta[34])$fatal(1,"duplicate sentinel");
  wr(16'h4444,16'hdead);if(meta[34])$fatal(1,"bad overwrite accepted");
  $display("PASS 32768-word fill and independently qualified sentinel overwrites");$finish;
 end
endmodule
