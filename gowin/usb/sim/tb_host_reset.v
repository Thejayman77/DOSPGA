`timescale 1ns/1ps
// Real host wrapper plus the report bridge: discard an unconsumed report on
// system reset, release the PHY, and accept a fresh report afterwards.
module tb_host_reset;
 reg clk=0,cpu=0,locked=0;
 always #10.416 clk=~clk;
 always #12.345 cpu=~cpu;
 wire rst;tri dp,dn;pulldown(dp);pulldown(dn);
 usb_host_probe #(.STORAGE(1)) dut(.clk(clk),.locked(locked),
 .reset_active(rst),.storage_clk(cpu),.storage_read(1'b0),.storage_write(1'b0),
 .storage_addr(4'b0),.storage_wdata(16'b0),.mouse_ready(1'b1),
 .led_state(3'b0),.report_ready(1'b1),.usb_dp(dp),.usb_dn(dn));
 reg [1:0] cpu_reset_pipe=3;
 always @(posedge cpu or posedge rst)
 if(rst)cpu_reset_pipe<=3;else cpu_reset_pipe<={cpu_reset_pipe[0],1'b0};
 reg valid=0,consume=0;reg[63:0]data=0;wire ready,outvalid;wire[63:0]outdata;
 usb_report_cdc bridge(.sclk(clk),.srst(rst),.valid(valid),.data(data),.ready(ready),
 .dclk(cpu),.drst(cpu_reset_pipe[1]),.dvalid(outvalid),.ddata(outdata),.dready(consume));
 task send(input[63:0]d);begin
 @(negedge clk);data=d;valid=1;@(negedge clk);valid=0;
 repeat(12)@(negedge cpu);
 if(!outvalid||outdata!==d)$fatal(1,"fresh report missing");
 end endtask
 initial begin
 repeat(10)@(negedge clk);locked=1;
 repeat(15)@(negedge cpu);
 if(rst||cpu_reset_pipe)$fatal(1,"reset failed to release");
 send(64'h0400);
 // S1/PLL-ready drops while the destination has not acknowledged its report.
 locked=0;#1;if(!rst)$fatal(1,"host reset not asserted");
 repeat(10)@(negedge cpu);
 if(outvalid||!ready||dut.success||dut.error)$fatal(1,"state survived reset");
 locked=1;repeat(15)@(negedge cpu);
 if(outvalid)$fatal(1,"stale report replayed");
 send(64'h0500);consume=1;repeat(12)@(negedge cpu);
 if(outvalid||!ready)$fatal(1,"bridge did not recover");
 $display("PASS host reset: host and report bridge reset, stale packet discarded, fresh packet delivered");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
