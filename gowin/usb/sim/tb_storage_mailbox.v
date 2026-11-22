`timescale 1ns/1ps
module tb_storage_mailbox;
 reg cclk=0,uclk=0,rst=1;always #11 cclk=~cclk;always #7 uclk=~uclk;
 reg submit=0,cbuf_write=0,accept=0,finish=0,cancel=0,ubuf_write=0;
 reg [127:0] command=0;reg [31:0] usb_result=0;
 reg [8:0] cbuf_addr=0,ubuf_addr=0;
 reg [7:0] cbuf_wdata=0,ubuf_wdata=0;
 wire busy,completed,command_valid,active;wire [31:0] result;
 wire [127:0] usb_command;wire [7:0] cbuf_rdata,ubuf_rdata;
 integer completions=0,accepted=0,i,j;reg [127:0] saved;
 usb_storage_mailbox dut(.*);
 always @(posedge cclk)if(completed)completions=completions+1;
 always @(posedge uclk)if(command_valid&&accept)accepted=accepted+1;
 task send(input [127:0] cmd);
 begin @(negedge cclk);command=cmd;submit=1;@(negedge cclk);submit=0;
 if(!busy)$fatal(1,"submit lost");end endtask
 task take;
 begin wait(command_valid);@(negedge uclk);accept=1;
 @(negedge uclk);accept=0;if(!active)$fatal(1,"accept lost");end endtask
 task end_command(input [31:0] value);
 begin @(negedge uclk);usb_result=value;finish=1;
 @(negedge uclk);finish=0;wait(completed);@(negedge cclk);
 if(busy || result!==value)$fatal(1,"completion %h != %h",result,value);end endtask
 initial begin
 repeat(6)@(negedge cclk);rst=0;
 // Fill all 512 bytes using the CPU port.
 for(i=0;i<512;i=i+1)begin
 @(negedge cclk);cbuf_addr=i;cbuf_write=1;cbuf_wdata=i^8'h5a;
 end
 @(negedge cclk);cbuf_write=0;
 send(128'h0123456789abcdef_fedcba9876543210);saved=command;
 // A busy submit and RAM write must not alter the active command/buffer.
 @(negedge cclk);submit=1;command=~saved;cbuf_write=1;cbuf_wdata=0;cbuf_addr=0;
 @(negedge cclk);submit=0;cbuf_write=0;
 take();if(usb_command!==saved)$fatal(1,"command overwritten");
 for(i=0;i<512;i=i+1)begin
 @(negedge uclk);ubuf_addr=i;
 @(negedge uclk);if(ubuf_rdata!==((i^8'h5a)&255))$fatal(1,"USB read %d = %h",i,ubuf_rdata);
 end
 // USB writes all bytes, including last byte on the completion edge.
 for(i=0;i<512;i=i+1)begin
 @(negedge uclk);ubuf_addr=i;ubuf_write=1;ubuf_wdata=i^8'ha6;
 end
 usb_result=32'h12345678;finish=1;
 @(negedge uclk);ubuf_write=0;finish=0;
 wait(completed);@(negedge cclk);if(result!==32'h12345678)$fatal(1,"result");
 for(i=0;i<512;i=i+1)begin
 @(negedge cclk);cbuf_addr=i;
 @(negedge cclk);if(cbuf_rdata!==((i^8'ha6)&255))$fatal(1,"CPU read %d",i);
 end
 // No USB access while CPU owns buffer, including stale finish/write pulses.
 @(negedge uclk);ubuf_addr=0;ubuf_write=1;ubuf_wdata=0;finish=1;usb_result=0;
 repeat(4)@(negedge uclk);ubuf_write=0;finish=0;
 @(negedge cclk);cbuf_addr=0;@(negedge cclk);
 if(cbuf_rdata!==8'ha6 || result!==32'h12345678)$fatal(1,"stale USB activity");
 // Cancel before the request has crossed, held throughout offline interval.
 @(negedge uclk);cancel=1;send(12);
 wait(completed);@(negedge cclk);
 if(result!==32'h00300000 || active || command_valid)$fatal(1,"queued cancel");
 @(negedge uclk);cancel=0;
 // Cancel an accepted command, with finish asserted at the same time.
 send(13);take();@(negedge uclk);cancel=1;finish=1;usb_result=999;
 @(negedge uclk);finish=0;wait(completed);@(negedge cclk);
 if(result!==32'h00300000 || active)$fatal(1,"active cancel priority");
 @(negedge uclk);cancel=0;
 // Repeated handoff exercises both toggle polarities and varying clock phase.
 for(j=0;j<100;j=j+1)begin
 send(j+100);take();if(usb_command!==j+100)$fatal(1,"handoff %d",j);
 end_command(j+200);
 end
 repeat(4)@(negedge cclk);
 if(completions!=103 || accepted!=102)$fatal(1,"counts completion %d accepted %d",completions,accepted);
 $display("PASS storage mailbox: full sector both directions, ownership, cancellation, 100 CDC handoffs");$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
