`timescale 1ns/1ps
module tb_audio_mix;
reg CLK=0;always #5 CLK=~CLK;
reg clk_en=0,we=0,word=0,speaker=0;reg[15:0]data=0,cdda_l=0,cdda_r=0,opl3left=0,opl3right=0;reg[7:0]tandy_snd=255;
reg signed[15:0]sb_pcm=0;
wire full,dss_full,AUDIO_L,AUDIO_R;wire[15:0]laudio,raudio;
soundwave dut(.*);
integer i,base_l,base_r,sum_l,sum_r;reg[15:0]expect_l,expect_r;
function[15:0] clamp(input integer v);begin
 if(v>32767)clamp=65535;else if(v< -32768)clamp=0;else clamp=v+32768;
end endfunction
initial begin
 repeat(30)@(negedge CLK);
 for(i=0;i<1000;i=i+1)begin
  @(negedge CLK);
  cdda_l=$random;cdda_r=$random;opl3left=$random;opl3right=$random;
  sb_pcm=i<500?0:$random;speaker=$random;tandy_snd=$random;
  @(negedge CLK);
  base_l=$signed(cdda_l);base_l=base_l-16384;sum_l=$signed(opl3left);base_l=base_l+sum_l+tandy_snd*64+speaker*2048;
  base_r=$signed(cdda_r);base_r=base_r-16384;sum_r=$signed(opl3right);base_r=base_r+sum_r+tandy_snd*64+speaker*2048;
  // Original mixer arithmetic is 17 bits; preserve that base behavior.
  base_l=((base_l+65536)&131071)-65536;
  base_r=((base_r+65536)&131071)-65536;
  sum_l=base_l+$signed(sb_pcm);sum_r=base_r+$signed(sb_pcm);
  expect_l=clamp(sum_l);expect_r=clamp(sum_r);
  if(laudio!==expect_l || raudio!==expect_r)$fatal(1,"mix %d L %h/%h R %h/%h",i,laudio,expect_l,raudio,expect_r);
 end
 $display("PASS mixer: 500 baseline-equivalence and 500 sampled-audio sum/clamp cases");$finish;
end
endmodule
