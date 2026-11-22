`timescale 1ns/1ps
// Register-bus contract test. Physical packet/HID regressions run separately.
module tb_bulk_packet #(parameter EXTERNAL_PAYLOAD=0);
 reg clk=0;always #5 clk=~clk;
 reg rst=1,start=0,interrupt_in=0,bulk_out=1,expected_toggle=0;
 reg [3:0] endpoint=3;
 reg [7:0] max_packet=64;
 reg [63:0] setup_packet=0;
 reg [511:0] out_payload=0;
 wire nak,duplicate_packet,busy,complete,byte_valid,req,wr;
 wire [7:0] error,byte_data,addr;wire [15:0] byte_index,actual_length;
 wire [31:0] wdata;reg done=0;reg [31:0] rdata=0,status=32'h10d20000;
 reg [7:0] out_byte=0;wire [5:0] out_index;
 always @(posedge clk)out_byte<=out_index^8'ha5;
 integer loaded=0,tokens=0,received=0,cases=0,i;
 usb_control_transfer #(.CYCLES_PER_MS(10),.EXTERNAL_PAYLOAD(EXTERNAL_PAYLOAD)) dut(
 .clk(clk),.rst(rst),.start(start),.interrupt_in(interrupt_in),.bulk_out(bulk_out),
 .endpoint(endpoint),.expected_toggle(expected_toggle),.device_address(7'd9),
 .out_byte(out_byte),.out_index(out_index),.max_packet(max_packet),.setup_packet(setup_packet),.out_payload(out_payload),
 .nak(nak),.duplicate_packet(duplicate_packet),.busy(busy),.complete(complete),.error(error),
 .byte_valid(byte_valid),.byte_data(byte_data),.byte_index(byte_index),.actual_length(actual_length),
 .req(req),.wr(wr),.addr(addr),.wdata(wdata),.ready(1'b1),.done(done),.fault(1'b0),.rdata(rdata));
 always @(posedge clk)begin
 done<=req;
 if(req)begin
 if(wr && addr==8'h20)begin
 if(wdata[7:0] !== ((loaded^8'ha5)&255))$fatal(1,"payload byte %0d",loaded);
 loaded=loaded+1;
 end
 if(wr && addr==8'h14 && wdata !== (bulk_out?setup_packet[63:48]:0))$fatal(1,"length");
 if(wr && addr==8'h18)begin
 tokens=tokens+1;
 if(wdata[15:9]!==7'd9 || wdata[8:5]!==endpoint)$fatal(1,"address/endpoint");
 if(bulk_out && (wdata[23:16]!==8'he1 || wdata[28]!==expected_toggle || wdata[30]))$fatal(1,"OUT token");
 end
 if(!wr && addr==8'h1c)rdata<=status;
 if(!wr && addr==8'h20)rdata<=32'h0000006a;
 end
 if(byte_valid)begin
 if(byte_data!==8'h6a || byte_index!==received)$fatal(1,"IN stream");
 received=received+1;
 end
 end
 task run_case(input integer len,input [31:0] response,input [7:0] err,input is_nak,input integer actual);
 begin
 @(negedge clk);loaded=0;tokens=0;received=0;setup_packet={16'(len),48'b0};status=response;start=1;
 @(negedge clk);start=0;
 wait(complete);@(negedge clk);
 if(error!==err || nak!==is_nak || actual_length!==actual)$fatal(1,"case %0d result error=%h nak=%b len=%d",cases,error,nak,actual_length);
 if(err!=8'h18 && tokens!=1)$fatal(1,"must yield after one token");
 if(err==8'h18 && tokens!=0)$fatal(1,"invalid request sent");
 if(bulk_out && err!=8'h18 && loaded!=len)$fatal(1,"OUT load count");
 cases=cases+1;
 end endtask
 initial begin
 for(i=0;i<64;i=i+1)out_payload[i*8+:8]=i^8'ha5;
 repeat(3)@(negedge clk);rst=0;
 run_case(31,32'h10d20000,0,0,31);
 expected_toggle=1;run_case(64,32'h10d20000,0,0,64);
 run_case(0,32'h10d20000,0,0,0);
 run_case(31,32'h105a0000,0,1,0);
 run_case(31,32'h101e0000,8'h1e,0,0);
 run_case(31,32'h50120000,8'h12,0,0);
 run_case(31,32'h30120000,8'h19,0,0);
 run_case(31,32'h10c30000,8'h14,0,0);
 run_case(65,32'h10d20000,8'h18,0,0);
 endpoint=0;run_case(31,32'h10d20000,8'h18,0,0);endpoint=3;
 max_packet=8;run_case(8,32'h10d20000,0,0,8);
 run_case(9,32'h10d20000,8'h18,0,0);
 max_packet=16;run_case(16,32'h10d20000,0,0,16);
 max_packet=32;run_case(32,32'h10d20000,0,0,32);
 max_packet=12;run_case(8,32'h10d20000,8'h18,0,0);
 max_packet=64;run_case(1,32'h80000000,8'h11,0,0);
 bulk_out=0;interrupt_in=1;max_packet=64;expected_toggle=0;
 run_case(64,32'h10c30002,0,0,2);
 if(received!=2)$fatal(1,"IN count");
 run_case(64,32'h104b0002,0,0,0);
 if(!duplicate_packet || received!=0)$fatal(1,"duplicate delivered");
 run_case(64,32'h105a0000,0,1,0);
 $display("PASS bulk packet contract: %0d cases",cases);$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
