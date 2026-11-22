`timescale 1ns/1ps
// Seed an enumerated hub, then exercise the real polling/LED/merge scheduler.
module tb_storage_slot;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,storage_request=1,storage_release=0,busy=0,complete=0;
 wire storage_grant,start,interrupt_in;wire [6:0] target;
 wire [7:0] stage,error;integer grants=0,keys=0,mice=0,i;
 usb_hub_probe #(.CYCLES_PER_MS(100000),.MOUSE_ENABLE(1),.STORAGE(1)) dut(
 .clk(clk),.rst(rst),.storage_recover(1'b0),.storage_request(storage_request),.storage_release(storage_release),.storage_grant(storage_grant),
 .ep0_size(8'd64),.led_state(3'b0),.mouse_ready(1'b1),.report_ready(1'b1),
 .busy(busy),.complete(complete),.byte_valid(1'b0),.nak(1'b1),.duplicate_packet(1'b0),
 .transfer_error(8'b0),.byte_data(8'b0),.byte_index(16'b0),.actual_length(16'b0),
 .start(start),.interrupt_in(interrupt_in),.target(target),.stage(stage),.error(error));
 always @(negedge clk)begin
 complete=0;
 if(start)begin
 if(storage_grant)$fatal(1,"HID launched during storage ownership");
 if(!interrupt_in)$fatal(1,"unexpected control request");
 if(stage==26)keys=keys+1;else if(stage==31)mice=mice+1;else $fatal(1,"bad stage");
 complete=1;
 end
 end
 initial begin
 repeat(3)@(negedge clk);#1;rst=0;
 // Equivalent to enumeration completing: one keyboard and mouse on port 1.
 dut.stage=25;dut.success=1;dut.port_count=4;dut.keyboard_mask=1;dut.mouse_mask=1;
 dut.key_config[0]={7'd8,8'd0,8'd0,4'd3};dut.mouse_config[0]={7'd3,8'd0,8'd1,4'd1};
 dut.led_valid=1;dut.led_sent[0]=0;
 for(i=0;i<4;i=i+1)begin
 wait(storage_grant);#1;
 if(keys!=i || mice!=i)$fatal(1,"storage starved HID: grants %d key %d mouse %d",i,keys,mice);
 grants=grants+1;busy=1;
 repeat(15)begin @(negedge clk);#1;if(start || !storage_grant)$fatal(1,"ownership lost");end
 storage_release=1;@(negedge clk);#1;storage_release=0;busy=0;
 end
 storage_request=0;
 repeat(100)@(negedge clk);
 if(error!=0 || keys<=4 || mice<=4 || storage_grant)$fatal(1,"HID did not resume");
 $display("PASS storage scheduler: one grant per HID round, both input classes progress, ownership retained");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
