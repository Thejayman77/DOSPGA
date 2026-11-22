`timescale 1ns/1ps
module tb_sb_dsp_dma;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,io_wr=0,io_rd=0,dma_ack=0;reg[3:0]port_offset=0;reg[7:0]din=0,dma_data=0;
 wire[7:0]dout;wire signed[15:0]pcm;wire unsupported,drq,irq;
 sb_dsp_dma #(.CPU_HZ(2000000)) d(.*);
 task wr(input[3:0]p,input[7:0]v);begin @(negedge clk);port_offset=p;din=v;io_wr=1;@(negedge clk);io_wr=0;end endtask
 task rd(input[3:0]p,input[7:0]expected);begin
  @(negedge clk);port_offset=p;io_rd=1;#1;
  if(dout!==expected)$fatal(1,"read port %h expected %h got %h",p,expected,dout);
  @(negedge clk);io_rd=0;
 end endtask
 task version;begin
  wr(12,8'he1);rd(14,8'h80);rd(14,8'h80); // status does not consume
  rd(10,2);repeat(7)@(negedge clk);rd(14,8'h80);rd(10,0);
  rd(14,0);rd(10,8'hff);
 end endtask
 integer pattern;
 task identify(input[7:0]v);begin
  wr(12,8'he0);rd(14,0);wr(12,v);rd(14,8'h80);rd(14,8'h80);
  rd(10,~v);rd(14,0);rd(10,8'hff);
 end endtask
 task take(input[7:0]v,input last);begin
  wait(drq);repeat(3)@(negedge clk);if(!drq)$fatal(1,"DRQ not held");
  dma_data=v;dma_ack=1;@(negedge clk);dma_ack=0;
  if(pcm!==$signed({~v[7],v[6:0],8'b0}) || irq!==last)$fatal(1,"sample/IRQ %h %b",pcm,irq);
 end endtask
 initial begin
  repeat(2)@(negedge clk);reset=0;wr(6,1);wr(6,0);
  rd(10,8'haa);
  for(pattern=0;pattern<256;pattern=pattern+1)identify(pattern[7:0]);
  if(drq || irq || pcm!==0 || unsupported)$fatal(1,"identify data executed as opcode");
  wr(12,8'he0);wr(6,1);wr(6,0);rd(10,8'haa);version;
  wr(12,8'he1);rd(10,2);wr(12,8'he0);wr(12,8'haa);
  rd(10,8'h55);rd(14,0);version;version;
  wr(12,8'he1);rd(10,2);wr(6,1);rd(14,0);wr(6,0);
  rd(10,8'haa);rd(14,0);rd(10,8'hff); // reset discards pending minor
  wr(12,8'he1);wr(12,8'hd8);rd(10,0);rd(14,0); // single-byte response replaces tail
  version;if(unsupported)$fatal(1,"version flagged unsupported");
  wr(12,8'hd1);wr(12,8'h40);wr(12,246); // 10 us -> 20 clocks
  wr(12,8'h14);wr(12,2);wr(12,0);
  take(0,0);take(128,0);take(255,1);
  repeat(30)@(negedge clk);if(drq || !irq)$fatal;
  port_offset=14;io_rd=1;@(negedge clk);io_rd=0;if(irq)$fatal;
  wr(12,8'h14);wr(12,0);wr(12,0);wr(12,8'hd0);
  repeat(50)@(negedge clk);if(drq)$fatal(1,"pause ignored");
  wr(12,8'hd4);take(64,1);
  wr(6,1);if(irq || drq || pcm!==0)$fatal;
  wr(6,0);rd(10,8'haa);wr(12,8'hd1);wr(12,8'h40);wr(12,246);
  // Three samples per DSP block, independent of DMA buffer size.
  wr(12,8'h48);wr(12,2);wr(12,0);wr(12,8'h1c);
  take(1,0);take(2,0);take(3,1);rd(14,0);
  take(4,0);wr(12,8'hd0);repeat(50)@(negedge clk);
  if(drq)$fatal(1,"auto pause ignored");
  wr(12,8'hd4);take(5,0);take(6,1);rd(14,0);
  take(7,0);wr(12,8'hda);take(8,0);take(9,1);rd(14,0);
  repeat(60)@(negedge clk);if(drq)$fatal(1,"auto exit did not stop at boundary");
  // Single-cycle command queues behind the current auto-init block.
  wr(12,8'h1c);take(10,0);
  wr(12,8'h14);wr(12,1);wr(12,0);
  take(11,0);take(12,1);rd(14,0);take(13,0);take(14,1);rd(14,0);
  repeat(60)@(negedge clk);if(drq)$fatal(1,"queued single-cycle did not stop");
  // Zero count means one sample; DA at the terminal edge stops this block.
  wr(12,8'h48);wr(12,0);wr(12,0);wr(12,8'h1c);
  wait(drq);@(negedge clk);dma_data=15;dma_ack=1;
  port_offset=12;din=8'hda;io_wr=1;
  @(negedge clk);dma_ack=0;io_wr=0;
  if(!irq)$fatal(1,"terminal IRQ missing");rd(14,0);
  repeat(60)@(negedge clk);if(drq)$fatal(1,"same-edge exit ignored");
  // A terminal event wins over an acknowledgement of an older IRQ.
  wr(12,8'h1c);wait(drq);@(negedge clk);dma_ack=1;dma_data=16;
  port_offset=14;io_rd=1;@(negedge clk);dma_ack=0;io_rd=0;
  if(!irq)$fatal(1,"terminal IRQ lost to simultaneous status read");
  wr(6,1);repeat(60)@(negedge clk);if(drq || irq)$fatal(1,"auto reset ignored");
  if(unsupported)$fatal(1,"auto-init command unsupported");
  $display("PASS DSP DMA: E0 all 256 inputs, argument/reset/version interleaving, single-cycle N+1 samples, sustained DRQ, PCM, IRQ/ack, pause/resume, reset, version FIFO/status/reset, auto-init blocks/pause/exit/queued single/IRQ races");$finish;
 end
 initial begin #200000 $fatal(1,"timeout");end
endmodule
