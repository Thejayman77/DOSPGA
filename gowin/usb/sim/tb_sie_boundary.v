`timescale 1ns/1ps
// UTMI-level deadline test: no forced internal signals. A valid zero-length
// DATA0 packet arriving on the deadline must not be both ACKed and timed out.
module tb_sie_boundary;
reg clk=0;always #10 clk=~clk;
reg[1:0] line=1;
reg rst=1,start=0,valid=0,active=0;reg[7:0] data=0;
wire timeout,crc,txvalid;wire[7:0] txdata;integer delay_n,acks;
usbh_sie dut(.clk_i(clk),.rst_i(rst),.start_i(start),.in_transfer_i(1'b1),.sof_transfer_i(1'b0),.resp_expected_i(1'b1),.token_pid_i(8'h69),.token_dev_i(7'd2),.token_ep_i(4'd4),.data_len_i(16'd0),.data_idx_i(1'b0),.tx_data_i(8'd0),.utmi_txready_i(1'b1),.utmi_data_i(data),.utmi_rxvalid_i(valid),.utmi_rxactive_i(active),.utmi_linestate_i(line),.timeout_o(timeout),.crc_err_o(crc),.utmi_data_o(txdata),.utmi_txvalid_o(txvalid));
always @(posedge clk)if(txvalid && txdata==8'hd2)acks=acks+1;
initial begin
for(delay_n=249;delay_n<=253;delay_n=delay_n+1)begin
rst=1;start=0;active=0;valid=0;acks=0;
repeat(4)@(negedge clk);rst=0;
@(negedge clk);start=1;
wait(dut.ack_o);@(negedge clk);start=0;
wait(dut.state_q==11 && dut.last_tx_time_q==delay_n);
@(negedge clk);active=1;valid=1;data=8'hc3;
@(negedge clk);data=0;
@(negedge clk);data=0;
@(negedge clk);active=0;valid=0;
line=0;repeat(4)@(negedge clk);line=1;
repeat(30)@(negedge clk);
if(delay_n<=251)begin
 if(timeout || crc || acks!=1)$fatal(1,"accepted response arrival=%0d timeout=%b crc=%b ACKs=%0d",delay_n,timeout,crc,acks);
end else if(!timeout || acks!=0)$fatal(1,"late response accepted arrival=%0d",delay_n);
end
$display("PASS SIE response deadline: early/on-time ACK, late timeout, no ACK-plus-timeout");$finish;end
initial begin #100000;$fatal(1,"test timeout");end
endmodule
