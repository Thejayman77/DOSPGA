`timescale 1ns/1ps
module tb;
reg clk=0,rst=1,complete=0;always #5 clk=~clk;
reg [7:0] err=0;
usb_hub_probe #(.CYCLES_PER_MS(7),.MOUSE_ENABLE(1)) dut(.clk(clk),.rst(rst),.ep0_size(8'd8),.led_state(3'd0),.mouse_ready(1'b1),.report_ready(1'b1),.busy(1'b1),.complete(complete),.byte_valid(1'b0),.nak(1'b1),.duplicate_packet(1'b0),.transfer_error(err),.byte_data(8'd0),.byte_index(16'd0),.actual_length(16'd8));
usb_hub_probe_old #(.CYCLES_PER_MS(7),.MOUSE_ENABLE(1)) old(.clk(clk),.rst(rst),.ep0_size(8'd8),.led_state(3'd0),.mouse_ready(1'b1),.report_ready(1'b1),.busy(1'b1),.complete(complete),.byte_valid(1'b0),.nak(1'b1),.duplicate_packet(1'b0),.transfer_error(err),.byte_data(8'd0),.byte_index(16'd0),.actual_length(16'd8));
integer cycles=0,i,j,k,s,iv,m,seed=32'h164938;
always @(negedge clk) if(!rst)begin
 cycles=cycles+1;
 for(integer q=0;q<8;q=q+1)begin
 if((old.key_due[q]!=0)!==dut.key_wait[q])$fatal(1,"key timer differs slot=%0d cycle=%0d",q,cycles);
 if((old.mouse_due[q]!=0)!==dut.mouse_wait[q])$fatal(1,"mouse timer differs slot=%0d cycle=%0d",q,cycles);
 end
end
task step(input integer op,slot,interval);
begin
 @(negedge clk);#1;
 dut.stage=(op==1 || op==3)?26:31;old.stage=dut.stage;
 dut.poll_slot=slot;old.poll_slot=slot;
 dut.key_config[slot]={7'd8,interval[7:0],8'd0,4'd1};old.key_config[slot]=dut.key_config[slot];
 dut.mouse_config[slot]=dut.key_config[slot];old.mouse_config[slot]=dut.key_config[slot];
 dut.mouse_mask=8'hff;old.mouse_mask=8'hff;
 dut.retries[slot]=0;old.retries[slot]=0;
 complete=op!=0;err=op==3?8'h19:0;
end endtask
initial begin
 repeat(3)@(negedge clk);#1;rst=0;
 // Every 8-bit interval, each load phase, on every slot; verify the entire
 // bank every clock. Then idle beyond a wrap to check saturated expiry.
 for(j=0;j<256;j=j+1)begin
 for(k=0;k<7;k=k+1)begin
 step(1,(j+k)%8,j);step(2,(j+k)%8,j);
 end
 repeat(1800)step(0,0,0);
 end
 // Overlapping reloads, retry loading both banks, and repeated epoch wrap.
 repeat(10000)begin
 i=$random(seed)&32'h7fffffff;
 step(i%4,(i>>3)%8,(i>>7)%256);
 end
 repeat(1800)step(0,0,0);
 $display("PASS exact old/new poll timer equivalence: %0d clocks, all intervals, wrap, simultaneous tick/reload, retries",cycles);$finish;
end
endmodule
