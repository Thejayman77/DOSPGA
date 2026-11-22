`timescale 1ns/1ps
module tb_sb_dsp_framing;
 reg clk=0;always #5 clk=~clk;
 reg reset=1,io_wr=0,io_rd=0,dma_ack=0;reg[3:0]port_offset=0;reg[7:0]din=0,dma_data=0;
 wire[7:0]dout;wire signed[15:0]pcm;wire unsupported,drq,irq;
 sb_dsp_dma #(.CPU_HZ(2000000)) d(.*);
 task wr(input[3:0]p,input[7:0]v);begin @(negedge clk);port_offset=p;din=v;io_wr=1;@(negedge clk);io_wr=0;end endtask
 task rd(input[3:0]p,input[7:0]v);begin @(negedge clk);port_offset=p;io_rd=1;#1;if(dout!==v)$fatal(1,"read %h expected%h got%h",p,v,dout);@(negedge clk);io_rd=0;end endtask
 task dsp_reset;begin wr(6,1);wr(6,0);rd(10,8'haa);end endtask
 task version;begin wr(12,8'he1);rd(14,8'h80);rd(10,2);rd(10,0);rd(14,0);end endtask
 integer cmdidx,value,pos,n,j,cases=0;reg[7:0]op;
 initial begin
 repeat(3)@(negedge clk);reset=0;
 for(cmdidx=0;cmdidx<13;cmdidx=cmdidx+1)begin
 case(cmdidx)
 0:op=8'h38;1:op=8'he2;2:op=8'he4;3:op=8'h16;4:op=8'h17;
 5:op=8'h24;6:op=8'h41;7:op=8'h42;8:op=8'h74;9:op=8'h75;
 10:op=8'h76;11:op=8'h77;12:op=8'h80;
 endcase
 n=cmdidx<3?1:2;
 for(pos=0;pos<n;pos=pos+1)for(value=0;value<256;value=value+1)begin
 dsp_reset;wr(12,op);
 for(j=0;j<n;j=j+1)begin wr(12,j==pos?value[7:0]:8'hf2);if(irq||drq||pcm!==0)$fatal(1,"argument executed op%h pos%d value%h",op,pos,value);end
 if(!unsupported)$fatal(1,"unsupported operation falsely accepted");
 rd(14,0);version;
 wr(12,8'hf2);if(!irq)$fatal(1,"following command was swallowed");rd(14,0);
 cases=cases+1;
 end
 // Reset cancels every possible incomplete command prefix.
 for(pos=0;pos<n;pos=pos+1)begin
 dsp_reset;wr(12,op);for(j=0;j<pos;j=j+1)wr(12,8'he0);
 dsp_reset;version;if(unsupported||irq||drq)$fatal(1,"reset retained framing state");
 end
 end
 // Unsupported argument bytes must not pause/mute existing playback.
 dsp_reset;wr(12,8'hd1);wr(12,8'h40);wr(12,246);
 wr(12,8'h14);wr(12,1);wr(12,0);wait(drq);
 wr(12,8'h80);wr(12,8'hd0);wr(12,8'hd3);
 @(negedge clk);dma_data=0;dma_ack=1;@(negedge clk);dma_ack=0;
 if(pcm!==16'sh8000||irq)$fatal(1,"parameter changed active playback");
 wait(drq);@(negedge clk);dma_data=255;dma_ack=1;@(negedge clk);dma_ack=0;
 if(pcm!==16'sh7f00||!irq)$fatal(1,"playback/terminal IRQ lost");
 $display("PASS DSP framing: %0d exhaustive argument-position cases, reset at every prefix, active playback preserved",cases);$finish;
 end
 initial begin #20000000;$fatal(1,"watchdog");end
endmodule
