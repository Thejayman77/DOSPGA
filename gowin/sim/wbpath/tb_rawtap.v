`timescale 1ns/1ps
module tb_rawtap;
 reg clk=0;always #5 clk=~clk;
 reg ea=0,eb=0,wa=0,wb=0;reg[3:0] ma=0,mb=0;
 reg[10:0] aa=0,ab=0;reg[31:0] da=0,db=0;
 wire[31:0] qa,qb,raw;
 cache dut(.clock_a(clk),.clock_b(clk),.enable_a(ea),.enable_b(eb),
 .wren_a(wa),.wren_b(wb),.byteena_a(ma),.byteena_b(mb),
 .address_a(aa),.address_b(ab),.data_a(da),.data_b(db),.q_a(qa),.q_b(qb),.dbg_raw_a(raw));
 task tick;begin @(posedge clk);#1;@(negedge clk);end endtask
 initial begin
 @(negedge clk);eb=1;wb=1;mb=15;ab=17;db=32'ha1baa1a8;tick;
 eb=0;wb=0;ea=1;aa=17;tick;
 if(raw!==32'ha1baa1a8 || qa!==raw)$fatal(1,"normal read mapping");
 tick;if(raw!==32'ha1baa1a8 || qa!==raw)$fatal(1,"second read mapping");
 // Force a forwarding error after the RAM read, leaving the storage alone.
 force dut.lane[0].ram.wr_a=1'b1;force dut.lane[0].ram.wd_a=8'hac;#1;
 if(raw!==32'ha1baa1a8 || qa!==32'ha1baa1ac)$fatal(1,"raw tap not independent of mux");
 release dut.lane[0].ram.wr_a;release dut.lane[0].ram.wd_a;tick;
 if(raw!==32'ha1baa1a8 || qa!==raw)$fatal(1,"recovery read");
 // Corrupt storage: both the raw output and functional output must show it.
 ea=0;eb=1;wb=1;mb=1;db=32'h000000ac;tick;
 eb=0;wb=0;ea=1;tick;
 if(raw!==32'ha1baa1ac || qa!==raw)$fatal(1,"stored-error observation");
 $display("PASS raw tap: all lanes, repeated read, forced forwarding error, stored error");$finish;
 end
endmodule
