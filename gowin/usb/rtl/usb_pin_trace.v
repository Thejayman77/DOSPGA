// Diagnostic only: 8192 two-bit samples at48MHz (170.67us), frozen after one
// selected OUT. SEGMENTED mode records three separate OUT-start windows:
// samples0..2047 (CBW),2048..5119 (DATA1),5120..8191 (DATA0).
// Gaps between windows are NOT represented; each window has its own time origin.
// Overlapping trigger sets sticky status bit3; caller must reject such capture.
// Samples are actual pad inputs through a two-register sync,
// NOT PHY-decoded bytes. One1024x16 synchronous RAM; no reset on RAM array.
module usb_pin_trace #(parameter SEGMENTED=0)(
 input clk,rst,arm,trigger,input [1:0] pins,
 input [9:0] read_index,output reg [15:0] read_word,
 output [15:0] status
);
 reg [1:0] pin_meta,pin_sync;
 reg armed=0,active=0,finished=0;
 reg [12:0] count=0;
 reg overlap=0;
 wire segment_end=SEGMENTED ? (count==2047 || count==5119 || count==8191) : count==8191;
 reg [15:0] packing=0;
 reg [15:0] samples[0:1023];
 assign status={(SEGMENTED ? 8'ha9 : 8'ha8),4'b0,overlap,finished,active,armed};
 always @(posedge clk)begin
 pin_meta<=pins;pin_sync<=pin_meta;
 read_word<=samples[read_index];
 if(active && count[2:0]==7)samples[count[12:3]]<={pin_sync,packing[15:2]};
 if(rst)begin armed<=0;active<=0;finished<=0;count<=0;packing<=0;overlap<=0;end
 else if(arm)begin armed<=1;active<=0;finished<=0;count<=0;packing<=0;overlap<=0;end
 else if(armed && trigger)begin armed<=0;active<=1;packing<=0;end
 else if(active)begin
 packing<={pin_sync,packing[15:2]};count<=count+1'b1;
 if(SEGMENTED && trigger)overlap<=1;
 if(segment_end)begin
 active<=0;
 if(count==8191)finished<=1;
 else armed<=1;
 end
 end
 end
endmodule
