// soundwave as the Nano 20K build uses it (ddr_186.v / nano20k_top.v): CDDA
// tied to 0, SB sample low byte 0 (sb_dsp_dma), Tandy bit 7 always 0 (sum of
// four 5-bit channels), AUDIO_L/R unconnected. Synthesis top for the DSP
// mixer check (gowin/sim/dsp_mixer/run.sh) and the RTL reference.
module sw_ctx (
	input CLK, clk_en, we, word, speaker, stat_rd,
	input [15:0] data, opl3left, opl3right,
	input [6:0] tandy7,
	input [7:0] sb_hi,
	output full, dss_full,
	output [15:0] laudio, raudio
);
	soundwave sw (.CLK(CLK), .clk_en(clk_en), .data(data), .we(we), .word(word), .speaker(speaker),
		.cdda_l(16'd0), .cdda_r(16'd0), .sb_pcm({sb_hi, 8'h00}), .opl3left(opl3left), .opl3right(opl3right),
		.tandy_snd({1'b0, tandy7}), .full(full), .dss_full(dss_full), .stat_rd(stat_rd),
		.laudio(laudio), .raudio(raudio), .AUDIO_L(), .AUDIO_R());
endmodule
