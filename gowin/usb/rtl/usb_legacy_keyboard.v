// Virtual keyboard byte backend for the existing 8042, not an external PS/2 port.
// Reports are accepted atomically; rollover reports preserve the prior key state.
module usb_legacy_keyboard #(parameter CLK_HZ=40500000)(input clk,reset,input report_valid,input [63:0] report,
 output report_ready,input command_valid,input [7:0] command,
 input rd,output reg [7:0] data=0,output reg data_valid=0,output [2:0] led_state);
 reg [63:0] previous=0,current=0,sequence_bytes=0;
 reg [3:0] sequence_count=0;reg [23:0] responses=0;reg [1:0] response_count=0;
 reg [7:0] scan_index=0;reg scanning=0,making=0;
 reg [7:0] parameter_cmd=0,last_byte=0;reg set1=0,enabled=1;
 reg [2:0] leds=0;
 // PS/2 Scroll/Num/Caps -> USB Num/Caps/Scroll.
 assign led_state={leds[0],leds[2],leds[1]};
 // IBM F3: delay=(D+1)/4 seconds; period=(8+A)*2^B/240 seconds.
 localparam TICK_DIV=CLK_HZ/240;
 reg [$clog2(TICK_DIV)-1:0] tick_count=0;
 wire repeat_tick=tick_count==TICK_DIV-1;
 reg [7:0] repeat_key=0,repeat_left=0;
 reg [15:0] repeat_bytes=0;reg [1:0] repeat_length=0;
 reg [6:0] typematic=7'h2b; // 500 ms, approximately 10.9 characters/s
 wire [7:0] repeat_delay=({6'b0,typematic[6:5]}+8'd1)*8'd60;
 wire [7:0] repeat_period=(8'd8+{5'b0,typematic[2:0]})<<typematic[4:3];
 function repeatable(input [7:0] u);
 begin repeatable=(u>=8'h04 && u<=8'h45 && u!=8'h39) ||
 (u>=8'h49 && u<=8'h65 && u!=8'h53); end endfunction
 wire [7:0] usage=(scan_index<8)?(8'he0+scan_index):(scan_index-4);
 assign report_ready=!reset && !scanning && sequence_count==0 && !command_valid;
 function present(input [63:0] r,input [7:0] u);
 integer i;begin present=0;
 if(u>=224 && u<=231)present=r[u-224];
 else for(i=2;i<8;i=i+1)if(r[i*8+:8]==u)present=1;
 end endfunction
 function rollover(input [63:0] r);
 integer i;begin rollover=0;for(i=2;i<8;i=i+1)
 if(r[i*8+:8]>=1 && r[i*8+:8]<=3)rollover=1;end endfunction
 function [8:0] scan_code(input [7:0] u,input s1);
 begin case(u)
 8'h04:scan_code=s1?9'h01e:9'h01c;
 8'h05:scan_code=s1?9'h030:9'h032;
 8'h06:scan_code=s1?9'h02e:9'h021;
 8'h07:scan_code=s1?9'h020:9'h023;
 8'h08:scan_code=s1?9'h012:9'h024;
 8'h09:scan_code=s1?9'h021:9'h02b;
 8'h0a:scan_code=s1?9'h022:9'h034;
 8'h0b:scan_code=s1?9'h023:9'h033;
 8'h0c:scan_code=s1?9'h017:9'h043;
 8'h0d:scan_code=s1?9'h024:9'h03b;
 8'h0e:scan_code=s1?9'h025:9'h042;
 8'h0f:scan_code=s1?9'h026:9'h04b;
 8'h10:scan_code=s1?9'h032:9'h03a;
 8'h11:scan_code=s1?9'h031:9'h031;
 8'h12:scan_code=s1?9'h018:9'h044;
 8'h13:scan_code=s1?9'h019:9'h04d;
 8'h14:scan_code=s1?9'h010:9'h015;
 8'h15:scan_code=s1?9'h013:9'h02d;
 8'h16:scan_code=s1?9'h01f:9'h01b;
 8'h17:scan_code=s1?9'h014:9'h02c;
 8'h18:scan_code=s1?9'h016:9'h03c;
 8'h19:scan_code=s1?9'h02f:9'h02a;
 8'h1a:scan_code=s1?9'h011:9'h01d;
 8'h1b:scan_code=s1?9'h02d:9'h022;
 8'h1c:scan_code=s1?9'h015:9'h035;
 8'h1d:scan_code=s1?9'h02c:9'h01a;
 8'h1e:scan_code=s1?9'h002:9'h016;
 8'h1f:scan_code=s1?9'h003:9'h01e;
 8'h20:scan_code=s1?9'h004:9'h026;
 8'h21:scan_code=s1?9'h005:9'h025;
 8'h22:scan_code=s1?9'h006:9'h02e;
 8'h23:scan_code=s1?9'h007:9'h036;
 8'h24:scan_code=s1?9'h008:9'h03d;
 8'h25:scan_code=s1?9'h009:9'h03e;
 8'h26:scan_code=s1?9'h00a:9'h046;
 8'h27:scan_code=s1?9'h00b:9'h045;
 8'h28:scan_code=s1?9'h01c:9'h05a;
 8'h29:scan_code=s1?9'h001:9'h076;
 8'h2a:scan_code=s1?9'h00e:9'h066;
 8'h2b:scan_code=s1?9'h00f:9'h00d;
 8'h2c:scan_code=s1?9'h039:9'h029;
 8'h2d:scan_code=s1?9'h00c:9'h04e;
 8'h2e:scan_code=s1?9'h00d:9'h055;
 8'h2f:scan_code=s1?9'h01a:9'h054;
 8'h30:scan_code=s1?9'h01b:9'h05b;
 8'h31:scan_code=s1?9'h02b:9'h05d;
 8'h32:scan_code=s1?9'h02b:9'h05d;
 8'h33:scan_code=s1?9'h027:9'h04c;
 8'h34:scan_code=s1?9'h028:9'h052;
 8'h35:scan_code=s1?9'h029:9'h00e;
 8'h36:scan_code=s1?9'h033:9'h041;
 8'h37:scan_code=s1?9'h034:9'h049;
 8'h38:scan_code=s1?9'h035:9'h04a;
 8'h39:scan_code=s1?9'h03a:9'h058;
 8'h3a:scan_code=s1?9'h03b:9'h005;
 8'h3b:scan_code=s1?9'h03c:9'h006;
 8'h3c:scan_code=s1?9'h03d:9'h004;
 8'h3d:scan_code=s1?9'h03e:9'h00c;
 8'h3e:scan_code=s1?9'h03f:9'h003;
 8'h3f:scan_code=s1?9'h040:9'h00b;
 8'h40:scan_code=s1?9'h041:9'h083;
 8'h41:scan_code=s1?9'h042:9'h00a;
 8'h42:scan_code=s1?9'h043:9'h001;
 8'h43:scan_code=s1?9'h044:9'h009;
 8'h44:scan_code=s1?9'h057:9'h078;
 8'h45:scan_code=s1?9'h058:9'h007;
 8'h47:scan_code=s1?9'h046:9'h07e;
 8'h49:scan_code=s1?9'h152:9'h170;
 8'h4a:scan_code=s1?9'h147:9'h16c;
 8'h4b:scan_code=s1?9'h149:9'h17d;
 8'h4c:scan_code=s1?9'h153:9'h171;
 8'h4d:scan_code=s1?9'h14f:9'h169;
 8'h4e:scan_code=s1?9'h151:9'h17a;
 8'h4f:scan_code=s1?9'h14d:9'h174;
 8'h50:scan_code=s1?9'h14b:9'h16b;
 8'h51:scan_code=s1?9'h150:9'h172;
 8'h52:scan_code=s1?9'h148:9'h175;
 8'h53:scan_code=s1?9'h045:9'h077;
 8'h54:scan_code=s1?9'h135:9'h14a;
 8'h55:scan_code=s1?9'h037:9'h07c;
 8'h56:scan_code=s1?9'h04a:9'h07b;
 8'h57:scan_code=s1?9'h04e:9'h079;
 8'h58:scan_code=s1?9'h11c:9'h15a;
 8'h59:scan_code=s1?9'h04f:9'h069;
 8'h5a:scan_code=s1?9'h050:9'h072;
 8'h5b:scan_code=s1?9'h051:9'h07a;
 8'h5c:scan_code=s1?9'h04b:9'h06b;
 8'h5d:scan_code=s1?9'h04c:9'h073;
 8'h5e:scan_code=s1?9'h04d:9'h074;
 8'h5f:scan_code=s1?9'h047:9'h06c;
 8'h60:scan_code=s1?9'h048:9'h075;
 8'h61:scan_code=s1?9'h049:9'h07d;
 8'h62:scan_code=s1?9'h052:9'h070;
 8'h63:scan_code=s1?9'h053:9'h071;
 8'h64:scan_code=s1?9'h056:9'h061;
 8'h65:scan_code=s1?9'h15d:9'h12f;
 8'he0:scan_code=s1?9'h01d:9'h014;
 8'he1:scan_code=s1?9'h02a:9'h012;
 8'he2:scan_code=s1?9'h038:9'h011;
 8'he3:scan_code=s1?9'h15b:9'h11f;
 8'he4:scan_code=s1?9'h11d:9'h114;
 8'he5:scan_code=s1?9'h036:9'h059;
 8'he6:scan_code=s1?9'h138:9'h111;
 8'he7:scan_code=s1?9'h15c:9'h127;
 default:scan_code=0;
 endcase end endfunction
 // Synchronous table: keep both scan-code sets in one 512 x 9 ROM.
 reg [8:0] code_rom [0:511] /* synthesis syn_romstyle = "block_rom" */;
 integer rom_i;
 initial for(rom_i=0;rom_i<512;rom_i=rom_i+1)
   code_rom[rom_i]=scan_code(rom_i[7:0],rom_i[8]);
 reg [8:0] code=0,code_address=0;
 reg code_valid=0;
 always @(posedge clk)begin
   code<=code_rom[{set1,usage}];
   code_address<={set1,usage};
   code_valid<=!reset;
 end
 wire code_ready=code_valid && code_address=={set1,usage};
 task emit_key(input make);
 begin
 if(usage==8'h48)begin // Pause has no separate release sequence
 if(make)begin
 sequence_bytes<=set1?64'h0000c59de1451de1:64'h77f014f0e17714e1;
 sequence_count<=set1?6:8;
 end
 end else if(usage==8'h46)begin // Print Screen includes the fake shift sequence
 if(set1)begin sequence_bytes<=make?64'h37e02ae0:64'haae0b7e0;sequence_count<=4;end
 else begin sequence_bytes<=make?64'h7ce012e0:64'h12f0e07cf0e0;sequence_count<=make?4:6;end
 end else if(code!=0)begin
 if(set1)begin
 sequence_bytes<=code[8]?{48'b0,(code[7:0]|(make?8'h00:8'h80)),8'he0}:{56'b0,(code[7:0]|(make?8'h00:8'h80))};
 sequence_count<=code[8]?2:1;
 end else if(make)begin
 sequence_bytes<=code[8]?{48'b0,code[7:0],8'he0}:{56'b0,code[7:0]};sequence_count<=code[8]?2:1;
 end else begin
 sequence_bytes<=code[8]?{40'b0,code[7:0],8'hf0,8'he0}:{48'b0,code[7:0],8'hf0};sequence_count<=code[8]?3:2;
 end
 end
 end endtask
 always @(posedge clk)begin
 if(reset)begin
 previous<=0;current<=0;sequence_bytes<=0;sequence_count<=0;responses<=0;response_count<=0;
 scan_index<=0;scanning<=0;making<=0;parameter_cmd<=0;set1<=0;enabled<=1;leds<=0;data_valid<=0;data<=0;last_byte<=0;
 tick_count<=0;repeat_key<=0;repeat_left<=0;typematic<=7'h2b;repeat_bytes<=0;repeat_length<=0;
 end else begin
 if(repeat_tick)begin
 tick_count<=0;
 if(repeat_left!=0 && parameter_cmd==0)repeat_left<=repeat_left-1'b1;
 end else tick_count<=tick_count+1'b1;
 // A pending report wins over repeat, so a release cannot be overtaken.
 // Never accumulate repeats behind a blocked 8042 output.
 if(enabled && repeat_key!=0 && repeat_left==0 && !scanning &&
 !report_valid && sequence_count==0 && !data_valid && response_count==0 &&
 !command_valid && parameter_cmd==0)begin
 sequence_bytes<={48'b0,repeat_bytes};sequence_count<={2'b0,repeat_length};repeat_left<=repeat_period;
 end
 if(rd)data_valid<=0;
 // Output is held, even if a command response arrives while the CPU waits.
 if(!data_valid && !rd && !command_valid)begin
 if(response_count!=0)begin data<=responses[7:0];last_byte<=responses[7:0];data_valid<=1;responses<=responses>>8;response_count<=response_count-1'b1;end
 else if(sequence_count!=0)begin data<=sequence_bytes[7:0];last_byte<=sequence_bytes[7:0];data_valid<=1;sequence_bytes<=sequence_bytes>>8;sequence_count<=sequence_count-1'b1;end
 end
 if(report_valid && report_ready && !rollover(report))begin
 if(repeat_key!=0 && !present(report,repeat_key))repeat_key<=0;
 if(enabled)begin current<=report;scanning<=1;making<=0;scan_index<=0;end
 else previous<=0;
 end
 if(scanning && code_ready && sequence_count==0 && !command_valid)begin
 if(making?(present(current,usage)&&!present(previous,usage)):(present(previous,usage)&&!present(current,usage)))begin
 emit_key(making);
 if(making && repeatable(usage))begin
 repeat_key<=usage;repeat_left<=repeat_delay;tick_count<=0;
 repeat_bytes<=code[8]?{code[7:0],8'he0}:{8'b0,code[7:0]};
 repeat_length<=code[8]?2:1;
 end
 end
 if(scan_index==227)begin
 if(!making)begin making<=1;scan_index<=0;end
 else begin previous<=current;scanning<=0;end
 end else scan_index<=scan_index+1'b1;
 end
 if(command_valid)begin
 responses<=24'h0000fa;response_count<=1;
 if(parameter_cmd!=0)begin
 parameter_cmd<=0;
 case(parameter_cmd)
 8'hed:leds<=command[2:0];
 8'hf3:begin typematic<=command[6:0];repeat_key<=0;end
 8'hf0:if(command==0)begin responses<=set1?24'h0001fa:24'h0002fa;response_count<=2;end
 else if(command==1 || command==2)begin set1<=command==1;repeat_key<=0;end
 else responses<=24'h0000fe;
 default:;
 endcase
 end else case(command)
 8'hff:begin leds<=0;repeat_key<=0;typematic<=7'h2b;responses<=24'h00aafa;response_count<=2;set1<=0;enabled<=1;previous<=0;scanning<=0;sequence_count<=0;end
 8'hf2:begin responses<=24'h83abfa;response_count<=3;end
 8'hed,8'hf0,8'hf3:parameter_cmd<=command;
 8'hf4:enabled<=1;
 8'hf5:begin repeat_key<=0;typematic<=7'h2b;enabled<=0;previous<=0;scanning<=0;sequence_count<=0;end
 8'hf6:begin repeat_key<=0;typematic<=7'h2b;set1<=0;enabled<=1;previous<=0;scanning<=0;sequence_count<=0;end
 8'hee:responses<=24'h0000ee;
 8'hfe:responses<={16'b0,last_byte};
 default:responses<=24'h0000fe;
 endcase
 end
 end end
endmodule
