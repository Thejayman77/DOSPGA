// Bounded, direct full-speed boot-keyboard enumeration after Device,8 probe.
// Parses configuration descriptors as a stream; no descriptor RAM required.
module usb_keyboard_enum #(parameter CYCLES_PER_MS=48000, parameter [6:0] DEVICE_ADDRESS=7'd1)(
 input [2:0] led_state,input clk,rst,input [7:0] ep0_size,
 output reg req,wr,output reg [7:0] addr,output reg [31:0] wdata,
 input report_ready,input ready,done,fault,input [31:0] rdata,
 output reg configured,output reg report_valid,output reg [63:0] report,
 output reg [31:0] report_count,output reg [7:0] error,stage,
 output reg [31:0] last_status
);
 localparam BEGIN_CMD=0,S_BYTES=1,S_LEN=2,TOKEN=3,POLL=4,READ_FIFO=5,
 PACKET_DONE=6,CMD_DONE=7,DELAY=8,POLL_WAIT=9,LINE=10,HALT=11,LED_BYTES=12;
 localparam SETUP=0,DATA_IN=1,STATUS_IN=2,STATUS_OUT=3,KEY_IN=4,DATA_OUT=5;
 reg [3:0] state,kind;reg [2:0] command;
 reg waiting,toggle,duplicate,key_toggle;
 reg [2:0] led_value,led_sent;reg led_valid,led_supported;reg [6:0] device_addr;
 reg [63:0] setup,packet_report;
 reg [15:0] wanted,received;reg [6:0] count,pos;
 reg [31:0] timer,deadline;
 reg [15:0] config_length;
 reg [7:0] config_value,interface_num,endpoint,interval;
 reg [7:0] dpos,dlen,dtype,ifnum,alt,iclass,isub,iproto,epaddr,epattr,eplo,ephi;
 reg iface_ok,found;reg [3:0] retries;
 function [31:0] token_word(input [3:0] k);
 reg [31:0] v;begin
 v=(k==SETUP)?32'ha02d0000:(k==STATUS_OUT || k==DATA_OUT)?32'hb0e10000:32'he0690000;
 v=v | ({25'b0,device_addr}<<9);
 if(k==KEY_IN)v=v|({28'b0,endpoint[3:0]}<<5);
 token_word=v;end endfunction
 task access(input w,input [7:0] a,input [31:0] d);
 begin req<=1;wr<=w;addr<=a;wdata<=d;waiting<=1;end endtask
 task fail(input [7:0] code);
 begin error<=code;state<=HALT;configured<=0;report<=0;report_valid<=1;end endtask
 // Called only for accepted control-IN bytes, in descriptor byte order.
 task descriptor_byte(input [7:0] b);
 begin
 if(command==1) begin
 case(received+pos)
 0:if(b!=9)fail(8'h21);
 1:if(b!=2)fail(8'h21);
 2:config_length[7:0]<=b;
 3:config_length[15:8]<=b;
 5:config_value<=b;
 endcase
 end
 if(command==2) begin
 if(dpos==0) begin dlen<=b;if(b<2)fail(8'h22);end
 if(dpos==1)dtype<=b;
 if(dtype==4) begin
 case(dpos)
 2:ifnum<=b;3:alt<=b;5:iclass<=b;6:isub<=b;7:iproto<=b;
 endcase
 end
 if(dtype==5) begin
 case(dpos)
 2:epaddr<=b;3:epattr<=b;4:eplo<=b;5:ephi<=b;
 endcase
 end
 if(dpos!=0 && dpos==dlen-1) begin
 dpos<=0;
 if(dtype==4)iface_ok<=(dlen>=9 && alt==0 && iclass==3 && isub==1 && iproto==1);
 if(dtype==5 && iface_ok && !found && dlen==7 && epaddr[7] && epaddr[3:0]!=0 && epattr[1:0]==3 && ephi==0 && eplo>=8 && eplo<=64 && b!=0) begin
 found<=1;endpoint<=epaddr;interval<=b;interface_num<=ifnum;
 end
 end else dpos<=dpos+1'b1;
 end
 end endtask
 always @(posedge clk) begin
 if(rst) begin
 req<=0;wr<=0;addr<=0;wdata<=0;waiting<=0;state<=BEGIN_CMD;kind<=SETUP;
 command<=0;device_addr<=0;configured<=0;report_valid<=0;report<=0;report_count<=0;error<=0;stage<=0;last_status<=0;
 setup<=0;packet_report<=0;wanted<=0;received<=0;count<=0;pos<=0;toggle<=1;duplicate<=0;timer<=0;deadline<=0;retries<=0;
 led_value<=0;led_sent<=0;led_valid<=0;led_supported<=1;key_toggle<=0;
 config_length<=0;config_value<=0;interface_num<=0;endpoint<=0;interval<=10;
 dpos<=0;dlen<=0;dtype<=0;ifnum<=0;alt<=0;iclass<=0;isub<=0;iproto<=0;epaddr<=0;epattr<=0;eplo<=0;ephi<=0;iface_ok<=0;found<=0;
 end else begin
 req<=0;report_valid<=0;stage<={command,state};
 if(deadline!=0)deadline<=deadline-1'b1;
 if(error!=0) begin state<=HALT;waiting<=0;end
 else if(waiting) begin
 if(done) begin
 waiting<=0;
 if(fault)fail(8'h10);
 else case(state)
 S_BYTES:if(pos==7)begin pos<=0;state<=S_LEN;end else pos<=pos+1'b1;
 LED_BYTES:state<=S_LEN;
 S_LEN:state<=TOKEN;
 TOKEN:state<=POLL;
 POLL:begin
 last_status<=rdata;
 if(deadline==0)fail(8'h11);
 else if(!rdata[31] && rdata[28]) begin
 if(command==5 && kind!=KEY_IN && rdata[30:29]==0 && rdata[23:16]==8'h1e)begin
 // A keyboard that rejects LED output must remain usable for input.
 led_supported<=0;timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;
 end else if(rdata[30:29]!=0)begin
 if(kind==KEY_IN && retries<7)begin retries<=retries+1'b1;timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;end
 else fail(8'h12);
 end else if(rdata[23:16]==8'h5a)begin
 if(kind==SETUP)fail(8'h13);
 else if(kind==KEY_IN)begin retries<=0;timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;end
 else state<=(kind==DATA_OUT)?LED_BYTES:TOKEN;
 end else if(kind==SETUP || kind==STATUS_OUT || kind==DATA_OUT)begin
 if(rdata[23:16]!=8'hd2)fail(8'h14);
 else if(kind==STATUS_OUT)state<=CMD_DONE;
 else if(kind==DATA_OUT)begin kind<=STATUS_IN;toggle<=1;state<=S_LEN;end
 else if(command==5)begin kind<=DATA_OUT;state<=LED_BYTES;end
 else begin kind<=(wanted==0)?STATUS_IN:DATA_IN;state<=S_LEN;deadline<=500*CYCLES_PER_MS;end
 end else if(rdata[23:16]!=8'hc3 && rdata[23:16]!=8'h4b)fail(8'h15);
 else if(rdata[15:0]>64 || (kind==DATA_IN && (rdata[15:0]>ep0_size || received+rdata[15:0]>wanted)) || (kind==STATUS_IN && rdata[15:0]!=0) || (kind==KEY_IN && rdata[15:0]!=8))fail(8'h16);
 else begin
 duplicate<=(rdata[23:16]!=(toggle?8'h4b:8'hc3));
 count<=rdata[6:0];pos<=0;packet_report<=0;
 state<=(rdata[15:0]==0)?PACKET_DONE:READ_FIFO;
 end
 end
 end
 READ_FIFO:begin
 if(!duplicate)begin
 if(kind==KEY_IN)packet_report[pos*8+:8]<=rdata[7:0];
 else if(kind==DATA_IN)descriptor_byte(rdata[7:0]);
 end
 if(pos+1==count)state<=PACKET_DONE;else pos<=pos+1'b1;
 end
 LINE:begin
 if(rdata[1:0]!=1)fail(8'h30);
 else begin kind<=KEY_IN;toggle<=key_toggle;state<=S_LEN;deadline<=500*CYCLES_PER_MS;end
 end
 default:fail(8'hff);
 endcase
 end
 end else if(ready && !req)case(state)
 BEGIN_CMD:begin
 pos<=0;received<=0;toggle<=1;kind<=SETUP;deadline<=500*CYCLES_PER_MS;state<=S_BYTES;
 case(command)
 0:begin setup<={32'b0,9'b0,DEVICE_ADDRESS,16'h0500};wanted<=0;end // SET_ADDRESS assigned address
 1:begin setup<=64'h0009000002000680;wanted<=9;end
 2:begin setup<={config_length,48'h000002000680};wanted<=config_length;dpos<=0;dtype<=0;iface_ok<=0;found<=0;end
 3:begin setup<={32'b0,8'b0,config_value,16'h0900};wanted<=0;end
 4:begin setup<={16'b0,8'b0,interface_num,32'h00000b21};wanted<=0;end // SET_PROTOCOL boot
 5:begin setup<={16'h0001,8'b0,interface_num,32'h02000921};wanted<=1;led_value<=led_state;end
 default:fail(8'hff);
 endcase
 end
 LED_BYTES:access(1,8'h20,{29'b0,led_value});
 S_BYTES:access(1,8'h20,{24'b0,setup[pos*8+:8]});
 S_LEN:access(1,8'h14,(kind==SETUP)?8:(kind==DATA_OUT)?1:0);
 TOKEN:access(1,8'h18,token_word(kind));
 POLL:access(0,8'h1c,0);
 READ_FIFO:access(0,8'h20,0);
 PACKET_DONE:begin
 if(duplicate)begin
 if(kind==KEY_IN)begin timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;end
 else state<=TOKEN;
 end else if(kind==STATUS_IN)state<=CMD_DONE;
 else if(kind==KEY_IN)begin
 report<=packet_report;report_valid<=1;report_count<=report_count+1'b1;toggle<=!toggle;key_toggle<=!toggle;retries<=0;
 timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;
 end else begin
 received<=received+count;toggle<=!toggle;
 if(received+count==wanted)begin kind<=STATUS_OUT;state<=S_LEN;end
 else if(count<ep0_size)fail(8'h17);
 else state<=TOKEN;
 end
 end
 CMD_DONE:case(command)
 0:begin device_addr<=DEVICE_ADDRESS;timer<=2*CYCLES_PER_MS;state<=DELAY;command<=1;end
 1:if(config_length<9 || config_length>255 || config_value==0)fail(8'h23);else begin command<=2;state<=BEGIN_CMD;end
 2:if(!found || dpos!=0)fail(8'h24);else begin command<=3;state<=BEGIN_CMD;end
 3:begin command<=4;state<=BEGIN_CMD;end
 5:begin led_sent<=led_value;led_valid<=1;timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;end
 4:begin configured<=1;toggle<=0;timer<=interval*CYCLES_PER_MS;state<=POLL_WAIT;end
 endcase
 DELAY:if(timer==0)state<=BEGIN_CMD;else timer<=timer-1'b1;
 POLL_WAIT:if(timer==0)begin if(report_ready)begin
 if(led_supported && (!led_valid || led_sent!=led_state))begin command<=5;state<=BEGIN_CMD;end
 else state<=LINE;end end else timer<=timer-1'b1;
 LINE:access(0,4,0);
 default:;
 endcase
 end
 end
endmodule
