`timescale 1ns/1ps
// Compare compact state against the original byte-retaining implementation.
// Provisional endpoint outputs are intentionally unspecified until found.
module tb_msc_equivalence;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,clear=0,valid=0;reg [7:0] data=0;
 wire f,m,rf,rm;wire [29:0] value,reference_value;
 usb_msc_descriptor dut(clk,rst,clear,valid,data,f,m,value[29:22],value[21:18],value[17:14],value[13:7],value[6:0]);
 usb_msc_descriptor_reference refdut(clk,rst,clear,valid,data,rf,rm,reference_value[29:22],reference_value[21:18],reference_value[17:14],reference_value[13:7],reference_value[6:0]);
 integer n,j,k,checks=0,found_checks=0;reg [31:0] rng=32'h12345678;
 task step(input v,input [7:0] b);begin
 @(negedge clk);valid=v;data=b;
 @(posedge clk);#1;
 if({f,m}!=={rf,rm} || (f && value!==reference_value))$fatal(1,"descriptor mismatch at check %0d",checks);
 checks=checks+1;if(f)found_checks=found_checks+1;
 rng=(rng<<1)^{32{rng[31]}}&32'h04c11db7;
 end endtask
 task put(input [7:0] b);begin step(1,b);if(rng[3:0]==0)step(0,0);end endtask
 initial begin
 repeat(3)@(negedge clk);rst=0;
 for(n=0;n<4000;n=n+1)begin
 clear=1;step(0,0);clear=0;
 for(j=0;j<3;j=j+1)begin
 put(9);put(4);put(rng[7:0]);put(n%7==0?1:0);put(2);put(8);put(6);put(n%11==0?8'h62:8'h50);put(0);
 for(k=0;k<2;k=k+1)begin
 put(7);put(5);put((k==0?8'h80:0)|((rng[3:0]==0)?1:rng[3:0]));put(n%13==0?3:2);put(8<<rng[1:0]);put(0);put(0);
 end
 // Unknown descriptors and occasional malformed streams.
 put(n%17==0?1:5);put(8'h24);put(rng);put(rng>>8);put(rng>>16);
 end
 end
 if(found_checks==0)$fatal(1,"vacuous comparison");
 $display("PASS compact MSC equivalence: %0d cycle checks, %0d selected-interface checks",checks,found_checks);$finish;
 end
endmodule
