`timescale 1ns/1ps
module tb_audio_pcm;
reg ca=0,cc=0,locked=0,rst=1;
always #3.968254 ca=~ca;
always #12.345679 cc=~cc;
reg [15:0] l=16'h8000,r=16'h8000;
reg [1:0] g=2; // output gain shift (port 00ECh): 0=+12 1=+6 2=0 dB 3=-6 dB
reg [4:0] level=24; // master volume (tangLoader): 24 = unity
reg pause=0;
wire b,lr,d;
// CPU_HZ 40.5 kHz: the 1 ms volume ramp step is 40 clk_cpu cycles here
gw_audio_pcm #(.STARTUP_FRAMES(8),.CHIME_FRAMES(4),.CPU_HZ(40500)) dut(ca,locked,cc,rst,l,r,g,level,pause,b,lr,d);
// Independent copy of tangLoader's master-volume table (docs/AUDIO.md: Q8, 2 dB steps)
function integer gtab(input integer lv);
 integer t[0:31];
 begin
  t[0]=0;t[1]=1;t[2]=2;t[3]=2;t[4]=3;t[5]=3;t[6]=4;t[7]=5;t[8]=6;t[9]=8;t[10]=10;t[11]=13;t[12]=16;t[13]=20;t[14]=26;t[15]=32;
  t[16]=41;t[17]=51;t[18]=64;t[19]=81;t[20]=102;t[21]=128;t[22]=162;t[23]=203;t[24]=256;t[25]=322;t[26]=406;t[27]=511;t[28]=643;t[29]=810;t[30]=1019;t[31]=1283;
  gtab=t[lv];
 end
endfunction
// ramp model: one step per 40 clk_cpu toward (pause ? 0 : level), gain registered one cycle later
integer mcur=24, mwant=24, mms=0, mg=256;
always @(posedge cc) begin
 mg = gtab(mcur);
 if(mms==39) begin mms=0; if(mcur!=mwant) mcur = mcur<mwant ? mcur+1 : mcur-1; end else mms=mms+1;
 mwant = pause ? 0 : level;
 #0.5;
 if(dut.cur!==mcur[4:0] || dut.g!==mg[11:0]) $fatal(1,"ramp mismatch cur %0d/%0d g %0d/%0d",dut.cur,mcur,dut.g,mg);
end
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
integer pxl=0,pxr=0,yl=0,yr=0,xl,xr,nl,nr,updates=0,sats=0,gseen=0;
function [15:0] sat(input integer v); sat = v>32767 ? 16'h7fff : v<-32768 ? 16'h8000 : 16'(v); endfunction
reg [31:0] expected;
// The RTL updates in three clk_cpu cycles: state on the request, the gain
// product one cycle later (with the gain register of that cycle), held (shift +
// saturate) and ack one cycle after that. The model mirrors that. With
// level 24 (gain 256) the result must equal the pre-volume formula y >>> g.
reg [1:0] chk=0;reg rst1=0;
integer gm=256, unity=0, vols=0;
always @(posedge cc) begin
 if(rst) begin pxl=0;pxr=0;yl=0;yr=0;end
 if(chk==2) begin
  chk=0;
  expected=(rst||rst1)?0:{sat((yr*gm)>>>(8+g)),sat((yl*gm)>>>(8+g))};
  if(!(rst||rst1)) begin
   gseen=gseen|(1<<g);
   if(((yl*gm)>>>(8+g))>32767||((yl*gm)>>>(8+g))<-32768||((yr*gm)>>>(8+g))>32767||((yr*gm)>>>(8+g))<-32768) sats=sats+1;
   if(gm==256) begin unity=unity+1; if(expected!=={sat(yr>>>g),sat(yl>>>g)}) $fatal(1,"unity gain must equal the old output"); end
   else vols=vols+1;
  end
  #1;
  if(dut.held!==expected) $fatal(1,"format/filter/volume mismatch held=%h expected=%h y=%0d/%0d g=%0d gain=%0d",dut.held,expected,yl,yr,g,gm);
  if(dut.ack!==dut.req_sync[1]) $fatal(1,"ack must follow held");
  updates=updates+1;
 end else if(chk==1) begin
  chk=2; gm=dut.g;
 end else if(dut.req_sync[1]!=dut.ack && dut.pend==0) begin
  xl=$signed(l^16'h8000);xr=$signed(r^16'h8000);
  nl=xl-pxl+yl-(yl>>>9);nr=xr-pxr+yr-(yr>>>9);
  rst1=rst;
  if(!rst) begin pxl=xl;pxr=xr;yl=nl;yr=nr;end
  chk=1;
 end
end
initial begin
 #100;locked=1;#100;rst=0;
 wait(frames==12);
 repeat(100) begin
  @(negedge cc);l=$random;r=$random;g=$random;
  repeat(100) @(negedge cc);
 end
 // Full-scale swings at +12 dB: the filtered step exceeds 16 bits and must saturate.
 begin : swing
  integer f0; f0=frames;
  @(negedge cc);g=0;l=16'hffff;r=16'h0000;
  wait(frames==f0+2);
  @(negedge cc);l=16'h0000;r=16'hffff;
  wait(frames==f0+4);
 end
 wait(frames==30);
 // master volume: up to +14 dB with full-scale swings (clips once), down, mute
 // while paused (ramps to 0 and back), with the ramp model checked every cycle
 begin : volume
  integer f0; f0=frames;
  @(negedge cc);g=0;level=31;l=16'hffff;r=16'h0000;
  wait(frames==f0+3); @(negedge cc);l=16'h0000;r=16'hffff;
  wait(frames==f0+6); @(negedge cc);level=10;l=16'hc000;r=16'h4000;
  wait(frames==f0+16); @(negedge cc);pause=1;
  wait(dut.cur==0); wait(frames==f0+19);
  if(dut.held!==0) $fatal(1,"paused: silence");
  @(negedge cc);pause=0;level=24;
  wait(dut.cur==24);
 end
 wait(frames==60);
 g=2;
 @(negedge cc);rst=1;
 wait(frames==63);
 if(dut.held!==0) $fatal(1,"reset silence");
 @(negedge cc);rst=0;l=16'h8000;r=16'h8000;
 wait(frames==70);
 if(updates<68 || channels<136) $fatal(1,"coverage");
 if(gseen!=15 || sats<1) $fatal(1,"gain coverage: shifts seen %b, saturated samples %0d",gseen,sats);
 if(unity<20 || vols<20) $fatal(1,"volume coverage: %0d unity, %0d other",unity,vols);
 $display("PASS PCM: %0d channels, %0d mailbox/filter samples (%0d at unity = old output, %0d at other volumes), gain shifts %b, %0d saturated, ramp model every cycle, pause silence, integer clock and CPU reset",channels,updates,unity,vols,gseen,sats);$finish;
end
initial begin #4000000;$fatal(1,"timeout");end
endmodule
