`timescale 1ns/1ps
module tb_storage_shared;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,command_valid=0,cancel=0,grant=0;
 reg [127:0] command=0;reg [79:0] device_info=0;
 wire accept,finish,request,release_engine,start,bulk_out,interrupt_in,expected_toggle,recover_port;
 wire [31:0] result;wire [3:0] endpoint;wire [6:0] device_address;
 wire [7:0] max_packet,out_byte;wire [63:0] setup_packet;
 reg [5:0] out_index=0;reg busy=0,complete=0,nak=0,duplicate_packet=0,byte_valid=0;
 reg [7:0] error=0,byte_data=0;reg [15:0] byte_index=0,actual_length=0;
 wire [8:0] buf_addr;wire buf_write;wire [7:0] buf_wdata;reg [7:0] buf_rdata=0;
 wire pin_arm;wire [9:0] pin_index;wire [15:0] pin_word=0,pin_status=0,tx_crc=0,response_trace=0;
 wire [95:0] transaction_trace=0;
 integer recoveries=0,starts=0;
 usb_storage_packet #(.BIND_DEVICE(1)) dut(.*);
 always @(posedge clk)begin if(recover_port)recoveries=recoveries+1;if(start)starts=starts+1;end
 task send(input [1:0] op,input [15:0] len,input [47:0] setup);
 begin
 repeat(3)@(negedge clk);command=0;command[1:0]=op;command[8:2]=5;
 command[12:9]=op==1?1:op==2?2:0;command[21:14]=64;
 command[13]=1; // deliberately stale local software toggle
 command[47:32]=len;command[95:48]=setup;command[127:112]=device_info[79:64];
 command_valid=1;wait(accept);@(negedge clk);command_valid=0;
 end endtask
 task dispatch(input expected);
 begin wait(request);@(negedge clk);grant=1;@(negedge clk);grant=0;
 if(!start || expected_toggle!==expected)$fatal(1,"shared toggle expected%0d got%0d",expected,expected_toggle);
 busy=1;end endtask
 task done_packet;
 begin @(negedge clk);actual_length=64;complete=1;busy=0;
 @(negedge clk);complete=0;if(!finish)$fatal(1,"no completion");end endtask
 task fresh;
 begin @(negedge clk);device_info[0]=0;repeat(3)@(negedge clk);
 device_info[79:64]=device_info[79:64]+2;device_info[0]=1;repeat(3)@(negedge clk);end endtask
 initial begin
 device_info[7:1]=5;device_info[19:16]=1;device_info[23:20]=2;
 device_info[30:24]=64;device_info[37:31]=64;device_info[44:38]=64;
 device_info[79:64]=7;device_info[0]=1;
 repeat(3)@(negedge clk);rst=0;repeat(3)@(negedge clk);
 send(3,76,48'h4352);wait(finish);#1;if(result!=16'ha501)$fatal(1,"capability");
 send(2,64,0);dispatch(0);done_packet();
 send(2,64,0);dispatch(1);nak=1;done_packet();nak=0;
 send(2,64,0);dispatch(1);error=8'h19;done_packet();error=0;
 send(2,64,0);dispatch(1);done_packet();
 send(1,64,0);dispatch(0);duplicate_packet=1;done_packet();duplicate_packet=0;
 send(1,64,0);dispatch(0);done_packet();
 send(1,64,0);dispatch(1);done_packet();
 send(1,64,0);dispatch(0);done_packet();
 send(0,0,48'h008100000102);dispatch(0);done_packet(); // clear IN
 send(1,64,0);dispatch(0);done_packet();
 send(2,64,0);dispatch(0);done_packet();
 send(0,0,48'h000200000102);dispatch(1);done_packet(); // clear OUT
 send(2,64,0);dispatch(0);done_packet();
 fresh();send(1,64,0);dispatch(0);done_packet();
 send(3,77,48'h4352);wait(finish);#1;if(result!=0 || !recover_port)$fatal(1,"recovery request");
 send(2,64,0);wait(finish);#1;if(result!=32'h00180000 || start)$fatal(1,"pending recovery allowed bulk");
 fresh();send(2,64,0);dispatch(0);done_packet();
 // Legacy BOT RESET is blocked from the wire and replaced by port recovery.
 send(0,0,48'hff21);wait(finish);#1;if(result!=32'h00300000 || !recover_port || start)$fatal(1,"legacy BOT RESET escaped");
 fresh();send(2,64,0);dispatch(0);
 @(negedge clk);cancel=1;@(negedge clk);cancel=0;if(!recover_port)$fatal(1,"uncertain cancellation not recovered");
 repeat(3)@(negedge clk);complete=1;busy=0;@(negedge clk);complete=0;
 repeat(4)@(negedge clk);if(recoveries!=3)$fatal(1,"recovery count %0d",recoveries);
 $display("PASS shared toggles: cross-client stale bits, ACK/NAK/error/duplicate, clear-halt, generation, reset quarantine and cancel");$finish;
 end
 initial begin #100000;$fatal(1,"timeout");end
endmodule
