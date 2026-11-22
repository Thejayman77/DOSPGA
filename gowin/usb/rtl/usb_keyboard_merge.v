// Merge up to eight boot-keyboard reports without one device releasing another's
// keys. Sequential collection/deduplication bounds combinational fanout.
module usb_keyboard_merge(input clk,rst,input valid,output ready,
 input [2:0] source,input [63:0] data,
 output reg report_valid,input report_ready,output reg [63:0] report);
 // Valid bits replace resetting the report RAM. A source becomes readable
 // only after a complete report has been stored; reset invalidates all slots.
 reg [63:0] held[0:7];
 reg [7:0] present;

 reg busy,publish;reg [2:0] slot,key;reg [3:0] used;
 wire [63:0] slot_data=present[slot]?held[slot]:64'b0;
 reg [63:0] merged;
 reg overflow;
 integer i;reg bad,exists;reg [7:0] code;
 assign ready=!busy && !publish && !report_valid;
 always @*begin
 bad=0;
 for(integer j=2;j<8;j=j+1)if(data[j*8+:8]!=0 && data[j*8+:8]<=3)bad=1;
 code=slot_data[(key+2)*8+:8];exists=0;
 for(integer j=2;j<8;j=j+1)if(merged[j*8+:8]==code)exists=1;
 end
 always @(posedge clk)begin
 if(rst)begin
 present<=0;
 busy<=0;publish<=0;slot<=0;key<=0;used<=0;merged<=0;overflow<=0;report_valid<=0;report<=0;
 end else begin
 if(report_valid && report_ready)report_valid<=0;
 if(valid && ready && !bad)begin
 held[source]<=data;present[source]<=1;busy<=1;slot<=0;key<=0;used<=0;merged<=0;overflow<=0;
 end else if(busy)begin
 if(key==0)merged[7:0]<=merged[7:0]|slot_data[7:0];
 if(code!=0 && !exists)begin
 if(used<6)begin merged[(used+2)*8+:8]<=code;used<=used+1'b1;end
 else overflow<=1;
 end
 if(key==5)begin
 key<=0;
 if(slot==7)begin busy<=0;publish<=1;slot<=0;end else slot<=slot+1'b1;
 end else key<=key+1'b1;
 end else if(publish)begin
 publish<=0;report_valid<=1;report<=overflow?{48'h010101010101,8'b0,merged[7:0]}:merged;
 end
 end
 end
endmodule
