`timescale 1ns/1ps
module tb_pattern;
 reg clk=0;always #5 clk=~clk;
 reg acc=0,src=1,pv=0,half=0,unsafe=0,wv=0,freeze=0;
 reg[1:0]cmd=1;reg[16:0]line=17'ha22;reg[3:0]pi=0;reg[31:0]pd=0,wd=0;
 reg[34:0]pattern=0;
 wire first,anomaly;wire[2:0]kind;wire[31:0]p1,p2,w;
 gw_wbpath d(.clk(clk),.acc(acc),.src(src),.cmd(cmd),.line(line),
 .pv(pv),.half(half),.pi(pi),.pd(pd),.unsafe(unsafe),.wv(wv),.wd(wd),.freeze(freeze),.pattern(pattern),
 .first(first),.first_kind(kind),.first_p1(p1),.first_p2(p2),.first_w(w),.anomaly(anomaly));
 integer mode=0,i,j,iteration=0;reg[1:0]sent=0;reg[31:0]v;reg[15:0]off,lo,hi;
 function [15:0] refword(input[15:0]a);reg[31:0]rot;begin
  rot=(a<<3)|(a>>13);refword=rot[15:0]^16'h7a3c^iteration;
  if(!(iteration&1))refword=refword^(a&16'hffdf);
  if(iteration==0 && a==16'h8888 && sent[0])refword=16'hc0de;
  if(iteration==0 && a==16'h888a && sent[1])refword=16'h5eed;
 end endfunction
 task tick;begin @(negedge clk);end endtask
 initial begin
  if($value$plusargs("MODE=%d",mode))begin end
  if(mode==6)iteration=1;
  if(mode==7)sent=1;
  if(mode==8)sent=3;
  pattern={mode!=4,sent,16'(iteration),16'h8000};
  tick;acc=1;tick;acc=0;
  for(i=0;i<16;i=i+1)begin
   off=16'h8880+i*4;lo=refword(off);hi=refword(off+2);v={hi,lo};
   if(i==7 && (mode==1 || mode==4))v=v^4;
   tick;pv=1;half=0;pi=i;pd=v;
   if(i==7 && mode==2)pd=pd^32'h00400000;
   tick;pv=0;tick;pv=1;half=1;pd=v;tick;pv=0;
   tick;wv=1;wd=v;if(i==7 && mode==3)wd=wd^4;
   tick;wv=0;
  end
  repeat(3)tick;
  if(anomaly)$fatal(1,"anomaly");
  if(mode>=1 && mode<=3)begin
   if(!first || kind!=(mode==1?3:mode==2?1:2))$fatal(1,"classification mode%0d kind%0d",mode,kind);
  end else if(first)$fatal(1,"false mismatch mode%0d",mode);
  if(d.pattern_compared!=(mode==4?0:16))$fatal(1,"qualified count");
  $display("PASS pattern mode%0d qualified%0d kind%0d",mode,d.pattern_compared,kind);$finish;
 end
endmodule
