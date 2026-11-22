// Streaming full-speed Mass Storage / SCSI transparent / Bulk-Only descriptor
// selection. Endpoints must belong to the SAME alternate-zero interface.
// clear starts a configuration; valid is meaningful only after its complete
// transfer was accepted by the caller. Unknown descriptors are skipped.
// Endpoint outputs are provisional until found; masks in the caller gate use.
// Store predicates for exact-match fields instead of retaining unused bits.
module usb_msc_descriptor(
 input clk,rst,clear,valid,input [7:0] data,
 output reg found,malformed,output reg [7:0] interface_number,
 output reg [3:0] in_endpoint,out_endpoint,
 output reg [6:0] in_mps,out_mps
);
 reg [7:0] pos,len,kind,ifnum;
 reg alt_ok,count_ok,class_ok,subclass_ok,protocol_ok;
 reg [7:0] ep,lo;reg attr_ok,hi_ok;
 reg candidate,have_in,have_out;
 wire packet_ok=hi_ok && (lo==8 || lo==16 || lo==32 || lo==64);
 wire endpoint_ok=len>=7 && ep[6:4]==0 && ep[3:0]!=0 && attr_ok && packet_ok;
 always @(posedge clk)begin
 if(rst || clear)begin
 pos<=0;len<=0;kind<=0;ifnum<=0;alt_ok<=1;count_ok<=0;class_ok<=0;subclass_ok<=0;protocol_ok<=0;
 ep<=0;attr_ok<=0;lo<=0;hi_ok<=1;candidate<=0;have_in<=0;have_out<=0;
 found<=0;malformed<=0;interface_number<=0;in_endpoint<=0;out_endpoint<=0;in_mps<=0;out_mps<=0;
 end else if(valid && !malformed)begin
 if(pos==0)begin len<=data;if(data<2)malformed<=1;end
 if(pos==1)begin kind<=data;
 if((data==4 && len<9) || (data==5 && len<7))malformed<=1;
 end
 if(kind==4)case(pos)
 2:ifnum<=data;3:alt_ok<=data==0;4:count_ok<=data==2;5:class_ok<=data==8;6:subclass_ok<=data==6;7:protocol_ok<=data==8'h50;
 endcase
 if(kind==5)case(pos)
 2:ep<=data;3:attr_ok<=data==2;4:lo<=data;5:hi_ok<=data==0;
 endcase
 if(pos!=0 && pos==len-1)begin
 pos<=0;
 if(kind==4)begin
 candidate<=!found && alt_ok && count_ok && class_ok && subclass_ok && protocol_ok;
 have_in<=0;have_out<=0;
 end
 if(kind==5 && candidate && !found)begin
 if(!endpoint_ok || (ep[7]?have_in:have_out))candidate<=0;
 else if(ep[7])begin
 in_endpoint<=ep[3:0];in_mps<=lo[6:0];have_in<=1;
 if(have_out)begin found<=1;interface_number<=ifnum;in_endpoint<=ep[3:0];in_mps<=lo[6:0];end
 end else begin
 out_endpoint<=ep[3:0];out_mps<=lo[6:0];have_out<=1;
 if(have_in)begin found<=1;interface_number<=ifnum;out_endpoint<=ep[3:0];out_mps<=lo[6:0];end
 end
 end
 end else pos<=pos+1'b1;
 end
 end
endmodule
