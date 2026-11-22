`timescale 1ns/1ps
// Replay actual system edges. Faults alter observations, not functional RTL.
module tb_replay;
 reg clk=0; always #5 clk=~clk;
 reg acc=0,src=0,pv=0,half=0,unsafe=0,wv=0,freeze=0;
 reg [1:0]cmd=0;reg[16:0]line=0;
 reg[3:0]pi=0;reg[31:0]pd=0,wd=0;
 wire closed,drained,pair_bad,delivery_bad,anomaly,first,ready;
 wire[31:0]pairs,compared,pe,de,p1,p2,w;
 wire[2:0]kind;wire[16:0]fl;wire[3:0]fb,hw;
 wire[255:0]report;
 gw_wbpath d(clk,acc,cmd,src,line,pv,half,pi,pd,unsafe,wv,wd,freeze,35'b0,
 closed,drained,pair_bad,delivery_bad,anomaly,pairs,compared,pe,de,
 first,kind,fl,fb,p1,p2,w,hw,ready,report);
 integer fd,n,mode=0,transactions=0,changed=0;
 reg target=0;reg want_pair,want_delivery;reg[16:0]target_line=0;
 reg[1023:0]path;
 initial begin
  if(!$value$plusargs("TRACE=%s",path))$fatal(1,"TRACE required");
  if($value$plusargs("MODE=%d",mode))begin end
  fd=$fopen(path,"r");if(!fd)$fatal(1,"open trace");
  while(!$feof(fd))begin
   @(negedge clk);
   n=$fscanf(fd,"%h %h %h %h %h %h %h %h %h %h %h %h\n",
      acc,cmd,src,line,pv,half,pi,pd,unsafe,wv,wd,freeze);
   if(n!=12)$fatal(1,"malformed row: %0d fields",n);
   if(acc)begin
    target=(cmd==1 && src && transactions==0);
    if(cmd==1 && src)transactions=transactions+1;
    if(target)target_line=line;
   end
   if(target && pv && pi==7)begin
    if(mode==1 && !half)begin pd=pd^32'h00400000;changed=changed+1;end
    if(mode==2 && !half)begin pd=pd^32'h00000004;changed=changed+1;end
    if(mode==3 && half)begin pd=pd^32'h00200000;changed=changed+1;end
    if(mode==5)begin pd=pd^32'h00000004;changed=changed+1;end
   end
   if(target && wv && d.wn==7 && (mode==4 || mode==5))begin
    wd=wd^32'h00000004;changed=changed+1;
   end
  end
  @(negedge clk);acc=0;pv=0;wv=0;unsafe=0;
  repeat(3)@(negedge clk);
  want_pair=(mode>=1 && mode<=3);want_delivery=(mode>=2 && mode<=4);
  if(anomaly || pair_bad!==want_pair || delivery_bad!==want_delivery)
   $fatal(1,"flags mode%0d pair%b delivery%b anomaly%b",mode,pair_bad,delivery_bad,anomaly);
  if(compared!=3456 || pairs!=3456)$fatal(1,"unexpected coverage %0d/%0d",pairs,compared);
  if(mode!=0 && changed==0)$fatal(1,"injection missed");
  if((want_pair||want_delivery) && (!first || fl!=target_line || fb!=7))$fatal(1,"wrong attribution");
  if(pe!=(want_pair?1:0) || de!=(want_delivery?1:0))$fatal(1,"wrong error counts");
  $display("PASS real-edge replay mode%0d pairs%0d compared%0d pair_errors%0d delivery_errors%0d changed%0d highwater%0d",mode,pairs,compared,pe,de,changed,hw);
  $finish;
 end
endmodule
