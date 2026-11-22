`timescale 1ns/1ps
module tb;
reg clk=0,locked=0;
always #4 clk=~clk;
wire b,l,d;
gw_audio_tone dut(clk,locked,b,l,d);
integer edges=0,cycles=0,prev=0,nonzero=0;
always @(posedge clk) cycles=cycles+1;
always @(posedge b) if(locked && !dut.reset) begin
 if(edges>0 && cycles-prev!=62) $fatal(1,"clock period");
 prev=cycles;edges=edges+1;
 if(d) nonzero=nonzero+1;
end
initial begin
 #100;locked=1;
 wait(dut.frames==3);
 if(nonzero) $fatal(1,"startup not muted");
 @(negedge clk);dut.frames=32768;
 wait(dut.frames==32804);
 if(nonzero==0) $fatal(1,"missing tone");
 $display("PASS tone: divider, startup silence, nonzero sine; %0d edges",edges);$finish;
end
initial begin #3000000;$fatal(1,"timeout");end
endmodule
