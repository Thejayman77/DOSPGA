`timescale 1ns/1ps
module tb_msc_descriptor;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,clear=0,valid=0;reg [7:0] data=0;
 wire found,malformed;wire [7:0] interface_number;wire [3:0] in_endpoint,out_endpoint;wire [6:0] in_mps,out_mps;
 usb_msc_descriptor dut(.*);
 task put(input [7:0] b);begin @(negedge clk);data=b;valid=1;@(negedge clk);valid=0;end endtask
 task reset_scan;begin @(negedge clk);clear=1;@(negedge clk);clear=0;end endtask
 task iface(input [7:0] n,a,c,s,p);begin put(9);put(4);put(n);put(a);put(2);put(c);put(s);put(p);put(0);end endtask
 task endpoint(input [7:0] e,t,m);begin put(7);put(5);put(e);put(t);put(m);put(0);put(0);end endtask
 task check(input expected);begin #1;if(found!==expected || malformed)$fatal(1,"found %b malformed %b expected %b",found,malformed,expected);end endtask
 initial begin
 repeat(3)@(negedge clk);rst=0;
 iface(3,0,8,6,'h50);endpoint('h85,2,64);endpoint(2,2,32);check(1);
 if(interface_number!=3 || in_endpoint!=5 || out_endpoint!=2 || in_mps!=64 || out_mps!=32)$fatal;
 // First complete interface wins; later composite functions cannot overwrite.
 iface(4,0,8,6,'h50);endpoint('h81,2,64);endpoint(1,2,64);check(1);if(interface_number!=3)$fatal;
 reset_scan;iface(0,0,8,6,'h50);endpoint('h81,2,64);iface(1,0,8,6,'h50);endpoint(2,2,64);check(0);
 endpoint('h83,2,16);check(1);if(interface_number!=1 || in_endpoint!=3)$fatal;
 reset_scan;iface(0,1,8,6,'h50);endpoint('h81,2,64);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,8,6,'h62);endpoint('h81,2,64);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,3,1,1);endpoint('h81,3,8);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,8,6,'h50);endpoint('h81,2,64);endpoint('h82,2,64);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,8,6,'h50);endpoint('h80,2,64);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,8,6,'h50);endpoint('h81,2,48);endpoint(2,2,64);check(0);
 reset_scan;iface(0,0,8,6,'h50);endpoint('h91,2,64);endpoint(2,2,64);check(0);
 reset_scan;put(3);put('h24);put(99);iface(7,0,8,6,'h50);endpoint(3,2,8);endpoint('h84,2,64);check(1);
 reset_scan;put(1);#1;if(!malformed)$fatal;
 reset_scan;put(2);put(4);#1;if(!malformed)$fatal;
 $display("PASS MSC descriptor: composite interfaces, endpoint order/MPS, alternate/protocol rejection, malformed descriptors");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
