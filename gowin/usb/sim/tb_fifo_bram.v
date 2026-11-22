`timescale 1ns/1ps
module tb_fifo_bram;
 reg clk_i=0,rst_i=1;always #5 clk_i=~clk_i;
 reg [7:0]data_i=0;reg push_i=0,pop_i=0,flush_i=0;
 wire af,ae,bf,be;wire [7:0]ad,bd;
 integer i;reg [31:0] rng=32'hfe120ac7;
 usbh_fifo a(.clk_i(clk_i),.rst_i(rst_i),.data_i(data_i),.push_i(push_i),.pop_i(pop_i),.flush_i(flush_i),.full_o(af),.empty_o(ae),.data_o(ad));
 usbh_fifo_bram b(.clk_i(clk_i),.rst_i(rst_i),.data_i(data_i),.push_i(push_i),.pop_i(pop_i),.flush_i(flush_i),.full_o(bf),.empty_o(be),.data_o(bd));
 task check;
 begin #1;if(af!==bf || ae!==be || (!ae && ad!==bd))$fatal(1,"FIFO mismatch cycle %d full %b/%b empty %b/%b data %h/%h",i,af,bf,ae,be,ad,bd);end endtask
 initial begin
 repeat(3)@(negedge clk_i);rst_i=0;
 for(i=0;i<100000;i=i+1)begin
 @(negedge clk_i);
 rng=rng^(rng<<13);rng=rng^(rng>>17);rng=rng^(rng<<5);
 data_i=rng[15:8];push_i=rng[0];pop_i=rng[1];flush_i=rng[7:2]==0;
 if(i<80)begin push_i=1;pop_i=0;flush_i=0;end
 if(i>=80 && i<160)begin push_i=0;pop_i=1;flush_i=0;end
 if(i==20000 || i==60000)rst_i=1;
 if(i==20001 || i==60001)rst_i=0;
 @(posedge clk_i);check;
 end
 $display("PASS packet FIFO: 100000 differential cycles, wrap/full/empty, simultaneous push/pop/flush and reset");$finish;
 end
endmodule
