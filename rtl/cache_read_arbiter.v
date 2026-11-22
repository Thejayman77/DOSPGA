// Read-only second master. Drain the BIU's delayed read before borrowing the
// cache; replay that saved result on the CPU's first resumed enable edge.
module cache_read_arbiter(
 input clk,reset,io_ready,locked,
 input [24:0] cpu_addr,input [31:0] cpu_wdata,input cpu_req,input [3:0] cpu_mask,
 output cpu_ce,output [31:0] cpu_rdata,
 output [24:0] cache_addr,output [31:0] cache_wdata,output cache_req,
 output [3:0] cache_mask,output cache_ready,
 input cache_ce,input [31:0] cache_rdata,
 input dma_req,input [23:0] dma_addr,output reg dma_ack,output reg [7:0] dma_data
);
 localparam RUN=0,DRAIN=1,ISSUE=2,WAIT_DATA=3,RESTORE=4,RESUME=5;
 reg [2:0] state=RUN;
 reg [23:0] address;
 reg [31:0] saved_cpu;
 // Registered ownership avoids adding state decode to the late I/O-ready path.
 reg cpu_owned=1,internal_ready=0;
 wire normal=cpu_owned;
 assign cpu_ce=normal && cache_ce && io_ready;
 assign cpu_rdata=state==RESUME ? saved_cpu : cache_rdata;
 assign cache_addr=normal ? cpu_addr : {1'b0,address};
 assign cache_wdata=normal ? cpu_wdata : 32'b0;
 assign cache_mask=normal ? cpu_mask : 4'b0;
 assign cache_req=normal ? cpu_req : state==ISSUE;
 assign cache_ready=(cpu_owned && io_ready) || internal_ready;
 always @(posedge clk) begin
  dma_ack<=0;
  if(reset) begin cpu_owned<=1;internal_ready<=0;state<=RUN;dma_ack<=0;dma_data<=0;saved_cpu<=0;address<=0;end
  else case(state)
   RUN: if(dma_req && cpu_ce && !locked) begin address<=dma_addr;cpu_owned<=0;state<=DRAIN;end
   DRAIN: if(cache_ce) begin saved_cpu<=cache_rdata;internal_ready<=1;state<=ISSUE;end
   ISSUE: if(cache_ce) begin internal_ready<=0;state<=WAIT_DATA;end
   WAIT_DATA: if(cache_ce) begin
    dma_data<=cache_rdata >> {address[1:0],3'b000};dma_ack<=1;internal_ready<=1;state<=RESTORE;
   end
   RESTORE: if(cache_ce) begin cpu_owned<=1;internal_ready<=0;state<=RESUME;end
   RESUME: if(cpu_ce) state<=RUN;
   default: begin cpu_owned<=1;internal_ready<=0;state<=RUN;end
  endcase
 end
endmodule
