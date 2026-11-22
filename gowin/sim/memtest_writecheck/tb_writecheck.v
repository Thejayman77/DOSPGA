`timescale 1ns/1ps
module tb;
 reg clk=0;always #5 clk=~clk;
 reg e0=0,en=0;reg[15:0] msg=0;reg[3:0] mask=0;
 reg[24:0]addr=0;reg[10:0]ram_addr=0;reg[31:0]data=0;
 wire[127:0]report;
 gw_memtest_writecheck dut(clk,e0,msg,en,mask,addr,ram_addr,data,report);
 task tick;begin @(negedge clk);end endtask
 task out(input[15:0]v);begin tick;e0=1;msg=v;tick;e0=0;end endtask
 function[15:0]pattern(input[15:0]a,input[15:0]it);
 reg[15:0]v;integer k;begin v=a;for(k=0;k<3;k=k+1)v={v[14:0],v[15]};pattern=v^it^16'h2000^16'h5a3c;
`ifdef GW_MTADDRMIX
`ifdef GW_MTALTERNATE
if(!it[0]) pattern=pattern ^ (a & 16'hffdf);
`else
pattern=pattern ^ (a & 16'hffdf);
`endif
`endif
end endfunction
 task wr(input[24:0]a,input[15:0]v,input[3:0]m);
 begin tick;addr=a;data={v,v};mask=m;en=1;ram_addr=a[12:2];tick;en=0;end endtask
 integer mode=0,i,j; reg[15:0] test_it;reg[15:0]v,target,wrong;reg[3:0]m;integer expected_count=0;
 initial begin
  if($value$plusargs("MODE=%d",mode))begin end
  wr(25'h20002,16'hffff,4'hc);repeat(2)tick;
  if(report[63:32]!==0) $fatal(1,"counted before start");
  if(mode==0)begin
   for(j=0;j<16;j=j+1)begin
    out(16'h0030);
    for(i=0;i<65536;i=i+2)begin
     v=pattern(i,j);m=(i&2) ? 4'hc : 4'h3;
     if((i&6)==0)begin
      wr(25'h20000+i,{8'hff,v[7:0]},4'h1);
      wr(25'h20000+i,{v[15:8],8'hff},4'h2);
      expected_count=expected_count+2;
     end else begin wr(25'h20000+i,v,m);expected_count=expected_count+1;end
    end
    if(j==0)begin wr(25'h28888,16'hc0de,4'h3);wr(25'h2888a,16'h5eed,4'hc);expected_count=expected_count+2;end
    out(16'h0031);wr(25'h20002,16'hffff,4'hc);
    out(16'h0040);wr(25'h20000,16'hffff,4'h3);
   end
   repeat(2)tick;
   if(report[125] || report[63:32]!==expected_count || report[119:112]!==16)
    $fatal(1,"clean false alarm/count %h expected %d",report,expected_count);
  end else begin
   test_it=mode>=4 ? 16'd1 : 16'd0;
   if(test_it) begin out(16'h0030);out(16'h0031);end
   out(16'h0030);
   wr(25'h28888,test_it ? pattern(16'h8888,test_it) : 16'hc0de,4'h3);wr(25'h2888a,test_it ? pattern(16'h888a,test_it) : 16'h5eed,4'hc);expected_count=2;
   wr(25'h10002,16'hffff,4'hc);
   target=mode==2 ? 16'h6e02 : 16'h0420;
   v=pattern(target,test_it);wrong=(mode==3 || mode==5) ? v^16'h0020 : pattern(target+4,test_it);m=mode==2 ? 4'hc : 4'h1;
   wr(25'h20000+target,v,m);expected_count=3;
   if(mode==3 || mode==5)begin
    tick;addr=25'h20000+target;data={v^16'h0020,v^16'h0020};mask=m;en=1;e0=1;msg=16'h0bf0;
    tick;en=0;e0=0;
   end else begin wr(25'h20000+target,pattern(target+4,test_it),m);out(16'h0bf0);end
   expected_count=4;repeat(3)tick;
   if(!report[125] || report[111:96]!==target || report[95:80]!==wrong || report[79:64]!==v || report[15:0]!==test_it || report[63:32]!==expected_count)
    $fatal(1,"bad capture %h",report);
   wr(25'h20002,16'hffff,4'hc);repeat(3)tick;
   if(report[111:96]!==target || report[63:32]!==expected_count) $fatal(1,"changed after freeze");
  end
  $display("PASS mode %d report %h count %d",mode,report,expected_count);$finish;
 end
 initial begin #40000000;$fatal(1,"timeout");end
endmodule
