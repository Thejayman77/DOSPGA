`timescale 1ns/1ps
module tb_shadow;
 reg clk=0;always #5 clk=~clk;
 reg ea=0,eb=0,wa=0,wb=0,freeze=0;
 reg[3:0]ma=0,mb=0;reg[10:0]aa=0,ab=0;reg[31:0]da=0,db=0;
 wire[31:0]qa,qb,raw;wire ready;wire[255:0]report;
 cache dut(.clock_a(clk),.clock_b(clk),.enable_a(ea),.enable_b(eb),.wren_a(wa),.wren_b(wb),
 .byteena_a(ma),.byteena_b(mb),.address_a(aa),.address_b(ab),.data_a(da),.data_b(db),
 .q_a(qa),.q_b(qb),.dbg_raw_a(raw),.shadow_freeze(freeze),.shadow_ready(ready),.shadow_report(report));
 task tick;begin @(posedge clk);#1;@(negedge clk);end endtask
 task idle;begin ea=0;eb=0;wa=0;wb=0;repeat(4)tick;end endtask
 integer mode=0,i;reg[255:0]saved;
 initial begin
 if($value$plusargs("MODE=%d",mode))begin end
 @(negedge clk);
 // Both initialization images, including the permuted upper address half.
 ea=1;eb=1;aa=0;ab=1024;tick;aa=37;ab=1071;tick;idle;
 // Back-to-back full and partial writes to distinct addresses on both ports.
 for(i=0;i<48;i=i+1)begin
  ea=1;eb=1;wa=1;wb=1;aa=i+10;ab=i+1100;ma=15;mb=15;
  da=32'h12345678^(i*32'h01010101);db=~da;tick;
  wa=0;wb=0;tick;
  wa=1;wb=1;ma=1<<(i%4);mb=1<<((i+1)%4);da=32'haabbccdd;db=32'hfedcba98;tick;
  wa=0;wb=0;tick;
 end
 idle;if(ready)$fatal(1,"false initial/clean mismatch %h",report);
 ea=1;wa=1;ma=15;aa=17;da=32'ha1baa1a8;tick;idle;
 if(mode==1 || mode==2 || mode==4 || mode==7 || mode==8)dut.lane[0].ram.mem[17]=8'hac;
 if(mode==3)dut.shadow.copy[0].ram.mem[17^1024]=8'h53; // decoded AC, actual A8
 if(mode==5 || mode==6)begin
  ea=1;eb=1;wa=1;wb=0;aa=17;ab=17;ma=1;da=32'hac;if(mode==6)freeze=1;tick;idle;
 end else begin
  if(mode==2)begin eb=1;wb=0;ab=17;end
  else begin ea=1;wa=0;aa=17;end
  if(mode==7)freeze=1;
  if(mode==8)begin ea=0;eb=0;freeze=1;tick;ea=1;end
  tick;
  if(mode==4)freeze=1;
  idle;
 end
 if(mode==0 || mode==8)begin
  if(mode==0 && ready)$fatal(1,"unexpected ready");freeze=1;repeat(5)tick;
  if(!ready || report[255:240]!=16'h9000)$fatal(1,"clean drain %h",report);
 end else if(mode==5 || mode==6)begin
  if(!ready || report[255:240]!=16'hc000)$fatal(1,"collision not marked %h",report);
 end else begin
  if(!ready || report[239:224]!=17)$fatal(1,"missing/wrong address %h",report);
  if(mode==2 && report[253]!=1)$fatal(1,"wrong port B label");
  if(mode!=2 && report[253]!=0)$fatal(1,"wrong port A label");
  if(mode==3)begin
   if(report[191:160]!=32'ha1baa1a8 || report[159:128]!=32'ha1baa1ac)$fatal(1,"shadow injection %h",report);
  end else if(report[191:160]!=32'ha1baa1ac || report[159:128]!=32'ha1baa1a8)$fatal(1,"real injection %h",report);
 end
 saved=report;repeat(5)tick;if(report!==saved)$fatal(1,"first record overwritten");
 $display("PASS shadow mode%0d status%h addr%h actual%h reference%h reads%0d",mode,report[255:240],report[239:224],report[191:160],report[159:128],report[63:32]);$finish;
 end
endmodule
