// Mailbox-to-shared-engine adapter. One request is one packet (bulk) or one
// bounded EP0 transfer (control). Arbitration grants only at a HID-safe boundary.
// Command words, little endian:
// [1:0] operation: 0 control, 1 bulk IN, 2 bulk OUT, 3 metadata query; [8:2] device;
// [12:9] endpoint; [13] toggle; [21:14] max packet; [31:22] buffer offset;
// [47:32] length; [111:48] SETUP (wLength overridden by length); [127:112] connection generation (zero when unbound).
// Result: [15:0] actual length, [23:16] error, [24] NAK, [25] duplicate.
// On cancel, mailbox releases the CPU, but this adapter retains ownership until
// the engine drains. A later command cannot consume stale bytes/completion.
module usb_storage_packet #(parameter BIND_DEVICE=0)(
 input [79:0] device_info,
 input clk,rst,input command_valid,input [127:0] command,
 output reg accept,finish,output reg [31:0] result,input cancel,
 output request,input grant,output release_engine,output reg recover_port,
 output reg start,output bulk_out,interrupt_in,output [3:0] endpoint,
 output expected_toggle,output [6:0] device_address,output [7:0] max_packet,
 output [63:0] setup_packet,
 output reg pin_arm,output [9:0] pin_index,input [15:0] pin_word,pin_status,
 input [15:0] tx_crc,input [95:0] transaction_trace,input [15:0] response_trace,
 input [5:0] out_index,output [7:0] out_byte,
 input busy,complete,input [7:0] error,input nak,duplicate_packet,
 input byte_valid,input [7:0] byte_data,input [15:0] byte_index,actual_length,
 output [8:0] buf_addr,output buf_write,output [7:0] buf_wdata,input [7:0] buf_rdata
);
 localparam IDLE=0,CHECK=1,WAIT_GRANT=2,RUN=3,DRAIN=4,RELEASE=5,QUERY=6,CRC=7,PIN_READ=8;
 reg [79:0] info_snapshot;reg [3:0] info_index;
 reg [3:0] state;
 reg in_toggle,out_toggle,transport_blocked;
 reg [15:0] toggle_generation;
 reg [1:0] pin_wait;
 assign pin_index=command[73:64];
 reg [15:0] last_tx_crc;
 reg [95:0] last_transaction;reg [15:0] last_response;
 reg [5:0] crc_index;reg crc_wait;reg [15:0] crc_value;
 function [15:0] crc_byte(input [15:0] prior,input [7:0] value);
 integer k;reg [15:0] c;
 begin c=prior^{value,8'b0};for(k=0;k<8;k=k+1)c=c[15]?(c<<1)^16'h1021:c<<1;crc_byte=c;end
 endfunction
 wire [1:0] operation=command[1:0];
 wire [15:0] length=command[47:32];
 wire [9:0] offset=command[31:22];
 assign max_packet=command[21:14];
 assign device_address=command[8:2];assign endpoint=command[12:9];
 // All mailbox clients share the endpoint state of this enumeration.
 assign expected_toggle=BIND_DEVICE?(operation==1?in_toggle:out_toggle):command[13];
 assign interrupt_in=operation==1;assign bulk_out=operation==2;
 assign setup_packet={length,command[95:48]};
 assign request=state==WAIT_GRANT && !cancel;
 assign release_engine=state==RELEASE;
 assign buf_write=!cancel && (state==QUERY || (state==RUN && byte_valid && byte_index<length));
 assign buf_addr=offset[8:0]+(state==CRC?{3'b0,crc_index}:state==QUERY?{5'b0,info_index}:buf_write?byte_index[8:0]:{3'b0,out_index});
 assign buf_wdata=state==QUERY?info_snapshot[info_index*8+:8]:byte_data;assign out_byte=buf_rdata;
 wire invalid=(BIND_DEVICE ? (command[127:112]!=device_info[79:64] || !device_info[0] || device_address!=device_info[7:1] ||
 (operation==0 && max_packet!={1'b0,device_info[44:38]}) ||
 (operation==1 && (endpoint!=device_info[19:16] || max_packet!={1'b0,device_info[30:24]})) ||
 (operation==2 && (endpoint!=device_info[23:20] || max_packet!={1'b0,device_info[37:31]}))) : command[127:112]!=0) || device_address==0 ||
 !(max_packet==8 || max_packet==16 || max_packet==32 || max_packet==64) ||
 ({7'b0,offset}+{1'b0,length}>17'd512) || offset>511 ||
 (operation!=0 && (endpoint==0 || length>max_packet)) ||
 (operation==0 && (endpoint!=0 || (!command[55] && length>max_packet)));
 always @(posedge clk)begin
 if(rst)begin recover_port<=0;in_toggle<=0;out_toggle<=0;transport_blocked<=0;toggle_generation<=0;pin_arm<=0;pin_wait<=0;state<=IDLE;start<=0;accept<=0;finish<=0;result<=0;info_snapshot<=0;info_index<=0;crc_index<=0;crc_wait<=0;crc_value<=0;last_tx_crc<=0;last_transaction<=0;last_response<=0;end
 else begin
 start<=0;accept<=0;finish<=0;pin_arm<=0;recover_port<=0;
 if(!device_info[0] || toggle_generation!=device_info[79:64])begin
 in_toggle<=0;out_toggle<=0;transport_blocked<=0;toggle_generation<=device_info[79:64];
 end
 case(state)
 IDLE:if(command_valid && !cancel)begin accept<=1;state<=CHECK;end
 CHECK:if(cancel)state<=IDLE;
 else if(operation==3)begin
 // Non-bus diagnostic: CRC16/CCITT of 64 mailbox bytes, initFFFF.
 // Explicit magic keeps ordinary invalid query lengths rejected.
 if(BIND_DEVICE && length==76 && command[63:48]==16'h4352 && offset==0)begin
 result<=transport_blocked?32'h00180000:32'h0000a501;finish<=1;state<=RELEASE;
 end else if(BIND_DEVICE && length==77 && command[63:48]==16'h4352 && offset==0)begin
 if(!device_info[0] || command[127:112]!=device_info[79:64])result<=32'h00180000;
 else begin recover_port<=1;transport_blocked<=1;result<=0;end
 finish<=1;state<=RELEASE;
 end else if(length>=73 && length<=75 && command[63:48]==16'h4352 && offset==0)begin
 if(length==75)begin result<={16'b0,pin_status};finish<=1;state<=RELEASE;end
 else if(length==73)begin pin_arm<=1;result<=0;finish<=1;state<=RELEASE;end
 else if(command[79:74]!=0 || !pin_status[2])begin result<=32'h00180000;finish<=1;state<=RELEASE;end
 else begin pin_wait<=2;state<=PIN_READ;end
 end else if(length==72 && command[63:48]==16'h4352 && offset==0)begin
 result<={16'b0,last_response};finish<=1;state<=RELEASE;
 end else if(length>=66 && length<=71 && command[63:48]==16'h4352 && offset==0)begin
 result<={16'b0,last_transaction[(length-66)*16+:16]};finish<=1;state<=RELEASE;
 end else if(length==65 && command[63:48]==16'h4352 && offset==0)begin
 result<={16'b0,last_tx_crc};finish<=1;state<=RELEASE;
 end else if(length==64 && command[63:48]==16'h4352 && offset<=448)begin
 crc_index<=0;crc_wait<=1;crc_value<=16'hffff;state<=CRC;
 end else if(length!=10 || offset>502)begin result<=32'h00180000;finish<=1;state<=RELEASE;end
 else begin info_snapshot<=device_info;info_index<=0;state<=QUERY;end
 end
 else if(invalid || (BIND_DEVICE && transport_blocked))begin result<=32'h00180000;finish<=1;state<=RELEASE;end
 // Old clients must not put BOT RESET back on the wire. Recover by port
 // re-enumeration and report invalidation; never pretend their command ran.
 else if(BIND_DEVICE && operation==0 && command[63:48]==16'hff21)begin
 recover_port<=1;transport_blocked<=1;result<=32'h00300000;finish<=1;state<=RELEASE;
 end
 else state<=WAIT_GRANT;
 PIN_READ:if(cancel)state<=IDLE;
 else if(pin_wait!=0)pin_wait<=pin_wait-1'b1;
 else begin result<={16'b0,pin_word};finish<=1;state<=RELEASE;end
 CRC:if(cancel)state<=IDLE;
 else if(crc_wait)crc_wait<=0;
 else begin
 crc_value<=crc_byte(crc_value,buf_rdata);
 if(crc_index==63)begin result<={16'b0,crc_byte(crc_value,buf_rdata)};finish<=1;state<=RELEASE;end
 else begin crc_index<=crc_index+1'b1;crc_wait<=1;end
 end
 QUERY:if(cancel)state<=IDLE;
 else if(info_index==9)begin result<=10;finish<=1;state<=RELEASE;end
 else info_index<=info_index+1'b1;
 WAIT_GRANT:if(cancel)begin
 // A simultaneous grant still has to be relinquished.
 state<=grant?RELEASE:IDLE;
 end else if(grant)begin start<=1;state<=RUN;end
 RUN:if(cancel)begin
 if(BIND_DEVICE && device_info[0] && command[127:112]==device_info[79:64])begin
 transport_blocked<=1;recover_port<=1;
 end
 state<=complete?RELEASE:DRAIN;
 end else if(complete)begin
 if(BIND_DEVICE && error==0 && !nak && !duplicate_packet)begin
 if(operation==1)in_toggle<=!in_toggle;
 if(operation==2)out_toggle<=!out_toggle;
 // CLEAR_FEATURE(ENDPOINT_HALT) also resets that endpoint's data toggle.
 if(operation==0 && command[63:48]==16'h0102 && command[79:64]==0 && length==0)begin
 if(command[95:80]=={8'b0,4'h8,device_info[19:16]})in_toggle<=0;
 if(command[95:80]=={12'b0,device_info[23:20]})out_toggle<=0;
 end
 end
 if(operation==2)begin last_transaction<=transaction_trace;last_response<=response_trace;end
 if(operation==2 && error==0 && !nak)last_tx_crc<=tx_crc;
 result<={6'b0,duplicate_packet,nak,error,actual_length};finish<=1;state<=RELEASE;
 end
 DRAIN:if(complete || (!busy && !start))state<=RELEASE;
 RELEASE:state<=IDLE;
 default:state<=IDLE;
 endcase
 end end
endmodule
