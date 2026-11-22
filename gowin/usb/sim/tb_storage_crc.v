`timescale 1ns/1ps
// Asynchronous CPU/USB clocks; exercise actual mailbox ownership and RAM ports.
module tb_storage_crc;
 reg cclk=0,uclk=0,rst=1;
 always #6.17284 cclk=~cclk;
 always #10.416667 uclk=~uclk;
 reg io_read=0,io_write=0;reg [3:0] io_addr=0;reg [15:0] io_wdata=0;wire [15:0] io_rdata;
 wire valid,accept,finish,active;wire [127:0] command;wire [31:0] result;
 wire [8:0] addr;wire wr;wire [7:0] wd,rd;wire request,start;
 usb_storage_cpu cpu(.rst(rst),.cclk(cclk),.io_read(io_read),.io_write(io_write),.io_addr(io_addr),.io_wdata(io_wdata),.io_rdata(io_rdata),.uclk(uclk),.command_valid(valid),.usb_command(command),.accept(accept),.finish(finish),.usb_result(result),.cancel(1'b0),.active(active),.ubuf_addr(addr),.ubuf_write(wr),.ubuf_wdata(wd),.ubuf_rdata(rd));
 usb_storage_packet packet(.device_info(80'b0),.clk(uclk),.rst(rst),.command_valid(valid),.command(command),.accept(accept),.finish(finish),.result(result),.cancel(1'b0),.request(request),.grant(1'b0),.start(start),.out_index(6'b0),.busy(1'b0),.complete(1'b0),.error(8'b0),.nak(1'b0),.duplicate_packet(1'b0),.byte_valid(1'b0),.byte_data(8'b0),.byte_index(16'b0),.actual_length(16'b0),.buf_addr(addr),.buf_write(wr),.buf_wdata(wd),.buf_rdata(rd));
 task write_reg(input [3:0] a,input [15:0] d);
 begin @(negedge cclk);io_addr=a;io_wdata=d;io_write=1;@(negedge cclk);io_write=0;end endtask
 task read_reg(input [3:0] a,output [15:0] d);
 begin @(negedge cclk);io_addr=a;io_read=1;#1;d=io_rdata;@(negedge cclk);io_read=0;end endtask
 integer round,i,k,off;reg [15:0] expected,value;reg [7:0] byte_value;reg [127:0] cmd;
 always @(posedge uclk)if(!rst && (request || start || wr))$fatal(1,"CRC used USB engine or changed buffer");
 initial begin
 repeat(6)@(negedge cclk);rst=0;
 for(round=0;round<16;round=round+1)begin
 off=(round%8)*64;expected=16'hffff;
 write_reg(11,off);
 for(i=0;i<64;i=i+1)begin
 byte_value=(i*37)^(round*19);write_reg(12,byte_value);
 expected=expected^{byte_value,8'b0};for(k=0;k<8;k=k+1)expected=expected[15]?(expected<<1)^16'h1021:expected<<1;
 end
 cmd=0;cmd[1:0]=3;cmd[31:22]=off;cmd[47:32]=64;cmd[63:48]=16'h4352;
 for(i=0;i<8;i=i+1)write_reg(i,cmd[i*16+:16]);write_reg(8,1);
 value=1;while(value[0] || !value[1])read_reg(8,value);
 read_reg(10,value);if(value!=0)$fatal(1,"CRC status");
 read_reg(9,value);if(value!==expected)$fatal(1,"round%0d USB CRC got%h expected%h",round,value,expected);
 write_reg(11,off);for(i=0;i<64;i=i+1)begin read_reg(12,value);if(value[7:0]!==(((i*37)^(round*19))&255))$fatal(1,"CPU data changed");end
 end
 $display("PASS 16 asynchronous mailbox CRC rounds, changing payloads and offsets, no bus traffic");$finish;
 end
 initial begin #1000000;$fatal(1,"timeout");end
endmodule
