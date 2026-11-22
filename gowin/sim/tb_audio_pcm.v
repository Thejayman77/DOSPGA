`timescale 1ns/1ps
module tb_audio_pcm;
reg ca=0,cc=0,locked=0,rst=1;
always #3.968254 ca=~ca;
always #12.345679 cc=~cc;
reg [15:0] l=16'h8000,r=16'h8000;
wire b,lr,d;
gw_audio_pcm #(.STARTUP_FRAMES(8),.CHIME_FRAMES(4)) dut(ca,locked,cc,rst,l,r,b,lr,d);
integer clocks=0,edges=0,last=0,frames=0;
integer count=0,channels=0;
reg oldlr=1,sync=0;
reg [30:0] word_in=0;
reg [15:0] el,er;
always @(posedge ca) clocks=clocks+1;
always @(posedge b) if(locked && !dut.reset) begin
 if(edges>0 && clocks-last!=44) $fatal(1,"BCLK divider %0d",clocks-last);
 last=clocks;edges=edges+1;
 if(lr!=oldlr) begin
  if(sync) begin
   if(count!=31 || word_in !== {oldlr?er:el,15'b0}) $fatal(1,"serialized sample mismatch");
   channels=channels+1;
  end
  if(!lr) begin
   sync=1;frames=frames+1;
   el=dut.tx.left_q;er=dut.tx.right_q;
  end
  oldlr=lr;count=0;word_in=0;
 end else if(sync) begin word_in={word_in[29:0],d};count=count+1;end
end
// Independent arithmetic reference at the CPU-side sampling boundary.
integer pxl=0,pxr=0,yl=0,yr=0,xl,xr,nl,nr,updates=0;
reg [31:0] expected;
always @(posedge cc) begin
 if(rst) begin pxl=0;pxr=0;yl=0;yr=0;end
 if(dut.req_sync[1]!=dut.ack) begin
  xl=$signed(l^16'h8000);xr=$signed(r^16'h8000);
  nl=xl-pxl+yl-(yl>>>9);nr=xr-pxr+yr-(yr>>>9);
  expected=rst?0:{16'((nr>>>2)),16'((nl>>>2))};
  if(!rst) begin pxl=xl;pxr=xr;yl=nl;yr=nr;end
  #1;
  if(dut.held!==expected) $fatal(1,"format/filter/volume mismatch held=%h expected=%h nl=%0d nr=%0d rtl=%0d/%0d x=%0d/%0d",dut.held,expected,nl,nr,$signed(dut.nl),$signed(dut.nr),xl,xr);
  updates=updates+1;
 end
end
initial begin
 #100;locked=1;#100;rst=0;
 wait(frames==12);
 repeat(100) begin
  @(negedge cc);l=$random;r=$random;
  repeat(100) @(negedge cc);
 end
 wait(frames==30);
 @(negedge cc);rst=1;
 wait(frames==33);
 if(dut.held!==0) $fatal(1,"reset silence");
 @(negedge cc);rst=0;l=16'h8000;r=16'h8000;
 wait(frames==40);
 if(updates<38 || channels<76) $fatal(1,"coverage");
 $display("PASS PCM: %0d channels, %0d mailbox/filter samples, integer clock and CPU reset",channels,updates);$finish;
end
initial begin #2000000;$fatal(1,"timeout");end
endmodule
