// PC DMA channel 1, memory-to-device only. 8237 register programming subset.
// Physical 24-bit ISA address: the 16-bit counter wraps without carrying page.
module dma8237_ch1(
 input clk,reset,io_wr,io_rd,input[7:0]port,input[7:0]din,output reg[7:0]dout,
 input drq,output req,output[23:0]address,input ack
);
 reg[15:0]base_addr,cur_addr,base_count,cur_count;
 reg[7:0]page,mode,command;reg[3:0]mask;reg high_byte,tc;
 assign address={page,cur_addr};
 assign req=drq && !mask[1] && !command[2] && mode[3:2]==2'b10 && mode[7:6]!=2'b11;
 always @* case(port)
  8'h02:dout=high_byte ? cur_addr[15:8] : cur_addr[7:0];
  8'h03:dout=high_byte ? cur_count[15:8] : cur_count[7:0];
  8'h08:dout={2'b0,drq,3'b0,tc,1'b0};
  8'h0f:dout={4'b0,mask};
  8'h83:dout=page;
  default:dout=0;
 endcase
 always @(posedge clk) begin
  if(reset)begin
   base_addr<=0;cur_addr<=0;base_count<=0;cur_count<=0;page<=0;mode<=0;command<=0;mask<=15;high_byte<=0;tc<=0;
  end else begin
   if(io_rd)begin
    if(port==2 || port==3)high_byte<=!high_byte;
    if(port==8)tc<=0;
   end
   if(ack && req)begin
    cur_addr<=mode[5] ? cur_addr-1'b1 : cur_addr+1'b1;
    cur_count<=cur_count-1'b1;
    if(cur_count==0)begin
     tc<=1;
     if(mode[4])begin cur_addr<=base_addr;cur_count<=base_count;end
     else mask[1]<=1;
    end
   end
   if(io_wr)case(port)
    2:begin
     high_byte<=!high_byte;
     if(high_byte)begin base_addr[15:8]<=din;cur_addr[15:8]<=din;end
     else begin base_addr[7:0]<=din;cur_addr[7:0]<=din;end
    end
    3:begin
     high_byte<=!high_byte;
     if(high_byte)begin base_count[15:8]<=din;cur_count[15:8]<=din;end
     else begin base_count[7:0]<=din;cur_count[7:0]<=din;end
    end
    8:command<=din;
    10:mask[din[1:0]]<=din[2];
    11:if(din[1:0]==1)mode<=din;
    12:high_byte<=0;
    13:begin high_byte<=0;mask<=15;command<=0;tc<=0;end
    14:mask<=0;
    15:mask<=din[3:0];
    8'h83:page<=din;
   endcase
  end
 end
endmodule
