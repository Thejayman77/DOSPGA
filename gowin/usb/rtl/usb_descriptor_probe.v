// Full-speed attach/reset and first eight device-descriptor bytes.
// Packet transactions use the engine shared with the hub, never concurrently.
module usb_descriptor_probe #(parameter CYCLES_PER_MS=48000)(
 input clk,rst,output reg req,wr,output reg [7:0] addr,
 output reg [31:0] wdata,input ready,done,fault,input [31:0] rdata,
 output reg transfer_start,output transfer_active,
 input transfer_complete,input [7:0] transfer_error,
 input byte_valid,input [7:0] byte_data,input [15:0] byte_index,actual_length,
 input [31:0] transfer_status,
 output reg [7:0] stage,error,output reg [63:0] descriptor,
 output reg success,output reg [31:0] last_status
);
 localparam INIT=0,DETECT=1,DEBOUNCE=2,RESET_BUS=3,RESET_WAIT=4,
 ENABLE=5,RECOVER=6,START=7,TRANSFER=8,VALIDATE=18,FINISH=19,FAILED=20;
 localparam WAIT_BITS=$clog2(100*CYCLES_PER_MS+1);
 reg [WAIT_BITS-1:0] delay_count;
 reg waiting;
 assign transfer_active=stage==START || stage==TRANSFER;
 task access(input write_op,input [7:0] a,input [31:0] d);
 begin req<=1;wr<=write_op;addr<=a;wdata<=d;waiting<=1;end endtask
 task fail(input [7:0] e);begin error<=e;stage<=FAILED;waiting<=0;end endtask
 always @(posedge clk)begin
 if(rst)begin
 req<=0;wr<=0;addr<=0;wdata<=0;stage<=INIT;error<=0;descriptor<=0;
 success<=0;last_status<=0;waiting<=0;delay_count<=0;transfer_start<=0;
 end else begin
 req<=0;transfer_start<=0;
 if(transfer_active)begin
 last_status<=transfer_status;
 if(byte_valid && byte_index<8)descriptor[byte_index*8+:8]<=byte_data;
 end
 if(stage==START)begin transfer_start<=1;stage<=TRANSFER;end
 else if(stage==TRANSFER && transfer_complete)begin
 if(transfer_error!=0)begin
 case(transfer_error)
 8'h10:fail(8'h01);
 8'h11:fail(8'h03);
 8'h12,8'h19:fail(8'h04);
 default:fail(8'h06);
 endcase
 end else if(actual_length!=8)fail(8'h06);
 else stage<=VALIDATE;
 end
 else if(waiting)begin
 if(done)begin
 waiting<=0;
 if(fault)fail(8'h01);
 else case(stage)
 INIT:stage<=DETECT;
 DETECT:if(rdata[1:0]==1)begin stage<=DEBOUNCE;delay_count<=100*CYCLES_PER_MS;end
 else if(rdata[1:0]==2)fail(8'h02);
 RESET_BUS:begin stage<=RESET_WAIT;delay_count<=20*CYCLES_PER_MS;end
 ENABLE:begin stage<=RECOVER;delay_count<=20*CYCLES_PER_MS;end
 default:fail(8'hff);
 endcase
 end
 end else if(ready && !req)case(stage)
 INIT:access(1,0,32'h1e8);
 DETECT:access(0,4,0);
 DEBOUNCE,RESET_WAIT,RECOVER:begin
 if(delay_count!=0)delay_count<=delay_count-1'b1;
 else if(stage==DEBOUNCE)stage<=RESET_BUS;
 else if(stage==RESET_WAIT)stage<=ENABLE;
 else stage<=START;
 end
 RESET_BUS:access(1,0,32'hc4);
 ENABLE:access(1,0,32'h1e9);
 VALIDATE:if(descriptor[15:0]!=16'h0112 ||
 !(descriptor[63:56]==8 || descriptor[63:56]==16 || descriptor[63:56]==32 || descriptor[63:56]==64))fail(8'h08);
 else begin success<=1;stage<=FINISH;end
 default:;
 endcase
 end
 end
endmodule
