// Stereo mixer output to MAX98357A. Existing 126 MHz video PLL.
// Integer /44 BCLK: 44.744318 kHz frames, inside the amp's 32-48k range.
// No fractional edge jitter. OPL/PIT/Tandy retain their own original rates.
// Queued 44.1k PCM currently uses latest-sample hold; a resampler is needed
// before claiming high-fidelity Covox/CDDA playback.
// A request/acknowledge mailbox holds the whole stereo sample stable across
// the CPU/video clock boundary. No CPU or memory transaction waits on audio.
// Master volume (tangLoader, 2026-12-01): level (clk_cpu, 0 mute, 24 unity,
// 31 = +14 dB, 2 dB steps; tangLoader's tl_audio_gain scale) multiplies the
// 18-bit filtered mix before the one final shift/saturate, so the core's trim
// (gain_shift, +12 dB at 0) and the master volume clip once, at the end. The
// applied level moves one step per ms toward the wanted one (no clicks); while
// pause is high the wanted level is 0 (ramps to silence). level = 24 with
// pause = 0 reproduces the earlier output bit for bit.
module gw_audio_pcm #(parameter STARTUP_FRAMES=32768, parameter CHIME_FRAMES=8192,
                      parameter CPU_HZ=40500000) (
    input wire clk_audio, locked, clk_cpu, cpu_reset,
    input wire [15:0] left_unsigned, right_unsigned,
    input wire [1:0] gain_shift, // clk_cpu: 0=+12 1=+6 2=0 dB (original /4) 3=-6 dB, saturating
    input wire [4:0] level,      // clk_cpu: master volume
    input wire pause,            // clk_cpu: ramp to silence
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
    // gain_shift 2 reproduces that /4 exactly; smaller shifts trade the
    // headroom for level and saturate instead of wrapping.
    // Product = 18-bit mix x Q8 gain (<= 1283): 30 bits signed.
    function [15:0] sat16(input signed [29:0] v);
        sat16 = v > 30'sd32767 ? 16'h7fff : v < -30'sd32768 ? 16'h8000 : v[15:0];
    endfunction
    // Master volume ramp (clk_cpu): one level step per ms toward the wanted level.
    localparam MS = CPU_HZ / 1000;
    reg [$clog2(MS)-1:0] ms_cnt = 0;
    reg [4:0] want = 5'd24, cur = 5'd24;
    wire [11:0] gain_w;
    tl_audio_gain gain_table(.level(cur), .q8(gain_w));
    reg [11:0] g = 12'd256;
    always @(posedge clk_cpu) begin
        want <= pause ? 5'd0 : level;
        g <= gain_w;
        if (ms_cnt == MS - 1) begin
            ms_cnt <= 0;
            if (cur != want) cur <= cur < want ? cur + 1'd1 : cur - 1'd1;
        end else ms_cnt <= ms_cnt + 1'd1;
    end
    // Three-cycle update so the mixer -> filter -> gain -> shift/saturate chain
    // is not one clk_cpu path: cycle 1 advances the filter state (yl/yr = new
    // output), cycle 2 multiplies by the master gain, cycle 3 shifts/saturates
    // into held and only then acknowledges, so the audio side never takes a
    // half-updated sample.
    reg signed [29:0] pl=0, pr=0;
    wire signed [29:0] gl = pl >>> (4'd8 + gain_shift);
    wire signed [29:0] gr = pr >>> (4'd8 + gain_shift);
    reg [1:0] pend=0;
    reg pend_reset=0;
    always @(posedge clk_cpu) begin
        req_sync <= {req_sync[0],request};
        if(cpu_reset) begin prev_l<=0;prev_r<=0;yl<=0;yr<=0;end
        if(pend==2) begin
            pend <= 0;
            ack <= req_sync[1];
            held <= (cpu_reset || pend_reset) ? 32'd0 : {sat16(gr),sat16(gl)};
        end else if(pend==1) begin
            pend <= 2;
            pl <= yl * $signed({1'b0,g});
            pr <= yr * $signed({1'b0,g});
        end else if(req_sync[1]!=ack) begin
            pend <= 1;
            pend_reset <= cpu_reset;
            if(!cpu_reset) begin prev_l<=xl;prev_r<=xr;yl<=nl;yr<=nr; end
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
