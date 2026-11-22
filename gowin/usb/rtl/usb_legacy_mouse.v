// USB boot mouse -> byte backend for the existing 8042 auxiliary port.
// Standard three-button PS/2 mouse (ID 00), not IntelliMouse/wheel mode.
module usb_legacy_mouse #(parameter CLK_HZ=40500000)(
 input clk,reset,input report_valid,input [23:0] report,output report_ready,
 input command_valid,input [7:0] command,input rd,
 output reg [7:0] data=0,output reg data_valid=0);
 reg enabled=0,remote=0,scale2=0,wrap=0;
 reg [7:0] parameter_cmd=0,rate=100,last_byte=0;
 reg [1:0] resolution=2;
 reg [2:0] buttons=0;
 reg signed [8:0] x=0,y=0;
 reg ox=0,oy=0,pending=0;
 reg [31:0] bytes=0;reg [2:0] count=0;
 reg [21:0] timer=0;
 reg [21:0] period;
 always @* case(rate)
 10:period=CLK_HZ/10;20:period=CLK_HZ/20;40:period=CLK_HZ/40;
 60:period=CLK_HZ/60;80:period=CLK_HZ/80;200:period=CLK_HZ/200;
 default:period=CLK_HZ/100;
 endcase
 wire due=timer==0;
 wire packet=enabled&&!remote&&!wrap&&pending&&due&&count==0&&!data_valid&&!rd&&!command_valid;
 // In stream mode a pending button state must reach a packet before a
 // different state replaces it. Otherwise press+release can disappear while
 // the host is stalled. Same-button motion still merges with saturation.
 // The upstream CDC holds the next report and propagates backpressure.
 wire button_wait=enabled&&!remote&&!wrap&&pending&&(report[2:0]!=buttons);
 assign report_ready=!reset&&!command_valid&&!packet&&!button_wait;
 wire signed [9:0] sx=$signed(x)+$signed({{2{report[15]}},report[15:8]});
 // USB Y grows downwards; PS/2 Y grows upwards. Extend before negation.
 wire signed [9:0] sy=$signed(y)-$signed({{2{report[23]}},report[23:16]});
 function signed [10:0] scaled(input signed [8:0] v,input en);
 reg [9:0] a;reg [10:0] b;
 begin a=v<0?-v:v;b=a;
 if(en)case(a) 0:b=0;1:b=1;2:b=1;3:b=3;4:b=6;5:b=9;default:b=a<<1;endcase
 scaled=v<0?-$signed(b):$signed(b);end endfunction
 wire signed [10:0] px=scaled(x,scale2&&!remote),py=scaled(y,scale2&&!remote);
 wire [7:0] header={oy||(py>255)||(py< -256),ox||(px>255)||(px< -256),py[10],px[10],1'b1,buttons};
 wire [23:0] motion={py[7:0],px[7:0],header};
 wire [7:0] status={1'b0,remote,enabled,scale2,1'b0,buttons[0],buttons[2],buttons[1]};
 always @(posedge clk)begin
 if(reset)begin
 enabled<=0;remote<=0;scale2<=0;wrap<=0;parameter_cmd<=0;rate<=100;resolution<=2;
 buttons<=0;x<=0;y<=0;ox<=0;oy<=0;pending<=0;bytes<=0;count<=0;
 timer<=0;data<=0;data_valid<=0;last_byte<=0;
 end else begin
 if(timer!=0)timer<=timer-1'b1;
 if(rd)data_valid<=0;
 if(report_valid&&report_ready)begin
 buttons<=report[2:0];
 if(report[23:8]!=0||report[2:0]!=buttons)pending<=1;
 x<=sx>255?9'sd255:sx< -256?-9'sd256:sx[8:0];
 y<=sy>255?9'sd255:sy< -256?-9'sd256:sy[8:0];
 ox<=ox||(sx>255)||(sx< -256);oy<=oy||(sy>255)||(sy< -256);
 end
 if(packet)begin bytes<={8'b0,motion};count<=3;timer<=period-1'b1;
 x<=0;y<=0;ox<=0;oy<=0;pending<=0;end
 if(!data_valid&&!rd&&count!=0&&!command_valid)begin
 data<=bytes[7:0];last_byte<=bytes[7:0];data_valid<=1;
 bytes<=bytes>>8;count<=count-1'b1;
 end
 if(command_valid)begin
 // A command aborts all backend stream bytes, including an unlatched byte.
 // An already latched 8042 byte belongs to the controller; the BIOS drains
 // it with auxiliary refill inhibited before sending the command.
 data_valid<=0;bytes<=32'hfa;count<=1;
 if(wrap&&command!=8'hec&&command!=8'hff)bytes<={24'b0,command};
 else if(parameter_cmd!=0)begin
 if(parameter_cmd==8'hf3)begin
 case(command)10,20,40,60,80,100,200:rate<=command;default:begin bytes<=32'hfe;end endcase
 timer<=0;
 end else if(command<4)resolution<=command[1:0];else bytes<=32'hfe;
 parameter_cmd<=0;
 end else case(command)
 8'hff,8'hf6:begin
 enabled<=0;remote<=0;scale2<=0;wrap<=0;rate<=100;resolution<=2;timer<=0;
 x<=0;y<=0;ox<=0;oy<=0;pending<=0;
 if(command==8'hff)begin bytes<=32'h0000aafa;count<=3;end
 end
 8'hf4:begin enabled<=1;x<=0;y<=0;ox<=0;oy<=0;pending<=0;timer<=0;end
 8'hf5:enabled<=0;
 8'hf2:begin bytes<=32'h000000fa;count<=2;end
 8'hf3,8'he8:parameter_cmd<=command;
 8'he6:scale2<=0;
 8'he7:scale2<=1;
 8'he9:begin bytes<={rate,6'b0,resolution,status,8'hfa};count<=4;end
 8'hea:remote<=0;
 8'hf0:remote<=1;
 8'heb:begin bytes<={motion,8'hfa};count<=4;x<=0;y<=0;ox<=0;oy<=0;pending<=0;end
 8'hee:wrap<=1;
 8'hec:wrap<=0;
 8'hfe:bytes<={24'b0,last_byte};
 default:bytes<=32'hfe;
 endcase
 end
 end
 end
endmodule
