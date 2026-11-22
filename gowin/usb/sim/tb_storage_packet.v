`timescale 1ns/1ps
module tb_storage_packet;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,command_valid=0,cancel=0,grant=0;
 reg [127:0] command=0;
 wire accept,finish,request,release_engine,start,bulk_out,interrupt_in,expected_toggle,recover_port;
 wire [31:0] result;wire [3:0] endpoint;wire [6:0] device_address;
 wire [7:0] max_packet,out_byte;wire [63:0] setup_packet;
 reg [5:0] out_index=0;reg busy=0,complete=0,nak=0,duplicate_packet=0,byte_valid=0;
 reg [7:0] error=0,byte_data=0;reg [15:0] byte_index=0,actual_length=0;
 wire [8:0] buf_addr;wire buf_write;wire [7:0] buf_wdata;reg [7:0] buf_rdata=0;
 reg [7:0] mem[0:511];integer i,starts=0;reg [15:0] expected_crc;integer bit_n;
 reg [95:0] transaction_trace=96'h123456789abcdef012345678;
 reg [15:0] response_trace=16'h0102;
 wire pin_arm;wire [9:0] pin_index;wire [15:0] pin_word=16'h1234;reg [15:0] pin_status=16'ha804;
 wire [15:0] tx_crc=16'h1234;
 wire [79:0] device_info=80'h1234_5678_90ab_cdef_0123;
 usb_storage_packet dut(.*);
 always @(posedge clk)begin
 buf_rdata<=mem[buf_addr];if(buf_write)mem[buf_addr]<=buf_wdata;
 if(start)starts=starts+1;
 end
 task submit(input [1:0] op,input [9:0] offset,input [15:0] len);
 begin
 @(negedge clk);command=0;command[1:0]=op;command[8:2]=7;
 command[12:9]=op==0?0:4;command[13]=1;command[21:14]=64;
 command[31:22]=offset;command[47:32]=len;command[111:48]=64'hffff000000000680;
 command_valid=1;wait(accept);@(negedge clk);command_valid=0;
 end endtask
 task dispatch;
 begin wait(request);repeat(3)@(negedge clk);if(start)$fatal(1,"start before grant");
 grant=1;@(negedge clk);grant=0;if(!start)$fatal(1,"grant lost");busy=1;
 end endtask
 task done_packet(input [15:0] count);
 begin @(negedge clk);actual_length=count;complete=1;busy=0;
 @(negedge clk);complete=0;if(!finish || !release_engine)$fatal(1,"finish lost");
 @(negedge clk);end endtask
 task pin_query(input [15:0] len,input [15:0] idx,input [31:0] expected);
 begin
 repeat(3)@(negedge clk);command=0;command[1:0]=3;command[47:32]=len;command[63:48]=16'h4352;command[79:64]=idx;command_valid=1;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!==expected || request || start || buf_write)$fatal(1,"pin query%0d index%0d result%h",len,idx,result);
 if(len==73 && !pin_arm)$fatal(1,"pin arm pulse missing");
 end endtask
 initial begin
 for(i=0;i<512;i=i+1)mem[i]=i^8'hc9;
 repeat(3)@(negedge clk);rst=0;
 submit(2,448,64);dispatch();
 if(!bulk_out || interrupt_in || endpoint!=4 || device_address!=7 || !expected_toggle || setup_packet[63:48]!=64)$fatal(1,"OUT metadata");
 for(i=0;i<64;i=i+1)begin
 @(negedge clk);out_index=i;@(negedge clk);
 if(out_byte!==(((448+i)^8'hc9)&255))$fatal(1,"buffer read %d",i);
 end
 done_packet(64);if(result!==64)$fatal(1,"OUT result");
 submit(1,480,32);dispatch();
 for(i=0;i<32;i=i+1)begin
 @(negedge clk);byte_valid=1;byte_index=i;byte_data=255-i;
 end
 @(negedge clk);byte_valid=0;done_packet(32);
 for(i=0;i<32;i=i+1)if(mem[480+i]!==255-i)$fatal(1,"IN buffer %d",i);
 submit(0,0,512);dispatch();
 if(bulk_out || interrupt_in || endpoint!=0 || setup_packet!==64'h0200000000000680)$fatal(1,"control metadata");
 error=8'h1e;done_packet(0);if(result!==32'h001e0000)$fatal(1,"STALL result");error=0;
 submit(1,500,64);wait(finish);@(negedge clk);
 if(result!==32'h00180000 || request || start)$fatal(1,"bounds");
 @(negedge clk);
 submit(1,0,64);dispatch();
 // Cancel, then offer a new command while the previous engine drains.
 @(negedge clk);cancel=1;byte_valid=1;byte_index=0;byte_data=0;
 @(negedge clk);cancel=0;byte_valid=0;command_valid=1;
 repeat(5)begin @(negedge clk);if(accept || request || finish || buf_write)$fatal(1,"stale transfer after cancel");end
 if(mem[0]!==8'hc9)$fatal(1,"cancel wrote buffer");
 complete=1;busy=0;@(negedge clk);complete=0;
 wait(accept);@(negedge clk);command_valid=0;
 dispatch();nak=1;done_packet(0);
 if(result!==32'h01000000)$fatal(1,"NAK result");
 if(starts!=5)$fatal(1,"starts %d",starts);
 submit(3,502,10);wait(finish);#1;
 if(result!=10 || request || start)$fatal(1,"query used USB or bad length");
 for(i=0;i<10;i=i+1)if(mem[502+i]!==device_info[i*8+:8])$fatal(1,"query snapshot byte %d",i);
 repeat(4)@(negedge clk);
 expected_crc=16'hffff;
 for(i=0;i<64;i=i+1)begin
 expected_crc=expected_crc^{mem[64+i],8'b0};
 for(bit_n=0;bit_n<8;bit_n=bit_n+1)expected_crc=expected_crc[15]?(expected_crc<<1)^16'h1021:expected_crc<<1;
 end
 @(negedge clk);command=0;command[1:0]=3;command[31:22]=64;command[47:32]=64;command[63:48]=16'h4352;command_valid=1;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!=={16'b0,expected_crc} || request || start || buf_write || starts!=5)$fatal(1,"non-bus CRC %h expected%h",result,expected_crc);
 repeat(3)@(negedge clk);
 command=0;command[1:0]=3;command[47:32]=65;command[63:48]=16'h4352;command_valid=1;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!==32'h00001234 || request || start || buf_write)$fatal(1,"last TX CRC snapshot");
 repeat(3)@(negedge clk);
 // Live engine activity (e.g. HID) must not alter the retained OUT snapshot.
 transaction_trace=0;response_trace=0;
 for(i=0;i<6;i=i+1)begin
 command=0;command[1:0]=3;command[47:32]=66+i;command[63:48]=16'h4352;command_valid=1;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!==((96'h123456789abcdef012345678>>(16*i))&16'hffff) || request || start || buf_write)$fatal(1,"retained trace word%0d %h",i,result);
 repeat(3)@(negedge clk);
 end
 // Failed OUT must replace the trace, while old successful CRC stays retained.
 submit(2,0,64);dispatch();transaction_trace=96'h56787f1e123400404b0204e1;response_trace=16'h0102;error=8'h1e;done_packet(0);error=0;
 transaction_trace=0;
 for(i=0;i<6;i=i+1)begin
 command=0;command[1:0]=3;command[47:32]=66+i;command[63:48]=16'h4352;command_valid=1;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!==((96'h56787f1e123400404b0204e1>>(16*i))&16'hffff))$fatal(1,"failed OUT trace word%0d",i);
 repeat(3)@(negedge clk);
 end
 command=0;command[1:0]=3;command[47:32]=72;command[63:48]=16'h4352;command_valid=1;response_trace=0;
 wait(accept);@(negedge clk);command_valid=0;wait(finish);#1;
 if(result!==32'h00000102 || request || start || buf_write)$fatal(1,"retained raw response %h",result);
 pin_query(75,0,32'ha804);
 pin_query(74,0,32'h1234);pin_query(74,1023,32'h1234);pin_query(74,1024,32'h00180000);
 pin_status=16'ha800;pin_query(74,0,32'h00180000);pin_query(75,0,32'ha800);pin_query(73,0,0);
 $display("PASS storage packet adapter: offsets, bounds, grant, control/IN/OUT, cancel drain, stale completion isolation");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
