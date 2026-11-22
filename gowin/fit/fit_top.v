// Fit test: the Next186 SoC ("system" in rtl/ddr_186.v) with no board glue,
// built for the Tang Nano 20K's GW2AR-18 to measure logic, BSRAM and Fmax.
//
// Not a working board top. There's no PLL; each clock is a top-level port
// constrained in fit.sdc at the MiST frequency. SDRAM goes to the GW2AR's
// in-package SDRAM ports, but the address and data widths aren't adapted
// yet (Next186 expects 16-bit / 13-bit address; the Nano 20K's chip is
// 32-bit / 11-bit). Features we'll drop (IDE/CD-ROM, CD audio, GPIO,
// host RS232) are tied off, so synthesis can prune what it can.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module fit_top (
	input         clk_25,		// VGA pixel clock
	input         clk_sdr,		// SDRAM clock (MiST: 100 MHz)
	input         clk_cpu,		// CPU clock   (MiST: 50 MHz)
	input         clk_dsp,		// DSP32 clock (MiST: 50 MHz)
	input         clk_14m,		// 14.7456 MHz RS232
	input         clk_mpu,		// 3 MHz MIDI
	input         rst_n,

	// GW2AR-18 in-package SDRAM (fixed internal port names)
	output        O_sdram_clk,
	output        O_sdram_cke,
	output        O_sdram_cs_n,
	output        O_sdram_cas_n,
	output        O_sdram_ras_n,
	output        O_sdram_wen_n,
	inout  [31:0] IO_sdram_dq,
	output [10:0] O_sdram_addr,
	output  [1:0] O_sdram_ba,
	output  [3:0] O_sdram_dqm,

	output reg    vga_rgb_xor,	// fit only: all 18 colour bits folded into one pin
	output        vga_hs,
	output        vga_vs,
	output        vga_blank,

	output        sd_cs_n,
	output        sd_mosi,
	output        sd_sck,
	input         sd_miso,

	inout         ps2_kbd_clk,
	inout         ps2_kbd_dat,
	inout         ps2_mouse_clk,
	inout         ps2_mouse_dat,

	output        aud_l,
	output        aud_r,

	input         uart_rx,
	output        uart_tx,
	input         midi_rx,
	output        midi_tx,

	output  [5:0] led
);
	localparam CPU_MHZ = 50;

	// clock enables, as in mist/Next186_MiST.sv
	reg        cen_opl2;
	reg [15:0] cen_opl2_cnt = 0;
	wire [15:0] cen_opl2_cnt_next = cen_opl2_cnt + 16'd358;
	always @(posedge clk_cpu) begin
		cen_opl2 <= 0;
		cen_opl2_cnt <= cen_opl2_cnt_next;
		if (cen_opl2_cnt_next >= (CPU_MHZ * 100)) begin
			cen_opl2 <= 1;
			cen_opl2_cnt <= cen_opl2_cnt_next - (CPU_MHZ * 100);
		end
	end

	reg        cen_44100;
	reg [31:0] cen_44100_cnt = 0;
	wire [31:0] cen_44100_cnt_next = cen_44100_cnt + 16'd44100;
	always @(posedge clk_cpu) begin
		cen_44100 <= 0;
		cen_44100_cnt <= cen_44100_cnt_next;
		if (cen_44100_cnt_next >= (CPU_MHZ * 1000000)) begin
			cen_44100 <= 1;
			cen_44100_cnt <= cen_44100_cnt_next - (CPU_MHZ * 1000000);
		end
	end

	reg [1:0] rst_s = 2'b11;
	always @(posedge clk_cpu) rst_s <= {rst_s[0], ~rst_n};

	// SDRAM: map the 16-bit Next186 controller onto the low half (fit only)
	wire [15:0] sdr_dq_unused;
	wire [12:0] sdr_addr;
	wire  [1:0] sdr_dqm;
	assign O_sdram_clk  = clk_sdr;
	assign O_sdram_cke  = 1'b1;
	assign O_sdram_addr = sdr_addr[10:0];
	assign O_sdram_dqm  = {2'b11, sdr_dqm};
	assign IO_sdram_dq[31:16] = 16'hzzzz;

	// PS/2 open-drain
	wire kbd_clk_o, kbd_dat_o, ms_clk_o, ms_dat_o;
	assign ps2_kbd_clk   = kbd_clk_o ? 1'bz : 1'b0;
	assign ps2_kbd_dat   = kbd_dat_o ? 1'bz : 1'b0;
	assign ps2_mouse_clk = ms_clk_o  ? 1'bz : 1'b0;
	assign ps2_mouse_dat = ms_dat_o  ? 1'bz : 1'b0;

	wire [5:0] vga_r, vga_g, vga_b;
	always @(posedge clk_25) vga_rgb_xor <= ^{vga_r, vga_g, vga_b};

	wire [7:0] led_full;
	assign led = led_full[5:0];

	system sys_inst (
		.clk_25(clk_25),
		.clk_sdr(clk_sdr),
		.CLK14745600(clk_14m),
		.clk_mpu(clk_mpu),
		.clk_cpu(clk_cpu),
		.clk_en_opl2(cen_opl2),
		.clk_en_44100(cen_44100),
		.clk_dsp(clk_dsp),

		.fake286(1'b1),
		.adlibhide(1'b0),
		.cpu_speed(5'd0),
		.waitstates(8'd50),

		.sdr_n_CS_WE_RAS_CAS({O_sdram_cs_n, O_sdram_wen_n, O_sdram_ras_n, O_sdram_cas_n}),
		.sdr_BA(O_sdram_ba),
		.sdr_ADDR(sdr_addr),
		.sdr_DATA(IO_sdram_dq[15:0]),
		.sdr_DQM(sdr_dqm),

		.VGA_R(vga_r),
		.VGA_G(vga_g),
		.VGA_B(vga_b),
		.frame_on(),
		.VGA_HSYNC(vga_hs),
		.VGA_VSYNC(vga_vs),
		.VGA_BLANK(vga_blank),
		.VGA_VBLANK(),

		.BTN_RESET(rst_s[1]),
		.BTN_NMI(1'b0),
		.LED(led_full),

		.RS232_DCE_RXD(1'b1),
		.RS232_DCE_TXD(),
		.RS232_EXT_RXD(uart_rx),
		.RS232_EXT_TXD(uart_tx),
		.RS232_HOST_RXD(1'b1),
		.RS232_HOST_TXD(),
		.RS232_HOST_RST(),
		.MPU_RX(midi_rx),
		.MPU_TX(midi_tx),

		.SD_n_CS(sd_cs_n),
		.SD_DI(sd_mosi),
		.SD_CK(sd_sck),
		.SD_DO(sd_miso),

		.CDDA_L(16'd0),
		.CDDA_R(16'd0),

		.AUD_L(aud_l),
		.AUD_R(aud_r),
		.LAUDIO(),
		.RAUDIO(),

		.PS2_CLK1_I(ps2_kbd_clk),
		.PS2_CLK1_O(kbd_clk_o),
		.PS2_CLK2_I(ps2_mouse_clk),
		.PS2_CLK2_O(ms_clk_o),
		.PS2_DATA1_I(ps2_kbd_dat),
		.PS2_DATA1_O(kbd_dat_o),
		.PS2_DATA2_I(ps2_mouse_dat),
		.PS2_DATA2_O(ms_dat_o),

		.GPIO_IN(8'hff),
		.GPIO_OUT(),
		.GPIO_OE(),
		.GPIO_WR(),

		.IDE_DAT_O(),
		.IDE_DAT_I(16'd0),
		.IDE_A(),
		.IDE_WE(),
		.IDE_CS(),
		.IDE_INT(2'b00),

		.I2C_SCL(),
		.I2C_SDA(),

		.BIOS_ADDR(14'd0),
		.BIOS_DIN(16'd0),
		.BIOS_WR(1'b0),
		.BIOS_REQ()
	);
endmodule
