`timescale 1ns/1ps
module tb_mouse_cdc;
 reg sclk=0,dclk=0,reset=1,valid=0,dready=0;
 always #10.416667 sclk=~sclk;
 always #12.345679 dclk=~dclk;
 reg [23:0] data=0;wire ready,dvalid;wire [23:0] ddata;
 usb_mouse_cdc dut(sclk,reset,valid,data,ready,dclk,reset,dvalid,ddata,dready);
 integer sent=0,received=0;
 reg [23:0] expected[0:63];reg [23:0] blocked_data;reg blocked=0;
 always @(posedge sclk)if(!reset && valid && ready)begin expected[sent]=data;sent=sent+1;end
 always @(posedge dclk)if(!reset)begin
 if(blocked && (!dvalid || ddata!==blocked_data))$fatal(1,"blocked event changed");
 blocked=dvalid&&!dready;blocked_data=ddata;
 if(dvalid && dready)begin
 if(received>=sent || ddata!==expected[received])$fatal(1,"repeated, lost or reordered event %d",received);
 received=received+1;
 end
 end else blocked=0;
 task send(input [23:0] v);begin
 @(negedge sclk);data=v;valid=1;
 @(posedge sclk);while(!ready)@(posedge sclk);
 @(negedge sclk);valid=0;
 end endtask
 initial begin
 repeat(5)@(negedge sclk);reset=0;
 fork
 begin for(integer j=0;j<40;j=j+1)send({8'(j),8'(255-j),8'(j&7)});end
 begin
 repeat(100)@(negedge dclk);
 for(integer j=0;j<4000;j=j+1)begin @(negedge dclk);dready=(j%11==0);end
 end
 join
 repeat(30)@(negedge dclk);
 if(sent!=40 || received!=40)$fatal(1,"count mismatch sent=%d received=%d",sent,received);
 $display("PASS mouse CDC: 40 ordered motion events, held-valid source, destination stalls, no duplicates");$finish;
 end
 initial begin #2000000;$fatal(1,"timeout");end
endmodule
