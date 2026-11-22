// Streaming full-speed Mass Storage / SCSI transparent / Bulk-Only descriptor
// selection. Endpoints must belong to the SAME alternate-zero interface.
// clear starts a configuration; valid is meaningful only after its complete
// transfer was accepted by the caller. Unknown descriptors are skipped.
module usb_msc_descriptor_reference(
 input clk,rst,clear,valid,input [7:0] data,
 output reg found,malformed,output reg [7:0] interface_number,
 output reg [3:0] in_endpoint,out_endpoint,
 output reg [6:0] in_mps,out_mps
);
 reg [7:0] pos,len,kind,ifnum,alt,endpoint_count,iclass,subclass,protocol;
 reg [7:0] ep,attr,lo,hi;
 reg candidate,have_in,have_out;
 reg [3:0] candidate_in,candidate_out;
 reg [6:0] candidate_in_mps,candidate_out_mps;
 wire packet_ok=hi==0 && (lo==8 || lo==16 || lo==32 || lo==64);
 wire endpoint_ok=len>=7 && ep[6:4]==0 && ep[3:0]!=0 && attr==2 && packet_ok;
 always @(posedge clk)begin
 if(rst || clear)begin
 pos<=0;len<=0;kind<=0;ifnum<=0;alt<=0;endpoint_count<=0;iclass<=0;subclass<=0;protocol<=0;
 ep<=0;attr<=0;lo<=0;hi<=0;candidate<=0;have_in<=0;have_out<=0;
 candidate_in<=0;candidate_out<=0;candidate_in_mps<=0;candidate_out_mps<=0;
 found<=0;malformed<=0;interface_number<=0;in_endpoint<=0;out_endpoint<=0;in_mps<=0;out_mps<=0;
 end else if(valid && !malformed)begin
 if(pos==0)begin len<=data;if(data<2)malformed<=1;end
 if(pos==1)begin kind<=data;
 if((data==4 && len<9) || (data==5 && len<7))malformed<=1;
 end
 if(kind==4)case(pos)
 2:ifnum<=data;3:alt<=data;4:endpoint_count<=data;5:iclass<=data;6:subclass<=data;7:protocol<=data;
 endcase
 if(kind==5)case(pos)
 2:ep<=data;3:attr<=data;4:lo<=data;5:hi<=data;
 endcase
 if(pos!=0 && pos==len-1)begin
 pos<=0;
 if(kind==4)begin
 candidate<=!found && alt==0 && endpoint_count==2 && iclass==8 && subclass==6 && protocol==8'h50;
 have_in<=0;have_out<=0;
 end
 if(kind==5 && candidate && !found)begin
 if(!endpoint_ok || (ep[7]?have_in:have_out))candidate<=0;
 else if(ep[7])begin
 candidate_in<=ep[3:0];candidate_in_mps<=lo[6:0];have_in<=1;
 if(have_out)begin found<=1;interface_number<=ifnum;in_endpoint<=ep[3:0];in_mps<=lo[6:0];out_endpoint<=candidate_out;out_mps<=candidate_out_mps;end
 end else begin
 candidate_out<=ep[3:0];candidate_out_mps<=lo[6:0];have_out<=1;
 if(have_in)begin found<=1;interface_number<=ifnum;out_endpoint<=ep[3:0];out_mps<=lo[6:0];in_endpoint<=candidate_in;in_mps<=candidate_in_mps;end
 end
 end
 end else pos<=pos+1'b1;
 end
 end
endmodule
