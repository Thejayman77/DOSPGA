// Synchronous RAM replacement for the vendor show-ahead FIFO. Read the next
// head on the accepting edge; forward a simultaneous write to that head.
// Keep the vendor's flush/push/pop priority exactly (including simultaneous
// flush and traffic), so this is a storage implementation change only.
module usbh_fifo_bram #(parameter WIDTH=8,DEPTH=64,ADDR_W=6)(
 input clk_i,rst_i,input [7:0] data_i,input push_i,pop_i,flush_i,
 output full_o,empty_o,output [7:0] data_o
) /* synthesis syn_ramstyle="block_ram" */;
 reg [WIDTH-1:0] ram[0:DEPTH-1];
 reg [ADDR_W-1:0] rd_ptr,wr_ptr;
 reg [ADDR_W:0] count;
 wire push=push_i&&!full_o,pop=pop_i&&!empty_o;
 wire [ADDR_W-1:0] next_rd=pop?rd_ptr+1'b1:flush_i?{ADDR_W{1'b0}}:rd_ptr;
 reg [WIDTH-1:0] raw,forward_data;
 reg forward;
 always @(posedge clk_i)begin
 if(!rst_i && push)ram[wr_ptr]<=data_i;
 raw<=ram[next_rd];
 forward<=!rst_i && push && wr_ptr==next_rd;
 forward_data<=data_i;
 end
 always @(posedge clk_i or posedge rst_i)begin
 if(rst_i)begin count<=0;rd_ptr<=0;wr_ptr<=0;end
 else begin
 if(flush_i)begin count<=0;rd_ptr<=0;wr_ptr<=0;end
 if(push)wr_ptr<=wr_ptr+1'b1;
 if(pop)rd_ptr<=rd_ptr+1'b1;
 if(push&&!pop)count<=count+1'b1;
 else if(!push&&pop)count<=count-1'b1;
 end
 end
 assign full_o=count==DEPTH;
 assign empty_o=count==0;
 assign data_o=forward?forward_data:raw;
endmodule
