`timescale 1ns/1ps
module tb_mouse_8042;
 reg clk=0;always #12.345 clk=~clk;
 reg uclk=0;always #10.416 uclk=~uclk;
 reg reset=1,valid=0;reg [63:0] report=0;wire ready,pcvalid,pcready;wire [63:0] pcreport;
 usb_report_cdc cdc(.sclk(uclk),.srst(reset),.valid(valid),.data(report),.ready(ready),
 .dclk(clk),.drst(reset),.dvalid(pcvalid),.ddata(pcreport),.dready(pcready));
 reg CS=0,WR=0,cmd=0;reg [7:0]din=0;wire [2:0] usb_leds;wire [7:0]dout;wire I_KB,I_MOUSE,CPU_RST;
 reg [23:0] mreport=0;reg mvalid=0;wire mready;
 KB_Mouse_8042 dut(.usb_mouse_report(mreport),.usb_mouse_valid(mvalid),.usb_mouse_ready(mready),.usb_leds(usb_leds),.usb_report(pcreport),.usb_valid(pcvalid),.usb_ready(pcready),.usb_reset(reset),
 .CS(CS),.WR(WR),.cmd(cmd),.din(din),.dout(dout),.clk(clk),.I_KB(I_KB),.I_MOUSE(I_MOUSE),.CPU_RST(CPU_RST),
 .PS2_CLK1_I(1'b1),.PS2_DATA1_I(1'b1),.PS2_CLK2_I(1'b1),.PS2_DATA2_I(1'b1),
 .PS2_CLK1_O(),.PS2_DATA1_O(),.PS2_CLK2_O(),.PS2_DATA2_O());

 // Speed up only the mouse sample timer; all 8042 handshakes are real RTL.
 defparam dut.virtual_mouse.CLK_HZ=100000;
 task outb(input c,input [7:0] d);begin
 @(negedge clk);CS=1;WR=1;cmd=c;din=d;@(negedge clk);CS=0;WR=0;repeat(3)@(negedge clk);
 end endtask
 task mc(input [7:0] d);begin outb(1,8'hd4);outb(0,d);end endtask
 task get(input [7:0] expected);integer timeout;begin
 @(negedge clk);cmd=1;#1;timeout=0;
 while(!dout[0]&&timeout<20000)begin @(negedge clk);timeout=timeout+1;end
 if(timeout==20000)$fatal(1,"missing mouse byte %x",expected);
 if(!I_MOUSE||!dout[5])$fatal(1,"mouse IRQ/AUX status missing");
 cmd=0;#1;if(dout!==expected)$fatal(1,"mouse expected %x got %x",expected,dout);
 // Leave the byte pending to exercise 8042 backpressure.
 repeat(12)@(negedge clk);if(dout!==expected)$fatal(1,"byte changed while unread");
 CS=1;WR=0;@(negedge clk);CS=0;repeat(6)@(negedge clk);
 end endtask
 task send(input [23:0] r);begin
 @(negedge clk);while(!mready)@(negedge clk);mreport=r;mvalid=1;
 @(negedge clk);mvalid=0;repeat(6)@(negedge clk);
 end endtask
 task quiet;begin repeat(1500)@(negedge clk);cmd=1;#1;
 if(dout[0])$fatal(1,"unexpected mouse byte");end endtask
 initial begin
 repeat(10)@(negedge clk);reset=0;
 outb(1,8'h60);outb(0,8'h03); // enable both interfaces and IRQs
 mc(8'hff);get(8'hfa);get(8'haa);get(0);quiet;
 mc(8'hf2);get(8'hfa);get(0);
 mc(8'hf3);get(8'hfa);mc(200);get(8'hfa);
 mc(8'he8);get(8'hfa);mc(3);get(8'hfa);
 mc(8'he9);get(8'hfa);get(0);get(3);get(200);
 mc(8'hf4);get(8'hfa);
 send(24'h040301);get(8'h29);get(3);get(8'hfc);quiet;
 send(24'h808000);get(8'h18);get(8'h80);get(8'h80);quiet;
 send(24'h000007);get(8'h0f);get(0);get(0);quiet;
 // BIOS command barrier: inhibit refill, drain controller, send, resume.
 // Exercise a stream byte held in the backend but not yet latched by 8042.
 outb(1,8'ha7);send(24'h06fa00);repeat(1500)@(negedge clk);
 mc(8'hf2);outb(1,8'ha8);get(8'hfa);get(0);quiet;
 // And every latched packet position, including movement bytes equal to ACK.
 for(integer pos=0;pos<3;pos=pos+1)begin
 send(24'h06fa00);
 if(pos>0)get(8'h38);
 if(pos>1)get(8'hfa);
 repeat(1500)@(negedge clk);outb(1,8'ha7);
 if(pos==0)get(8'h38);else get(8'hfa);
 mc(8'hf2);outb(1,8'ha8);get(8'hfa);get(0);quiet;
 end
 mc(8'hf0);get(8'hfa);
 send(24'h01ff02);send(24'h020303);quiet;
 mc(8'heb);get(8'hfa);get(8'h2b);get(2);get(8'hfd);quiet;
 // Overflow, remote accumulation, and the sign of -256.
 send(24'h807f00);send(24'h807f00);send(24'h807f00);
 mc(8'heb);get(8'hfa);get(8'hc8);get(8'hff);get(8'hff);
 mc(8'hf6);get(8'hfa);mc(8'hf4);get(8'hfa);mc(8'he7);get(8'hfa);
 send(24'h000400);get(8'h08);get(6);get(0);
 mc(8'he9);get(8'hfa);get(8'h30);get(2);get(100);
 mc(8'hfe);get(100);
 mc(8'hf5);get(8'hfa);send(24'h010100);quiet;
 mc(8'hee);get(8'hfa);mc(8'h12);get(8'h12);mc(8'hec);get(8'hfa);
 mc(8'hff);get(8'hfa);get(8'haa);get(0);quiet;
 $display("PASS USB mouse through real 8042: reset/ID/commands, IRQ12, signed XY, buttons, remote accumulation, overflow, scaling, backpressure");$finish;
 end
 initial begin #20000000;$fatal(1,"mouse 8042 watchdog");end
endmodule
