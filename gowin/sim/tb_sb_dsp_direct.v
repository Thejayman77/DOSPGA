`timescale 1ns/1ps
module tb_sb_dsp_direct;
reg clk=0;always #5 clk=~clk;
reg reset=1,io_wr=0,io_rd=0;reg[3:0]port_offset=0;reg[7:0]din=0;
wire[7:0]dout;wire signed[15:0]pcm;wire unsupported;
sb_dsp_direct d(.*);
task wr(input[3:0]p,input[7:0]v);begin
 @(negedge clk);port_offset=p;din=v;io_wr=1;
 @(negedge clk);io_wr=0;
end endtask
task rd(input[3:0]p,input[7:0]v);begin
 @(negedge clk);port_offset=p;#1;if(dout!==v)$fatal(1,"port %h got %h expected %h",p,dout,v);
 io_rd=1;@(negedge clk);io_rd=0;
end endtask
integer i;reg signed[15:0]exp_pcm;
initial begin
 repeat(3)@(negedge clk);reset=0;
 if(pcm!==0)$fatal;
 wr(6,1);rd(12,128);wr(12,8'hd1);if(pcm!==0)$fatal;
 wr(6,0);rd(14,128);rd(10,8'haa);rd(14,0);rd(10,255);
 wr(12,8'hd1);wr(12,8'hd8);rd(10,255);
 for(i=0;i<256;i=i+1)begin
  wr(12,8'h10);wr(12,i);exp_pcm=(i-128)*256;
  if(pcm!==exp_pcm)$fatal(1,"PCM %d got %d expected %d",i,pcm,exp_pcm);
 end
 wr(12,8'hd3);if(pcm!==0)$fatal;
 wr(12,8'hd8);rd(10,0);
 wr(12,8'h10);wr(6,1);wr(6,0);rd(10,8'haa);
 wr(12,8'he1);if(!unsupported)$fatal;
 reset=1;@(negedge clk);reset=0;
 if(unsupported || pcm!==0)$fatal;
 $display("PASS direct DAC: reset/response, 256 PCM values, mute, parser reset, unsupported command");$finish;
end
endmodule
