`timescale 1ns/1ps
// Real upstream host + BOTH physical PHYs. Device responder operates at UTMI,
// so all packets cross the serial D+/D- pair, including NRZI, stuffing and CRC.
module tb_keyboard #(parameter [6:0] DEVICE_ADDRESS=7'd1);
 reg report_ready=1;
 reg clk=0;always #10.416667 clk=~clk;
 reg [2:0] led_state=0;
 reg rst=1;
 wire [7:0] rxdata,txdata,stage,error; wire [63:0] descriptor;
 wire txready,rxvalid,rxactive,rxerror,txvalid,success;
 wire [1:0] linestate,opmode,xcvr;wire term,dp_pull,dn_pull;
 wire [31:0] last_status,report_count;wire report_valid;wire [63:0] report;
 tri dp,dn; pulldown (weak0) (dp);pulldown (weak0) (dn);
 // A full-speed device's pullup is stronger than the host pulldown.
 reg attached=1;assign (pull1,highz0) dp=attached?1'b1:1'bz;
 wire hdp,hdn,hoen;
 assign dp=hoen?1'bz:hdp; assign dn=hoen?1'bz:hdn;
 usb_probe_core #(.CYCLES_PER_MS(48),.KEYBOARD(1),.DEVICE_ADDRESS(DEVICE_ADDRESS)) dut(.trace_pins({dp,dn}),.storage_clk(clk),.storage_read(1'b0),.storage_write(1'b0),.storage_addr(4'b0),.storage_wdata(16'b0),.storage_rdata(),.mouse_ready(1'b1),.mouse_valid(),.mouse_report(),.*);
 usb_fs_phy host_phy(.clk_i(clk),.rst_i(rst),.utmi_data_out_i(txdata),
 .utmi_txvalid_i(txvalid),.utmi_op_mode_i(opmode),.utmi_xcvrselect_i(xcvr),
 .utmi_termselect_i(term),.utmi_dppulldown_i(dp_pull),.utmi_dmpulldown_i(dn_pull),
 .usb_rx_rcv_i(dp && !dn),.usb_rx_dp_i(dp),.usb_rx_dn_i(dn),.usb_reset_assert_i(1'b0),
 .utmi_data_in_o(rxdata),.utmi_txready_o(txready),.utmi_rxvalid_o(rxvalid),
 .utmi_rxactive_o(rxactive),.utmi_rxerror_o(rxerror),.utmi_linestate_o(linestate),
 .usb_tx_dp_o(hdp),.usb_tx_dn_o(hdn),.usb_tx_oen_o(hoen),
 .usb_reset_detect_o(),.usb_en_o());
 reg [7:0] dev_tx=0;reg dev_valid=0;wire dev_ready,dev_rxvalid,dev_rxactive,dev_rxerr;
 wire [7:0] dev_rx;wire ddp,ddn,doen;
 assign dp=doen?1'bz:ddp;assign dn=doen?1'bz:ddn;
 usb_fs_phy device_phy(.clk_i(clk),.rst_i(rst),.utmi_data_out_i(dev_tx),
 .utmi_txvalid_i(dev_valid),.utmi_op_mode_i(2'b00),.utmi_xcvrselect_i(2'b01),
 .utmi_termselect_i(1'b1),.utmi_dppulldown_i(1'b0),.utmi_dmpulldown_i(1'b0),
 .usb_rx_rcv_i(dp && !dn),.usb_rx_dp_i(dp),.usb_rx_dn_i(dn),.usb_reset_assert_i(1'b0),
 .utmi_data_in_o(dev_rx),.utmi_txready_o(dev_ready),.utmi_rxvalid_o(dev_rxvalid),
 .utmi_rxactive_o(dev_rxactive),.utmi_rxerror_o(dev_rxerr),.utmi_linestate_o(),
 .usb_tx_dp_o(ddp),.usb_tx_dn_o(ddn),.usb_tx_oen_o(doen),
 .usb_reset_detect_o(),.usb_en_o());

 reg [7:0] packet[0:80],response[0:80],config_bytes[0:49];
 integer led_reports=0,led_attempts=0;reg [2:0] device_leds=0;
 integer n=0,response_n=0,offset=0,length=0,kind=0,dev_address=0,polls=0,seen=0,mode=0;
 reg was_active=0,data_toggle=1;reg [7:0] last_token=0;
 reg [63:0] setup;
 function [15:0] crcbyte(input [15:0] c,input [7:0] b);
 integer k;reg [15:0] v;begin v=c;for(k=0;k<8;k=k+1)
 if(v[0]^b[k])v=(v>>1)^16'ha001;else v=v>>1;crcbyte=v;end endfunction
 task send_response;
 integer j;begin repeat(12) @(negedge clk);
 for(j=0;j<response_n;j=j+1)begin dev_tx=response[j];dev_valid=1;
 @(posedge clk);while(!dev_ready)@(posedge clk);@(negedge clk);end dev_valid=0;end endtask
 task finish_data(input integer bytes);
 integer j;reg [15:0] c;begin c=16'hffff;
 for(j=1;j<=bytes;j=j+1)c=crcbyte(c,response[j]);
 response[bytes+1]=~c[7:0];response[bytes+2]=~c[15:8];response_n=bytes+3;end endtask
 integer j,amount,ep,paused_polls;
 always @(negedge clk)if(!rst && attached)begin
 if(dev_rxvalid && dev_rxactive)begin packet[n]=dev_rx;n=n+1;end
 if(was_active && !dev_rxactive && n>0)begin
 case(packet[0])
 8'h2d,8'he1,8'h69:begin
 if(n!=3 || packet[1][6:0]!=dev_address)$fatal(1,"wrong token address %x expected %d",packet[1],dev_address);
 last_token=packet[0];ep={packet[2][2:0],packet[1][7]};
 if(packet[0]==8'h69)begin
 if(ep==0)begin
 response[0]=data_toggle?8'h4b:8'hc3;
 if(kind==1 || kind==4 || kind==5 || kind==6)begin
 finish_data(0);send_response;
 if(kind==1)dev_address=DEVICE_ADDRESS;
 if(kind==6)kind=5;
 end else begin
 amount=length-offset;if(amount>8)amount=8;
 for(j=0;j<amount;j=j+1)begin
 if(kind==0)case(offset+j)
 0:response[j+1]=18;1:response[j+1]=1;2:response[j+1]=0;3:response[j+1]=2;
 7:response[j+1]=8;default:response[j+1]=0;endcase
 else response[j+1]=config_bytes[offset+j];
 end
 finish_data(amount);send_response;offset=offset+amount;data_toggle=!data_toggle;
 end
 end else begin
 if(ep!=3 || kind!=5)$fatal(1,"wrong keyboard endpoint/config %d",ep);
 polls=polls+1;
 if(polls==1 || polls>4)begin response[0]=8'h5a;response_n=1;end
 else begin
 response[0]=(polls==4)?8'h4b:8'hc3;
 for(j=1;j<=8;j=j+1)response[j]=0;
 if(polls!=4)begin response[1]=2;response[3]=4;end
 finish_data(8);
 end
 send_response;
 end
 end
 end
 8'hc3:begin
 if(last_token!=8'h2d || n!=11)$fatal(1,"bad setup");
 setup={packet[8],packet[7],packet[6],packet[5],packet[4],packet[3],packet[2],packet[1]};
 offset=0;data_toggle=1;
 case(setup)
 64'h0008000001000680:begin kind=0;length=8;end
 {32'b0,9'b0,DEVICE_ADDRESS,16'h0500}:begin kind=1;length=0;end
 64'h0009000002000680:begin kind=2;length=9;end
 64'h0032000002000680:begin kind=3;length=50;end
 64'h0000000000020900:begin kind=4;length=0;end
 64'h0000000200000b21:begin kind=5;length=0;end
 64'h0001000202000921:begin kind=6;length=1;end
 default:$fatal(1,"wrong setup %x",setup);
 endcase
 response[0]=(mode==3 && kind==6)?8'h1e:8'hd2;response_n=1;send_response;
 if(mode==3 && kind==6)kind=5;
 end
 8'h4b:begin
 if(last_token!=8'he1)$fatal(1,"bad OUT token");
 if(kind==6)begin
 if(n!=4 || packet[1]!=={5'b0,led_state})$fatal(1,"LED report byte/count wrong %x n=%d",packet[1],n);
 if({packet[3],packet[2]}!==~crcbyte(16'hffff,packet[1]))$fatal(1,"LED CRC wrong");
 led_attempts=led_attempts+1;
 if(led_attempts==1)response[0]=8'h5a;
 else begin response[0]=8'hd2;device_leds=packet[1][2:0];led_reports=led_reports+1;end
 end else begin if(n!=3)$fatal(1,"bad status OUT");response[0]=8'hd2;end
 response_n=1;send_response;
 end
 8'hd2,8'ha5:;
 default:$fatal(1,"unexpected PID %x",packet[0]);
 endcase
 n=0;
 end
 was_active=dev_rxactive;
 end
 always @(posedge clk)if(!rst && report_valid && error==0)begin
 seen=seen+1;
 if(seen==1 && report!=64'h0000000000040002)$fatal(1,"press wrong %x",report);
 if(seen==2 && report!=0)$fatal(1,"release wrong %x",report);
 if(seen>2)$fatal(1,"duplicate report accepted");
 end
 initial begin
 // Mouse interface first; keyboard IF2, EP3; configuration value 2.
 // Includes a class-specific HID descriptor, split across EP0 packets.
 {config_bytes[0],config_bytes[1],config_bytes[2],config_bytes[3],config_bytes[4],config_bytes[5],config_bytes[6],config_bytes[7],config_bytes[8]}=72'h090232000202008032;
 {config_bytes[9],config_bytes[10],config_bytes[11],config_bytes[12],config_bytes[13],config_bytes[14],config_bytes[15],config_bytes[16],config_bytes[17]}=72'h090400000103010200;
 {config_bytes[18],config_bytes[19],config_bytes[20],config_bytes[21],config_bytes[22],config_bytes[23],config_bytes[24]}=56'h07058103080001;
 {config_bytes[25],config_bytes[26],config_bytes[27],config_bytes[28],config_bytes[29],config_bytes[30],config_bytes[31],config_bytes[32],config_bytes[33]}=72'h090402000103010100;
 {config_bytes[34],config_bytes[35],config_bytes[36],config_bytes[37],config_bytes[38],config_bytes[39],config_bytes[40],config_bytes[41],config_bytes[42]}=72'h092111010001223f00;
 {config_bytes[43],config_bytes[44],config_bytes[45],config_bytes[46],config_bytes[47],config_bytes[48],config_bytes[49]}=56'h07058303080001;
 if($value$plusargs("MODE=%d",mode))begin end
 if(mode==1)config_bytes[25]=1;
 if(mode==2)config_bytes[32]=2; // no boot keyboard
 repeat(10)@(negedge clk);rst=0;
 if(mode==1 || mode==2)begin wait(error!=0);if(success)$fatal(1,"bad config accepted");
 $display("PASS rejected descriptor mode=%0d error=%x",mode,error);$finish;end
 wait(seen==1 || error!=0);
 @(negedge clk);led_state=5;report_ready=0;paused_polls=polls;repeat(2000)@(negedge clk);
 if(polls!=paused_polls)$fatal(1,"polled while report mailbox blocked");
 report_ready=1;
 wait(seen==2 || error!=0);
 if(error!=0 || !success || report_count!=2)$fatal(1,"keyboard fail stage=%x error=%x count=%d",stage,error,report_count);
 repeat(2000)@(negedge clk);if(seen!=2)$fatal(1,"duplicate report");
 if(mode==0 && (device_leds!=5 || led_reports!=2))$fatal(1,"LED update missing");
 if(mode==3 && led_reports!=0)$fatal(1,"STALL LED should be skipped");
 attached=0;wait(error!=0);
 if(error!=8'h30 || success)$fatal(1,"detach failed");
 // Backpressure must hold recovery until the key-release mailbox drains.
 @(negedge clk);report_ready=0;
 repeat(6000)@(negedge clk);
 if(error!=8'h30)$fatal(1,"reset before release drained");
 report_ready=1;wait(error==0);
 @(negedge clk);dev_address=0;polls=0;seen=0;n=0;was_active=0;kind=0;attached=1;
 wait(seen==2 || error!=0);
 if(error!=0 || !success)$fatal(1,"reenumeration failed %x",error);
 if(mode==0 && (device_leds!=5 || led_reports!=3))$fatal(1,"reconnect LED restore missing");
 // Unplug while Shift+A is held: the error emits an all-keys-up report.
 // Begin one more attach cycle, then detach after its first report.
 attached=0;wait(error==8'h30);wait(error==0);
 @(negedge clk);dev_address=0;polls=0;seen=0;n=0;was_active=0;kind=0;attached=1;
 wait(seen==1 || error!=0);
 if(error!=0)$fatal(1,"second reconnect failed");
 attached=0;wait(error==8'h30);#1;
 if(report!==0 || success)$fatal(1,"held keys not released on unplug");
 $display("PASS physical keyboard enumeration, backpressure, two reconnects, held-key detach release, LED SET_REPORT/NAK/restore or STALL fallback");$finish;
 end
 initial begin #20000000;$fatal(1,"watchdog stage=%x error=%x",stage,error);end
endmodule
