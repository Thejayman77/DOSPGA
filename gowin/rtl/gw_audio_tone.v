// Diagnostic only: 126 MHz / (31*2*64) = 31754.032 Hz PCM.
// Integer divider avoids fractional-clock jitter. ~992 Hz sine at -36 dBFS.
// One second silence, then 1/4 second tone every two seconds. No extra PLL.
module gw_audio_tone(input wire clk, locked,
    output wire bclk, lrclk, data);
    reg [1:0] ready=0;
    always @(posedge clk) ready <= {ready[0],locked};
    wire reset = !ready[1];
    reg [4:0] divider=0;
    wire tick = divider == 30;
    always @(posedge clk)
        if (reset || tick) divider <= 0;
        else divider <= divider+1'b1;
    wire frame;
    reg [15:0] frames=0;
    always @(posedge clk)
        if(reset) frames <= 0;
        else if(frame) frames <= frames+1'b1;
    reg [15:0] sample;
    always @* begin
        case(frames[4:0])
            5'd0: sample = 16'h0000;
            5'd1: sample = 16'h0064;
            5'd2: sample = 16'h00c4;
            5'd3: sample = 16'h011c;
            5'd4: sample = 16'h016a;
            5'd5: sample = 16'h01aa;
            5'd6: sample = 16'h01d9;
            5'd7: sample = 16'h01f6;
            5'd8: sample = 16'h0200;
            5'd9: sample = 16'h01f6;
            5'd10: sample = 16'h01d9;
            5'd11: sample = 16'h01aa;
            5'd12: sample = 16'h016a;
            5'd13: sample = 16'h011c;
            5'd14: sample = 16'h00c4;
            5'd15: sample = 16'h0064;
            5'd16: sample = 16'h0000;
            5'd17: sample = 16'hff9c;
            5'd18: sample = 16'hff3c;
            5'd19: sample = 16'hfee4;
            5'd20: sample = 16'hfe96;
            5'd21: sample = 16'hfe56;
            5'd22: sample = 16'hfe27;
            5'd23: sample = 16'hfe0a;
            5'd24: sample = 16'hfe00;
            5'd25: sample = 16'hfe0a;
            5'd26: sample = 16'hfe27;
            5'd27: sample = 16'hfe56;
            5'd28: sample = 16'hfe96;
            5'd29: sample = 16'hfee4;
            5'd30: sample = 16'hff3c;
            5'd31: sample = 16'hff9c;
        endcase
    end
    wire mute = frames < 32768 || frames >= 40960;
    gw_i2s_tx tx(.clk(clk),.reset(reset),.half_tick(tick),.mute(mute),
        .left(sample),.right(sample),.bclk(bclk),.lrclk(lrclk),
        .data(data),.frame_start(frame));
endmodule
