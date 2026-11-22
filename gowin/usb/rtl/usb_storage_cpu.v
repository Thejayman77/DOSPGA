// Word-register bank for the DOS USB storage driver; the SoC supplies decoded,
// one-clock io_read/io_write strobes. No CPU wait states or IRQ are required.
// 0..7: command staging words (little endian). 8: status/doorbell.
// 9/10: result low/high. 11: sector byte pointer. 12: sector byte data (low 8).
// 13: interface version 0001. 14: buffer size 0200.
// 15: BIOS continuity latch: bit15 continuity capability, bit14 byte-data I/O, bit0 dirty. Reset and every
// accepted/completed command set dirty. BIOS writes B105 after a successful
// read to clear it, only while idle. Other clients must not clear this latch.
// Bit13 advertises a separate DOS-driver latch, dirty bit1, clear D105.
// Clearing either owner dirties the other, so old BIOS still sees bit0 dirty
// after a driver read. Only the resident driver may clear its latch.
// Legacy clients remain compatible: any command invalidates BIOS continuity.
// Status bit0 busy, bit1 sticky completion. Write bit0 to submit, bit1 to clear
// completion. Data accesses auto-increment modulo 512; ignored while busy.
// Changing the pointer requires one CPU clock before reading data. Normal x86
// OUT/IN instruction spacing provides this; a direct bus master must honor it.
module usb_storage_cpu(
 input rst,cclk,input io_read,io_write,input [3:0] io_addr,
 input [15:0] io_wdata,output reg [15:0] io_rdata,
 input uclk,output command_valid,output [127:0] usb_command,
 input accept,finish,input [31:0] usb_result,input cancel,
 output active,input [8:0] ubuf_addr,input ubuf_write,
 input [7:0] ubuf_wdata,output [7:0] ubuf_rdata
);
 reg [127:0] staging;
 reg [8:0] pointer;
 reg completion;
 reg bios_dirty;
 reg driver_dirty;
 wire busy,completed;wire [31:0] result;wire [7:0] data;
 wire submit=io_write && io_addr==8 && io_wdata[0] && !busy;
 usb_storage_mailbox mailbox(
 .rst(rst),.cclk(cclk),.submit(submit),.command(staging),.busy(busy),
 .completed(completed),.result(result),.cbuf_addr(pointer),
 .cbuf_write(io_write && io_addr==12),.cbuf_wdata(io_wdata[7:0]),.cbuf_rdata(data),
 .uclk(uclk),.command_valid(command_valid),.usb_command(usb_command),
 .accept(accept),.finish(finish),.usb_result(usb_result),.cancel(cancel),
 .active(active),.ubuf_addr(ubuf_addr),.ubuf_write(ubuf_write),
 .ubuf_wdata(ubuf_wdata),.ubuf_rdata(ubuf_rdata));
 always @*begin
 io_rdata=0;
 case(io_addr)
 0,1,2,3,4,5,6,7:io_rdata=staging[io_addr[2:0]*16+:16];
 8:io_rdata={14'b0,completion,busy};
 9:io_rdata=result[15:0];10:io_rdata=result[31:16];
 11:io_rdata={7'b0,pointer};12:io_rdata=busy?16'b0:{8'b0,data};
 13:io_rdata=16'h0001;14:io_rdata=16'h0200;
 15:io_rdata={3'b111,11'b0,driver_dirty,bios_dirty};
 default:;
 endcase
 end
 always @(posedge cclk)begin
 if(rst)begin staging<=0;pointer<=0;completion<=0;bios_dirty<=1;driver_dirty<=1;end
 else begin
 // Completion wins over a coincident clear, including cancellation completion.
 if(io_write && io_addr==15 && !busy)begin
 if(io_wdata==16'hb105)begin bios_dirty<=0;driver_dirty<=1;end
 if(io_wdata==16'hd105)begin driver_dirty<=0;bios_dirty<=1;end
 end
 if(submit || completed)begin bios_dirty<=1;driver_dirty<=1;end
 if(io_write && io_addr<8)staging[io_addr[2:0]*16+:16]<=io_wdata;
 if(!busy)begin
 if(io_write && io_addr==11)pointer<=io_wdata[8:0];
 else if((io_write || io_read) && io_addr==12)pointer<=pointer+1'b1;
 end
 if(io_write && io_addr==8 && (io_wdata[1] || submit))completion<=0;
 if(completed)completion<=1;
 end end
endmodule
