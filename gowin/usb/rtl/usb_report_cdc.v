// Held-data mailbox. The source payload remains stable until destination ACK.
// ready prevents the USB engine polling another report while one is pending.
module usb_report_cdc #(parameter WIDTH=64)(input sclk,srst,input valid,input [WIDTH-1:0] data,
 output ready,input dclk,drst,output dvalid,output [WIDTH-1:0] ddata,input dready);
 reg [WIDTH-1:0] held=0,pending=0;reg dirty=0,toggle=0,ack=0;
 (* async_reg="true" *) reg [1:0] ack_s=0,req_d=0;
 assign ready=(ack_s[1]==toggle) && !dirty;
 assign dvalid=req_d[1]!=ack;
 assign ddata=held;
 always @(posedge sclk)begin
 if(srst)begin held<=0;pending<=0;dirty<=0;toggle<=0;ack_s<=0;end
 else begin
 ack_s<={ack_s[0],ack};
 if(valid)begin pending<=data;dirty<=1;end
 if(dirty && ack_s[1]==toggle)begin held<=pending;toggle<=!toggle;dirty<=valid;end
 end end
 always @(posedge dclk)begin
 if(drst)begin req_d<=0;ack<=0;end
 else begin req_d<={req_d[0],toggle};if(dvalid && dready)ack<=req_d[1];end
 end
endmodule
