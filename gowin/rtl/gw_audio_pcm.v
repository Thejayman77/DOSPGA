// Stereo mixer output to MAX98357A. Existing 126 MHz video PLL.
// Integer /44 BCLK: 44.744318 kHz frames, inside the amp's 32-48k range.
// No fractional edge jitter. OPL/PIT/Tandy retain their own original rates.
// Queued 44.1k PCM currently uses latest-sample hold; a resampler is needed
// before claiming high-fidelity Covox/CDDA playback.
// A request/acknowledge mailbox holds the whole stereo sample stable across
// the CPU/video clock boundary. No CPU or memory transaction waits on audio.
module gw_audio_pcm #(parameter STARTUP_FRAMES=32768, parameter CHIME_FRAMES=8192) (
    input wire clk_audio, locked, clk_cpu, cpu_reset,
    input wire [15:0] left_unsigned, right_unsigned,
    output wire bclk, lrclk, data
);
    reg [1:0] ready=0;
    always @(posedge clk_audio) ready <= {ready[0],locked};
    wire reset = !ready[1];
    reg [4:0] divider=0;
    wire tick = divider == 21;
    always @(posedge clk_audio)
        if(reset || tick) divider <= 0;
        else divider <= divider+1'b1;
    wire frame;
    reg request=0;
    reg [1:0] req_sync=0, ack_sync=0;
    reg ack=0;
    reg [31:0] held=0, samples=0;
    reg [15:0] startup=0;
    always @(posedge clk_audio) begin
        ack_sync <= {ack_sync[0],ack};
        if(reset) begin
            request <= 0; samples <= 0; startup <= 0;
        end else begin
            if(ack_sync[1]==request) samples <= held;
            if(frame) begin
                if(ack_sync[1]==request) request <= ~request;
                if(startup < STARTUP_FRAMES+CHIME_FRAMES) startup <= startup+1'b1;
            end
        end
    end
    // Remove mixer DC bias before applying -12 dB digital attenuation.
    // Soundwave's LAUDIO/RAUDIO are offset binary, not signed PCM.
    wire signed [15:0] xl = {~left_unsigned[15],left_unsigned[14:0]};
    wire signed [15:0] xr = {~right_unsigned[15],right_unsigned[14:0]};
    reg signed [15:0] prev_l=0, prev_r=0;
    reg signed [17:0] yl=0, yr=0;
    wire signed [17:0] dl = $signed({{2{xl[15]}},xl})-$signed({{2{prev_l[15]}},prev_l});
    wire signed [17:0] nl = dl+yl-(yl>>>9);
    wire signed [17:0] dr = $signed({{2{xr[15]}},xr})-$signed({{2{prev_r[15]}},prev_r});
    wire signed [17:0] nr = dr+yr-(yr>>>9);
    // Difference of two full-scale samples fits 18 bits; after /4 it fits
    // 16 bits. This also leaves headroom for the high-pass transient.
    always @(posedge clk_cpu) begin
        req_sync <= {req_sync[0],request};
        if(cpu_reset) begin prev_l<=0;prev_r<=0;yl<=0;yr<=0;end
        if(req_sync[1]!=ack) begin
            ack <= req_sync[1];
            if(cpu_reset) held <= 0;
            else begin
                prev_l<=xl;prev_r<=xr;yl<=nl;yr<=nr;
                held <= {nr[17:2],nl[17:2]};
            end
        end
    end
    // One modest startup chime, then only the PC mixer. Peak -24 dBFS.
    wire chime = startup >= STARTUP_FRAMES && startup < STARTUP_FRAMES+CHIME_FRAMES;
    wire signed [15:0] ramp = $signed({4'b0,startup[5:0],6'b0});
    wire [15:0] chime_sample = startup[6] ? 16'sd2048-ramp : ramp-16'sd2048;
    gw_i2s_tx tx(.clk(clk_audio),.reset(reset),.half_tick(tick),
        .mute(startup < STARTUP_FRAMES),
        .left(chime ? chime_sample : samples[15:0]),
        .right(chime ? chime_sample : samples[31:16]),
        .bclk(bclk),.lrclk(lrclk),.data(data),.frame_start(frame));
endmodule
