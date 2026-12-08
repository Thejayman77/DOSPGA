`timescale 1ns/1ps
module tb;
 reg clk_27=0,clk_sdr=0,clk_cpu=0,pclk=0,clk_usb=0;
 reg run_clocks=1,vlock=0,mlock=0;
 reg bios_loaded=0,key_s1=0,cmd_rst=0,tl_reset=0;
 wire usb_reset_active;
 `include "reset_under_test.vh"
 always #18.5185 clk_27=~clk_27;
 always #12.3457 if(run_clocks) clk_sdr=~clk_sdr; else clk_sdr=0;
 always #12.3457 if(run_clocks) clk_cpu=~clk_cpu; else clk_cpu=0;
 always #19.8413 if(run_clocks && clock_ready) pclk=~pclk; else pclk=0;
 always #10.4167 if(run_clocks && clock_ready) clk_usb=~clk_usb; else clk_usb=0;
 // Same asynchronous-assert/four-edge-release host reset as usb_host_probe.
 reg [3:0] host_reset_pipe=0;
 always @(posedge clk_usb or negedge usb_clock_ready)
   if(!usb_clock_ready) host_reset_pipe<=0;
   else host_reset_pipe<={host_reset_pipe[2:0],1'b1};
 assign usb_reset_active=!host_reset_pipe[3];
 task check_asserted;
  begin #1;if({vrst,mrst,crst,cpu_reset,usb_reset_active,usb_cpu_reset}!==6'b111111 || clock_ready)
    $fatal(1,"reset did not assert with stopped clocks");end
 endtask
 task wait_qualified;
  begin #1990000;if(clock_ready) $fatal(1,"qualification shorter than 2ms");
   wait(clock_ready);wait(!vrst&&!mrst&&!crst);end
 endtask
 initial begin
  #20;check_asserted();vlock=1;#2100000;check_asserted();
  mlock=1;wait_qualified();
  if(!cpu_reset || !usb_reset_active) $fatal(1,"CPU/USB released before BIOS loaded");
  bios_loaded=1;wait(!cpu_reset&&!usb_cpu_reset);
  // A CPU reset must reset both mailbox ends, without requalifying the PLLs.
  @(negedge clk_cpu);tl_reset=1;repeat(8) @(negedge clk_cpu);
  if(!cpu_reset || !usb_reset_active || !usb_cpu_reset || !clock_ready) $fatal(1,"CPU reset coordination");
  tl_reset=0;wait(!cpu_reset&&!usb_cpu_reset);
  #3;vlock=0;check_asserted();#2;vlock=1;wait_qualified();wait(!usb_cpu_reset);
  #3;mlock=0;check_asserted();#2;mlock=1;wait_qualified();wait(!usb_cpu_reset);
  run_clocks=0;#100;mlock=0;check_asserted();mlock=1;#2100000;
  if({vrst,mrst,crst,cpu_reset,usb_reset_active,usb_cpu_reset}!==6'b111111) $fatal(1,"released without clocks");
  run_clocks=1;wait(!cpu_reset&&!usb_cpu_reset);
  $display("PASS DOSPGA top reset wiring: both PLLs, 2ms qualification, BIOS hold, CPU reset, stopped domains");$finish;
 end
 initial begin #16000000;$fatal(1,"timeout");end
endmodule
