`timescale 1ns/1ps
module tb_keyboard_8042;
 reg clk=0;always #12.345 clk=~clk;
 reg uclk=0;always #10.416 uclk=~uclk;
 reg reset=1,valid=0;reg [63:0] report=0;wire ready,pcvalid,pcready;wire [63:0] pcreport;
 usb_report_cdc cdc(.sclk(uclk),.srst(reset),.valid(valid),.data(report),.ready(ready),
 .dclk(clk),.drst(reset),.dvalid(pcvalid),.ddata(pcreport),.dready(pcready));
 reg CS=0,WR=0,cmd=0;reg [7:0]din=0;wire [2:0] usb_leds;wire [7:0]dout;wire I_KB,I_MOUSE,CPU_RST;
 KB_Mouse_8042 dut(.usb_mouse_report(24'b0),.usb_mouse_valid(1'b0),.usb_mouse_ready(),.usb_leds(usb_leds),.usb_report(pcreport),.usb_valid(pcvalid),.usb_ready(pcready),.usb_reset(reset),
 .CS(CS),.WR(WR),.cmd(cmd),.din(din),.dout(dout),.clk(clk),.I_KB(I_KB),.I_MOUSE(I_MOUSE),.CPU_RST(CPU_RST),
 .PS2_CLK1_I(1'b1),.PS2_DATA1_I(1'b1),.PS2_CLK2_I(1'b1),.PS2_DATA2_I(1'b1),
 .PS2_CLK1_O(),.PS2_DATA1_O(),.PS2_CLK2_O(),.PS2_DATA2_O());
 reg [2:0] sent_leds=0,receiver_leds=0;
 wire led_valid;wire [2:0] led_data;
 always @(posedge clk)if(reset)sent_leds<=0;else if(usb_leds!=sent_leds)sent_leds<=usb_leds;
 usb_report_cdc #(.WIDTH(3)) led_cdc(.sclk(clk),.srst(reset),.valid(usb_leds!=sent_leds),
 .data(usb_leds),.ready(),.dclk(uclk),.drst(reset),.dvalid(led_valid),.ddata(led_data),.dready(1'b1));
 always @(posedge uclk)if(reset)receiver_leds<=0;else if(led_valid)receiver_leds<=led_data;
 integer led_test;
 task outb(input c,input [7:0] d);begin
 @(negedge clk);CS=1;WR=1;cmd=c;din=d;@(negedge clk);CS=0;WR=0;repeat(3)@(negedge clk);
 end endtask
 task get(input [7:0] expected);integer timeout;begin
 @(negedge clk);cmd=1;#1;timeout=0;
 while(!dout[0] && timeout<80000)begin @(negedge clk);timeout=timeout+1;end
 if(timeout==80000)$fatal(1,"missing byte %x",expected);
 if(!I_KB)$fatal(1,"keyboard IRQ missing for %x",expected);
 cmd=0;#1;if(dout!==expected)$fatal(1,"byte expected %x got %x",expected,dout);
 CS=1;WR=0;@(negedge clk);CS=0;repeat(6)@(negedge clk);
 end endtask
 task send(input [63:0] r);begin
 @(negedge uclk);while(!ready)@(negedge uclk);
 report=r;valid=1;@(negedge uclk);valid=0;repeat(5)@(negedge uclk);
 end endtask
 task quiet;begin
 repeat(50000)@(negedge clk);cmd=1;#1;if(dout[0])$fatal(1,"unexpected queued byte");
 end endtask
 task restart_controller;begin
 @(negedge clk);reset=1;repeat(10)@(negedge clk);reset=0;
 repeat(10)@(negedge clk);cmd=1;#1;
 if(dout[5:0]!==6'h14 || I_KB || I_MOUSE || CPU_RST)
   $fatal(1,"8042 stale status after system reset: %x",dout);
 outb(1,8'h20);cmd=0;#1;
 if(dout!==8'h30)$fatal(1,"8042 stale configuration after reset: %x",dout);
 CS=1;WR=0;@(negedge clk);CS=0;
 outb(1,8'h60);outb(0,8'h21);
 outb(0,8'hff);get(8'hfa);get(8'haa);
 end endtask
 initial begin
 repeat(10)@(negedge clk);reset=0;
 outb(1,8'h60);outb(0,8'h21); // keyboard IRQ, mouse disabled
 outb(1,8'hae);
 outb(0,8'hff);get(8'hfa);get(8'haa);
 outb(0,8'hf2);get(8'hfa);get(8'hab);get(8'h83);
 outb(0,8'hf0);get(8'hfa);outb(0,1);get(8'hfa);
 outb(0,8'hf0);get(8'hfa);outb(0,0);get(8'hfa);get(1);
 send(64'h0000000000040002);get(8'h2a);get(8'h1e);quiet;
 send(0);get(8'haa);get(8'h9e);quiet;
 send(64'h0000000000520000);get(8'he0);get(8'h48);
 send(0);get(8'he0);get(8'hc8);
 send(64'h0000000000040000);get(8'h1e);
 send(64'h0101010101010000);quiet; // rollover must not release A
 send(0);get(8'h9e);
 for(led_test=0;led_test<8;led_test=led_test+1)begin
 outb(0,8'hed);get(8'hfa);outb(0,led_test);get(8'hfa);quiet;
 if(receiver_leds!=={led_test[0],led_test[2],led_test[1]})$fatal(1,"LED CDC/mapping failed %d -> %b",led_test,receiver_leds);
 end
 outb(1,8'had);send(64'h0000000000050000);quiet;
 outb(1,8'hae);get(8'h30);send(0);get(8'hb0);
 outb(0,8'hf0);get(8'hfa);outb(0,2);get(8'hfa);
 send(64'h0000000000060000);get(8'h21);send(0);get(8'hf0);get(8'h21);
 outb(0,8'hf5);get(8'hfa);send(64'h0000000000040000);quiet;
 outb(0,8'hf4);get(8'hfa);send(64'h0000000000040000);get(8'h1c);send(0);get(8'hf0);get(8'h1c);
 send(64'h0000000000460000);get(8'he0);get(8'h12);get(8'he0);get(8'h7c);
 send(0);get(8'he0);get(8'hf0);get(8'h7c);get(8'he0);get(8'hf0);get(8'h12);
 send(64'h0000000000480000);get(8'he1);get(8'h14);get(8'h77);get(8'he1);get(8'hf0);get(8'h14);get(8'hf0);get(8'h77);
 send(0);quiet;
 // Reset with an unread byte and two unfinished controller commands.
 send(64'h0000000000040000);repeat(100)@(negedge clk);
 outb(1,8'hd4);outb(1,8'h60);
 restart_controller;
 // Also clear a pending configuration-read response, independently.
 outb(1,8'h20);restart_controller;
 outb(0,8'hf0);get(8'hfa);outb(0,1);get(8'hfa);
 send(64'h0000000000050000);get(8'h30);send(0);get(8'hb0);quiet;
 $display("PASS USB CDC + real 8042: reset/ID, sets1/2, IRQ, shift, arrows, make/break, rollover, LED ACK, interface/scanning disable");$finish;
 end
 initial begin #200000000;$fatal(1,"8042 watchdog");end
endmodule
