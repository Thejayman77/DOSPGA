`timescale 1ns/1ps
module tb_sp;
 reg clk=0;always #5 clk=~clk;
 reg ea=0,eb=0,wa=0,wb=0;
 reg[4:0]aa=0,ab=0;reg[7:0]da=0,db=0;
 wire[7:0]qa,qb,ra,rb,sqa,sqb,sra,srb;wire wr,swr;
 gw_tdp_ram #(.AW(5),.DW(8),.INIT("init.hex")) reference_ram(
 .clk_a(clk),.clk_b(clk),.ce_a(ea),.ce_b(eb),.we_a(wa),.we_b(wb),
 .addr_a(aa),.addr_b(ab),.din_a(da),.din_b(db),.q_a(qa),.q_b(qb),.dbg_ram_qa(ra),.dbg_ram_qb(rb),.dbg_wr_b(wr));
 gw_cache_sp_lane #(.AW(5),.DW(8),.INIT("init.hex")) candidate_ram(
 .clk_a(clk),.clk_b(clk),.ce_a(ea),.ce_b(eb),.we_a(wa),.we_b(wb),
 .addr_a(aa),.addr_b(ab),.din_a(da),.din_b(db),.q_a(sqa),.q_b(sqb),.dbg_ram_qa(sra),.dbg_ram_qb(srb),.dbg_wr_b(swr));
 integer i,sel,checks=0;integer writes_a=0,writes_b=0,reads_a=0,reads_b=0;
 task step;
 begin
 @(posedge clk);#1;
 if({qa,qb,ra,rb,wr}!=={sqa,sqb,sra,srb,swr})
 $fatal(1,"SP mismatch step%0d reference=%h candidate=%h",checks,{qa,qb,ra,rb,wr},{sqa,sqb,sra,srb,swr});
 checks++;
 if(ea)begin if(wa)writes_a++;else reads_a++;end
 if(eb)begin if(wb)writes_b++;else reads_b++;end
 @(negedge clk);
 end endtask
 initial begin
 @(negedge clk);
 if($test$plusargs("COLLIDE"))begin ea=1;eb=1;step();$fatal(1,"overlap guard missed");end
 ea=1;step();ea=0;eb=1;step();eb=0;
 for(i=0;i<10000;i++)begin
 sel=$urandom_range(0,2);ea=sel==1;eb=sel==2;
 wa=$urandom_range(0,1);wb=$urandom_range(0,1);
 aa=$urandom_range(0,31);ab=$urandom_range(0,31);da=$urandom;db=$urandom;
 step();
 end
 // All cells read back via both logical ports, with switches and idle holds.
 wa=0;wb=0;
 for(i=0;i<32;i++)begin aa=i;ab=i;ea=1;eb=0;step();ea=0;step();eb=1;step();eb=0;step();end
 $display("SP PASS checks=%0d writeA=%0d writeB=%0d readA=%0d readB=%0d",checks,writes_a,writes_b,reads_a,reads_b);$finish;
 end
endmodule
