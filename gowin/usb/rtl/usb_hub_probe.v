// First hub milestone: enumerate a root full-speed hub and discover its children.
// One port is reset/enumerated at a time, preventing address-zero collisions.
// Low-speed children are recorded as unsupported, never sent full-speed tokens.
// Enumerates boot keyboards and polls them independently. Receiver hotplug uses bounded round-robin port-status polling.
module usb_hub_probe #(parameter CYCLES_PER_MS=48000, MAX_PORTS=8, MOUSE_ENABLE=0, STORAGE=0)(
 input storage_request,storage_release,input storage_recover,output storage_grant,
 output reg [63:0] storage_info,
 input clk,rst,input [7:0] ep0_size,input [2:0] led_state,
 input mouse_ready,output reg mouse_valid,output reg [23:0] mouse_report,
 input report_ready,output report_valid,output [63:0] report,output reg [31:0] report_count,
 // Transfer engine is shared with root discovery in usb_probe_core.
 output reg start,interrupt_in,output reg [3:0] poll_ep,output reg poll_toggle,
 output reg [6:0] target,output reg [7:0] packet_size,
 output reg [63:0] setup,output reg [511:0] out_payload,
 input busy,complete,byte_valid,nak,duplicate_packet,
 input [7:0] transfer_error,byte_data,input [15:0] byte_index,actual_length,
 output reg [31:0] failure_context,
 output reg configured,success,output reg [7:0] error,stage,
 output reg [7:0] port_count,discovered,low_speed_ports,
 output reg child_valid,output reg [7:0] child_port,
 output reg [6:0] child_address,output reg [63:0] child_descriptor
);
 localparam ADDRESS=0,ADDR_WAIT=1,CONFIG=2,SET_CONFIG=3,HUB_DESC=4,
 POWER=5,POWER_WAIT=6,STATUS=7,DEBOUNCE=8,RECHECK=9,RESET=10,
 RESET_WAIT=11,RESET_STATUS=12,CLEAR_RESET=13,RECOVER=14,
 DEVICE=15,CHILD_ADDRESS=16,CHILD_WAIT=17,NEXT=18,FINISH=19,FAILED=20,CH_CONFIG=21,CH_FULL=22,CH_SET=23,CH_PROTOCOL=24,
 POLL_SELECT=25,KEY_POLL=26,KEY_MERGE=27,LED_REPORT=28,MOUSE_PROTOCOL=29,MOUSE_SELECT=30,MOUSE_POLL=31, HOT_STATUS=32, HOT_RELEASE=33, HOT_MOUSE_RELEASE=34, CLEAR_CONNECTION=35, ABORT_DISABLE=36, STORAGE_WAIT=37;
 reg storage_served;
 reg recovery_pending;
 wire msc_found,msc_malformed;wire [7:0] msc_interface;wire [3:0] msc_in,msc_out;wire [6:0] msc_in_mps,msc_out_mps;
 generate if(STORAGE)begin: msc_parser
 usb_msc_descriptor parser(.clk(clk),.rst(rst),
 .clear(complete && stage==CH_CONFIG),.valid(byte_valid && stage==CH_FULL),.data(byte_data),
 .found(msc_found),.malformed(msc_malformed),.interface_number(msc_interface),
 .in_endpoint(msc_in),.out_endpoint(msc_out),.in_mps(msc_in_mps),.out_mps(msc_out_mps));
 end else begin
 assign {msc_found,msc_malformed,msc_interface,msc_in,msc_out,msc_in_mps,msc_out_mps}=0;
 end endgenerate
 assign storage_grant=STORAGE && stage==STORAGE_WAIT;
 reg launched;
 reg hotplug,port_connected,scan_skip;reg [2:0] scan_slot;reg [4:0] scan_left;
 reg [2:0] remaining_buttons;

 reg [7:0] keyboard_mask,mouse_mask;
 // Descriptor metadata is written once during enumeration. Keep it in a
 // small RAM without reset; mouse_mask gates every use until initialization.
 reg [26:0] mouse_config[0:7];
 reg [7:0] mouse_until[0:7];reg [7:0] mouse_wait;reg [7:0] mouse_toggles;
 reg [2:0] mouse_buttons[0:7];reg [2:0] buttons_merged;
 reg mouse_iface,mouse_found;

 // Immutable descriptor fields use distributed RAM; masks gate reads until set.
 reg [6:0] child_mps[0:7];
 reg [26:0] key_config[0:7];
 // Deadlines share one modulo-256 millisecond epoch. Waiting bits latch
 // expiry so a due endpoint stays due across later epoch wraps.
 reg [7:0] key_until[0:7],poll_epoch;
 reg [7:0] key_wait;
 wire [7:0] next_epoch=poll_epoch+8'd1;
 // A reload on a tick overrides that tick's decrement in the old counters.
 reg [7:0] key_toggles,led_supported,led_valid;
 reg [2:0] led_sent[0:7];reg [3:0] retries[0:7];
 reg [2:0] poll_slot,led_value;
 // Bound counters to their largest load; keep the same clock-by-clock waits.
 localparam MS_BITS = (CYCLES_PER_MS<2)?1:$clog2(CYCLES_PER_MS);
 localparam WAIT_BITS = $clog2(512*CYCLES_PER_MS+1);
 reg [MS_BITS-1:0] millisecond;
 wire ms_tick=millisecond==CYCLES_PER_MS-1;
 wire [7:0] load_epoch=ms_tick?next_epoch:poll_epoch;
 reg [15:0] config_length;reg [7:0] child_config;
 reg [7:0] dpos,dlen,dtype,ifnum,alt,iclass,isub,iproto,epaddr,epattr,eplo,ephi;
 reg iface_ok,found;
 wire [2:0] slot;
 wire [26:0] key_cfg=key_config[stage==CH_PROTOCOL?slot:poll_slot];
 wire [3:0] key_ep=key_cfg[3:0];
 wire [7:0] key_if=key_cfg[11:4],key_interval=key_cfg[19:12];
 wire [6:0] key_mps=key_cfg[26:20];

 wire [26:0] mouse_cfg=mouse_config[stage==MOUSE_PROTOCOL?slot:poll_slot];
 wire [3:0] mouse_ep=mouse_cfg[3:0];
 wire [7:0] mouse_if=mouse_cfg[11:4],mouse_interval=mouse_cfg[19:12];
 wire [6:0] mouse_mps=mouse_cfg[26:20];

 wire merge_ready,merged_valid;wire [63:0] merged_report;
 reg merge_valid,error_release;reg [2:0] merge_source;reg [63:0] merge_data;
 usb_keyboard_merge merger(.clk(clk),.rst(rst || error!=0),.valid(merge_valid),.ready(merge_ready),
 .source(merge_source),.data(merge_data),.report_valid(merged_valid),.report_ready(report_ready),.report(merged_report));
 assign report_valid=error!=0?error_release:merged_valid;
 assign report=error!=0?64'b0:merged_report;
 integer i;
 reg [7:0] port,config_value,power_delay;
 assign slot=port[2:0]-3'd1;
 reg [63:0] response;
 reg [WAIT_BITS-1:0] timer,reset_deadline;

 always @*begin
 buttons_merged=response[2:0];remaining_buttons=0;
 for(integer ri=0;ri<8;ri=ri+1)if(ri!=slot)remaining_buttons=remaining_buttons|mouse_buttons[ri];
 for(integer mi=0;mi<8;mi=mi+1)if(mi!=poll_slot)buttons_merged=buttons_merged|mouse_buttons[mi];
 end
 task launch(input [6:0] dev,input [7:0] mps,input [63:0] s);
 begin interrupt_in<=0;target<=dev;packet_size<=mps;setup<=s;response<=0;start<=1;launched<=1;end endtask
 task fail(input [7:0] e);
 begin error<=e;failure_context<={stage,port,1'b0,target,e};stage<=FAILED;error_release<=1;end endtask
 task descriptor_byte(input [7:0] b);
 begin
 if(dpos==0)begin dlen<=b;if(b<2)fail(8'h51);end
 if(dpos==1)dtype<=b;
 if(dtype==4)case(dpos)
 2:ifnum<=b;3:alt<=b;5:iclass<=b;6:isub<=b;7:iproto<=b;
 endcase
 if(dtype==5)case(dpos)
 2:epaddr<=b;3:epattr<=b;4:eplo<=b;5:ephi<=b;
 endcase
 if(dpos!=0 && dpos==dlen-1)begin
 dpos<=0;
 if(dtype==4)begin
 iface_ok<=dlen>=9 && alt==0 && iclass==3 && isub==1 && iproto==1;
 mouse_iface<=MOUSE_ENABLE && dlen>=9 && alt==0 && iclass==3 && isub==1 && iproto==2;
 end
 if(dtype==5 && mouse_iface && !mouse_found && dlen==7 && epaddr[7] && epaddr[3:0]!=0 && epattr[1:0]==3 && ephi==0 && eplo>=3 && eplo<=64 && b!=0)begin
 mouse_found<=1;mouse_config[slot]<={eplo[6:0],b,ifnum,epaddr[3:0]};
 end
 if(dtype==5 && iface_ok && !found && dlen==7 && epaddr[7] && epaddr[3:0]!=0 && epattr[1:0]==3 && ephi==0 && eplo>=8 && eplo<=64 && b!=0)begin
 found<=1;key_config[slot]<={eplo[6:0],b,ifnum,epaddr[3:0]};
 end
 end else dpos<=dpos+1'b1;
 end endtask
 always @(posedge clk)begin
 if(rst)begin
 recovery_pending<=0;storage_info<=0;storage_served<=0;hotplug<=0;port_connected<=0;scan_skip<=0;scan_slot<=0;scan_left<=20;
 mouse_valid<=0;mouse_report<=0;mouse_mask<=0;mouse_toggles<=0;mouse_iface<=0;mouse_found<=0;
 failure_context<=0;configured<=0;success<=0;error<=0;stage<=ADDRESS;port_count<=0;discovered<=0;low_speed_ports<=0;
 child_valid<=0;child_port<=0;child_address<=0;child_descriptor<=0;
 launched<=0;start<=0;target<=0;packet_size<=8;port<=1;config_value<=0;power_delay<=0;
 setup<=0;response<=0;timer<=0;reset_deadline<=0;
 interrupt_in<=0;poll_ep<=0;poll_toggle<=0;out_payload<=0;keyboard_mask<=0;key_toggles<=0;
 led_supported<=8'hff;led_valid<=0;poll_slot<=0;led_value<=0;millisecond<=0;poll_epoch<=0;key_wait<=0;mouse_wait<=0;
 config_length<=0;child_config<=0;dpos<=0;dlen<=0;dtype<=0;ifnum<=0;alt<=0;
 iclass<=0;isub<=0;iproto<=0;epaddr<=0;epattr<=0;eplo<=0;ephi<=0;iface_ok<=0;found<=0;
 merge_valid<=0;merge_source<=0;merge_data<=0;error_release<=0;report_count<=0;
 for(i=0;i<8;i=i+1)begin
 mouse_until[i]<=0;mouse_buttons[i]<=0;
 key_until[i]<=0;led_sent[i]<=0;retries[i]<=0;
 end
 end else begin
 if(mouse_valid && mouse_ready)mouse_valid<=0;
 start<=0;child_valid<=0;merge_valid<=0;
 if(STORAGE && storage_recover)recovery_pending<=1;
 if(poll_slot!=0)storage_served<=0;
 if(report_valid && report_ready)begin report_count<=report_count+1'b1;if(error!=0)error_release<=0;end
 if(ms_tick)begin
 millisecond<=0;poll_epoch<=next_epoch;
 if(scan_left!=0)scan_left<=scan_left-1'b1;
 for(i=0;i<8;i=i+1)begin
 if(key_wait[i] && key_until[i]==next_epoch)key_wait[i]<=0;
 if(mouse_wait[i] && mouse_until[i]==next_epoch)mouse_wait[i]<=0;
 end
 end else millisecond<=millisecond+1'b1;
 if(timer!=0)timer<=timer-1'b1;
 if(reset_deadline!=0)reset_deadline<=reset_deadline-1'b1;
 if(byte_valid && byte_index<8)response[byte_index*8+:8]<=byte_data;
 if(byte_valid && stage==CH_FULL && error==0)descriptor_byte(byte_data);
 if(complete)begin
 launched<=0;
 if(error!=0)stage<=FAILED;
 else if(transfer_error!=0)begin
 if(stage==LED_REPORT && transfer_error==8'h1e)begin led_supported[poll_slot]<=0;stage<=POLL_SELECT;end
 else if((stage==KEY_POLL || stage==MOUSE_POLL) && retries[poll_slot]<7)begin
 retries[poll_slot]<=retries[poll_slot]+1'b1;key_until[poll_slot]<=load_epoch+key_interval;key_wait[poll_slot]<=key_interval!=0;if(mouse_mask[poll_slot])begin mouse_until[poll_slot]<=load_epoch+mouse_interval;mouse_wait[poll_slot]<=mouse_interval!=0;end poll_slot<=poll_slot+1'b1;stage<=POLL_SELECT;
 end else if(success && (stage==KEY_POLL || stage==MOUSE_POLL || stage==LED_REPORT))begin
 // A disappearing receiver must not put the whole hub into FAILED.
 port<={5'b0,poll_slot}+8'd1;hotplug<=1;stage<=HOT_STATUS;
 end else if(stage==DEVICE || stage==CHILD_ADDRESS || stage==CH_CONFIG || stage==CH_FULL || stage==CH_SET || stage==CH_PROTOCOL || stage==MOUSE_PROTOCOL)begin
 // An unplug during enumeration must leave address zero disabled before
 // another port is reset. Retry this port on a later status scan.
 keyboard_mask[slot]<=0;mouse_mask[slot]<=0;discovered[slot]<=0;
 stage<=ABORT_DISABLE;
 end else fail(transfer_error);
 end
 else case(stage)
 ADDRESS:begin stage<=ADDR_WAIT;timer<=2*CYCLES_PER_MS;end
 CONFIG:if(actual_length!=9 || response[15:0]!=16'h0209 || response[47:40]==0)fail(8'h41);
 else begin config_value<=response[47:40];stage<=SET_CONFIG;end
 SET_CONFIG:begin configured<=1;stage<=HUB_DESC;end
 HUB_DESC:if(actual_length<7 || response[15:8]!=8'h29 || response[7:0]<9 || response[23:16]==0 || response[23:16]>MAX_PORTS)fail(8'h42);
 else begin port_count<=response[23:16];power_delay<=response[47:40];port<=1;stage<=POWER;end
 POWER:if(port==port_count)begin port<=1;timer<=(2*power_delay+2)*CYCLES_PER_MS;stage<=POWER_WAIT;end else port<=port+1'b1;
 HOT_STATUS:if(actual_length!=4)fail(8'h43);
 else if(response[3])fail(8'h44);
 else if(response[16] || (!response[0] && (discovered[slot] || low_speed_ports[slot])) ||
 (response[0] && !low_speed_ports[slot] && (!discovered[slot] || !response[1] || retries[slot]>=7)))stage<=HOT_RELEASE;
 else begin hotplug<=0;scan_skip<=1;stage<=POLL_SELECT;end
 ABORT_DISABLE:stage<=NEXT;
 CLEAR_CONNECTION:if(port_connected)begin timer<=100*CYCLES_PER_MS;stage<=DEBOUNCE;end else stage<=NEXT;
 STATUS,RECHECK:if(actual_length!=4)fail(8'h43);
 else if(response[3])fail(8'h44);
 else if(response[16])begin port_connected<=response[0];stage<=CLEAR_CONNECTION;end
 else if(!response[0])stage<=NEXT;
 else if(stage==STATUS)begin timer<=100*CYCLES_PER_MS;stage<=DEBOUNCE;end
 else if(response[9])begin low_speed_ports[port-1]<=1;stage<=NEXT;end
 else begin stage<=RESET;end
 RESET:begin reset_deadline<=500*CYCLES_PER_MS;timer<=10*CYCLES_PER_MS;stage<=RESET_WAIT;end
 RESET_STATUS:if(actual_length!=4)fail(8'h43);
 else if(!response[0])stage<=NEXT;
 else if(!response[4] && response[1])begin
 if(response[9] || response[10])begin low_speed_ports[port-1]<=1;stage<=NEXT;end
 else stage<=CLEAR_RESET;
 end else if(reset_deadline==0)fail(8'h45);
 else begin timer<=10*CYCLES_PER_MS;stage<=RESET_WAIT;end
 CLEAR_RESET:begin timer<=10*CYCLES_PER_MS;stage<=RECOVER;end
 DEVICE:if(actual_length!=8 || response[15:0]!=16'h0112 ||
 !(response[63:56]==8||response[63:56]==16||response[63:56]==32||response[63:56]==64))fail(8'h46);
 else begin child_descriptor<=response;stage<=CHILD_ADDRESS;end
 CHILD_ADDRESS:begin timer<=2*CYCLES_PER_MS;stage<=CHILD_WAIT;end
 CH_CONFIG:if(actual_length!=9 || response[15:0]!=16'h0209 || response[47:40]==0 || response[31:16]<9 || response[31:16]>255)fail(8'h50);
 else begin child_config<=response[47:40];config_length<=response[31:16];dpos<=0;dtype<=0;iface_ok<=0;found<=0;mouse_iface<=0;mouse_found<=0;stage<=CH_FULL;end
 CH_FULL:if(actual_length!=config_length || dpos!=0)fail(8'h52);
 else if(found || mouse_found || (msc_found && !msc_malformed && !storage_info[0]))stage<=CH_SET;else stage<=NEXT;
 CH_SET:begin
 if(STORAGE && msc_found && !msc_malformed && !storage_info[0])
 storage_info<={8'b0,slot,child_config,child_mps[slot],msc_out_mps,msc_in_mps,msc_out,msc_in,msc_interface,(port[6:0]+7'd1),1'b1};
 stage<=found?CH_PROTOCOL:mouse_found?MOUSE_PROTOCOL:NEXT;
 end
 CH_PROTOCOL:begin keyboard_mask[slot]<=1;stage<=mouse_found?MOUSE_PROTOCOL:NEXT;end
 MOUSE_PROTOCOL:begin mouse_mask[slot]<=1;stage<=NEXT;end
 LED_REPORT:begin led_sent[poll_slot]<=led_value;led_valid[poll_slot]<=1;stage<=POLL_SELECT;end
 KEY_POLL:begin
 retries[poll_slot]<=0;key_until[poll_slot]<=load_epoch+key_interval;key_wait[poll_slot]<=key_interval!=0;
 if(nak || duplicate_packet)stage<=MOUSE_SELECT;
 else if(actual_length!=8)fail(8'h53);
 else begin key_toggles[poll_slot]<=!key_toggles[poll_slot];stage<=KEY_MERGE;end
 end
 MOUSE_POLL:begin
 retries[poll_slot]<=0;mouse_until[poll_slot]<=load_epoch+mouse_interval;mouse_wait[poll_slot]<=mouse_interval!=0;
 if(!nak && !duplicate_packet)begin
 if(actual_length<3)fail(8'h54);
 else begin
 mouse_toggles[poll_slot]<=!mouse_toggles[poll_slot];
 mouse_buttons[poll_slot]<=response[2:0];mouse_report<={response[23:8],5'b0,buttons_merged};mouse_valid<=1;
 end
 end
 if(nak || duplicate_packet || actual_length>=3)begin poll_slot<=poll_slot+1'b1;stage<=POLL_SELECT;end
 end
 default:fail(8'hff);
 endcase
 end else if(STORAGE && stage==STORAGE_WAIT)begin
 if(storage_release)stage<=POLL_SELECT;
 end else if(!launched && !busy && !start)case(stage)
 ADDRESS:launch(0,ep0_size,64'h0000000000010500);
 ADDR_WAIT:if(timer==0)stage<=CONFIG;
 CONFIG:launch(1,ep0_size,64'h0009000002000680);
 SET_CONFIG:launch(1,ep0_size,{32'b0,8'b0,config_value,16'h0900});
 HUB_DESC:launch(1,ep0_size,64'h00090000290006a0);
 POWER:launch(1,ep0_size,{16'b0,8'b0,port,32'h00080323});
 POWER_WAIT:if(timer==0)stage<=STATUS;
 STATUS,RECHECK,RESET_STATUS,HOT_STATUS:launch(1,ep0_size,{16'h0004,8'b0,port,32'h000000a3});
 DEBOUNCE:if(timer==0)stage<=RECHECK;
 RESET:launch(1,ep0_size,{16'b0,8'b0,port,32'h00040323});
 RESET_WAIT:if(timer==0)stage<=RESET_STATUS;
 ABORT_DISABLE:launch(1,ep0_size,{16'b0,8'b0,port,32'h00010123});
 CLEAR_CONNECTION:launch(1,ep0_size,{16'b0,8'b0,port,32'h00100123});
 CLEAR_RESET:launch(1,ep0_size,{16'b0,8'b0,port,32'h00140123});
 RECOVER:if(timer==0)stage<=DEVICE;
 DEVICE:launch(0,8,64'h0008000001000680);
 CHILD_ADDRESS:launch(0,child_descriptor[63:56],{32'b0,8'b0,(port+8'd1),16'h0500});
 CHILD_WAIT:if(timer==0)begin
 child_valid<=1;child_port<=port;child_address<=port+1'b1;
 discovered[port-1]<=1;child_mps[slot]<=child_descriptor[62:56];stage<=CH_CONFIG;
 end
 CH_CONFIG:launch(port+7'd1,child_mps[slot],64'h0009000002000680);
 CH_FULL:launch(port+7'd1,child_mps[slot],{config_length,48'h000002000680});
 CH_SET:launch(port+7'd1,child_mps[slot],{32'b0,8'b0,child_config,16'h0900});
 CH_PROTOCOL:launch(port+7'd1,child_mps[slot],{16'b0,8'b0,key_if,32'h00000b21});
 MOUSE_PROTOCOL:launch(port+7'd1,child_mps[slot],{16'b0,8'b0,mouse_if,32'h00000b21});
 HOT_RELEASE:if(merge_ready && !merge_valid)begin
 if(STORAGE && storage_info[0] && storage_info[55:53]==slot)storage_info[0]<=0;
 // Release this source only; other keyboards retain their held keys.
 merge_valid<=1;merge_source<=slot;merge_data<=0;
 keyboard_mask[slot]<=0;mouse_mask[slot]<=0;discovered[slot]<=0;low_speed_ports[slot]<=0;
 key_toggles[slot]<=0;mouse_toggles[slot]<=0;key_wait[slot]<=0;mouse_wait[slot]<=0;
 led_supported[slot]<=1;led_valid[slot]<=0;retries[slot]<=0;
 mouse_buttons[slot]<=0;stage<=HOT_MOUSE_RELEASE;
 end
 HOT_MOUSE_RELEASE:if(!MOUSE_ENABLE || !mouse_valid)begin
 if(MOUSE_ENABLE)begin mouse_report<={21'b0,remaining_buttons};mouse_valid<=1;end
 stage<=STATUS;
 end
 // One storage transfer per complete eight-slot HID scan. After release,
 // this same slot's keyboard and mouse still get their normal opportunity.
 POLL_SELECT:if(STORAGE && recovery_pending)begin
 recovery_pending<=0;
 if(storage_info[0])begin
 port<={5'b0,storage_info[55:53]}+8'd1;hotplug<=1;stage<=HOT_RELEASE;
 end
 end else if(STORAGE && storage_request && poll_slot==0 && !storage_served)begin
 storage_served<=1;stage<=STORAGE_WAIT;
 end else if(scan_left==0 && !scan_skip)begin
 port<={5'b0,scan_slot}+8'd1;scan_slot<=(scan_slot+4'd1==port_count)?3'd0:scan_slot+3'd1;
 hotplug<=1;scan_left<=20;stage<=HOT_STATUS;
 end else begin
 scan_skip<=0;
 if(keyboard_mask[poll_slot] && !key_wait[poll_slot] && merge_ready && !merge_valid)begin
 if(led_supported[poll_slot] && (!led_valid[poll_slot] || led_sent[poll_slot]!=led_state))begin
 led_value<=led_state;out_payload<={509'b0,led_state};stage<=LED_REPORT;
 end else begin
 interrupt_in<=1;target<=poll_slot+7'd2;packet_size<={1'b0,key_mps};
 poll_ep<=key_ep;poll_toggle<=key_toggles[poll_slot];setup<=64'h0008000000000080;
 response<=0;start<=1;launched<=1;stage<=KEY_POLL;
 end
 end else stage<=MOUSE_SELECT;
 end
 LED_REPORT:launch(poll_slot+7'd2,child_mps[poll_slot],{16'h0001,8'b0,key_if,32'h02000921});
 KEY_MERGE:if(merge_ready)begin
 merge_valid<=1;merge_source<=poll_slot;merge_data<=response;stage<=MOUSE_SELECT;
 end
 MOUSE_SELECT:if(MOUSE_ENABLE && mouse_mask[poll_slot] && !mouse_wait[poll_slot] && !mouse_valid)begin
 interrupt_in<=1;target<=poll_slot+7'd2;packet_size<={1'b0,mouse_mps};
 poll_ep<=mouse_ep;poll_toggle<=mouse_toggles[poll_slot];setup<={9'b0,mouse_mps,48'h000000000080};
 response<=0;start<=1;launched<=1;stage<=MOUSE_POLL;
 end else begin poll_slot<=poll_slot+1'b1;stage<=POLL_SELECT;end
 NEXT:if(hotplug)begin hotplug<=0;scan_skip<=1;stage<=POLL_SELECT;end
 else if(port==port_count)begin success<=1;stage<=POLL_SELECT;end
 else begin port<=port+1'b1;stage<=STATUS;end
 default:;
 endcase
 end
 end
endmodule
