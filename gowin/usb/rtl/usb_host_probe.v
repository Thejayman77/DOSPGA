// Physical wrapper. External 22k pulldowns; D+=27, D-=28.
module usb_host_probe #(parameter STORAGE=0)(
 input storage_clk,storage_read,storage_write,input [3:0] storage_addr,
 input [15:0] storage_wdata,output [15:0] storage_rdata,input mouse_ready,output mouse_valid,output [23:0] mouse_report,input [2:0] led_state,input report_ready,output report_valid,output [63:0] report,input clk,locked,inout usb_dp,usb_dn,
 output [7:0] stage,error,output [63:0] descriptor,
 output reset_active,output success,output [31:0] last_status,output key_down,output mouse_motion,output mouse_down);
 reg [3:0] reset_pipe=0;
 always @(posedge clk or negedge locked)
  if(!locked) reset_pipe<=0;else reset_pipe<={reset_pipe[2:0],1'b1};
 wire rst=!reset_pipe[3];
 assign reset_active=rst;
 wire [7:0] rxdata,txdata;wire txready,rxvalid,rxactive,rxerror,txvalid;
 wire [1:0] linestate,opmode,xcvr;wire term,dp_pull,dn_pull;
 wire tx_dp,tx_dn,tx_oen,rx_dp,rx_dn,rx_rcv;
 wire [31:0] report_count;

 reg [21:0] motion_left=0;reg [2:0] buttons=0;
 assign mouse_motion=motion_left!=0;
 assign mouse_down=|buttons;
 always @(posedge clk)begin
 if(rst || error!=0)begin motion_left<=0;buttons<=0;end
 else begin
 if(motion_left!=0)motion_left<=motion_left-1'b1;
 if(mouse_valid&&mouse_ready)begin
 buttons<=mouse_report[2:0];
 if(mouse_report[23:8]!=0)motion_left<=2400000; // 50 ms visible pulse at 48 MHz
 end
 end
 end
 // LED2 indicates a key held, for direct or hub keyboards.
 assign key_down=success && (|report[63:16] || |report[7:0]);
`ifdef GW_USB_HUB_ONLY
 localparam HUB_ONLY=1;
`else
 localparam HUB_ONLY=0;
`endif
 usb_probe_core #(.KEYBOARD(1),.HUB_ONLY(HUB_ONLY),.MOUSE_ENABLE(1),.STORAGE(STORAGE)) core(.trace_pins({rx_dp,rx_dn}),.storage_clk(storage_clk),.storage_read(storage_read),.storage_write(storage_write),.storage_addr(storage_addr),.storage_wdata(storage_wdata),.storage_rdata(storage_rdata),.mouse_ready(mouse_ready),.mouse_valid(mouse_valid),.mouse_report(mouse_report),.led_state(led_state),.report_ready(report_ready),.clk(clk),.rst(rst),.rxdata(rxdata),.txready(txready),
 .rxvalid(rxvalid),.rxactive(rxactive),.rxerror(rxerror),.linestate(linestate),
 .txdata(txdata),.txvalid(txvalid),.opmode(opmode),.xcvr(xcvr),.term(term),
 .dp_pull(dp_pull),.dn_pull(dn_pull),.stage(stage),.error(error),
 .descriptor(descriptor),.success(success),.last_status(last_status),
 .report_valid(report_valid),.report(report),.report_count(report_count));
 usb_fs_phy phy(.clk_i(clk),.rst_i(rst),.utmi_data_out_i(txdata),
 .utmi_txvalid_i(txvalid),.utmi_op_mode_i(opmode),.utmi_xcvrselect_i(xcvr),
 .utmi_termselect_i(term),.utmi_dppulldown_i(dp_pull),.utmi_dmpulldown_i(dn_pull),
 .usb_rx_rcv_i(rx_rcv),.usb_rx_dp_i(rx_dp),.usb_rx_dn_i(rx_dn),.usb_reset_assert_i(1'b0),
 .utmi_data_in_o(rxdata),.utmi_txready_o(txready),.utmi_rxvalid_o(rxvalid),
 .utmi_rxactive_o(rxactive),.utmi_rxerror_o(rxerror),.utmi_linestate_o(linestate),
 .usb_tx_dp_o(tx_dp),.usb_tx_dn_o(tx_dn),.usb_tx_oen_o(tx_oen),
 .usb_reset_detect_o(),.usb_en_o());
 usb_transceiver pads(.usb_phy_tx_dp_i(tx_dp),.usb_phy_tx_dn_i(tx_dn),
 .usb_phy_tx_oen_i(tx_oen),.mode_i(1'b1),.usb_dp_io(usb_dp),.usb_dn_io(usb_dn),
 .usb_phy_rx_rcv_o(rx_rcv),.usb_phy_rx_dp_o(rx_dp),.usb_phy_rx_dn_o(rx_dn));
endmodule
