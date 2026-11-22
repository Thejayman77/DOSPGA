`timescale 1ns/1ps
// Run with production soundwave + gw_fifo; no game data needed.
module tb_audio_dc;
reg CLK=0;always #5 CLK=~CLK;
reg clk_en=0,we=0,word=0,speaker=0;
reg[15:0]data=0,cdda_l=0,cdda_r=0,opl3left=0,opl3right=0;
reg[7:0]tandy_snd=0;
reg signed[15:0]sb_pcm=0;
wire full,dss_full,AUDIO_L,AUDIO_R;wire[15:0]laudio,raudio;
soundwave dut(.*);
integer i,lo,hi,minout,maxout;
task tick;begin
 @(negedge CLK);clk_en=1;
 @(negedge CLK);clk_en=0;
 repeat(4)@(negedge CLK);
end endtask
task fm_span;begin
 opl3left=-4096;opl3right=4096;repeat(3)@(negedge CLK);lo=laudio;hi=raudio;
 if(hi-lo!=8192 || lo==0 || hi==65535)$fatal(1,"FM lost L=%d R=%d",lo,hi);
 opl3left=0;opl3right=0;
end endtask
initial begin
 repeat(30)@(negedge CLK);
 fm_span();
 // Actual unmodified SQ5 probe ends at 00 unsigned, i.e. -32768 signed.
 sb_pcm=-32768;repeat(3)@(negedge CLK);
 if(laudio!=0)$fatal(1,"fixture did not reproduce original saturation");
 repeat(4096)tick();
 if($signed(dut.sb_ac)<-16 || $signed(dut.sb_ac)>16)$fatal(1,"negative DC not removed");
 fm_span();
 // A full-scale reversal must not overflow the filter's signed arithmetic.
 sb_pcm=32767;repeat(2)@(negedge CLK);
 if($signed(dut.sb_ac)<65000)$fatal(1,"full-scale reversal wrapped");
 repeat(4096)tick();
 if($signed(dut.sb_ac)<-32 || $signed(dut.sb_ac)>32)$fatal(1,"positive DC not removed");
 fm_span();
 // Center the DAC again, then exercise direct-DAC/streamed periodic samples.
 sb_pcm=0;repeat(4096)tick();
 minout=65535;maxout=0;
 for(i=0;i<4400;i=i+1)begin
  sb_pcm=(i%44)<22 ? 6000 : -6000;
  tick();
  if(i>2200)begin
   if(laudio<minout)minout=laudio;
   if(laudio>maxout)maxout=laudio;
  end
 end
 if(maxout-minout<11400 || maxout-minout>12600)$fatal(1,"1kHz amplitude changed: %d",maxout-minout);
 // Stopping at a non-midpoint sample and muting must also settle cleanly.
 sb_pcm=-6000;repeat(4096)tick();fm_span();
 sb_pcm=0;repeat(4096)tick();fm_span();
 $display("PASS pre-mix DC removal: SQ5 rail hold, both polarities, full-scale reversal, FM coexistence, 1kHz amplitude, stop/mute settling");$finish;
end
endmodule
