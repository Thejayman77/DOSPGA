`timescale 1ns/1ps
module tb_phy_eop;
reg clk=0; always #10.416667 clk=~clk;
reg rst=1,valid=0; reg [7:0] data=0;
wire ready,dp,dn,oen;
reg [1:0] pins=2'b10;
integer rise_wait=0,cycle=0,fd;
reg previous_oen=1;
// Digital delayed-pullup model: release from SE0 takes six clocks to J.
// Release from actively driven J stays J. This is not an analog model.
always @(negedge clk) begin
    cycle=cycle+1;
    if (!oen) begin pins={dp,dn}; rise_wait=0; end
    else if (!previous_oen && pins==0) begin rise_wait=6; end
    else if (rise_wait>0) begin
        rise_wait=rise_wait-1;
        if (rise_wait==0) pins=2'b10;
    end else pins=2'b10;
    previous_oen=oen;
    $fdisplay(fd,"%0d %02b %0d %02b",cycle,pins,oen,{dp,dn});
end
usb_fs_phy dut(.clk_i(clk),.rst_i(rst),.utmi_data_out_i(data),.utmi_txvalid_i(valid),
 .utmi_op_mode_i(2'b00),.utmi_xcvrselect_i(2'b01),.utmi_termselect_i(1'b1),
 .utmi_dppulldown_i(1'b1),.utmi_dmpulldown_i(1'b1),.usb_rx_rcv_i(pins[1]),
 .usb_rx_dp_i(pins[1]),.usb_rx_dn_i(pins[0]),.usb_reset_assert_i(1'b0),
 .utmi_txready_o(ready),.usb_tx_dp_o(dp),.usb_tx_dn_o(dn),.usb_tx_oen_o(oen));
task send;
 input integer n; input [63:0] bytes;
 integer i;
 begin
    @(posedge clk); #1; valid=1; data=bytes[7:0]; i=0;
    while(i<n) begin
        @(posedge clk);
        if(ready) begin i=i+1; #1; data=bytes>>(8*i); if(i==n) valid=0; end
    end
    wait(oen); repeat(32) @(posedge clk);
 end
endtask
initial begin
 fd=$fopen("eop-pins.txt","w"); repeat(8) @(posedge clk); #1; rst=0;
 repeat(32) @(posedge clk);
 send(1,64'hd2); // ACK
 send(3,64'h8102e1); // OUT address2 EP2, CRC5
 send(4,64'hfcffffc3); // long ones, terminal six ones requires stuffed zero
 $fclose(fd); $finish;
end
initial begin #100000; $fatal(1,"timeout"); end
endmodule
