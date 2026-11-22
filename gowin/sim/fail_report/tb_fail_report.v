`timescale 1ns/1ps
module tb;
 reg clk=0; always #5 clk=~clk;
 reg acc=0,wbeat=0,pv=0,e0=0; reg [31:0] wd=0,pd=0; reg[3:0] pi=0; reg[15:0] data=0;
 wire [15:0] sel,q; wire own,ready; wire[191:0] report; wire cleared;
 wire freeze=e0 && data==16'h0bf0;
 gw_fail_report rep(.clk(clk),.e0(e0),.data(data),.cap_q(q),.own(own),.cap_sel(sel),.ready(ready),.report(report));
 gw_wbcheck chk(.clk(clk),.acc(acc),.acc_cmd(2'b01),.acc_src(1'b1),.acc_addr(21'h9ff0),
 .wbeat(wbeat),.wdata(wd),.rbeat(1'b0),.rdata(32'd0),.mark_fail(freeze),.cap_sel(sel),.cap_q(q),
 .p_v(pv),.p_idx(pi),.p_dw(pd),.cleared(cleared));
 task tick; begin @(negedge clk); end endtask
 task out(input[15:0] d); begin tick; e0=1;data=d; tick;e0=0;end endtask
 integer i,mode=0; reg[15:0] wp=16'h5455, pp=16'h5555;
 initial begin
  if($value$plusargs("MODE=%d",mode)) begin end
  if(mode==1) pp=16'h5455;
  if(mode==2) wp=16'h5555;
  wait(cleared); repeat(5) tick;
  acc=1;tick;acc=0;
  for(i=0;i<16;i=i+1) begin
   pv=(mode!=5);pi=i;pd={10'd0,pp[i],21'd0};tick;pv=0;
   wbeat=1;wd={10'd0,wp[i],21'd0};tick;
   pv=0;wbeat=0;tick;
  end
  // Freeze immediately after final beat; pending CRC/table updates must drain.
  out(16'h0bf0);
  if(mode!=3) begin
   out(3);out(mode==4 ? 16'h1000 : 16'h2000);out(16'h7fe2);
   out(16'h852d);out(16'h850d);out(2);out(mode==6 ? 16'h0e6e : 16'h0bad);
  end
  wait(ready);tick;
  if(mode==3) begin if(report[47:32]!==16'hdead) $fatal(1,"timeout not flagged"); end
  else if(mode==6) begin if(report[47:32]!==16'hdead) $fatal(1,"bad packet accepted"); end
  else if(mode==4) begin if(report[47:32]!==16'hbad0) $fatal(1,"region not rejected"); end
  else begin
   if(report[191:96]!==96'h0003000220007fe2852d850d) $fatal(1,"packet %h",report);
   if(report[95:80]!==wp || report[79:64]!==(mode==5 ? 16'h0000 : pp) || report[63:48]!==(mode==5 ? 16'h0001 : 16'h0003) || report[47:46]!==2'b11)
    $fatal(1,"entry wrong %h",report);
   if(report[31:0]!==0) $fatal(1,"anomaly %h",report);
  end
  // More E0 traffic (including markers) cannot overwrite first evidence.
  out(16'h0bf0);out(16'hffff);repeat(10)tick;
  if(mode<3 && report[191:176]!==3) $fatal(1,"overwritten");
  $display("PASS mode %0d report %h",mode,report);$finish;
 end
 initial begin #12000000; $fatal(1,"test timeout");end
endmodule
