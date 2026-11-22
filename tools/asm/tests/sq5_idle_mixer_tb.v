`timescale 1ns/1ps
// SQ5 diagnostic: actual soundwave RTL, empty legacy FIFO, other sources idle.
// Run: iverilog -g2012 -s tb -o /tmp/sq5mix tools/asm/tests/sq5_idle_mixer_tb.v rtl/soundwave.v && vvp /tmp/sq5mix
module sndfifo(input wrclk,rdclk,input[31:0]data,input wrreq,rdreq,output[31:0]q,output[11:0]wrusedw,rdusedw,output rdempty);
assign q=0;assign wrusedw=0;assign rdusedw=0;assign rdempty=1;
endmodule
module tb;
reg clk=0;always #5 clk=~clk;
reg signed[15:0] pcm=0, fm=0;
wire[15:0] l,r;
soundwave dut(.CLK(clk),.clk_en(1'b0),.data(16'b0),.we(1'b0),.word(1'b0),.speaker(1'b0),.cdda_l(16'b0),.cdda_r(16'b0),.sb_pcm(pcm),.opl3left(fm),.opl3right(fm),.tandy_snd(8'b0),.laudio(l),.raudio(r));
integer lo,hi;
initial begin
pcm=-32768;fm=-4096;#30;lo=l;fm=4096;#30;hi=l;
if(lo!=0 || hi!=0)$fatal(1,"original did not clip");
$display("Original SQ5 idle PCM: FM -4096..4096 -> mixer %d..%d (silent)",lo,hi);
pcm=0;fm=-4096;#30;lo=l;fm=4096;#30;hi=l;
if(hi-lo!=8192)$fatal(1,"neutral probe did not preserve FM");
$display("Neutral probe PCM: FM -4096..4096 -> mixer %d..%d (FM preserved)",lo,hi);$finish;
end
endmodule
