`timescale 1ns/1ps
module tb;
 reg clk=0;always #5 clk=~clk;
 reg acc=0,src=1,pv=0,half=0,unsafe=0,wv=0,freeze=0;
 reg [1:0]cmd=1;reg[16:0]line=17'h9ff;
 reg[3:0]pi=0;reg[31:0]pd=0,wd=0;
 wire rr;wire [255:0]rrdata;
 wire closed,drained,pair_bad,delivery_bad,anomaly,first;
 wire[31:0]pairs,compared,pair_errors,delivery_errors,p1,p2,w;
 wire[2:0]kind;wire[16:0]fl;wire[3:0]fb,highwater;
 gw_wbpath d(clk,acc,cmd,src,line,pv,half,pi,pd,unsafe,wv,wd,freeze,35'b0,
 closed,drained,pair_bad,delivery_bad,anomaly,pairs,compared,pair_errors,delivery_errors,
 first,kind,fl,fb,p1,p2,w,highwater,rr,rrdata);
 task tick;begin @(negedge clk);end endtask
 task start;begin tick;acc=1;tick;acc=0;end endtask
 integer mode=0,i;reg[31:0]a,b,c;reg want_pair,want_delivery,want_anomaly;
 initial begin
  if($value$plusargs("MODE=%d",mode))begin end
  if(mode==6)begin tick;acc=1;freeze=1;tick;acc=0;freeze=0;end
  else start;
  for(i=0;i<16;i=i+1)begin
   a=32'h12348000+(i*32'h07010031);b=a;
   if(i==7)begin
    if(mode==1)a=a^32'h00400000; // unused upper half: pair only
    if(mode==2)a=a^32'h00000004; // used lower half propagated into W
    if(mode==3)b=b^32'h00200000; // used upper half propagated into W
    if(mode==4)begin a=a^32'h00000004;b=b^32'h00000004;end // both bad: generic cannot detect
   end
   c={b[31:16],a[15:0]};
   if(i==7 && mode==5)c=c^32'h00000400;
   tick;pv=1;half=0;pi=i;pd=a;
   tick;pv=0;
   if(mode==8 && i==7)unsafe=1;
   tick;unsafe=0;pv=1;half=1;pd=b;
   if(mode==9 && i==7)pi=6; // duplicate index must be anomaly
   if(mode==10 && i==7)pv=0; // missing P2
   tick;pv=0;
   if(mode==7 && i==7)freeze=1;
   tick;wv=1;wd=c;
   tick;wv=0;freeze=0;
  end
  tick;freeze=1;tick;freeze=0;repeat(2)tick;
  want_pair=mode==1 || mode==2 || mode==3;
  want_delivery=mode==5;
  want_anomaly=mode>=8;
  if(pair_bad!==want_pair || delivery_bad!==want_delivery || anomaly!==want_anomaly)
   $fatal(1,"flags mode%0d pair%b delivery%b anomaly%b",mode,pair_bad,delivery_bad,anomaly);
  if(!want_anomaly && (pairs!=16 || compared!=16 || !drained))$fatal(1,"counts/drain %d %d %b",pairs,compared,drained);
  if((want_pair||want_delivery) && (!first || fl!=17'h9ff || fb!=7 || kind!=(want_pair?1:2)))$fatal(1,"first record");
  if(mode==1 && (w!==0 || kind!=1))$fatal(1,"claimed W valid on pair record");
  // Freeze rejects later transactions; first record and counts must remain.
  start;tick;pv=1;pd=32'hffffffff;tick;pv=0;repeat(2)tick;
  if(!want_anomaly && (pairs!=16 || compared!=16))$fatal(1,"recording after freeze");
  $display("PASS mode%0d pairs%0d compared%0d kind%0d P1%h P2%h W%h anomaly%b",mode,pairs,compared,kind,p1,p2,w,anomaly);$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
