`timescale 1ns/1ps
// Real upstream host + BOTH physical PHYs. Device responder operates at UTMI,
// so all packets cross the serial D+/D- pair, including NRZI, stuffing and CRC.
module tb_descriptor;
 wire report_ready=1;
 reg clk=0;always #10.416667 clk=~clk;
 reg [2:0] led_state=0;
 reg rst=1;
 wire [7:0] rxdata,txdata,stage,error; wire [63:0] descriptor;
 wire txready,rxvalid,rxactive,rxerror,txvalid,success;
 wire [1:0] linestate,opmode,xcvr;wire term,dp_pull,dn_pull;
 wire [31:0] last_status,report_count;wire report_valid;wire [63:0] report;
 tri dp,dn; pulldown (weak0) (dp);pulldown (weak0) (dn);
 // A full-speed device's pullup is stronger than the host pulldown.
 assign (pull1,highz0) dp=1'b1;
 wire hdp,hdn,hoen;
 assign dp=hoen?1'bz:hdp; assign dn=hoen?1'bz:hdn;
 usb_probe_core #(.CYCLES_PER_MS(48)) dut(.trace_pins({dp,dn}),.storage_clk(clk),.storage_read(1'b0),.storage_write(1'b0),.storage_addr(4'b0),.storage_wdata(16'b0),.storage_rdata(),.mouse_ready(1'b1),.mouse_valid(),.mouse_report(),.*);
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
 // Register-bus ownership must never move during an outstanding access.
 always @(posedge clk)if(!rst)begin
 if(dut.pre_start && dut.hub_start)$fatal(1,"two control clients started together");
 if(dut.ctl_busy && !dut.ctl_active)$fatal(1,"control engine lost bus ownership");
 end
 reg [7:0] packet[0:80];integer n=0;reg was_active=0;
 reg [7:0] last_token=0; integer setups=0,ins=0,outs=0,acks=0;
 integer mode=0;reg nak_sent=0;
 reg [7:0] response[0:16];integer response_n=0;
 function [15:0] crcbyte(input [15:0] c,input [7:0] b);
  integer k;reg [15:0] v;begin v=c;for(k=0;k<8;k=k+1)
   if(v[0]^b[k])v=(v>>1)^16'ha001;else v=v>>1;crcbyte=v;end
 endfunction
 task send_response;
  integer j;begin
   repeat(12) @(negedge clk);
   for(j=0;j<response_n;j=j+1) begin
    dev_tx=response[j];dev_valid=1;
    @(posedge clk);while(!dev_ready) @(posedge clk);
    @(negedge clk);
   end
   dev_valid=0;
  end
 endtask
 integer j;reg [15:0] crc;
 always @(negedge clk) begin
  if(!rst) begin
   if(dev_rxvalid && dev_rxactive) begin packet[n]=dev_rx;n=n+1;end
   if(was_active && !dev_rxactive && n>0) begin
    $display("DEVICE RX pid=%02x bytes=%0d",packet[0],n);
    case(packet[0])
     8'h2d,8'he1:begin last_token=packet[0];if(n!=3)$fatal(1,"bad token length");end
     8'hc3:begin
      if(last_token!=8'h2d || n!=11)$fatal(1,"bad SETUP data");
      if({packet[8],packet[7],packet[6],packet[5],packet[4],packet[3],packet[2],packet[1]}!=64'h0008000001000680)
       $fatal(1,"bad GET_DESCRIPTOR request");
      setups=setups+1;response[0]=8'hd2;response_n=1;
      send_response;
     end
     8'h69:begin
      ins=ins+1;
      if(mode!=2) begin
       if((mode==1 && !nak_sent) || mode==4) begin response[0]=8'h5a;response_n=1;nak_sent=1;end
       else begin
        response[0]=8'h4b;
        {response[8],response[7],response[6],response[5],response[4],response[3],response[2],response[1]}=64'h0800000002000112;
        if(mode==6)response[8]=12; // invalid EP0 size
        crc=16'hffff;for(j=1;j<=8;j=j+1)crc=crcbyte(crc,response[j]);
        response[9]=~crc[7:0];response[10]=~crc[15:8];response_n=11;
        if(mode==3 || (mode==5 && ins==1)) response[10]=response[10]^8'h01;
       end
       send_response;
      end
     end
     8'h4b:begin
      if(last_token!=8'he1 || n!=3)$fatal(1,"bad status packet");
      outs=outs+1;response[0]=8'hd2;response_n=1;send_response;
     end
     8'hd2:acks=acks+1;
     8'ha5:; // SOF
     default:$fatal(1,"unexpected PID %x",packet[0]);
    endcase
    n=0;
   end
   was_active=dev_rxactive;
  end
 end
 initial begin
  if($value$plusargs("MODE=%d",mode))begin end
  repeat(10) @(negedge clk);rst=0;
  wait(success || error!=0);
  if(mode==0 || mode==1 || mode==5) begin
   if(!success || descriptor!=64'h0800000002000112 || setups!=1 || outs!=1 || acks!=1)
    $fatal(1,"descriptor transaction failed stage=%d error=%x desc=%x setup=%d out=%d ack=%d status=%x",stage,error,descriptor,setups,outs,acks,last_status);
   if(ins!=((mode==1 || mode==5)?2:1))$fatal(1,"IN retry count");
  end else if(success || error!=(mode==6?8:mode==4?3:4))$fatal(1,"error not detected mode=%d error=%d",mode,error);
  $display("PASS physical USB descriptor mode=%0d desc=%x error=%x",mode,descriptor,error);$finish;
 end
 initial begin #20000000;$fatal(1,"simulation watchdog stage=%d error=%d ls=%b",stage,error,linestate);end
endmodule
