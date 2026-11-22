`timescale 1ns/1ps
// Source -> real CDC -> real 8042. The host stalls at every packet byte.
module tb_mouse_buttons;
 reg clk=0,uclk=0;always #12 clk=~clk;always #10 uclk=~uclk;
 reg reset=1,valid=0;reg[23:0]report=0;wire ready,mvalid,mready;wire[23:0]mreport;
 usb_mouse_cdc cdc(.sclk(uclk),.srst(reset),.valid(valid),.data(report),.ready(ready),
 .dclk(clk),.drst(reset),.dvalid(mvalid),.ddata(mreport),.dready(mready));
 reg CS=0,WR=0,cmd=0;reg[7:0]din=0;wire[7:0]dout;wire I_MOUSE;
 KB_Mouse_8042 dut(.clk(clk),.usb_reset(reset),.usb_mouse_report(mreport),.usb_mouse_valid(mvalid),.usb_mouse_ready(mready),
 .usb_report(64'b0),.usb_valid(1'b0),.usb_ready(),.usb_leds(),
 .CS(CS),.WR(WR),.cmd(cmd),.din(din),.dout(dout),.I_KB(),.I_MOUSE(I_MOUSE),.CPU_RST(),
 .PS2_CLK1_I(1'b1),.PS2_DATA1_I(1'b1),.PS2_CLK2_I(1'b1),.PS2_DATA2_I(1'b1),
 .PS2_CLK1_O(),.PS2_DATA1_O(),.PS2_CLK2_O(),.PS2_DATA2_O());
 defparam dut.virtual_mouse.CLK_HZ=100000;
 task outb(input c,input[7:0]v);begin
 @(negedge clk);CS=1;WR=1;cmd=c;din=v;@(negedge clk);CS=0;WR=0;repeat(3)@(negedge clk);
 end endtask
 task get(input[7:0]v);integer timeout;begin
 @(negedge clk);cmd=1;#1;timeout=0;
 while(!dout[0]&&timeout<20000)begin @(negedge clk);timeout=timeout+1;end
 if(timeout==20000)$fatal(1,"missing byte %02x",v);
 if(!dout[5]||!I_MOUSE)$fatal(1,"missing AUX ownership");
 cmd=0;#1;if(dout!==v)$fatal(1,"expected %02x got %02x",v,dout);
 CS=1;WR=0;@(negedge clk);CS=0;repeat(6)@(negedge clk);
 end endtask
 task mc(input[7:0]v);begin outb(1,8'hd4);outb(0,v);get(8'hfa);end endtask
 task send(input[23:0]v);begin
 @(negedge uclk);report=v;valid=1;
 @(posedge uclk);while(!ready)@(posedge uclk);
 @(negedge uclk);valid=0;
 end endtask
 task available;integer timeout;begin
 @(negedge clk);cmd=1;#1;timeout=0;
 while(!dout[0]&&timeout<20000)begin @(negedge clk);timeout=timeout+1;end
 if(timeout==20000)$fatal(1,"no stalled packet");
 end endtask
 task quiet;begin repeat(1500)@(negedge clk);cmd=1;#1;
 if(dout[0])$fatal(1,"duplicate packet");end endtask
 integer button,pos,cases=0;
 initial begin
 repeat(10)@(negedge clk);reset=0;outb(1,8'h60);outb(0,3);
 mc(8'hf4);mc(8'hf3);mc(200);mc(8'hf3);mc(100);
 for(button=1;button<8;button=button+1)for(pos=0;pos<3;pos=pos+1)begin
 send(24'h000100);available;
 if(pos>0)get(8'h08);if(pos>1)get(1);
 send({21'b0,button[2:0]});
 repeat(5000)@(negedge clk); // 50ms at the declared mouse clock
 send(0);repeat(1000)@(negedge clk); // release must wait behind the press
 if(pos==0)get(8'h08);if(pos<2)get(1);get(0);
 get(8'h08|button[7:0]);get(0);get(0);
 get(8'h08);get(0);get(0);quiet;cases=cases+1;
 end
 // Motion with unchanged buttons remains mergeable behind a stalled packet.
 send(24'h000100);available;send(24'h020101);send(24'h040301);
 repeat(100)@(negedge clk);send(0);repeat(1000)@(negedge clk);
 get(8'h08);get(1);get(0);
 get(8'h29);get(4);get(8'hfa);
 get(8'h08);get(0);get(0);quiet;
 // A reset command must unblock a held release without leaking old packets.
 send(24'h000100);available;send(2);repeat(5000)@(negedge clk);
 send(0);repeat(1000)@(negedge clk);
 if(!mvalid||mready)$fatal(1,"release was not held under backpressure");
 outb(1,8'ha7);get(8'h08);outb(1,8'hd4);outb(0,8'hf6);
 outb(1,8'ha8);get(8'hfa);quiet;
 if(mvalid)$fatal(1,"reset failed to unblock CDC");
 mc(8'hf4);send(24'h000100);get(8'h08);get(1);get(0);quiet;
 // Disabled mode must keep accepting state, even without a host packet reader.
 mc(8'hf5);send(1);send(2);send(4);send(0);quiet;
 // Remote mode deliberately reports the latest state on EB, not an edge queue.
 mc(8'hf0);send(1);send(2);send(4);send(0);quiet;
 mc(8'heb);get(8'h08);get(0);get(0);quiet;
 $display("PASS mouse buttons: %0d stalled packet cases, all seven button combinations through CDC/8042, ordered press/release, merged motion, command reset, disabled/remote progress",cases);$finish;
 end
 initial begin #50000000;$fatal(1,"button test watchdog");end
endmodule
