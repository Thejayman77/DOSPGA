// One-command mailbox plus a 512-byte sector buffer. CPU and USB clocks differ.
// rst is a common configuration reset, held across both clocks. USB detach is
// cancel, NOT a reset of one half of the toggle handshake. CPU warm reset must
// likewise drain/cancel a pending operation rather than reset one half alone.
// Command and result are bundled data: held stable throughout the synchronized
// request/acknowledgement crossing. Buffer ownership crosses with that handshake.
// Both RAM read ports are synchronous (one clock); RAM contents are not reset.
module usb_storage_mailbox #(parameter COMMAND_BITS=128)(
 input rst,input cclk,input submit,input [COMMAND_BITS-1:0] command,
 output busy,output reg completed,output reg [31:0] result,
 input [8:0] cbuf_addr,input cbuf_write,input [7:0] cbuf_wdata,
 output [7:0] cbuf_rdata,
 input uclk,output command_valid,output [COMMAND_BITS-1:0] usb_command,
 input accept,input finish,input [31:0] usb_result,input cancel,
 output reg active,input [8:0] ubuf_addr,input ubuf_write,
 input [7:0] ubuf_wdata,output [7:0] ubuf_rdata
);
 // Normal-mode array plus explicit external write forwarding. Gowin may
 // infer unsupported read-before-write even from a write-through template.
 reg [7:0] buffer[0:511];
 reg [7:0] craw,uraw,cwd,uwd;
 reg cv=0,uv=0,cwr=0,uwr=0;
 wire cen=!rst && !busy,uen=!rst && active && !cancel;
 assign cbuf_rdata=cv?(cwr?cwd:craw):8'b0;
 assign ubuf_rdata=uv?(uwr?uwd:uraw):8'b0;
 reg [COMMAND_BITS-1:0] held_command;
 reg [31:0] held_result;
 reg request_toggle,ack_toggle;
 (* async_reg="true" *) reg [1:0] ack_sync,request_sync;
 reg outstanding;
 assign busy=outstanding;
 assign command_valid=(request_sync[1]!=ack_toggle) && !active && !cancel;
 assign usb_command=held_command;
 // While busy, CPU reads return zero and writes are suppressed. USB gains
 // access only after accept; it relinquishes access on finish/cancel. CPU
 // regains access after synchronized completion, not merely USB finish.
 always @(posedge cclk)begin
 if(cen)begin
 if(cbuf_write)buffer[cbuf_addr]<=cbuf_wdata;
 else craw<=buffer[cbuf_addr];
 end
 cv<=cen;cwr<=cbuf_write;cwd<=cbuf_wdata;
 end
 always @(posedge uclk)begin
 if(uen)begin
 if(ubuf_write)buffer[ubuf_addr]<=ubuf_wdata;
 else uraw<=buffer[ubuf_addr];
 end
 uv<=uen;uwr<=ubuf_write;uwd<=ubuf_wdata;
 end
 always @(posedge cclk)begin
 if(rst)begin
 request_toggle<=0;ack_sync<=0;outstanding<=0;completed<=0;
 held_command<=0;result<=0;
 end else begin
 ack_sync<={ack_sync[0],ack_toggle};completed<=0;
 if(outstanding && ack_sync[1]==request_toggle)begin
 result<=held_result;outstanding<=0;completed<=1;
 end
 if(submit && !outstanding)begin
 held_command<=command;request_toggle<=!request_toggle;outstanding<=1;
 end
 end end
 always @(posedge uclk)begin
 if(rst)begin request_sync<=0;ack_toggle<=0;active<=0;held_result<=0;end
 else begin
 request_sync<={request_sync[0],request_toggle};
 // Cancellation also completes a queued command not yet accepted. Keep
 // cancel asserted while the bus/device is unavailable, including CDC delay.
 if(cancel && request_sync[1]!=ack_toggle)begin
 active<=0;held_result<=32'h00300000;ack_toggle<=request_sync[1];
 end else if(active && finish)begin
 active<=0;held_result<=usb_result;ack_toggle<=request_sync[1];
 end else if(command_valid && accept)active<=1;
 end end
endmodule
