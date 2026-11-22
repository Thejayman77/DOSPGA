// One outstanding AXI-lite register access. All signals use clk (48 MHz).
// Address/data handshakes are independent; payload stays stable until response.
module usb_reg_io #(parameter TIMEOUT_CYCLES=4096)(
 input clk, rst, input req, input wr, input [7:0] addr,
 input [31:0] wdata, output ready, output reg done, fault,
 output reg [31:0] rdata,
 output reg awvalid, output [31:0] awaddr, input awready,
 output reg wvalid, output reg [31:0] wd, output [3:0] wstrb,
 input wready, input bvalid, input [1:0] bresp, output bready,
 output reg arvalid, output [31:0] araddr, input arready,
 input rvalid, input [31:0] rd, input [1:0] rresp, output rready
);
 reg busy, writing; reg [7:0] a;
 reg [$clog2(TIMEOUT_CYCLES+1)-1:0] ticks;
 assign ready=!busy; assign awaddr={24'b0,a}; assign araddr={24'b0,a};
 assign wstrb=4'hf; assign bready=busy && writing;
 assign rready=busy && !writing;
 always @(posedge clk) begin
  if(rst) begin
   busy<=0; writing<=0; a<=0; wd<=0; ticks<=0;
   awvalid<=0; wvalid<=0; arvalid<=0; done<=0; fault<=0; rdata<=0;
  end else begin
   done<=0;
   if(!busy) begin
    if(req) begin
     busy<=1; writing<=wr; a<=addr; wd<=wdata; ticks<=0; fault<=0;
     awvalid<=wr; wvalid<=wr; arvalid<=!wr;
    end
   end else begin
    if(awvalid && awready) awvalid<=0;
    if(wvalid && wready) wvalid<=0;
    if(arvalid && arready) arvalid<=0;
    if((writing && bvalid) || (!writing && rvalid)) begin
     busy<=0; done<=1; fault<=writing ? (bresp!=0) : (rresp!=0); rdata<=rd;
     awvalid<=0; wvalid<=0; arvalid<=0;
    end else if(ticks==TIMEOUT_CYCLES-1) begin
     busy<=0; done<=1; fault<=1; awvalid<=0; wvalid<=0; arvalid<=0;
    end else ticks<=ticks+1'b1;
   end
  end
 end
endmodule
