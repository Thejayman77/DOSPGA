// Lossless event mailbox: unlike a latest-state mailbox, never replace motion.
module usb_mouse_cdc(input sclk,srst,input valid,input [23:0] data,output ready,
 input dclk,drst,output dvalid,output [23:0] ddata,input dready);
 reg [23:0] held=0;reg request=0,ack=0;
 (* async_reg="true" *) reg [1:0] ack_s=0,req_d=0;
 assign ready=!srst && ack_s[1]==request;
 assign dvalid=!drst && req_d[1]!=ack;
 assign ddata=held;
 always @(posedge sclk)begin
 if(srst)begin held<=0;request<=0;ack_s<=0;end
 else begin
 ack_s<={ack_s[0],ack};
 if(valid && ready)begin held<=data;request<=!request;end
 end end
 always @(posedge dclk)begin
 if(drst)begin req_d<=0;ack<=0;end
 else begin req_d<={req_d[0],request};if(dvalid && dready)ack<=req_d[1];end
 end
endmodule
