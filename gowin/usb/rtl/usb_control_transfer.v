// Serialized EP0 transfers. Setup is little-endian (bmRequestType in [7:0]).
// Control-IN bytes are streamed only after the packet PID/CRC/length checks.
// interrupt_in also supplies single-packet bulk IN; bulk_out supplies bulk OUT.
// Single-packet callers own retry scheduling and advance toggles only on success.
// OUT payloads are bounded to one 64-byte packet; retries reload the TX FIFO.
module usb_control_transfer #(parameter CYCLES_PER_MS=48000, EXTERNAL_PAYLOAD=0)(
 input clk,rst,start,input interrupt_in,input bulk_out,input [3:0] endpoint,input expected_toggle,
 output reg nak,duplicate_packet,input [6:0] device_address,input [7:0] max_packet,
 input [63:0] setup_packet,input [511:0] out_payload,
 input [7:0] out_byte,output [5:0] out_index,
 output reg busy,complete,output reg [7:0] error,
 output reg byte_valid,output reg [7:0] byte_data,output reg [15:0] byte_index,
 output reg [15:0] actual_length,
 output reg req,wr,output reg [7:0] addr,output reg [31:0] wdata,
 input ready,done,fault,input [31:0] rdata
);
 localparam IDLE=0,LOAD=1,LENGTH=2,TOKEN=3,POLL=4,DRAIN=5,PACKET=6,RETRY=7,LOAD_WAIT=8;
 localparam SETUP=0,IN_DATA=1,OUT_DATA=2,IN_STATUS=3,OUT_STATUS=4,INTERRUPT=5,BULK_OUT=6;
 reg [3:0] state;reg [2:0] kind;

 reg [1:0] packet_retries;
 reg [15:0] retry_wait;
 reg waiting,toggle,duplicate;
 reg [6:0] dev,position,count;
 assign out_index=position[5:0];
 reg [7:0] mps;reg [3:0] ep;
 reg [63:0] setup;
 reg [511:0] payload;
 reg [15:0] wanted;
 localparam DEADLINE_BITS=$clog2(500*CYCLES_PER_MS+1);
 reg [DEADLINE_BITS-1:0] deadline;
 wire single_packet=(kind==INTERRUPT || kind==BULK_OUT);
 wire [31:0] token=kind==BULK_OUT?
                  (32'ha0e10000 | ({31'b0,toggle}<<28) | ({25'b0,dev}<<9) | ({28'b0,ep}<<5)):
                  (kind==SETUP?32'ha02d0000:
                  (kind==OUT_DATA||kind==OUT_STATUS)?32'hb0e10000:32'he0690000)
                  | ({25'b0,dev}<<9) | (kind==INTERRUPT?({28'b0,ep}<<5):0);
 task access(input w,input [7:0] a,input [31:0] d);
 begin req<=1;wr<=w;addr<=a;wdata<=d;waiting<=1;end endtask
 task finish(input [7:0] e);
 begin error<=e;complete<=1;busy<=0;state<=IDLE;waiting<=0;end endtask
 always @(posedge clk)begin
 if(rst)begin
 packet_retries<=0;retry_wait<=0;state<=IDLE;kind<=SETUP;waiting<=0;req<=0;wr<=0;addr<=0;wdata<=0;
 busy<=0;complete<=0;error<=0;byte_valid<=0;byte_data<=0;byte_index<=0;
 actual_length<=0;dev<=0;position<=0;count<=0;mps<=8;setup<=0;payload<=0;
 wanted<=0;deadline<=0;toggle<=1;duplicate<=0;ep<=0;nak<=0;duplicate_packet<=0;
 end else begin
 req<=0;complete<=0;byte_valid<=0;
 if(busy && deadline!=0)deadline<=deadline-1'b1;
 if(retry_wait!=0)retry_wait<=retry_wait-1'b1;
 if(waiting)begin
 if(done)begin
 waiting<=0;
 if(fault)finish(8'h10);
 else case(state)
 LOAD:if(position+1==(kind==SETUP?8:wanted))begin position<=0;state<=LENGTH;end else begin position<=position+1'b1;if(EXTERNAL_PAYLOAD && kind!=SETUP)state<=LOAD_WAIT;end
 LENGTH:state<=TOKEN;
 TOKEN:state<=POLL;
 POLL:if(deadline==0)finish(8'h11);
 else if(!rdata[31] && rdata[28])begin
 if(rdata[30:29]!=0)begin
 // Retry the same packet without advancing byte position or DATA toggle.
 // A new host token flushes damaged RX bytes; OUT retries reload payload.
 if(!single_packet && packet_retries<3)begin
 packet_retries<=packet_retries+1'b1;retry_wait<=CYCLES_PER_MS;state<=RETRY;
 end else finish(rdata[29]?8'h19:8'h12);
 end
 else if(rdata[23:16]==8'h1e)finish(8'h1e); // STALL, caller decides policy
 else if(rdata[23:16]==8'h5a)begin
 if(single_packet)begin nak<=1;finish(0);end
 else if(kind==SETUP)begin position<=0;state<=LOAD;end
 else if(kind==OUT_DATA)begin position<=0;state<=EXTERNAL_PAYLOAD?LOAD_WAIT:LOAD;end
 else state<=TOKEN;
 end else if(kind==SETUP || kind==OUT_DATA || kind==OUT_STATUS || kind==BULK_OUT)begin
 if(rdata[23:16]!=8'hd2)finish(8'h14);
 else if(kind==BULK_OUT)begin actual_length<=wanted;finish(0);end
 else if(kind==OUT_STATUS)begin packet_retries<=0;finish(0);end
 else if(kind==OUT_DATA)begin packet_retries<=0;actual_length<=wanted;kind<=IN_STATUS;toggle<=1;state<=LENGTH;end
 else begin
 packet_retries<=0;toggle<=1;position<=0;
 if(wanted==0)begin kind<=IN_STATUS;state<=LENGTH;end
 else if(setup[7])begin kind<=IN_DATA;state<=LENGTH;end
 else begin kind<=OUT_DATA;state<=EXTERNAL_PAYLOAD?LOAD_WAIT:LOAD;end
 end
 end else if(rdata[23:16]!=8'hc3 && rdata[23:16]!=8'h4b)finish(8'h15);
 else if(rdata[15:0]>mps || (kind==IN_STATUS && rdata[15:0]!=0) ||
         ((kind==IN_DATA || kind==INTERRUPT) && rdata[23:16]==(toggle?8'h4b:8'hc3) && actual_length+rdata[15:0]>wanted))finish(8'h16);
 else begin
 duplicate<=rdata[23:16]!=(toggle?8'h4b:8'hc3);
 count<=rdata[6:0];position<=0;state<=rdata[15:0]==0?PACKET:DRAIN;
 end
 end
 DRAIN:begin
 if(!duplicate)begin byte_valid<=1;byte_data<=rdata[7:0];byte_index<=actual_length+position;end
 if(position+1==count)state<=PACKET;else position<=position+1'b1;
 end
 default:finish(8'hff);
 endcase
 end
 end else if(state==IDLE)begin
 if(start)begin
 dev<=device_address;mps<=max_packet;ep<=endpoint;nak<=0;duplicate_packet<=0;setup<=setup_packet;payload<=out_payload;
 packet_retries<=0;retry_wait<=0;wanted<=setup_packet[63:48];actual_length<=0;error<=0;busy<=1;
 kind<=bulk_out?BULK_OUT:interrupt_in?INTERRUPT:SETUP;
 state<=interrupt_in || (bulk_out && setup_packet[63:48]==0)?LENGTH:
        (EXTERNAL_PAYLOAD && bulk_out)?LOAD_WAIT:LOAD;
 position<=0;toggle<=interrupt_in || bulk_out?expected_toggle:1;duplicate<=0;
 deadline<=500*CYCLES_PER_MS;
 if((bulk_out && (interrupt_in || endpoint==0 ||
 !(max_packet==8||max_packet==16||max_packet==32||max_packet==64) || setup_packet[63:48]>max_packet)) ||
 (interrupt_in && (max_packet==0 || max_packet>64 || endpoint==0)) ||
 (!interrupt_in && !bulk_out && (!(max_packet==8||max_packet==16||max_packet==32||max_packet==64) || (!setup_packet[7] && setup_packet[63:48]>max_packet))))finish(8'h18);
 end
 end else if(ready && !req)case(state)
 LOAD_WAIT:state<=LOAD;
 LOAD:access(1,8'h20,{24'b0,kind==SETUP?setup[position*8+:8]:(EXTERNAL_PAYLOAD?out_byte:payload[position*8+:8])});
 LENGTH:access(1,8'h14,kind==SETUP?8:(kind==OUT_DATA || kind==BULK_OUT)?{16'b0,wanted}:0);
 TOKEN:access(1,8'h18,token);
 POLL:access(0,8'h1c,0);
 DRAIN:access(0,8'h20,0);
 RETRY:if(deadline==0)finish(8'h11);
 else if(retry_wait==0)begin
 position<=0;
 state<=kind==SETUP?LOAD:kind==OUT_DATA?(EXTERNAL_PAYLOAD?LOAD_WAIT:LOAD):TOKEN;
 end
 PACKET:begin
 if(kind==INTERRUPT)begin
 actual_length<=duplicate?0:count;duplicate_packet<=duplicate;finish(0);
 end else if(duplicate)state<=TOKEN;
 else if(kind==IN_STATUS)finish(0);
 else begin
 packet_retries<=0;actual_length<=actual_length+count;toggle<=!toggle;
 if(count<mps || actual_length+count==wanted)begin kind<=OUT_STATUS;state<=LENGTH;end
 else state<=TOKEN;
 end
 end
 default:finish(8'hff);
 endcase
 end
 end
endmodule
