`timescale 1ns/1ps
// UTMI-level capture tests. Intentional SIE toggle perturbation demonstrates
// capture follows the accepted output, not the requested DATA toggle.
module tb_transaction_trace;
 reg clk=0;always #10 clk=~clk;
 reg [95:0] saved;integer round_no;
 reg rxerror=0;wire [15:0] response_trace;
 reg rst=1,start=0,sof=0,ready=0,rxvalid=0,rxactive=0;
 reg [7:0] token=8'he1,rxdata=0;reg [1:0] line=1;
 wire txvalid,ack,idle;wire [7:0] txdata;wire [95:0] trace_value;
 integer cycle=0,eop=0;reg previous_valid=0;
 usbh_sie dut(.clk_i(clk),.rst_i(rst),.start_i(start),.in_transfer_i(1'b0),
 .sof_transfer_i(sof),.resp_expected_i(!sof),.token_pid_i(token),
 .token_dev_i(7'b0010000),.token_ep_i(4'b0010),.data_len_i(16'd3),
 .data_idx_i(1'b0),.tx_data_i(8'h37),.utmi_txready_i(ready),
 .utmi_data_i(rxdata),.utmi_rxvalid_i(rxvalid),.utmi_rxactive_i(rxactive),
 .utmi_linestate_i(line),.utmi_data_o(txdata),.utmi_txvalid_o(txvalid),
 .ack_o(ack),.idle_o(idle),.debug_transaction_o(trace_value),.debug_response_o(response_trace),.utmi_rxerror_i(rxerror));
 always @(negedge clk)begin
 cycle=cycle+1;ready=(cycle%3)==0;
 if(previous_valid && !txvalid)eop=4;
 if(eop>0)begin line=0;eop=eop-1;end else line=1;
 previous_valid=txvalid;
 end
 task launch;
 begin @(negedge clk);start=1;wait(ack);@(negedge clk);start=0;end endtask
 task respond(input [7:0] pid);
 begin wait(dut.state_q==11);repeat(8)@(negedge clk);
 rxactive=1;rxvalid=1;rxdata=pid;@(negedge clk);
 if(round_no==1)begin rxdata=0;rxerror=1;@(negedge clk);rxerror=0;end
 rxvalid=0;
 @(negedge clk);rxactive=0;wait(idle);repeat(6)@(negedge clk);end endtask

 initial begin
 repeat(6)@(negedge clk);rst=0;
 for(round_no=0;round_no<4;round_no=round_no+1)begin
 launch;
 if(round_no==1)force dut.send_data1_q=1'b1;
 if(round_no<3)respond(round_no==0?8'hd2:round_no==1?8'h5a:8'h1e);
 else begin wait(idle);repeat(6)@(negedge clk);end
 if(trace_value[7:0]!==8'he1 || trace_value[15:8]!==8'h04 || trace_value[18:16]!==3'd2 ||
 trace_value[31:24] !== (round_no==1?8'h4b:8'hc3) || trace_value[47:32]!==16'd3 ||
 trace_value[95:80]!==round_no+1)$fatal(1,"token/PID/count/sequence capture %h",trace_value);
 if(response_trace !== (round_no==1?16'h0102:round_no==3?16'h0000:16'h0001))$fatal(1,"raw response capture %h",response_trace);
 if(round_no==0)saved=trace_value;
 if(trace_value[63:48]!==saved[63:48])$fatal(1,"PID changed payload CRC");
 if(trace_value[79:64] !== (round_no==0?16'h7fd2:round_no==1?16'h7f5a:round_no==2?16'h7f1e:16'hbf00))
 $fatal(1,"response/timeout flags %h",trace_value);
 if(round_no==1)release dut.send_data1_q;
 // A SOF must leave the completed snapshot and its sequence intact.
 saved=trace_value;sof=1;token=8'ha5;launch;wait(idle);repeat(6)@(negedge clk);
 if(trace_value!==saved)$fatal(1,"SOF overwrote transaction");
 sof=0;token=8'he1;
 end
 $display("PASS UTMI capture: backpressure, changed actual PID with unchanged CRC, ACK/NAK/STALL/timeout, SOF retention");$finish;
 end
 initial begin #200000;$fatal(1,"timeout");end
endmodule
