// IRQ-hook compatibility: controller + real edge-triggered PIC, two reads per IRQ.
`timescale 1ns/1ps
module tb_keyboard_chain #(parameter EXPECT_STABLE=1);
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
 repeat(1200)@(negedge clk);cmd=1;#1;if(dout[0])$fatal(1,"unexpected queued byte");
 end endtask

 reg pic_reset=1,pic_cs=0,pic_wr=0,pic_a=0,pic_ack=0;
 reg [7:0]pic_din=0;wire pic_int;wire [7:0]vec;
 PIC_8259 pic(.RST(pic_reset),.CS(pic_cs),.A(pic_a),.WR(pic_wr),.din(pic_din),
 .slave(1'b0),.dout(),.ivect(vec),.clk(clk),.INT(pic_int),.IACK(pic_ack),.I({6'b0,I_KB,1'b0}),
 .dbg_slave(),.dbg_a(),.dbg_wr(),.dbg_din());
 task pic_out(input a,input [7:0]d);begin
 @(negedge clk);pic_cs=1;pic_wr=1;pic_a=a;pic_din=d;
 @(negedge clk);pic_cs=0;pic_wr=0;repeat(3)@(negedge clk);
 end endtask
 reg [7:0]first,second;
 task read60(output [7:0]v);begin
 @(negedge clk);cmd=0;#1;v=dout;CS=1;WR=0;
 @(negedge clk);CS=0;repeat(6)@(negedge clk);
 end endtask
 task service(input integer ticks);integer t;begin
 for(t=0;t<ticks;t=t+1)begin
 @(negedge clk);
 if(pic_int)begin
 if(vec!==9)$fatal(1,"unexpected vector");
 pic_ack=1;@(negedge clk);pic_ack=0;
 read60(first); // AGI's own IN AL,60h
 repeat(200)@(negedge clk); // handler checks, PUSHF + CALL FAR, BIOS prologue
 read60(second); // chained BIOS IN AL,60h
 $display("IRQ60 %02x %02x",first,second);
 if(EXPECT_STABLE && first!==second)$fatal(1,"chained IRQ reads consumed different bytes");
 repeat(50)@(negedge clk);pic_out(0,8'h20);
 end
 end
 end endtask
 integer k;reg [7:0]usage;
 initial begin
 repeat(10)@(negedge clk);reset=0;
 outb(1,8'h60);outb(0,8'h21);outb(1,8'hae);
 outb(0,8'hff);get(8'hfa);get(8'haa);
 outb(0,8'hf0);get(8'hfa);outb(0,1);get(8'hfa);
 repeat(10)@(negedge clk);pic_reset=0;pic_out(1,8'hfd);
 for(k=0;k<5;k=k+1)begin
 case(k)0:usage=8'h4f;1:usage=8'h50;2:usage=8'h51;3:usage=8'h52;4:usage=8'h04;endcase
 $display("KEY %02x",usage);
 send({40'b0,usage,16'b0});service(120000);
 $display("RELEASE");send(0);service(120000);
 $display("ENDKEY");
 end
 $display("DONE");$finish;
 end
 initial begin #100000000;$fatal(1,"chain watchdog");end
endmodule
