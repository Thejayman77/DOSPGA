`timescale 1ns/1ps
module tb_i2s_tx;
    reg clk=0, reset=1, tick=0, mute=0;
    reg [15:0] left=16'h8001, right=16'h7ffe;
    wire bclk, lrclk, data, frame_start;
    gw_i2s_tx dut(clk,reset,tick,mute,left,right,bclk,lrclk,data,frame_start);
    always #5 clk=~clk;
    integer div=0, frames=0, bitno=-1, checks=0;
    reg prev_lr=1, synced=0;
    reg [31:0] received=0;
    reg [15:0] expect_l, expect_r;
    always @(negedge clk) begin
        tick = (div==3);
        div = (div==3) ? 0 : div+1;
    end
    // Independent receiver: find LRCLK transitions, then skip the I2S
    // delay bit and assemble 16 PCM bits plus 15 padding bits.
    always @(posedge bclk) if (!reset) begin
        if (lrclk != prev_lr) begin
            if (synced) begin
                if (bitno != 31) $fatal(1,"Wrong channel length %0d",bitno);
                if (received !== {prev_lr ? expect_r : expect_l,15'b0})
                    $fatal(1,"PCM/padding mismatch %h",received);
                checks=checks+1;
            end
            if (!lrclk) begin
                synced=1;
                expect_l=mute ? 0 : left;
                expect_r=mute ? 0 : right;
                frames=frames+1;
            end
            prev_lr=lrclk;
            bitno=0;
            received=0;
        end else if (synced) begin
            received={received[30:0],data};
            bitno=bitno+1;
        end
    end
    initial begin
        repeat(4) @(negedge clk);
        reset=0;
        wait(frames==2); repeat(20) @(negedge clk);
        // Changes mid-frame must not tear the stereo pair.
        left=16'h1234; right=16'hfedc;
        wait(frames==4); repeat(20) @(negedge clk); mute=1;
        wait(frames==6); repeat(20) @(negedge clk); mute=0;
        wait(frames==8);
        if(checks!=14) $fatal(1,"Missing coverage");
        $display("PASS I2S: %0d channels, signed PCM, padding, stereo latch and frame-boundary mute",checks);
        $finish;
    end
    initial begin #1000000; $fatal(1,"timeout"); end
endmodule
