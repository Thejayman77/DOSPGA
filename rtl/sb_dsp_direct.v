// JSJ sampled-audio bring-up: Creative-compatible direct DAC only.
// Deliberately no version/BLASTER advertisement until DMA + IRQ are implemented.
// Port offsets: 6 reset, A response, C command/status, E response status.
module sb_dsp_direct (
    input wire clk, reset, io_wr, io_rd,
    input wire [3:0] port_offset,
    input wire [7:0] din,
    output reg [7:0] dout,
    output wire signed [15:0] pcm,
    output reg unsupported
);
    reg reset_held, want_sample, speaker;
    reg [7:0] sample_u, response;
    reg response_valid;
    assign pcm = speaker ? {~sample_u[7],sample_u[6:0],8'b0} : 16'b0;
    always @* begin
        case(port_offset)
            4'ha: dout = response_valid ? response : 8'hff;
            4'hc: dout = reset_held ? 8'h80 : 8'h00;
            4'he: dout = {response_valid,7'b0};
            default: dout = 0;
        endcase
    end
    always @(posedge clk) begin
        if(reset) begin
            reset_held<=0;want_sample<=0;speaker<=0;sample_u<=8'h80;
            response<=0;response_valid<=0;unsupported<=0;
        end else if(io_wr && port_offset==6) begin
            reset_held<=din[0];
            if(din[0]) begin
                want_sample<=0;speaker<=0;sample_u<=8'h80;
                response_valid<=0;unsupported<=0;
            end else if(reset_held) begin response<=8'haa;response_valid<=1;end
        end else if(!reset_held) begin
            if(io_rd && port_offset==4'ha) response_valid<=0;
            if(io_wr && port_offset==4'hc) begin
                if(want_sample) begin sample_u<=din;want_sample<=0;end
                else case(din)
                    8'h10: want_sample<=1;
                    8'hd1: speaker<=1;
                    8'hd3: speaker<=0;
                    8'hd8: begin response<=speaker ? 8'hff : 8'h00;response_valid<=1;end
                    default: unsupported<=1;
                endcase
            end
        end
    end
endmodule
