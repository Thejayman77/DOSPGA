// Autonomous descriptor bring-up using the unmodified upstream host.
module usb_probe_core #(parameter CYCLES_PER_MS=48000, KEYBOARD=0, HUB_ONLY=0, MOUSE_ENABLE=0, STORAGE=0, parameter [6:0] DEVICE_ADDRESS=7'd1)(
 input storage_clk,storage_read,storage_write,input [3:0] storage_addr,
 input [15:0] storage_wdata,output [15:0] storage_rdata,
 input mouse_ready,output mouse_valid,output [23:0] mouse_report,
 input [2:0] led_state,input report_ready,input clk,rst,input [7:0] rxdata,input txready,rxvalid,rxactive,rxerror,
 input [1:0] trace_pins,
 input [1:0] linestate,output [7:0] txdata,output txvalid,
 output [1:0] opmode,xcvr,output term,dp_pull,dn_pull,
 output [7:0] stage,error,output [63:0] descriptor,
 output success,output [31:0] last_status,
 output report_valid,output [63:0] report,output [31:0] report_count
);
 // Recover only after a confirmed detach (30), or a sustained unplug
 // following another enumeration error. Let the all-keys-up report drain
 // before resetting USB state; CPU/8042 and the report mailbox stay alive.
 reg [23:0] recovery_wait=0;
 reg [4:0] reset_left=0;
 wire usb_reset=rst || reset_left!=0;
 always @(posedge clk)begin
 if(rst)begin recovery_wait<=0;reset_left<=0;end
 else if(reset_left!=0)begin reset_left<=reset_left-1'b1;recovery_wait<=0;end
 else if(KEYBOARD && error!=0 && (error==8'h30 || linestate==0))begin
 if(recovery_wait<CYCLES_PER_MS*100)recovery_wait<=recovery_wait+1'b1;
 else if(report_ready)begin reset_left<=16;recovery_wait<=0;end
 end else recovery_wait<=0;
 end
 wire req,wr,ready,done,fault;wire [7:0] addr;wire [31:0] wd,rd;
 wire ax_awvalid;
 wire [31:0] ax_awaddr;
 wire ax_awready;
 wire ax_wvalid;
 wire [31:0] ax_wdata;
 wire [3:0] ax_wstrb;
 wire ax_wready;
 wire ax_bvalid;
 wire [1:0] ax_bresp;
 wire ax_bready;
 wire ax_arvalid;
 wire [31:0] ax_araddr;
 wire ax_arready;
 wire ax_rvalid;
 wire [31:0] ax_rdata;
 wire [1:0] ax_rresp;
 wire ax_rready;
 wire pre_req,pre_wr,pre_success;wire [7:0] pre_addr,pre_stage,pre_error;
 wire [31:0] pre_wd,pre_status;
 wire key_req,key_wr,key_success;wire [7:0] key_addr,key_stage,key_error;
 wire [31:0] key_wd,key_status;
 wire hub_active=KEYBOARD && pre_success && descriptor[39:32]==9;
 wire key_active=KEYBOARD && pre_success && !hub_active;
 wire hub_success,hub_configured;
 wire pre_transfer,pre_start,hub_start,hub_interrupt,hub_toggle;
 wire [3:0] hub_endpoint;wire [6:0] hub_target;wire [7:0] hub_packet_size;
 wire [63:0] hub_setup;wire [511:0] hub_payload;
 wire ctl_req,ctl_wr,ctl_busy,ctl_complete,ctl_byte_valid,ctl_nak,ctl_duplicate;
 wire [7:0] ctl_addr,ctl_error,ctl_byte;wire [31:0] ctl_wd;
 wire [15:0] ctl_index,ctl_length;
 wire [15:0] debug_tx_crc;
 wire [95:0] debug_transaction;
 wire [15:0] debug_response;
 wire storage_request,storage_owned,storage_release,storage_start,storage_out,storage_in,storage_toggle;
 wire storage_recover;
 wire [3:0] storage_ep;wire [6:0] storage_dev;wire [7:0] storage_mps,storage_byte;
 wire [63:0] storage_setup;wire [5:0] ctl_out_index;
 wire ctl_active=pre_transfer || hub_active;
 reg [31:0] ctl_status=0;
 always @(posedge clk)if(usb_reset)ctl_status<=0;
 else if(done && ctl_active && !ctl_wr && ctl_addr==8'h1c)ctl_status<=rd;
 wire [7:0] hub_stage,hub_error,hub_ports,hub_discovered,hub_low;
 wire [31:0] hub_failure;
 wire hub_report_valid,key_report_valid;wire [63:0] hub_report,key_report;wire [31:0] hub_report_count,key_report_count;
 wire [63:0] storage_info;
 wire child_valid;wire [7:0] child_port;wire [6:0] child_address;wire [63:0] child_descriptor;
 usb_hub_probe #(.CYCLES_PER_MS(CYCLES_PER_MS),.MOUSE_ENABLE(MOUSE_ENABLE),.STORAGE(STORAGE)) hub(
 .storage_request(storage_request),.storage_release(storage_release),.storage_recover(storage_recover),.storage_grant(storage_owned),.storage_info(storage_info),
 .mouse_ready(mouse_ready),.mouse_valid(mouse_valid),.mouse_report(mouse_report),
 .clk(clk),.rst(usb_reset || !hub_active),.led_state(led_state),.report_ready(report_ready),.report_valid(hub_report_valid),.report(hub_report),.report_count(hub_report_count),.ep0_size(descriptor[63:56]),
 .start(hub_start),.interrupt_in(hub_interrupt),.poll_ep(hub_endpoint),.poll_toggle(hub_toggle),
 .target(hub_target),.packet_size(hub_packet_size),.setup(hub_setup),.out_payload(hub_payload),
 .busy(ctl_busy || storage_owned),.complete(ctl_complete && hub_active && !storage_owned),.byte_valid(ctl_byte_valid && hub_active && !storage_owned),
 .nak(ctl_nak),.duplicate_packet(ctl_duplicate),.transfer_error(ctl_error),
 .byte_data(ctl_byte),.byte_index(ctl_index),.actual_length(ctl_length),
 .failure_context(hub_failure),.configured(hub_configured),.success(hub_success),.error(hub_error),.stage(hub_stage),
 .port_count(hub_ports),.discovered(hub_discovered),.low_speed_ports(hub_low),
 .child_valid(child_valid),.child_port(child_port),.child_address(child_address),.child_descriptor(child_descriptor));
 assign report_valid=hub_active?hub_report_valid:key_report_valid;
 assign report=hub_active?hub_report:key_report;
 assign report_count=hub_active?hub_report_count:key_report_count;
 assign req=ctl_active?ctl_req:key_active?key_req:pre_req;
 assign wr=ctl_active?ctl_wr:key_active?key_wr:pre_wr;
 assign addr=ctl_active?ctl_addr:key_active?key_addr:pre_addr;
 assign wd=ctl_active?ctl_wd:key_active?key_wd:pre_wd;
 assign success=hub_active?hub_success:KEYBOARD?key_success:pre_success;
 assign stage=hub_active?hub_stage:key_active?key_stage:pre_stage;
 assign error=hub_active?hub_error:key_active?key_error:pre_error;
 assign last_status=hub_active?(hub_error!=0?hub_failure:{8'b0,hub_ports,hub_low,hub_discovered}):key_active?key_status:pre_status;
 usb_descriptor_probe #(.CYCLES_PER_MS(CYCLES_PER_MS)) probe(
 .clk(clk),.rst(usb_reset),.req(pre_req),.wr(pre_wr),.addr(pre_addr),.wdata(pre_wd),
 .ready(ready && !key_active && !ctl_active),.done(done && !key_active && !ctl_active),.fault(fault),.rdata(rd),.stage(pre_stage),.error(pre_error),
 .transfer_start(pre_start),.transfer_active(pre_transfer),.transfer_complete(ctl_complete && pre_transfer),
 .transfer_error(ctl_error),.byte_valid(ctl_byte_valid && pre_transfer),.byte_data(ctl_byte),
 .byte_index(ctl_index),.actual_length(ctl_length),.transfer_status(ctl_status),
 .descriptor(descriptor),.success(pre_success),.last_status(pre_status));
 generate if(STORAGE)begin: storage
 wire pin_arm;wire [9:0] pin_index;wire [15:0] pin_word,pin_status;
 `ifdef GW_USB_PIN_TRACE
 // Write-investigation diagnostic (UOUT built with USB_PIN_TRACE); run.sh USB_PIN_TRACE=1.
 usb_pin_trace #(.SEGMENTED(1)) pin_recorder(.clk(clk),.rst(rst),.arm(pin_arm),
 .trigger(storage_start && storage_out),
 .pins(trace_pins),.read_index(pin_index),.read_word(pin_word),.status(pin_status));
`else
 // No recorder: status 0 has no A8/A9 signature, so UOUT's capability query
 // fails cleanly and pin reads return the 0018 "not ready" result.
 assign pin_word=16'h0000;assign pin_status=16'h0000;
`endif
 wire cv,accept,finish,active;wire [127:0] command;wire [31:0] result;
 wire [8:0] ba;wire bw;wire [7:0] bd,bq;
 reg [15:0] generation=0;reg previously_ready=0;
 wire ready_device=storage_info[0] && hub_success && hub_error==0 && !usb_reset && hub_active;
 always @(posedge clk)begin
 if(rst)begin generation<=0;previously_ready<=0;end
 else begin
 previously_ready<=ready_device;
 if(ready_device!=previously_ready)generation<=generation+1'b1;
 end end
 wire [79:0] device_info={generation,storage_info[63:1],ready_device && previously_ready};
 // Queries remain available with no child. Packet commands cancel on detach,
 // recovery or generation mismatch, including while waiting for arbitration.
 wire cancel=usb_reset || !hub_active || !hub_success || hub_error!=0 ||
 (command[1:0]!=3 && (!device_info[0] || command[127:112]!=generation));
 usb_storage_cpu cpu(.rst(rst),.cclk(storage_clk),.io_read(storage_read),.io_write(storage_write),
 .io_addr(storage_addr),.io_wdata(storage_wdata),.io_rdata(storage_rdata),
 .uclk(clk),.command_valid(cv),.usb_command(command),.accept(accept),.finish(finish),
 .usb_result(result),.cancel(cancel),.active(active),.ubuf_addr(ba),.ubuf_write(bw),.ubuf_wdata(bd),.ubuf_rdata(bq));
 usb_storage_packet #(.BIND_DEVICE(1)) packet(.device_info(device_info),.clk(clk),.rst(rst),.command_valid(cv),.command(command),
 .accept(accept),.finish(finish),.result(result),.cancel(cancel),
 .request(storage_request),.grant(storage_owned),.release_engine(storage_release),.recover_port(storage_recover),
 .start(storage_start),.bulk_out(storage_out),.interrupt_in(storage_in),.endpoint(storage_ep),
 .expected_toggle(storage_toggle),.device_address(storage_dev),.max_packet(storage_mps),.setup_packet(storage_setup),
 .tx_crc(debug_tx_crc),.transaction_trace(debug_transaction),.response_trace(debug_response),.pin_arm(pin_arm),.pin_index(pin_index),.pin_word(pin_word),.pin_status(pin_status),.out_index(ctl_out_index),.out_byte(storage_byte),.busy(ctl_busy),
 .complete(ctl_complete && storage_owned),.error(ctl_error),.nak(ctl_nak),.duplicate_packet(ctl_duplicate),
 .byte_valid(ctl_byte_valid && storage_owned),.byte_data(ctl_byte),.byte_index(ctl_index),.actual_length(ctl_length),
 .buf_addr(ba),.buf_write(bw),.buf_wdata(bd),.buf_rdata(bq));
 end else begin
 assign storage_rdata=0;
 assign storage_recover=0;
 assign {storage_request,storage_release,storage_start,storage_out,storage_in,storage_ep,storage_toggle,storage_dev,storage_mps,storage_setup,storage_byte}=0;
 end endgenerate
 usb_control_transfer #(.CYCLES_PER_MS(CYCLES_PER_MS),.EXTERNAL_PAYLOAD(STORAGE)) shared_control(
 .clk(clk),.rst(usb_reset),.start(storage_owned?storage_start:pre_transfer?pre_start:hub_active && hub_start),
 .out_byte(storage_owned?storage_byte:hub_payload[ctl_out_index*8+:8]),.out_index(ctl_out_index),
 .bulk_out(storage_owned && storage_out),.interrupt_in(storage_owned?storage_in:hub_active && hub_interrupt),.endpoint(storage_owned?storage_ep:hub_active?hub_endpoint:4'b0),
 .expected_toggle(storage_owned?storage_toggle:hub_active && hub_toggle),.device_address(storage_owned?storage_dev:hub_active?hub_target:7'b0),
 .max_packet(storage_owned?storage_mps:hub_active?hub_packet_size:8'd8),
 .setup_packet(storage_owned?storage_setup:hub_active?hub_setup:64'h0008000001000680),.out_payload(hub_payload),
 .busy(ctl_busy),.complete(ctl_complete),.error(ctl_error),.nak(ctl_nak),.duplicate_packet(ctl_duplicate),
 .byte_valid(ctl_byte_valid),.byte_data(ctl_byte),.byte_index(ctl_index),.actual_length(ctl_length),
 .req(ctl_req),.wr(ctl_wr),.addr(ctl_addr),.wdata(ctl_wd),
 .ready(ready && ctl_active),.done(done && ctl_active),.fault(fault),.rdata(rd));
 generate if(KEYBOARD && !HUB_ONLY) begin: keyboard
 usb_keyboard_enum #(.CYCLES_PER_MS(CYCLES_PER_MS),.DEVICE_ADDRESS(DEVICE_ADDRESS)) enumeration(
 .clk(clk),.rst(usb_reset || !key_active),.ep0_size(descriptor[63:56]),
 .req(key_req),.wr(key_wr),.addr(key_addr),.wdata(key_wd),
 .ready(ready && key_active),.done(done && key_active),.fault(fault),.rdata(rd),
 .led_state(led_state),.report_ready(report_ready),.configured(key_success),.stage(key_stage),.error(key_error),.last_status(key_status),
 .report_valid(key_report_valid),.report(key_report),.report_count(key_report_count));
 end else begin
 assign {key_req,key_wr,key_success,key_addr,key_stage,key_error,key_wd,key_status}=0;
 assign {key_report_valid,key_report,key_report_count}=0;
 end endgenerate
 usb_reg_io registers(.clk(clk),.rst(usb_reset),.req(req),.wr(wr),.addr(addr),
 .wdata(wd),.ready(ready),.done(done),.fault(fault),.rdata(rd),
 .awvalid(ax_awvalid),
 .awaddr(ax_awaddr),
 .awready(ax_awready),
 .wvalid(ax_wvalid),
 .wd(ax_wdata),
 .wstrb(ax_wstrb),
 .wready(ax_wready),
 .bvalid(ax_bvalid),
 .bresp(ax_bresp),
 .bready(ax_bready),
 .arvalid(ax_arvalid),
 .araddr(ax_araddr),
 .arready(ax_arready),
 .rvalid(ax_rvalid),
 .rd(ax_rdata),
 .rresp(ax_rresp),
 .rready(ax_rready));
 usbh_host #(.USB_CLK_FREQ(48000000)) host(.debug_tx_crc_o(debug_tx_crc),.debug_transaction_o(debug_transaction),.debug_response_o(debug_response),.clk_i(clk),.rst_i(usb_reset),
 .cfg_awvalid_i(ax_awvalid),
 .cfg_awaddr_i(ax_awaddr),
 .cfg_awready_o(ax_awready),
 .cfg_wvalid_i(ax_wvalid),
 .cfg_wdata_i(ax_wdata),
 .cfg_wstrb_i(ax_wstrb),
 .cfg_wready_o(ax_wready),
 .cfg_bvalid_o(ax_bvalid),
 .cfg_bresp_o(ax_bresp),
 .cfg_bready_i(ax_bready),
 .cfg_arvalid_i(ax_arvalid),
 .cfg_araddr_i(ax_araddr),
 .cfg_arready_o(ax_arready),
 .cfg_rvalid_o(ax_rvalid),
 .cfg_rdata_o(ax_rdata),
 .cfg_rresp_o(ax_rresp),
 .cfg_rready_i(ax_rready),
 .utmi_data_in_i(rxdata),.utmi_txready_i(txready),.utmi_rxvalid_i(rxvalid),
 .utmi_rxactive_i(rxactive),.utmi_rxerror_i(rxerror),.utmi_linestate_i(linestate),
 .intr_o(),.utmi_data_out_o(txdata),.utmi_txvalid_o(txvalid),
 .utmi_op_mode_o(opmode),.utmi_xcvrselect_o(xcvr),.utmi_termselect_o(term),
 .utmi_dppulldown_o(dp_pull),.utmi_dmpulldown_o(dn_pull));
endmodule
