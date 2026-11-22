`timescale 1ns/1ps
// Real upstream host + BOTH physical PHYs. Device responder operates at UTMI,
// so all packets cross the serial D+/D- pair, including NRZI, stuffing and CRC.
module tb_hub #(parameter MOUSE_ENABLE=0, STORAGE=0);
 reg clk=0;always #10.416667 clk=~clk;
 reg storage_read=0,storage_write=0;reg [3:0] storage_addr=0;reg [15:0] storage_wdata=0;wire [15:0] storage_rdata;
 integer reconnect_index,ins_before,keys_before,mice_before;
 reg [15:0] tx_crc_expected;integer crc_bit_i,crc_byte_i;
 reg [23:0] observed_out_token;reg [7:0] observed_out_pid;reg [15:0] trace_sequence=0;
 reg [2047:0] pin_dump_path;integer pin_dump_file=0;reg [127:0] pin_query_command;
 integer silence_round=-1;
 integer out_round;reg [127:0] out_command;
 integer replay_count=0,replay_step=0,replay_byte;reg [2047:0] replay_path;
 reg [127:0] replay_command[0:511];reg [31:0] replay_result[0:511];
 reg [7:0] replay_payload[0:32767];

 reg inject_out_nak=0,inject_wire_crc=0,inject_bad_handshake=0;reg [8:0] out_nak_seen=0;
 reg [7:0] out_fixture[0:542];reg use_out_fixture=0;reg [2047:0] fixture_path;
 reg [15:0] received_crc;reg [4:0] token_crc;integer wire_bit;
 function [7:0] expected_out_byte(input integer round_no,input integer byte_no);
 begin expected_out_byte=use_out_fixture?out_fixture[round_no==0?byte_no:31+(round_no-1)*64+byte_no]:((byte_no^(round_no*37))&255);end
 endfunction
 initial begin
 if($value$plusargs("OUT_SILENCE_ROUND=%d",silence_round))begin end
 inject_bad_handshake=$test$plusargs("BAD_OUT_HANDSHAKE");
 inject_out_nak=$test$plusargs("OUT_NAK_ONCE");
 inject_wire_crc=$test$plusargs("BAD_HOST_CRC");
 if($value$plusargs("OUT_FIXTURE=%s",fixture_path))begin
 $readmemh(fixture_path,out_fixture);use_out_fixture=1;
 end
 end
 integer i_storage,storage_outs=0,storage_ins=0;reg [15:0] storage_status,storage_generation=0,old_generation;
 task sw(input [3:0] a,input [15:0] d);
 begin @(negedge clk);storage_addr=a;storage_wdata=d;storage_write=1;
 @(negedge clk);storage_write=0;end endtask
 task sr(input [3:0] a,output [15:0] d);
 begin @(negedge clk);storage_addr=a;storage_read=1;#1;d=storage_rdata;
 @(negedge clk);storage_read=0;end endtask
 task sc_expect(input [127:0] cmd,input [15:0] expected_error);
 integer k;begin
 for(k=0;k<8;k=k+1)sw(k,cmd[k*16+:16]);sw(7,storage_generation);sw(8,1);
 storage_status=1;
 while(storage_status[0] || !storage_status[1])sr(8,storage_status);
 sr(10,storage_status);if(storage_status!=expected_error)$fatal(1,"storage error %h expected %h",storage_status,expected_error);
 end endtask
 task sc(input [127:0] cmd);begin sc_expect(cmd,0);end endtask
 reg drop_storage_in=0;integer storage_reset_steps=0;
 reg storage_bad_crc=0;reg [7:0] storage_pid=8'hc3;
 reg mouse_ready=0;wire mouse_valid;wire [23:0] mouse_report;
 integer mouse_events=0,mouse_polls[0:7];reg [7:0] mouse_protocols=0;
 integer sum_x=0,sum_y=0;reg [23:0] held_mouse;
 reg report_ready=1;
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
 usb_probe_core #(.CYCLES_PER_MS(48),.KEYBOARD(1),.HUB_ONLY(1),.MOUSE_ENABLE(MOUSE_ENABLE),.STORAGE(STORAGE),.DEVICE_ADDRESS(7'd1)) dut(.trace_pins({dp,dn}),.storage_clk(clk),.storage_read(storage_read),.storage_write(storage_write),.storage_addr(storage_addr),.storage_wdata(storage_wdata),.storage_rdata(storage_rdata),.*);
 usb_fs_phy host_phy(.clk_i(clk),.rst_i(rst),.utmi_data_out_i(txdata ^ ((inject_wire_crc && dut.storage_owned && dut.host.u_sie.state_q==5)?8'h01:8'h00)),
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

 // Optional raw pin samples for an independent software NRZI decoder.
 integer wire_file=0,wire_cycle=0;reg wire_last_host=0;reg [2047:0] wire_path;
 initial if($value$plusargs("WIRE_LOG=%s",wire_path))wire_file=$fopen(wire_path,"w");
 always @(negedge clk)begin
 wire_cycle=wire_cycle+1;
 if(wire_file && ((dut.storage_owned && !hoen) || wire_last_host))
 $fdisplay(wire_file,"%0d %b%b %b %b",wire_cycle,dp,dn,hoen,doen);
 wire_last_host=dut.storage_owned && !hoen;
 end
 reg [7:0] packet[0:80],response[0:80],bytes[0:80],config_bytes[0:49],msc_bytes[0:31];
 integer polls[0:7],led_reports[0:7];reg [7:0] assigned=0;
 reg saw_a=0,saw_both=0,saw_b_after=0,saw_release=0;
 integer n=0,response_n=0,offset=0,length=0,kind=0,hub_address=0,child_addr=0;
 reg [7:0] device_key_toggle=0,device_mouse_toggle=0;reg [63:0] latest_keys=0;reg [2:0] latest_buttons=0;
 integer led_before,polls_before,abort_count=0;reg detach_config=0;
 reg nak_sent=0,duplicate_sent=0;integer dropped=0;reg corrupt_sent=0;
 integer token_addr=0,ep=0,j,amount,selected=0,mode=0,events=0;
 reg [3:0] powered=0,enabled=0;reg [3:0] connected=4'b0101,changed=4'b0101;
 reg was_active=0,data_toggle=1;reg [7:0] last_token=0;
 reg [63:0] setup;
 function [15:0] crcbyte(input [15:0] c,input [7:0] b);
 integer k;reg [15:0] v;begin v=c;for(k=0;k<8;k=k+1)
 if(v[0]^b[k])v=(v>>1)^16'ha001;else v=v>>1;crcbyte=v;end endfunction
 // Compare retained host-side capture to independently decoded receiver bytes.
 task check_out_trace(input [7:0] handshake);
 integer w;reg [127:0] q;reg [95:0] trace_value;
 begin
 for(w=0;w<6;w=w+1)begin
 q=128'h0000_0000000000004352_0042_00000003;q[47:32]=66+w;
 sc(q);sr(9,storage_status);trace_value[w*16+:16]=storage_status;
 end
 if(trace_value[23:0]!==observed_out_token || trace_value[31:24]!==observed_out_pid)
 $fatal(1,"UTMI trace token/PID disagrees with receiver %h",trace_value);
 if(trace_value[47:32]!=(out_round==0?31:64) || trace_value[63:48]!==tx_crc_expected || trace_value[79:64]!=={(handshake==0 ? 8'hbf : 8'h7f),handshake})
 $fatal(1,"UTMI trace count/CRC/response %h",trace_value);
 if(trace_value[95:80]==trace_sequence)$fatal(1,"stale transaction sequence");
 trace_sequence=trace_value[95:80];
 sc(128'h0000_0000000000004352_0048_00000003);sr(9,storage_status);
 if(storage_status !== (handshake==0 ? 16'd0 : inject_bad_handshake && handshake==8'hd2 ? 16'd2 : 16'd1))$fatal(1,"raw response count %h",storage_status);
 end endtask
 task send_response;
 integer k;begin
 if(inject_bad_handshake && dut.storage_owned && response_n==1 && response[0]==8'hd2)begin response[1]=0;response_n=2;end
 if(mode==17 && dut.storage_owned && response[0]==8'hd2 && out_round==silence_round)response_n=0;
 repeat(12)@(negedge clk);
 for(k=0;k<response_n;k=k+1)begin dev_tx=response[k];dev_valid=1;
 @(posedge clk);while(!dev_ready)@(posedge clk);@(negedge clk);end dev_valid=0;end endtask
 task finish_data(input integer count);
 integer k;reg [15:0] c;begin c=16'hffff;
 for(k=1;k<=count;k=k+1)c=crcbyte(c,response[k]);
 response[count+1]=~c[7:0];response[count+2]=~c[15:8];response_n=count+3;end endtask
 task replay_out;
 integer k;begin
 if(replay_command[replay_step][1:0]!=2)$fatal(1,"unexpected OUT at replay step%0d",replay_step);
 if(n!=replay_command[replay_step][47:32]+3)$fatal(1,"replay OUT length step%0d",replay_step);
 if(packet[0]!=(replay_command[replay_step][13]?8'h4b:8'hc3))$fatal(1,"replay OUT toggle");
 for(k=0;k<n-3;k=k+1)if(packet[k+1]!==replay_payload[replay_step*64+k])$fatal(1,"replay OUT payload step%0d byte%0d",replay_step,k);
 storage_outs=storage_outs+1;response[0]=8'hd2;response_n=1;send_response;
 end endtask
 always @(negedge clk)if(!rst)begin
 if(dev_rxvalid && dev_rxactive)begin packet[n]=dev_rx;n=n+1;end
 if(was_active && !dev_rxactive && n>0)begin
 // Validate received wire CRC before the responder is allowed to ACK.
 if(mode==17 && packet[0]==8'he1)observed_out_token={packet[2],packet[1],packet[0]};
 if(mode==17 && (packet[0]==8'hc3 || packet[0]==8'h4b) && last_token==8'he1 && ep==4)observed_out_pid=packet[0];
 if(packet[0]==8'hc3 || packet[0]==8'h4b)begin
 if(n<3)$fatal(1,"truncated host DATA packet");
 received_crc=16'hffff;
 for(j=1;j<n;j=j+1)received_crc=crcbyte(received_crc,packet[j]);
 if(received_crc!==16'hb001)$fatal(1,"host DATA wire CRC invalid pid%h len%0d crc%h",packet[0],n,received_crc);
 end
 if(packet[0]==8'h2d || packet[0]==8'he1 || packet[0]==8'h69 || packet[0]==8'ha5)begin
 if(n!=3)$fatal(1,"host token length %0d",n);
 token_crc=5'h1f;
 for(wire_bit=0;wire_bit<11;wire_bit=wire_bit+1)
 token_crc=(token_crc>>1)^((token_crc[0]^packet[1+wire_bit/8][wire_bit%8])?5'h14:5'h00);
 if(packet[2][7:3] !== (token_crc^5'h1f))$fatal(1,"host token CRC invalid");
 end
 case(packet[0])
 8'h2d,8'he1,8'h69:begin
 token_addr=packet[1][6:0];ep={packet[2][2:0],packet[1][7]};last_token=packet[0];
 if(ep!=0 && ep!=3 && !(STORAGE && ep==4) && !(MOUSE_ENABLE && ep==1))$fatal(1,"unexpected endpoint");
 if(token_addr!=hub_address && !(hub_address==1 && token_addr==0 && selected!=0) && !(token_addr>=2 && token_addr<=9 && assigned[token_addr-2]))$fatal(1,"wrong address %d",token_addr);
 if(packet[0]==8'h69)begin
 response[0]=data_toggle?8'h4b:8'hc3;
 if(STORAGE && ep==4)begin
 storage_ins=storage_ins+1;
 if(mode==19)begin
 if(replay_command[replay_step][1:0]!=1)$fatal(1,"unexpected IN in replay");
 response[0]=replay_command[replay_step][13]?8'h4b:8'hc3;
 for(j=0;j<replay_result[replay_step][15:0];j=j+1)response[j+1]=replay_payload[replay_step*64+j];
 finish_data(replay_result[replay_step][15:0]);send_response;
 end else begin
 response[0]=storage_pid;
 for(j=1;j<=16;j=j+1)response[j]=8'ha0+j-1;
 finish_data(16);if(storage_bad_crc)response[17]=response[17]^1;
 if(!drop_storage_in)send_response;
 end
 end else if(mode==13 && detach_config && token_addr==2 && ep==0 && kind==10)begin
 detach_config=0;connected[0]=0;enabled[0]=0;changed[0]=1;
 end else if((mode==12 || mode==13) && token_addr>=2 && !connected[token_addr-2])begin
 // A detached child does not answer stale host tokens.
 end else if((mode==12 || mode==13) && ep!=0)begin
 if(ep==1)begin
 if(!mouse_protocols[token_addr-2])$fatal(1,"reconnected mouse polled before SET_PROTOCOL");
 response[0]=device_mouse_toggle[token_addr-2]?8'h4b:8'hc3;device_mouse_toggle[token_addr-2]=!device_mouse_toggle[token_addr-2];
 response[1]=token_addr==2?1:2;response[2]=0;response[3]=0;finish_data(3);
 end else begin
 polls[token_addr-2]=polls[token_addr-2]+1;
 response[0]=device_key_toggle[token_addr-2]?8'h4b:8'hc3;device_key_toggle[token_addr-2]=!device_key_toggle[token_addr-2];
 for(j=1;j<=8;j=j+1)response[j]=0;response[3]=token_addr==2?4:5;finish_data(8);
 end
 send_response;
 end else if(ep==1 && MOUSE_ENABLE)begin
 if(!mouse_protocols[token_addr-2])$fatal(1,"mouse poll before boot protocol");
 mouse_polls[token_addr-2]=mouse_polls[token_addr-2]+1;
 amount=mouse_polls[token_addr-2];
 if(amount==1 || amount>4)begin response[0]=8'h5a;response_n=1;end
 else begin
 response[0]=amount==4?8'h4b:8'hc3;
 response[1]=amount==4?0:1;response[2]=amount==4?8'hfc:5;response[3]=amount==4?7:8'hfd;
 finish_data(mode==11?2:3);
 end
 send_response;
 end else if(ep==3)begin
 polls[token_addr-2]=polls[token_addr-2]+1;
 amount=polls[token_addr-2];
 for(j=1;j<=8;j=j+1)response[j]=0;
 if(token_addr==2)begin
 if(amount==1 || amount>4)begin response[0]=8'h5a;response_n=1;end
 else begin response[0]=amount==4?8'h4b:8'hc3;if(amount!=4)begin response[1]=2;response[3]=4;end finish_data(8);end
 end else begin
 if(amount==1 || amount==6)begin response[0]=amount==1?8'hc3:8'h4b;if(amount==1)response[3]=5;finish_data(8);end
 else begin response[0]=8'h5a;response_n=1;end
 end
 send_response;
 end else
 if(token_addr>=2 && kind==10 && (mode==8 || (mode==7 && dropped==0)))begin
 dropped=dropped+1; // deliberately provide no response to this IN
 end else if(mode==2 && !nak_sent && hub_address==1)begin
 nak_sent=1;response[0]=8'h5a;response_n=1;send_response;
 end else if(mode==3 && !duplicate_sent && length==9 && offset==8)begin
 duplicate_sent=1;response[0]=8'h4b;
 for(j=0;j<8;j=j+1)response[j+1]=bytes[j];
 finish_data(8);send_response;
 end else if(length==0)begin
 finish_data(0);send_response;
 if(kind==1)hub_address=1;
 if(kind==7)begin child_addr=selected+1;assigned[child_addr-2]=1;selected=0;end
 end else begin
 amount=length-offset;if(amount>(mode==6?64:8))amount=(mode==6?64:8);
 for(j=0;j<amount;j=j+1)response[j+1]=bytes[offset+j];
 finish_data(amount);
 if(mode==9 && token_addr>=2 && kind==10 && !corrupt_sent)begin
 corrupt_sent=1;response[amount+1]=response[amount+1]^1;send_response;
 end else begin send_response;offset=offset+amount;data_toggle=!data_toggle;end
 end
 end
 end
 8'hc3:begin
 if(STORAGE && last_token==8'he1 && ep==4)begin
 if(mode==19)replay_out;else begin
 if(n!=(mode==17 && storage_outs==0?34:67))$fatal(1,"bulk OUT wire length %d",n);
 if(mode==17)begin
 if(packet[0] !== (storage_outs[0]?8'h4b:8'hc3))$fatal(1,"OUT toggle %0d",storage_outs);
 for(j=0;j<(storage_outs==0?31:64);j=j+1)if(packet[j+1]!==expected_out_byte(storage_outs,j))$fatal(1,"OUT sequence %0d byte %0d got%h",storage_outs,j,packet[j+1]);
 end else for(j=0;j<64;j=j+1)if(packet[j+1]!==8'h70+j)$fatal(1,"bulk OUT wire byte %d",j);
 if(mode==17 && inject_out_nak && !out_nak_seen[storage_outs])begin
 out_nak_seen[storage_outs]=1;response[0]=8'h5a;
 end else begin storage_outs=storage_outs+1;response[0]=8'hd2;end
 response_n=1;send_response;
 end
 end else begin
 if(last_token!=8'h2d || n!=11)$fatal(1,"bad setup");
 setup={packet[8],packet[7],packet[6],packet[5],packet[4],packet[3],packet[2],packet[1]};
 for(j=0;j<81;j=j+1)bytes[j]=0;
 offset=0;data_toggle=1;length=setup[63:48];kind=0;
 if(setup==64'h0008000001000680)begin
 bytes[0]=18;bytes[1]=1;bytes[3]=2;bytes[7]=(mode==6)?64:8;
 if(token_addr==0 && hub_address==0)bytes[4]=9;
 else if(selected==0)$fatal(1,"child queried before reset");
 end else if(setup==64'h0000000000010500)begin kind=1;end
 else if(setup==64'h0009000002000680)begin
 if(token_addr==1)begin bytes[0]=9;bytes[1]=2;bytes[2]=25;bytes[4]=1;bytes[5]=3;bytes[7]=8'h80;end
 else begin kind=10;for(j=0;j<9;j=j+1)bytes[j]=(STORAGE && token_addr==4)?msc_bytes[j]:config_bytes[j];end
 end else if(STORAGE && mode==14 && setup==64'h000000000000ff21)begin
 if(storage_reset_steps!=0)$fatal(1,"BOT reset order");storage_reset_steps=1;
 end else if(STORAGE && mode==14 && setup==64'h0000008400000102)begin
 if(storage_reset_steps!=1)$fatal(1,"clear IN halt order");storage_reset_steps=2;
 end else if(STORAGE && mode==14 && setup==64'h0000000400000102)begin
 if(storage_reset_steps!=2)$fatal(1,"clear OUT halt order");storage_reset_steps=3;drop_storage_in=0;
 end else if(STORAGE && setup==64'h0020000002000680)begin
 for(j=0;j<32;j=j+1)bytes[j]=msc_bytes[j];
 end else if(setup==64'h0032000002000680)begin
 for(j=0;j<50;j=j+1)bytes[j]=config_bytes[j];
 end else if(setup==64'h0000000000030900 || setup==64'h0000000000020900)kind=2;
 else if(setup==64'h0000000200000b21)kind=8;
 else if(MOUSE_ENABLE && setup==64'h0000000000000b21)begin kind=8;mouse_protocols[token_addr-2]=1;end
 else if(setup==64'h0001000202000921)kind=9;
 else if(setup==64'h00090000290006a0)begin
 bytes[0]=9;bytes[1]=8'h29;bytes[2]=(mode==1)?9:3;bytes[3]=1;bytes[5]=1;
 end else if(setup[31:0]==32'h00080323)begin
 if(setup[47:32]<1 || setup[47:32]>3)$fatal(1,"bad power port");
 powered[setup[47:32]-1]=1;
 end else if(setup[31:0]==32'h000000a3)begin
 if(powered!=7)$fatal(1,"status before power");
 case(setup[47:32])
 1:begin bytes[0]=connected[0]?(enabled[0]?3:1):0;bytes[1]=1;bytes[2]={3'b0,enabled[0],3'b0,changed[0]};end
 2:begin bytes[0]=0;bytes[1]=1;end
 3:begin bytes[0]=connected[2]?(enabled[2]?3:1):0;bytes[1]=(STORAGE || mode==5 || (mode==12 || mode==13))?1:3;bytes[2]=changed[2];end // low speed: must NOT receive FS tokens
 default:$fatal(1,"bad status port");endcase
 end else if(setup[31:0]==32'h00040323)begin
 if((setup[47:32]!=1 && !((STORAGE || mode==5 || (mode==12 || mode==13)) && setup[47:32]==3)) || selected!=0)$fatal(1,"wrong port reset/address-zero overlap");
 enabled[setup[47:32]-1]=1;selected=setup[47:32];
 if(STORAGE && setup[47:32]==3)begin drop_storage_in=0;storage_pid=8'hc3;end
 device_key_toggle[selected-1]=0;device_mouse_toggle[selected-1]=0;mouse_protocols[selected-1]=0;
 end else if(setup[31:0]==32'h00140123)begin end
 else if(setup[31:0]==32'h00100123)begin changed[setup[47:32]-1]=0;end
 else if(setup[31:0]==32'h00010123)begin enabled[setup[47:32]-1]=0;selected=0;abort_count=abort_count+1;end
 else if(setup[15:0]==16'h0500 && setup[63:32]==0 && setup[31:16]==selected+1)begin
 if(selected==0 || token_addr!=0)$fatal(1,"wrong child SET_ADDRESS");kind=7;
 end else $fatal(1,"unexpected setup %x",setup);
 response[0]=(mode==4 && setup==64'h00090000290006a0)?8'h1e:8'hd2;response_n=1;send_response;
 end
 end
 8'h4b:begin
 if(STORAGE && mode==19 && last_token==8'he1 && ep==4)replay_out;
 else if(STORAGE && mode==17 && last_token==8'he1 && ep==4)begin
 if(n!=67 || !storage_outs[0])$fatal(1,"OUT DATA1 length/toggle");
 for(j=0;j<(storage_outs==0?31:64);j=j+1)if(packet[j+1]!==expected_out_byte(storage_outs,j))$fatal(1,"OUT sequence %0d byte %0d got%h",storage_outs,j,packet[j+1]);
 if(mode==17 && inject_out_nak && !out_nak_seen[storage_outs])begin
 out_nak_seen[storage_outs]=1;response[0]=8'h5a;
 end else begin storage_outs=storage_outs+1;response[0]=8'hd2;end
 response_n=1;send_response;
 end else begin
 if(last_token!=8'he1)$fatal(1,"bad OUT");
 if(kind==9)begin
 if(n!=4 || packet[1]!=={5'b0,led_state})$fatal(1,"bad LED report");
 led_reports[token_addr-2]=led_reports[token_addr-2]+1;length=0;
 end else if(n!=3)$fatal(1,"bad status OUT");
 response[0]=8'hd2;response_n=1;send_response;
 end
 end
 8'hd2,8'ha5:;
 default:$fatal(1,"unexpected PID %x",packet[0]);
 endcase
 n=0;
 end
 was_active=dev_rxactive;
 end
 always @(posedge clk)if(dut.child_valid)begin
 events=events+1;
 if((mode!=12 && mode!=13) && (dut.child_port!=(events==1?1:3) || dut.child_address!=(events==1?2:4) || dut.child_descriptor[15:0]!=16'h0112))$fatal(1,"bad child result");
 end
 always @(posedge clk)if(report_valid && report_ready && error==0)begin
 latest_keys=report;
 if(report[23:16]==4 || report[31:24]==4)saw_a=1;
 if((report[23:16]==4 && report[31:24]==5)||(report[23:16]==5 && report[31:24]==4))saw_both=1;
 if(saw_both && report[23:16]==5 && report[63:24]==0 && report[7:0]==0)saw_b_after=1;
 if(saw_a && report==0)saw_release=1;
 end
 always @(posedge clk)if(mouse_valid && mouse_ready)begin
 latest_buttons=mouse_report[2:0];
 mouse_events=mouse_events+1;
 sum_x=sum_x+$signed(mouse_report[15:8]);sum_y=sum_y+$signed(mouse_report[23:16]);
 if(!STORAGE && (mode!=12 && mode!=13) && mouse_report[15:8]!=5 && mouse_report[15:8]!=8'hfc)$fatal(1,"bad mouse displacement");
 end
 initial begin
 for(j=0;j<8;j=j+1)begin mouse_polls[j]=0;polls[j]=0;led_reports[j]=0;end
 {config_bytes[0],config_bytes[1],config_bytes[2],config_bytes[3],config_bytes[4],config_bytes[5],config_bytes[6],config_bytes[7],config_bytes[8]}=72'h090232000202008032;
 {config_bytes[9],config_bytes[10],config_bytes[11],config_bytes[12],config_bytes[13],config_bytes[14],config_bytes[15],config_bytes[16],config_bytes[17]}=72'h090400000103010200;
 {config_bytes[18],config_bytes[19],config_bytes[20],config_bytes[21],config_bytes[22],config_bytes[23],config_bytes[24]}=56'h07058103080001;
 {config_bytes[25],config_bytes[26],config_bytes[27],config_bytes[28],config_bytes[29],config_bytes[30],config_bytes[31],config_bytes[32],config_bytes[33]}=72'h090402000103010100;
 {config_bytes[34],config_bytes[35],config_bytes[36],config_bytes[37],config_bytes[38],config_bytes[39],config_bytes[40],config_bytes[41],config_bytes[42]}=72'h092111010001223f00;
 {config_bytes[43],config_bytes[44],config_bytes[45],config_bytes[46],config_bytes[47],config_bytes[48],config_bytes[49]}=56'h07058303080001;
 {msc_bytes[0],msc_bytes[1],msc_bytes[2],msc_bytes[3],msc_bytes[4],msc_bytes[5],msc_bytes[6],msc_bytes[7],msc_bytes[8]}=72'h090220000102008032;
 {msc_bytes[9],msc_bytes[10],msc_bytes[11],msc_bytes[12],msc_bytes[13],msc_bytes[14],msc_bytes[15],msc_bytes[16],msc_bytes[17]}=72'h090403000208065000;
 {msc_bytes[18],msc_bytes[19],msc_bytes[20],msc_bytes[21],msc_bytes[22],msc_bytes[23],msc_bytes[24]}=56'h07058402400000;
 {msc_bytes[25],msc_bytes[26],msc_bytes[27],msc_bytes[28],msc_bytes[29],msc_bytes[30],msc_bytes[31]}=56'h07050402400000;
 if($value$plusargs("MODE=%d",mode))begin end
 repeat(8)@(posedge clk);rst<=0;
 wait(success || error!=0);repeat(4)@(posedge clk);
 if(STORAGE)begin
 if(error!=0)$fatal(1,"enumeration before storage %h",error);
 if(!dut.storage_info[0] || dut.storage_info[7:1]!=4 || dut.storage_info[15:8]!=3 || dut.storage_info[23:16]!=8'h44 || dut.storage_info[30:24]!=64 || dut.storage_info[37:31]!=64)$fatal(1,"MSC discovery %h",dut.storage_info);
 mouse_ready=1;
 // Snapshot discovery over the same CPU mailbox, including connection generation.
 sc(128'h0000_0000000000000000_000a_00000003);
 sw(11,0);sr(12,storage_status);if(storage_status!=9)$fatal(1,"query device address/ready");
 sw(11,8);sr(12,storage_status);storage_generation[7:0]=storage_status[7:0];sr(12,storage_status);storage_generation[15:8]=storage_status[7:0];
 old_generation=storage_generation;
 if(mode==19)begin
 if(!$value$plusargs("REPLAY_COUNT=%d",replay_count) || replay_count>512 || replay_count<1)$fatal(1,"replay count");
 if(!$value$plusargs("REPLAY_COMMAND=%s",replay_path))$fatal(1,"command file");
 $readmemh(replay_path,replay_command,0,replay_count-1);
 if(!$value$plusargs("REPLAY_RESULT=%s",replay_path))$fatal(1,"result file");
 $readmemh(replay_path,replay_result,0,replay_count-1);
 if(!$value$plusargs("REPLAY_PAYLOAD=%s",replay_path))$fatal(1,"payload file");
 $readmemh(replay_path,replay_payload,0,replay_count*64-1);
 for(replay_step=0;replay_step<replay_count;replay_step=replay_step+1)begin
 if(replay_command[replay_step][1:0]==2)begin
 sw(11,0);for(replay_byte=0;replay_byte<replay_command[replay_step][47:32];replay_byte=replay_byte+1)sw(12,replay_payload[replay_step*64+replay_byte]);
 end
 if(replay_step%16==0)$display("replay progress %0d/%0d",replay_step,replay_count);
 sc(replay_command[replay_step]);
 sr(9,storage_status);if(storage_status!==replay_result[replay_step][15:0])$fatal(1,"replay completion length step%0d got%h",replay_step,storage_status);
 if(replay_command[replay_step][1:0]==1)begin
 sw(11,0);for(replay_byte=0;replay_byte<replay_result[replay_step][15:0];replay_byte=replay_byte+1)begin
 sr(12,storage_status);if(storage_status[7:0]!==replay_payload[replay_step*64+replay_byte])$fatal(1,"replay IN payload step%0d byte%0d",replay_step,replay_byte);
 end end
 end
 $display("PASS complete bulk sequence replay: %0d mailbox operations, OUT%0d IN%0d, payload/toggles/wire CRC/results",replay_count,storage_outs,storage_ins);$finish;
 end
 if(mode==18)begin
 sw(11,0);for(i_storage=0;i_storage<64;i_storage=i_storage+1)sw(12,i_storage^8'ha7);
 sc(128'h0000_0000000000004352_0040_00000003);
 sr(9,storage_status);if(storage_status!=16'h132a || storage_outs!=0 || storage_ins!=0)$fatal(1,"USB-side mailbox CRC got%h",storage_status);
 sw(11,0);for(i_storage=0;i_storage<64;i_storage=i_storage+1)begin sr(12,storage_status);if(storage_status!=(i_storage^8'ha7))$fatal(1,"CRC changed mailbox");end
 $display("PASS CPU-written mailbox CRC through USB port, no storage bus transaction, data unchanged");$finish;
 end
 if(mode==17)begin
 if($value$plusargs("PIN_DUMP=%s",pin_dump_path))begin
 pin_dump_file=$fopen(pin_dump_path,"w");sc(128'h0000_0000000000004352_0049_00000003);
 end
 for(out_round=0;out_round<9;out_round=out_round+1)begin
 sw(11,0);for(i_storage=0;i_storage<(out_round==0?31:64);i_storage=i_storage+1)sw(12,expected_out_byte(out_round,i_storage));
 out_command=128'h0000_0000000000000000_0040_00100812;
 out_command[47:32]=out_round==0?31:64;
 out_command[13]=out_round[0];
 tx_crc_expected=16'hffff;
 for(crc_byte_i=0;crc_byte_i<(out_round==0?31:64);crc_byte_i=crc_byte_i+1)begin
 tx_crc_expected=tx_crc_expected^expected_out_byte(out_round,crc_byte_i);
 for(crc_bit_i=0;crc_bit_i<8;crc_bit_i=crc_bit_i+1)tx_crc_expected=tx_crc_expected[0]?(tx_crc_expected>>1)^16'ha001:tx_crc_expected>>1;
 end
 if(inject_out_nak)begin
 sc_expect(out_command,16'h0100);
 check_out_trace(8'h5a);
 if(storage_outs!=out_round)$fatal(1,"NAK counted as completed OUT");
 end
 if(out_round==silence_round)begin
 sc_expect(out_command,16'h0019);
 sr(9,storage_status);if(storage_status!=0)$fatal(1,"silent peer produced actual bytes");
 check_out_trace(8'h00);
 $display("PASS no phantom/stale ACK for exact OUT packet%0d: timeout, zero raw RX bytes",out_round);$finish;
 end
 sc(out_command);
 sr(9,storage_status);if(storage_status!=(out_round==0?31:64) || storage_outs!=out_round+1)$fatal(1,"OUT sequence completion");
 check_out_trace(8'hd2);
 sc(128'h0000_0000000000004352_0041_00000003);
 sr(9,storage_status);if(storage_status!==tx_crc_expected)$fatal(1,"actual transmitter CRC got%h expected%h",storage_status,tx_crc_expected);

 // Capture-test only: exercise independent windows with explicit idle gaps.
 // No packet pacing change exists in the DUT or DOS test.
 if(pin_dump_file)repeat(4000)@(posedge clk);
 end
 if(pin_dump_file)begin
 sc(128'h0000_0000000000004352_004b_00000003);sr(9,storage_status);
 if(storage_status!==16'ha904)$fatal(1,"pin recorder not complete %h",storage_status);
 for(i_storage=0;i_storage<1024;i_storage=i_storage+1)begin
 pin_query_command=128'h0000_0000000000004352_004a_00000003;pin_query_command[79:64]=i_storage;
 sc(pin_query_command);sr(9,storage_status);$fdisplay(pin_dump_file,"%04h",storage_status);
 end
 $fclose(pin_dump_file);
 end
 $display("PASS 31-byte prefix plus 512-byte OUT sequence through both PHYs: 9 packets and DATA0/1 payloads exact");$finish;
 end
 // Bulk OUT DATA0, dev2 ep4 MPS64, offset0 length64.
 sw(11,0);for(i_storage=0;i_storage<64;i_storage=i_storage+1)sw(12,16'h70+i_storage);
 sc(128'h0000_0000000000000000_0040_00100812);
 sr(9,storage_status);if(storage_status!=64 || storage_outs!=1)$fatal(1,"OUT completion");
 // Bulk IN DATA0, dev2 ep4 MPS64, offset480 length16.
 sc(128'h0000_0000000000000000_0010_78100811);
 sr(9,storage_status);if(storage_status!=16 || storage_ins!=1)$fatal(1,"IN completion");
 sw(11,480);
 for(i_storage=0;i_storage<16;i_storage=i_storage+1)begin sr(12,storage_status);if(storage_status!=16'ha0+i_storage)$fatal(1,"IN mailbox data");end
 // Ordinary EP0 transfer through same owner, no HID toggle interference.
 sc(128'h0000_0009000002000680_0009_00020010);
 sr(9,storage_status);if(storage_status!=9)$fatal(1,"control completion");
 if(mode==15)begin
 // A replayed DATA0 while expecting DATA1 is acknowledged but not delivered.
 sc_expect(128'h0000_0000000000000000_0010_78102811,16'h0200);
 sr(9,storage_status);if(storage_status!=0)$fatal(1,"duplicate delivered bytes");
 storage_pid=8'h4b;
 sc(128'h0000_0000000000000000_0010_78102811);
 sr(9,storage_status);if(storage_status!=16)$fatal(1,"DATA1 retry length");
 // A bad CRC must return no bytes; retry retains DATA0 and gets fresh payload.
 storage_pid=8'hc3;storage_bad_crc=1;
 sc_expect(128'h0000_0000000000000000_0010_78100811,16'h0012);
 sr(9,storage_status);if(storage_status!=0)$fatal(1,"CRC error delivered bytes");
 storage_bad_crc=0;
 sc(128'h0000_0000000000000000_0010_78100811);
 sr(9,storage_status);if(storage_status!=16)$fatal(1,"CRC retry length");
 sw(11,480);
 for(i_storage=0;i_storage<16;i_storage=i_storage+1)begin
 sr(12,storage_status);if(storage_status!=16'ha0+i_storage)$fatal(1,"CRC retry payload");end
 wait(saw_release && mouse_events>=2);
 if(error!=0 || polls[0]<3 || mouse_polls[0]<3)$fatal(1,"retry disrupted HID");
 $display("PASS physical storage retries: duplicate discarded, DATA1 accepted, CRC rejected, DATA0 retry payload, HID coexistence");$finish;
 end
 if(mode==14)begin
 drop_storage_in=1;
 sc_expect(128'h0000_0000000000000000_0010_78102811,16'h0019);
 old_generation=storage_generation;
 sc(128'h0000_0000000000004352_004d_00000003);
 wait(!dut.storage_info[0]);wait(dut.storage_info[0]);
 sc(128'h0000_0000000000000000_000a_00000003);
 sw(11,8);sr(12,storage_status);storage_generation[7:0]=storage_status[7:0];sr(12,storage_status);storage_generation[15:8]=storage_status[7:0];
 if(storage_generation==old_generation || storage_reset_steps!=0 || drop_storage_in)$fatal(1,"port recovery failed or sent BOT RESET");
 // Reject old commands after reset, then allow a fresh client with DATA0.
 sw(0,16'h0811);sw(1,16'h0010);sw(2,16);sw(7,old_generation);sw(8,1);
 storage_status=1;while(storage_status[0] || !storage_status[1])sr(8,storage_status);
 sr(10,storage_status);if(storage_status!=16'h0030)$fatal(1,"old generation accepted after port reset");
 sc(128'h0000_0009000002000680_0009_00020010);
 sr(9,storage_status);if(storage_status!=9)$fatal(1,"post-reset control length");
 sc(128'h0000_0000000000000000_0010_78102811);
 sr(9,storage_status);if(storage_status!=16)$fatal(1,"post-reset bulk length");
 wait(saw_release && mouse_events>=2);
 if(error!=0 || polls[0]<3 || mouse_polls[0]<3)$fatal(1,"recovery disrupted HID");
 $display("PASS physical port recovery: generation changed, no BOT RESET, stale request rejected, fresh bulk DATA0, HID coexistence");$finish;
 end
 wait(saw_release && mouse_events>=2);
 if(error!=0 || polls[0]<3 || mouse_polls[0]<3)$fatal(1,"HID did not progress");
 for(reconnect_index=0;reconnect_index<(mode==16?8:1);reconnect_index=reconnect_index+1)begin
 old_generation=storage_generation;ins_before=storage_ins;
 keys_before=polls[0];mice_before=mouse_polls[0];
 @(negedge clk);connected[2]=0;enabled[2]=0;changed[2]=1;
 wait(!dut.storage_info[0]);if(error!=0)$fatal(1,"MSC detach broke HID");
 @(negedge clk);connected[2]=1;changed[2]=1;
 wait(dut.storage_info[0]);if(error!=0)$fatal(1,"MSC reconnect broke HID");
 sc(128'h0000_0000000000000000_000a_00000003);
 sw(11,8);sr(12,storage_status);storage_generation[7:0]=storage_status[7:0];sr(12,storage_status);storage_generation[15:8]=storage_status[7:0];
 if(storage_generation==old_generation)$fatal(1,"reconnect did not change generation");
 // An old generation must cancel without sending a token to the replacement.
 sw(0,16'h0811);sw(1,16'h0010);sw(2,16);sw(7,old_generation);sw(8,1);
 storage_status=1;while(storage_status[0] || !storage_status[1])sr(8,storage_status);
 sr(10,storage_status);if(storage_status!=16'h0030 || storage_ins!=ins_before)$fatal(1,"stale generation not cancelled");
 // A cancelled stale request must not strand the mailbox or engine. A
 // new-generation client must immediately receive fresh data and use EP0.
 sc(128'h0000_0000000000000000_0010_78100811);
 sr(9,storage_status);if(storage_status!=16 || storage_ins!=ins_before+1)$fatal(1,"fresh read after reconnect/cancel");
 sw(11,480);
 for(i_storage=0;i_storage<16;i_storage=i_storage+1)begin
 sr(12,storage_status);if(storage_status!=16'ha0+i_storage)$fatal(1,"fresh reconnect payload");end
 sc(128'h0000_0009000002000680_0009_00020010);
 sr(9,storage_status);if(storage_status!=9)$fatal(1,"fresh EP0 after reconnect/cancel");
 if(error!=0 || polls[0]<=keys_before || mouse_polls[0]<=mice_before)$fatal(1,"reconnect stalled keyboard/mouse polling");
 end
 $display("PASS reconnect rounds=%0d: stale generation cancelled, fresh bulk and EP0 succeed",reconnect_index);
 $display("PASS physical storage mailbox + MSC discovery/reconnect: bulk OUT/IN + control across PHY, sector data, HID coexistence");$finish;
 end
 if(mode==8)begin
 if(error!=0 || dropped!=4 || abort_count!=1 || dut.hub_discovered!=0 || enabled[0])$fatal(1,"failed child not isolated: error=%x attempts=%d aborts=%d enabled=%x",error,dropped,abort_count,enabled);
 end else if(mode==4)begin if(error!=8'h1e)$fatal(1,"STALL not reported %x",error);end
 else if(mode==1)begin if(error!=8'h42)$fatal(1,"oversized hub not rejected %x",error);end
 else begin
 if(error!=0 || dut.hub_discovered!=((STORAGE || mode==5 || (mode==12 || mode==13))?5:1) || dut.hub_low!=((STORAGE || mode==5 || (mode==12 || mode==13))?0:4) || events!=((STORAGE || mode==5 || (mode==12 || mode==13))?2:1) || child_addr!=((STORAGE || mode==5 || (mode==12 || mode==13))?4:2))$fatal(1,"bad hub result %x discovered=%x low=%x events=%d",error,dut.hub_discovered,dut.hub_low,events);
 if((mode==12 || mode==13))begin
 mouse_ready=1;
 wait(saw_both && latest_buttons==3);
 led_state=5;wait(led_reports[0]>=2 && led_reports[2]>=2);
 led_before=led_reports[0];polls_before=polls[2];
 @(negedge clk);connected[0]=0;enabled[0]=0;changed[0]=1;
 wait(latest_keys==64'h0000000000050000 && latest_buttons==2);
 if(error!=0)$fatal(1,"detach made hub fail");
 // Allow the other receiver to keep polling while its peer is absent.
 wait(polls[2]>polls_before+2);
 @(negedge clk);connected[0]=1;changed[0]=1;detach_config=(mode==13);
 if(mode==13)begin
 wait(abort_count==1);polls_before=polls[2];
 wait(polls[2]>polls_before+2);
 if(error!=0)$fatal(1,"unplug during enumeration killed hub");
 @(negedge clk);connected[0]=1;changed[0]=1;
 end
 wait(events==(mode==13?4:3) && latest_buttons==3 && latest_keys[31:16]==16'h0504);
 wait(led_reports[0]>led_before);
 if(error!=0)$fatal(1,"reattach failed");
 @(negedge clk);connected[2]=0;enabled[2]=0;changed[2]=1;
 wait(latest_keys==64'h0000000000040000 && latest_buttons==1);
 @(negedge clk);connected[2]=1;changed[2]=1;
 wait(events==(mode==13?5:4) && latest_buttons==3 && latest_keys[31:16]==16'h0504);
 if(error!=0)$fatal(1,"second receiver reattach failed");
 $display("PASS physical hub hotplug: held keys/buttons released per source, peer keeps polling, both receivers re-enumerate, DATA toggles reset and lock LEDs replayed");$finish;
 end
 if(MOUSE_ENABLE && mode==11)begin
 wait(error!=0);
 if(error!=8'h54 || mouse_events!=0)$fatal(1,"short mouse report was not rejected");
 $display("PASS short mouse packet rejected without publishing movement");$finish;
 end
 if(MOUSE_ENABLE)begin
 wait(mouse_valid || error!=0);held_mouse=mouse_report;
 repeat(3000)begin @(posedge clk);if(mouse_report!==held_mouse || !mouse_valid)$fatal(1,"mouse backpressure dropped report");end
 @(negedge clk);mouse_ready=1;
 wait(mouse_events==((STORAGE || mode==5 || (mode==12 || mode==13))?4:2) || error!=0);
 if(sum_x!=((STORAGE || mode==5 || (mode==12 || mode==13))?2:1) || sum_y!=((STORAGE || mode==5 || (mode==12 || mode==13))?8:4))$fatal(1,"mouse duplicate/missing movement x=%d y=%d",sum_x,sum_y);
 end
 wait(saw_release || error!=0);
 if(error!=0 || (mode==5 && (!saw_both || !saw_b_after)))$fatal(1,"hub keyboard merging failure %x",error);
 led_state=5;
 wait(led_reports[0]>=2 && ((mode!=5 && (mode!=12 && mode!=13)) || led_reports[2]>=2));
 end
 if(mode==1 || mode==4)begin
 if(last_status!={8'd4,8'd1,8'd1,error})$fatal(1,"failure context wrong %x",last_status);
 repeat(20)@(posedge clk);
 if(last_status!={8'd4,8'd1,8'd1,error})$fatal(1,"failure context not sticky");
 end
 if(mode==7 && dropped!=1)$fatal(1,"timeout injection not exercised");
 if(mode==9 && !corrupt_sent)$fatal(1,"CRC injection not exercised");
 if(MOUSE_ENABLE && mode!=1 && mode!=4 && mode!=8 && mouse_protocols!=((STORAGE || mode==5 || (mode==12 || mode==13))?5:1))$fatal(1,"mouse protocol not selected on expected interfaces");
 $display("PASS physical hub mode=%d: descriptor, configuration, port power/status/reset, child address, empty/low-speed port handling",mode);$finish;
 end
 initial begin #20000000; if(mode==19) #80000000;$fatal(1,"hub timeout stage=%x error=%x",stage,error);end
endmodule
