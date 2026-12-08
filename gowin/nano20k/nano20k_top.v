// JSJ-DOSPGA board top for the Tang Nano 20K: Next186 SoC with HDMI (DVI)
// video, the in-package SDRAM, BIOS from block RAM and the microSD slot.
//
// Clocks (27 MHz oscillator):
//   mpll  CPU + SDRAM clock, and CLKOUTP (phase-shifted) to the SDRAM clock
//         pin at the centre of the window gowin/sdram_test measured for that
//         frequency. Default: one 40.5 MHz clock (27 * 3 / 2) for the CPU and
//         the SDRAM side, so STA times every CPU<->memory path. SLOW=1: SDRAM
//         54 MHz with the CPU at 27 from CLKDIV /2 (MiST-style 2:1 split).
//   vpll  126 MHz DVI serial, /5 = 25.2 MHz pixel (SoC clk_25),
//         CLKOUTD3 /3.5 = 48 MHz USB, also the MPU-401 UART baud clock
// The part has only two rPLLs, so there is no RS232 clock (and no COM1).
// MiST runs the CPU at 50 MHz with SDRAM at 100.
// The SoC's clk_25 is 25.2 MHz here, so its RTC runs 0.8% fast.
//
// BIOS: MiST streams the 16K BIOS into SDRAM over BIOS_WR while holding
// the CPU in reset; the SD bootstrap in the cache then finds it in RAM.
// bios_loader does the same from a block-RAM copy of
// 186Code/BIOS/BIOS_Next186.com.
//
// Not wired yet: keyboard/mouse (PS/2 lines idle), audio (amp kept off),
// serial ports, joystick.
//
// Copyright (C) 2026 JSJ Designs LLC. GPLv3.

module nano20k_top (
	inout usb_dp, usb_dn, // header FPGA27 D+, FPGA28 D-
	input         clk_27,
	input         key_s1,		// reset, pressed = high
	input         key_s2,		// debug: toggle the bus-trace screen, pressed = high
	output  [5:0] led,

	output        tmds_clk_p,
	output        tmds_clk_n,
	output  [2:0] tmds_d_p,
	output  [2:0] tmds_d_n,

	output        sd_clk,
	output        sd_cmd,		// SPI MOSI
	input         sd_dat0,		// SPI MISO
	output        sd_dat3,		// SPI CS

	output        i2s_bclk, i2s_lrclk, i2s_din,
	output        pa_en,		// MAX98357A enable (off for now)
	output        uart_tx,		// to the BL616 USB serial port (debug telemetry)
	input         uart_rx,		// from it: trace trigger / restart commands

	output        O_sdram_clk,
	output        O_sdram_cke,
	output        O_sdram_cs_n,
	output        O_sdram_cas_n,
	output        O_sdram_ras_n,
	output        O_sdram_wen_n,
	inout  [31:0] IO_sdram_dq,
	output [10:0] O_sdram_addr,
	output  [1:0] O_sdram_ba,
	output  [3:0] O_sdram_dqm
`ifdef GW_TL_SHELL
	,
	// GW_JTAG pads for the tangLoader shell: names fixed, no .cst entries
	input         tck_pad_i,
	input         tms_pad_i,
	input         tdi_pad_i,
	output        tdo_pad_o
`endif
);
	// Clock configs (board results 2026-11-12):
	//   split 81 / 40.5 (CPU = CLKDIV /2): fails, placement-dependently, while
	//     STA passes - the CPU<->SDRAM crossings are untimed and Gowin can't
	//     model the divider latency to time them
	//   split 81 / 20.25 and 54 / 27: boot
	// Default: single 40.5 MHz clock for CPU and SDRAM (no crossing, all
	// timed). SLOW=1 (gowin/nano20k/run.sh): split 54 / 27.
`ifdef GW_SLOW
	localparam CPU_KHZ = 27000;
	localparam [5:0] M_IDIV  = 0, M_FBDIV = 1;	// 27 * 2 = 54 MHz SDRAM
	localparam [6:0] M_ODIV  = 16;		// VCO 864
	localparam [3:0] M_PSDA  = 4'd11;	// 247.5 deg: centre of steps 9-14 at 54 MHz
	localparam [7:0] WAITST  = 8'd27;
`elsif GW_DIAG37125
	// Diagnostic only: same P/W checker and cache RTL, with timing headroom.
	// 27 / 8 * 11 = 37.125 MHz; VCO 594 MHz, PFD 3.375 MHz.
	localparam CPU_KHZ = 37125;
	localparam [5:0] M_IDIV = 7, M_FBDIV = 10;
	localparam [6:0] M_ODIV = 16;
	localparam [3:0] M_PSDA = 4'd12; // clock lead 6.734 ns, no phase sweep
	localparam [7:0] WAITST = 8'd37;
`else
	localparam CPU_KHZ = 40500;
	localparam [5:0] M_IDIV  = 1, M_FBDIV = 2;	// 27 * 3 / 2 = 40.5 MHz
	localparam [6:0] M_ODIV  = 16;		// VCO 648
	localparam [3:0] M_PSDA  = 4'd12;	// 270 deg: centre of steps 11-14 at 40.5 MHz
	localparam [7:0] WAITST  = 8'd40;
`endif

	// ---------------- clocks ----------------
	wire sclk, pclk, vlock;
	wire clock_ready;
	wire usb_preclk, clk_usb;
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(2),
		.DYN_FBDIV_SEL("false"), .FBDIV_SEL(55), .DYN_ODIV_SEL("false"), .ODIV_SEL(2),
		.PSDA_SEL("0000"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
		.CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(4), .CLKOUTD_SRC("CLKOUT"),
		.CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) vpll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0),
		.CLKOUT(), .LOCK(vlock), .CLKOUTP(), .CLKOUTD(sclk), .CLKOUTD3(usb_preclk)
	);
	CLKDIV #(.DIV_MODE("5"), .GSREN("false")) pdiv (
		.HCLKIN(sclk), .RESETN(clock_ready), .CALIB(1'b0), .CLKOUT(pclk)
	);

	// Clock-only USB integration: 504/3/3.5 = 48 MHz; video remains 126/5.
	CLKDIV #(.DIV_MODE("3.5"), .GSREN("false")) udiv (
		.HCLKIN(usb_preclk), .RESETN(clock_ready), .CALIB(1'b0), .CLKOUT(clk_usb)
	);
`ifdef GW_USB_PROBE
 wire [7:0] usb_stage,usb_error; wire [63:0] usb_descriptor;
 wire [2:0] pc_kbd_leds;reg [2:0] usb_kbd_leds=0;
 wire usb_mouse_valid,usb_mouse_ready,pc_mouse_valid,pc_mouse_ready;
 wire [23:0] usb_mouse_report,pc_mouse_report;
 wire usb_report_ready,usb_report_valid;wire [63:0] usb_report;
 wire pc_report_ready,pc_report_valid;wire [63:0] pc_report;
 wire usb_success,usb_key_down,usb_mouse_motion,usb_mouse_down; wire [31:0] usb_last_status;
`ifdef GW_USB_STORAGE
 localparam USB_STORAGE=1;
 wire usb_storage_read,usb_storage_write;wire [3:0] usb_storage_addr;
 wire [15:0] usb_storage_wdata,usb_storage_rdata;
 wire usb_clock_ready=locked && !cpu_reset;
`else
 localparam USB_STORAGE=0;
 wire usb_storage_read=0,usb_storage_write=0;wire [3:0] usb_storage_addr=0;
 wire [15:0] usb_storage_wdata=0,usb_storage_rdata;
 wire usb_clock_ready=locked && !cpu_reset;
`endif
 // Reset the host and both ends of every report mailbox together on S1.
 wire usb_reset_active;
 (* async_reg="true" *) reg [1:0] usb_cpu_reset_pipe=2'b11;
 always @(posedge clk_cpu or posedge usb_reset_active)
   if(usb_reset_active)usb_cpu_reset_pipe<=2'b11;
   else usb_cpu_reset_pipe<={usb_cpu_reset_pipe[0],1'b0};
 wire usb_cpu_reset=usb_cpu_reset_pipe[1];
 usb_host_probe #(.STORAGE(USB_STORAGE)) usb_probe(
 .storage_clk(clk_cpu),.storage_read(usb_storage_read),.storage_write(usb_storage_write),
 .storage_addr(usb_storage_addr),.storage_wdata(usb_storage_wdata),.storage_rdata(usb_storage_rdata),.mouse_valid(usb_mouse_valid),.mouse_ready(usb_mouse_ready),.mouse_report(usb_mouse_report),.led_state(usb_kbd_leds),.report_ready(usb_report_ready),.report_valid(usb_report_valid),.report(usb_report),.clk(clk_usb),.locked(usb_clock_ready),.usb_dp(usb_dp),.usb_dn(usb_dn),
 .reset_active(usb_reset_active),.stage(usb_stage),.error(usb_error),.descriptor(usb_descriptor),
 .success(usb_success),.last_status(usb_last_status),.key_down(usb_key_down),.mouse_motion(usb_mouse_motion),.mouse_down(usb_mouse_down));
`else
 assign usb_dp=1'bz;assign usb_dn=1'bz;
`endif
	// MPU-401 UART baud clock: clk_usb itself, with the UART's fixed divisor
	// set to 48 (system MPU_BR_DIV): 48 MHz / (2 * 16 * 48) = 31250 baud
	// exactly, as the old register-made 3 MHz clock with divisor 3 gave. This
	// frees the global clock network the register-made clock took.
	wire clk_mpu = clk_usb;

	wire clk_sdr, clk_cpu, mlock;
`ifdef GW_SLOW
	CLKDIV #(.DIV_MODE("2"), .GSREN("false")) cdiv (
		.HCLKIN(clk_sdr), .RESETN(clock_ready), .CALIB(1'b0), .CLKOUT(clk_cpu)
	);
`else
	assign clk_cpu = clk_sdr;	// one clock: no CPU<->SDRAM crossing
`endif
	// GW_DEBUG single-clock builds: the CPU/SDRAM frequency and the SDRAM
	// clock phase are set at run time over the serial port (uart_cmd F and
	// Q), to measure the layout's real frequency margin. /8 input divider
	// (3.375 MHz PFD), multiplier m = dyn_m: 27 * m / 8 MHz, m = 12 is
	// 40.5 MHz. Gowin's dynamic encoding: divider = 64 - FBDSEL.
	wire [5:0] dyn_m;		// from uart_cmd (pclk domain; the PLL re-locks)
	wire [3:0] dyn_psda;
`ifdef GW_DEBUG
`ifndef GW_SLOW
`ifndef GW_DIAG37125
`define GW_DYN_PLL
`endif
`endif
`endif
`ifdef GW_DYN_PLL
	localparam [5:0] P_IDIV = 7;
	localparam       P_DYNFB = "true";
	wire [5:0] p_fbdsel = 6'd0 - dyn_m;	// 64 - m
	wire [3:0] p_psda = dyn_psda;
`else
	localparam [5:0] P_IDIV = M_IDIV;
	localparam       P_DYNFB = "false";
	wire [5:0] p_fbdsel = 6'd0;
	wire [3:0] p_psda = M_PSDA;
`endif
	rPLL #(
		.FCLKIN("27"), .DYN_IDIV_SEL("false"), .IDIV_SEL(P_IDIV),
		.DYN_FBDIV_SEL(P_DYNFB), .FBDIV_SEL(M_FBDIV), .DYN_ODIV_SEL("false"), .ODIV_SEL(M_ODIV),
		// Phase via the dynamic inputs, as gowin/sdram_test drives them:
		// DUTYDA = PSDA + 8 (mod 16) for 50% duty.
		.PSDA_SEL("0000"), .DYN_DA_EN("true"), .DUTYDA_SEL("1000"),
		.CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
		.CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"),
		.CLKOUTD_BYPASS("false"), .DYN_SDIV_SEL(2), .CLKOUTD_SRC("CLKOUT"),
		.CLKOUTD3_SRC("CLKOUT"), .DEVICE("GW2AR-18C")
	) mpll (
		.CLKIN(clk_27), .CLKFB(1'b0), .RESET(1'b0), .RESET_P(1'b0),
		.FBDSEL(p_fbdsel), .IDSEL(6'd0), .ODSEL(6'd0), .PSDA(p_psda), .DUTYDA(p_psda + 4'd8), .FDLY(4'd0),
		.CLKOUT(clk_sdr), .LOCK(mlock), .CLKOUTP(O_sdram_clk), .CLKOUTD(), .CLKOUTD3()
	);

	// No COM1 UART in these builds (gw_defines.v GW_NO_COM1): no RS232 clock.

	// Qualify both PLLs from the independent reference before releasing dividers.
	tl_pll_qualify qualify(.ref_clk(clk_27), .pll_lock(vlock & mlock), .ready(clock_ready));
	wire locked = clock_ready;
`ifdef GW_USB_PROBE
 reg [2:0] led_sent_cpu=0;
 wire led_changed=pc_kbd_leds!=led_sent_cpu;
 wire led_usb_valid;wire [2:0] led_usb_data;
 always @(posedge clk_cpu)begin
 if(usb_cpu_reset)led_sent_cpu<=0;else if(led_changed)led_sent_cpu<=pc_kbd_leds;
 end
 usb_report_cdc #(.WIDTH(3)) led_cdc(.sclk(clk_cpu),.srst(usb_cpu_reset),
 .valid(led_changed),.data(pc_kbd_leds),.ready(),.dclk(clk_usb),.drst(usb_reset_active),
 .dvalid(led_usb_valid),.ddata(led_usb_data),.dready(1'b1));
 always @(posedge clk_usb)begin
 if(usb_reset_active)usb_kbd_leds<=0;else if(led_usb_valid)usb_kbd_leds<=led_usb_data;
 end
 // CDC outputs (cdc_*) reach the SoC (pc_*) through the tangLoader link when it is built
 wire cdc_mouse_valid,cdc_mouse_ready,cdc_report_valid,cdc_report_ready;wire [63:0] cdc_report;
 wire [23:0] cdc_mouse_report;
 usb_mouse_cdc mouse_cdc(.sclk(clk_usb),.srst(usb_reset_active),.valid(usb_mouse_valid),.data(usb_mouse_report),
 .ready(usb_mouse_ready),.dclk(clk_cpu),.drst(usb_cpu_reset),.dvalid(cdc_mouse_valid),.ddata(cdc_mouse_report),.dready(cdc_mouse_ready));
 usb_report_cdc keyboard_cdc(.sclk(clk_usb),.srst(usb_reset_active),.valid(usb_report_valid),.data(usb_report),
 .ready(usb_report_ready),.dclk(clk_cpu),.drst(usb_cpu_reset),.dvalid(cdc_report_valid),.ddata(cdc_report),.dready(cdc_report_ready));
`endif

	// ---------------- tangLoader link (gowin/rtl/gw_tl_link.v) ----------------
	wire        tl_reset, tl_pause, tl_menu;
	wire  [4:0] tl_level;
	wire [10:0] tl_osd_x;
	wire  [9:0] tl_osd_y;
	wire [15:0] tl_osd_color;
	wire [15:0] tl_diag;	// last OUT 0E0h (memory-test BIOS: 600D pass, 0BAD fail): shell core_info[15:0]
`ifdef GW_TL_SHELL
	gw_tl_link #(.CLK_KHZ(CPU_KHZ)) tl (
		.clk(clk_cpu), .rst(usb_cpu_reset),
		.tck_pad_i(tck_pad_i), .tms_pad_i(tms_pad_i), .tdi_pad_i(tdi_pad_i), .tdo_pad_o(tdo_pad_o),
		.kin_valid(cdc_report_valid), .kin_report(cdc_report), .kin_ready(cdc_report_ready),
		.kout_valid(pc_report_valid), .kout_ready(pc_report_ready), .kout_report(pc_report),
		.min_valid(cdc_mouse_valid), .min_report(cdc_mouse_report), .min_ready(cdc_mouse_ready),
		.mout_valid(pc_mouse_valid), .mout_ready(pc_mouse_ready), .mout_report(pc_mouse_report),
		.pc_reset(tl_reset), .pc_pause(tl_pause), .menu_open(tl_menu), .level(tl_level),
		.pclk(pclk), .osd_x(tl_osd_x), .osd_y(tl_osd_y), .osd_color(tl_osd_color),
		.info({16'h0, tl_diag})
	);
`else
	assign tl_reset = 1'b0, tl_pause = 1'b0, tl_menu = 1'b0, tl_level = 5'd24, tl_osd_color = 16'h0, tl_diag = 16'h0;
`ifdef GW_USB_PROBE
	assign pc_report_valid = cdc_report_valid, pc_report = cdc_report, cdc_report_ready = pc_report_ready;
	assign pc_mouse_valid = cdc_mouse_valid, cdc_mouse_ready = pc_mouse_ready, pc_mouse_report = cdc_mouse_report;
`endif
`endif

	// ---------------- resets ----------------
	wire vrst, mrst, crst;
	tl_domain_reset #(.HOLD_CYCLES(256)) reset_video(
		.clk(pclk), .async_reset(!clock_ready), .reset(vrst));
	tl_domain_reset #(.HOLD_CYCLES(256)) reset_memory(
		.clk(clk_sdr), .async_reset(!clock_ready), .reset(mrst));
	tl_domain_reset #(.HOLD_CYCLES(256)) reset_cpu(
		.clk(clk_cpu), .async_reset(!clock_ready), .reset(crst));

	// ---------------- BIOS loader (clk_sdr) ----------------
	wire [13:0] bios_addr;
	wire [15:0] bios_din;
	wire        bios_wr, bios_req, bios_loaded, bios_clr;
	wire  [4:0] bios_addr_x;
`ifdef GW_DEBUG
`ifdef SIM_NO_RAM_CLEAR		// simulation: its SDRAM model starts at zero
	localparam CLR_WORDS = 0;
`else
	localparam CLR_WORDS = 393216;	// 768 KB: 0000:0000-BFFF:FFFF
`endif
`else
	localparam CLR_WORDS = 0;
`endif
	bios_loader #(.CLR_WORDS(CLR_WORDS)) bl (
		.clk(clk_sdr), .rst(mrst),
		.bios_addr(bios_addr), .bios_din(bios_din), .bios_wr(bios_wr),
		.bios_req(bios_req), .loaded(bios_loaded), .clr(bios_clr), .bios_addr_x(bios_addr_x)
	);

	// CPU reset: until the BIOS is in RAM, while S1 is held, and on an R
	// command over the serial port (GW_DEBUG, pclk domain)
	wire      cmd_rst;
	reg [2:0] key_s = 0, loaded_s = 0, cmd_s = 0;
	reg       cpu_reset = 1;
	always @(posedge clk_cpu or posedge crst) begin
		if (crst) begin
			key_s <= 0; loaded_s <= 0; cmd_s <= 0; cpu_reset <= 1;
		end else begin
			key_s    <= {key_s[1:0], key_s1};
			loaded_s <= {loaded_s[1:0], bios_loaded};
			cmd_s    <= {cmd_s[1:0], cmd_rst};
			cpu_reset <= key_s[2] | ~loaded_s[2] | ~locked | cmd_s[2] | tl_reset;
		end
	end

	// ---------------- clock enables (as mist/Next186_MiST.sv) ----------------
	reg        cen_opl2 = 0;
	reg [15:0] cen_opl2_cnt = 0;
	wire [15:0] cen_opl2_cnt_next = cen_opl2_cnt + 16'd358;
	always @(posedge clk_cpu) begin
		cen_opl2 <= 0;
		cen_opl2_cnt <= cen_opl2_cnt_next;
		if (cen_opl2_cnt_next >= (CPU_KHZ / 10)) begin	// 358/(CPU_KHZ/10) * CPU clock = 3.58 MHz
			cen_opl2 <= 1;
			cen_opl2_cnt <= cen_opl2_cnt_next - (CPU_KHZ / 10);
		end
	end

	reg        cen_44100 = 0;
	reg [31:0] cen_44100_cnt = 0;
	wire [31:0] cen_44100_cnt_next = cen_44100_cnt + 16'd44100;
	always @(posedge clk_cpu) begin
		cen_44100 <= 0;
		cen_44100_cnt <= cen_44100_cnt_next;
		if (cen_44100_cnt_next >= (CPU_KHZ * 1000)) begin
			cen_44100 <= 1;
			cen_44100_cnt <= cen_44100_cnt_next - (CPU_KHZ * 1000);
		end
	end

	// ---------------- SoC ----------------
	assign O_sdram_cke = 1'b1;

	wire [15:0] audio_l, audio_r;
	wire [1:0] audio_shift;	// output gain, port 00ECh
	wire [5:0] vga_r, vga_g, vga_b;
	wire       vga_hs, vga_vs, vga_blank, vga_vblank;
	wire [7:0] soc_led;
	wire       sd_cs_n, sd_mosi, sd_sck;
	wire [15:0] dbg_port, dbg_data;
	wire  [7:0] dbg_outs;
	wire [20:0] dbg_addr;
	wire        dbg_fifostart;
	wire        dbg_cpu_ce, dbg_mem_ce, dbg_mreq, dbg_iorq, dbg_wr;
	wire  [3:0] dbg_wmask;
	wire [31:0] dbg_din, dbg_dout;
	wire [15:0] dbg_port_addr, dbg_cpu_dout;
	wire  [2:0] dbg_cstate;
	wire        dbg_cenb, dbg_cache_ce;
	wire [23:0] dbg_cvec;
	wire [24:0] dbg_cmaddr;
	wire  [6:0] dbg_sdr;
	wire [15:0] dbg_port_in;
	wire [55:0] dbg_dvec;
`ifdef GW_WBCHECK	// write-back -> refill checker (gowin/rtl/gw_wbcheck.v): LED 4 and the debug strip
	wire        wbc_mis, wbc_cleared;
 wire wbc_report_ready; wire [191:0] wbc_report; wire [127:0] wbc_wr_report;
`ifdef GW_WBPATH
 wire wpath_ready;wire [255:0]wpath_report;
`endif
	wire  [9:0] wbc_mis_line;
	wire [23:0] wbc_n_wb, wbc_n_cmp, wbc_n_mis, wbc_n_noref, wbc_n_inv, wbc_n_bad;
`endif
	wire [10:0] scr_addr;
	wire [15:0] scr_q;

	system #(.AUDIO_CPU_HZ(CPU_KHZ*1000), .MPU_BR_DIV(48)) sys_inst (
		.clk_25(pclk),
		.clk_sdr(clk_sdr),
		.CLK14745600(1'b0),
		.clk_mpu(clk_mpu),
		.clk_cpu(clk_cpu),
		.clk_en_opl2(cen_opl2),
		.clk_en_44100(cen_44100),
		.clk_dsp(clk_cpu),

		.fake286(1'b1),
		.adlibhide(1'b0),
		.cpu_speed(5'd0),
		.waitstates(WAITST),	// MiST uses 50 at 50 MHz: ~1 us ISA wait for Adlib

		.sdr_n_CS_WE_RAS_CAS({O_sdram_cs_n, O_sdram_wen_n, O_sdram_ras_n, O_sdram_cas_n}),
		.sdr_BA(O_sdram_ba),
		.sdr_ADDR(O_sdram_addr),
		.sdr_DATA(IO_sdram_dq),
		.sdr_DQM(O_sdram_dqm),

		.VGA_R(vga_r),
		.VGA_G(vga_g),
		.VGA_B(vga_b),
		.frame_on(),
		.VGA_HSYNC(vga_hs),
		.VGA_VSYNC(vga_vs),
		.VGA_BLANK(vga_blank),
		.VGA_VBLANK(vga_vblank),

		.BTN_RESET(cpu_reset),
		.BTN_NMI(1'b0),
		.LED(soc_led),

		.RS232_DCE_RXD(1'b1),
		.RS232_DCE_TXD(),
		.RS232_EXT_RXD(1'b1),
		.RS232_EXT_TXD(),
		.RS232_HOST_RXD(1'b1),
		.RS232_HOST_TXD(),
		.RS232_HOST_RST(),
		.MPU_RX(1'b1),
		.MPU_TX(),

		.SD_n_CS(sd_cs_n),
		.SD_DI(sd_mosi),
		.SD_CK(sd_sck),
		.SD_DO(sd_dat0),

		.CDDA_L(16'd0),
		.CDDA_R(16'd0),

		.AUD_L(),
		.AUD_R(),
		.LAUDIO(audio_l),
		.RAUDIO(audio_r),
		.AUDIO_SHIFT(audio_shift),
`ifdef GW_TL_SHELL
		.CPU_PAUSE(tl_pause), .DIAG_E0(tl_diag),
`endif

`ifdef GW_USB_STORAGE
 .usb_storage_read(usb_storage_read),.usb_storage_write(usb_storage_write),
 .usb_storage_addr(usb_storage_addr),.usb_storage_wdata(usb_storage_wdata),.usb_storage_rdata(usb_storage_rdata),
`endif
`ifdef GW_USB_PROBE
 .usb_mouse_report(pc_mouse_report),.usb_mouse_valid(pc_mouse_valid),.usb_mouse_ready(pc_mouse_ready),
 .usb_kbd_report(pc_report),.usb_kbd_valid(pc_report_valid),.usb_kbd_ready(pc_report_ready),.usb_kbd_leds(pc_kbd_leds),
`endif
		.PS2_CLK1_I(1'b1),
		.PS2_CLK1_O(),
		.PS2_CLK2_I(1'b1),
		.PS2_CLK2_O(),
		.PS2_DATA1_I(1'b1),
		.PS2_DATA1_O(),
		.PS2_DATA2_I(1'b1),
		.PS2_DATA2_O(),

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

		.BIOS_ADDR(bios_addr),
		.BIOS_DIN(bios_din),
		.BIOS_WR(bios_wr),
		.BIOS_REQ(bios_req)
`ifdef GW_WBCHECK
		,.wbc_mis(wbc_mis), .wbc_cleared(wbc_cleared), .wbc_mis_line(wbc_mis_line),
		 .wbc_n_wb(wbc_n_wb), .wbc_n_cmp(wbc_n_cmp), .wbc_n_mis(wbc_n_mis), .wbc_n_noref(wbc_n_noref),
		 .wbc_n_inv(wbc_n_inv), .wbc_n_bad(wbc_n_bad),
 .wbc_report_ready(wbc_report_ready), .wbc_report(wbc_report), .wbc_wr_report(wbc_wr_report)
`ifdef GW_WBPATH
 ,.wpath_ready(wpath_ready),.wpath_report(wpath_report)
`endif
`endif
`ifdef GW_DEBUG
		,.BIOS_CLR(bios_clr), .BIOS_ADDR_X(bios_addr_x),
		 .dbg_port(dbg_port), .dbg_data(dbg_data), .dbg_outs(dbg_outs), .dbg_addr(dbg_addr),
		 .dbg_fifostart(dbg_fifostart),
		 .dbg_cpu_ce(dbg_cpu_ce), .dbg_mem_ce(dbg_mem_ce), .dbg_wmask(dbg_wmask), .dbg_mreq(dbg_mreq), .dbg_iorq(dbg_iorq), .dbg_wr(dbg_wr),
		 .dbg_din(dbg_din), .dbg_dout(dbg_dout), .dbg_port_addr(dbg_port_addr), .dbg_cpu_dout(dbg_cpu_dout),
		 .dbg_cstate(dbg_cstate), .dbg_cenb(dbg_cenb), .dbg_cache_ce(dbg_cache_ce),
		 .dbg_cvec(dbg_cvec), .dbg_cmaddr(dbg_cmaddr), .dbg_sdr(dbg_sdr), .dbg_port_in(dbg_port_in), .dbg_dvec(dbg_dvec),
		 .dbg_scr_addr(scr_addr), .dbg_scr_q(scr_q)
`endif
	);

	assign sd_clk  = sd_sck;
	assign sd_cmd  = sd_mosi;
	assign sd_dat3 = sd_cs_n;
	assign pa_en   = 1'b0; // onboard amplifier stays disabled
`ifdef GW_AUDIO_TONE
    gw_audio_tone audio_test(.clk(sclk),.locked(clock_ready),
        .bclk(i2s_bclk),.lrclk(i2s_lrclk),.data(i2s_din));
`elsif GW_AUDIO_PCM
    gw_audio_pcm #(.CPU_HZ(CPU_KHZ*1000)) audio_output(.clk_audio(sclk),.locked(clock_ready),
        .clk_cpu(clk_cpu),.cpu_reset(cpu_reset),
        .left_unsigned(audio_l),.right_unsigned(audio_r),.gain_shift(audio_shift),
        .level(tl_level),.pause(tl_pause),
        .bclk(i2s_bclk),.lrclk(i2s_lrclk),.data(i2s_din));
`else
    assign i2s_bclk=0, i2s_lrclk=0, i2s_din=0;
`endif

	// ---------------- video: SoC VGA (clk_25 domain) -> DVI ----------------
	// Sync polarity: the SoC doesn't model the misc-output polarity bits, so
	// follow the VGA convention by frame height: 400 lines H- V+, else H- V-
	// (the LCD accepted both in gowin/hdmi_test).
	wire       de = ~vga_blank & ~vga_vblank;
	reg        de_d = 0, vs_d = 0;
	reg  [9:0] lines = 0, lines_last = 0;
	always @(posedge pclk) begin
		de_d <= de;
		vs_d <= vga_vs;
		if (de && !de_d) lines <= lines + 1'd1;
		if (vga_vs && !vs_d) begin
			lines_last <= lines;
			lines <= 0;
		end
	end
	wire v_pos = lines_last == 10'd400;

	wire [23:0] soc_rgb = {vga_r, vga_r[5:4], vga_g, vga_g[5:4], vga_b, vga_b[5:4]};

	// status for the LEDs and the debug strip (pclk)
	reg [2:0] st_p;
	always @(posedge pclk) st_p <= {locked, bios_loaded, ~cpu_reset};

	// ---- fallback picture ----
	// The SoC's VGA timing only runs once its line FIFO has filled from
	// SDRAM, so a stalled memory path means no sync at all. If no SoC vsync
	// has been seen for ~83 ms, the board shows its own 640x480@60 frame
	// (dark blue, cyan marker) with the debug strip, so status is visible in
	// every failure mode. SoC video takes over again as soon as it runs.
	reg  [9:0] fh = 0, fv = 0;
	always @(posedge pclk)
		if (fh == 10'd799) begin
			fh <= 0;
			fv <= fv == 10'd524 ? 10'd0 : fv + 1'd1;
		end else fh <= fh + 1'd1;
	wire f_de = fh < 10'd640 && fv < 10'd480;
	wire f_hs = ~(fh >= 10'd656 && fh < 10'd752);
	wire f_vs = ~(fv >= 10'd490 && fv < 10'd492);

	reg [21:0] alive_cnt = 22'h3fffff;
	always @(posedge pclk)
		if (vga_vs && !vs_d) alive_cnt <= 0;
		else if (!alive_cnt[21]) alive_cnt <= alive_cnt + 1'd1;
	wire use_soc = !alive_cnt[21];

	// ---- on-screen debug strip (GW_HUD, off by default; see gw_defines.v) ----
	// Bottom 16 lines of whichever picture is showing:
	//   row 1: last OUT port (16 bits) | OUT count (8) | status (4):
	//          PLLs locked, BIOS loaded, CPU running, FifoStart
	//   row 2: last OUT data (16) | CPU memory-bus address (21, padded to 24)
	// Each bit is a block, white = 1, grey = 0, MSB first, 4 per group
	// (one hex digit). Marker square at (16,16): magenta = SoC picture,
	// cyan = fallback picture.
	reg  [9:0] ox = 0, oy = 0;
	reg        de_p = 0, vs_p = 0;
	reg [15:0] h_port, h_data;
	reg  [7:0] h_outs;
	reg [20:0] h_addr;
	reg  [3:0] h_stat;
	reg  [2:0] fifo_s = 0;
	always @(posedge pclk) begin
		de_p <= de;
		vs_p <= vga_vs;
		fifo_s <= {fifo_s[1:0], dbg_fifostart};
		ox <= de ? ox + 1'd1 : 10'd0;
		if (vga_vs && !vs_p) oy <= 0;
		else if (!de && de_p) oy <= oy + 1'd1;
		// sample once per frame; a torn value shows for one frame at most
		if (use_soc ? (vga_vs && !vs_p) : (fh == 0 && fv == 0)) begin
`ifdef GW_WBCHECK
			// row 1: refills compared [15:0] | refills without reference [7:0] |
			//        {mismatch, table cleared, any anomaly, any non-cache write}
			// row 2: write-backs recorded [15:0] | first-mismatch line [9:0], mismatches [10:0]
			h_port <= wbc_n_cmp[15:0]; h_outs <= wbc_n_noref[7:0];
			h_stat <= {wbc_mis, wbc_cleared, |wbc_n_bad, |wbc_n_inv};
			h_data <= wbc_n_wb[15:0]; h_addr <= {wbc_mis_line, wbc_n_mis[10:0]};
`else
			h_port <= dbg_port; h_data <= dbg_data; h_outs <= dbg_outs; h_addr <= dbg_addr;
			h_stat <= {st_p, fifo_s[2]};
`endif
		end
	end
	wire [9:0] px    = use_soc ? ox : fh;
	wire [9:0] py    = use_soc ? oy : fv;
	wire [9:0] vis   = !use_soc ? 10'd480 : lines_last >= 10'd200 ? lines_last : 10'd400;
	wire [9:0] hy    = py - (vis - 10'd16);		// 0..15 inside the strip
	wire       in_hy = py >= vis - 10'd16 && py < vis;
	wire [9:0] hx    = px - 10'd8;
	wire [9:0] grp   = hx / 52;			// 4 blocks of 12 px + 4 px gap
	wire [9:0] gpos  = hx % 52;
	wire [9:0] blk_j = gpos / 12;
	wire       in_blk = px >= 8 && gpos < 48 && (gpos % 12) < 10 && hy[2:0] >= 1 && hy[2:0] <= 6;
	wire       row2  = hy[3];
	wire [23:0] h_addr24 = {3'b000, h_addr};	// (indexing a concatenation isn't legal Verilog)
	reg        bit_v, bit_on;
	always @(*) begin
		bit_on = 0; bit_v = 0;
		if (grp < 4) begin			// 16-bit field
			bit_on = 1;
			bit_v  = row2 ? h_data[15 - (grp * 4 + blk_j)] : h_port[15 - (grp * 4 + blk_j)];
		end else if (!row2 && grp >= 5 && grp < 7) begin	// OUT count
			bit_on = 1;
			bit_v  = h_outs[7 - ((grp - 5) * 4 + blk_j)];
		end else if (!row2 && grp == 8) begin		// status
			bit_on = 1;
			bit_v  = h_stat[3 - blk_j];
		end else if (row2 && grp >= 5 && grp < 11) begin	// address, 24 bits shown
			bit_on = (grp - 5) * 4 + blk_j >= 3;
			bit_v  = h_addr24[23 - ((grp - 5) * 4 + blk_j)];
		end
	end
	`ifdef GW_WBCHECK
 // Stable bundled report: wait for ready through two flops, then latch once.
 reg [1:0] report_sync=0;
 reg report_latched=0;
 reg [319:0] report_pixels=0;
 always @(posedge pclk) begin
  report_sync <= {report_sync[0],wbc_report_ready};
  if(report_sync[1] && !report_latched) begin
   report_pixels<={wbc_report,wbc_wr_report}; report_latched<=1;
  end
 end
 wire report_on=report_latched && px>=16 && px<216 && py>=vis-96 && py<vis-16;
 wire report_pixel;
 gw_fail_hex #(.ROWS(5)) report_hex(.x(px-10'd16), .y(py-(vis-10'd96)), .data(report_pixels), .pixel(report_pixel));
`else
 wire report_on=0, report_pixel=0;
`endif
`ifdef GW_WBPATH
 reg [1:0] path_sync=0;reg path_latched=0;reg [255:0] path_pixels=0;
 always @(posedge pclk)begin
  path_sync<={path_sync[0],wpath_ready};
  if(path_sync[1] && !path_latched)begin path_pixels<=wpath_report;path_latched<=1;end
 end
 wire path_on=path_latched && px>=232 && px<432 && py>=vis-96 && py<vis-32;
 wire path_pixel;
 gw_fail_hex #(.ROWS(4)) path_hex(.x(px-10'd232),.y(py-(vis-10'd96)),.data(path_pixels),.pixel(path_pixel));
`else
 wire path_on=0,path_pixel=0;
`endif
 wire marker = px >= 16 && px < 32 && py >= 16 && py < 32;
	wire [23:0] hud_rgb = path_on ? (path_pixel ? 24'h00ffff : 24'h000000) : report_on ? (report_pixel ? 24'hffff00 : 24'h000000) : marker ? (use_soc ? 24'hff00ff : 24'h00ffff) :
	                      (in_blk && bit_on) ? (bit_v ? 24'hffffff : 24'h505050) : 24'h000000;
`ifdef GW_NO_HUD	// Keep checker/LED active while bypassing all automatic overlays.
	wire hud = 1'b0;
`elsif GW_WBCHECK	// the strip shows the checker unless explicitly disabled
	wire hud = path_on || report_on || marker || in_hy;
`elsif GW_HUD	// (gowin/rtl/gw_defines.v: off by default)
	wire hud = marker || in_hy;
`else
	wire hud = 1'b0;
`endif

	// ---- bus trace (GW_DEBUG): S2 steps normal -> trace pages 0-3 -> normal ----
	wire [23:0] tr_rgb;
	wire        tr_frozen;
	reg   [2:0] tr_mode = 0;	// 0 = normal picture, 1-4 = trace page 0-3
	wire        show_tr = tr_mode != 0;
`ifdef GW_DEBUG
`ifndef GW_MINIMAL
`define GW_TRACE_ACTIVE
`endif
`endif
`ifdef GW_TRACE_ACTIVE
	wire        dump_sel;
	wire  [9:0] dump_addr, tr_trig_idx, tr_wptr;
	wire [59:0] dump_q;
	// cache controller health: sticky once STATE leaves the five states its
	// case statement handles, or ce is high outside state 0 (neither can
	// happen in the RTL). Cleared by CPU reset.
	reg         c_bad = 0;
	always @(posedge clk_cpu)
		if (cpu_reset) c_bad <= 0;
		else if (!(dbg_cstate == 3'b000 || dbg_cstate == 3'b011 || dbg_cstate == 3'b111 ||
		           dbg_cstate == 3'b100 || dbg_cstate == 3'b101) || (dbg_cache_ce && dbg_cstate != 3'b000))
			c_bad <= 1;
	// trigger set over the serial port; held static for the whole ~1 ms
	// reset in which bus_trace samples it (false path in nano20k.sdc)
	wire        rt_match;
	wire [15:0] rt_port, rt_data, rt_count;
	wire [10:0] rt_post;
	wire        rt_bad, rt_cyc, rt_mem, rt_in;
	wire [15:0] rt_inport;
	wire        rt_time, rt_dsel, rt_wm, scr_tog;
	wire [15:0] rt_wdata;
	wire [11:0] rt_tmr;
	wire [19:0] rt_maddr;
	uart_cmd #(.PSDA(M_PSDA)) uc (
		.clk(pclk), .rx(uart_rx), .trig_match(rt_match), .trig_port(rt_port),
		.trig_data(rt_data), .trig_count(rt_count), .trig_post(rt_post), .trig_bad(rt_bad), .trig_cyc(rt_cyc), .trig_mem(rt_mem), .trig_maddr(rt_maddr), .trig_in(rt_in), .trig_inport(rt_inport), .trig_time(rt_time), .trig_tmr(rt_tmr), .trig_dsel(rt_dsel), .trig_wm(rt_wm), .trig_wdata(rt_wdata), .scr_tog(scr_tog),
		.pll_m(dyn_m), .pll_psda(dyn_psda), .cpu_rst(cmd_rst)
	);
	bus_trace #(.TRIG_OUT(20)) tr (	// early: the worst failing layout hung before OUT #40
		.clk_cpu(clk_cpu), .rst(cpu_reset), .cpu_ce(dbg_cpu_ce), .mem_ce(dbg_mem_ce), .mreq(dbg_mreq), .iorq(dbg_iorq),
		.wr(dbg_wr), .wmask(dbg_wmask), .addr(dbg_addr), .din(dbg_din), .dout(dbg_dout), .port(dbg_port_addr),
		.iodout(dbg_cpu_dout), .iodin(dbg_port_in), .frozen(tr_frozen),
		.mflags({c_bad, dbg_cenb}),
		.use_rt(1'b1), .rt_match(rt_match), .rt_port(rt_port), .rt_data(rt_data), .rt_count(rt_count), .rt_post(rt_post),
		.rt_bad(rt_bad), .rt_cyc(rt_cyc), .bad(c_bad),
		// cycle-mode entry (type 1): see dbg_cvec in rtl/cache_controller.sv
		.cyc_vec(rt_dsel ? dbg_dvec : {dbg_cvec, dbg_sdr, dbg_cmaddr}),
		.rt_wm(rt_wm), .rt_wdata(rt_wdata),
		.rt_mem(rt_mem), .rt_maddr(rt_maddr), .rt_in(rt_in), .rt_inport(rt_inport), .rt_time(rt_time), .rt_tmr(rt_tmr),
		.pclk(pclk), .px(fh), .py(fv), .page(tr_mode[1:0] - 2'd1), .rgb(tr_rgb),
		.dump_sel(dump_sel), .dump_addr(dump_addr), .dump_q(dump_q),
		.trig_idx_o(tr_trig_idx), .wptr_o(tr_wptr)
	);
	// video telemetry: SoC vsyncs, lines and non-black SoC pixels per frame
	reg [15:0] v_count = 0;
	reg [19:0] v_nb = 0, v_nb_last = 0;
	always @(posedge pclk) begin
		if (de && soc_rgb != 24'h0) v_nb <= v_nb + 1'd1;
		if (vga_vs && !vs_d) begin
			v_count <= v_count + 1'd1;
			v_nb_last <= v_nb;
			v_nb <= 0;
		end
	end

	// telemetry over USB serial (read with gowin/tools/board_trace.py)
	reg [2:0] frz_p = 0, c_bad_p = 0;
	reg [2:0] cst_p = 0;	// may tear while changing; read it when stuck
	always @(posedge pclk) begin
		frz_p <= {frz_p[1:0], tr_frozen};
		c_bad_p <= {c_bad_p[1:0], c_bad};
		cst_p <= dbg_cstate;
	end
	uart_dump ud (
		.clk(pclk), .tx(uart_tx),
		.st(h_stat), .outs(h_outs), .port(h_port), .data(h_data), .addr({3'b000, h_addr}),
		.v_count(v_count), .v_lines(lines_last), .v_nonblack(v_nb_last), .v_soc(use_soc), .c_state({c_bad_p[2], cst_p}),
		.scr_tog(scr_tog), .scr_addr(scr_addr), .scr_q(scr_q),
		.frozen(frz_p[2]), .trig_idx(tr_trig_idx), .wptr(tr_wptr),
		.dump_sel(dump_sel), .dump_addr(dump_addr), .dump_q(dump_q)
	);
`else
	assign tr_rgb = 0;
	assign tr_frozen = 0;
	assign uart_tx = 1'b1;
	assign cmd_rst = 1'b0;
	assign dyn_m = 6'd12;
	assign dyn_psda = M_PSDA;
`endif
`ifdef GW_TRACE_ACTIVE
`define GW_VIDEO_BUTTON
`endif
`ifdef GW_VIDEO_PATTERN
`define GW_VIDEO_BUTTON
`endif
`ifdef GW_VIDEO_BUTTON
	reg  [2:0] k2_s = 0;
	reg [17:0] k2_cnt = 0;
	reg        k2_db = 0, k2_dbq = 0;
	always @(posedge pclk) begin
		k2_s <= {k2_s[1:0], key_s2};
		if (k2_s[2] == k2_db) k2_cnt <= 0;
		else if (&k2_cnt) k2_db <= k2_s[2];	// ~10 ms debounce
		else k2_cnt <= k2_cnt + 1'd1;
		k2_dbq <= k2_db;
		if (k2_db && !k2_dbq) tr_mode <= tr_mode == 3'd4 ? 3'd0 : tr_mode + 1'd1;
	end
`endif
	// Diagnostic: S2 selects DOS, black, white, grey, colour bars. Only RGB
	// changes; all modes retain the SoC's DE/HS/VS and pixel/serial clocks.
`ifdef GW_VIDEO_PATTERN
	wire own = !use_soc;
	reg [9:0] pattern_x = 0;
	always @(posedge pclk)
		if (!de) pattern_x <= 0;
		else pattern_x <= pattern_x + 1'b1;
	wire [23:0] pattern_rgb = tr_mode == 1 ? 24'h000000 :
	                              tr_mode == 2 ? 24'hffffff :
	                              tr_mode == 3 ? 24'h808080 :
	                              {{8{pattern_x[8]}}, {8{pattern_x[7]}}, {8{pattern_x[6]}}};
	wire [23:0] selected_rgb = use_soc ? (show_tr ? pattern_rgb : soc_rgb) : 24'h000030;
`else
	wire own = !use_soc || show_tr;
	wire [23:0] selected_rgb = show_tr ? tr_rgb : hud ? hud_rgb : use_soc ? soc_rgb : 24'h000030;
`endif

	// ---- tangLoader menu window (gw_tl_link / tl_osd): 256 x 224, centred on the
	// SoC picture; colour arrives two pclk after x/y, so x is given two ahead.
	reg  [9:0] tl_yoff = 0;
	reg  [2:0] tl_menu_p = 0;
	always @(posedge pclk) begin
		tl_menu_p <= {tl_menu_p[1:0], tl_menu};
		if (vga_vs && !vs_d) tl_yoff <= vis > 10'd224 ? (vis - 10'd224) >> 1 : 10'd0;
	end
	assign tl_osd_x = {1'b0, px} + 11'd2 - 11'd192;	// (640 - 256) / 2
	assign tl_osd_y = py - tl_yoff;
	wire        tl_dim = use_soc && tl_menu_p[2];
	wire [23:0] tl_osd_rgb = {tl_osd_color[4:0], tl_osd_color[4:2], tl_osd_color[9:5], tl_osd_color[9:7],
	                          tl_osd_color[14:10], tl_osd_color[14:12]};
	wire [23:0] menu_rgb = !tl_dim ? selected_rgb : tl_osd_color[15] ? tl_osd_rgb :
	                       {1'b0, selected_rgb[23:17], 1'b0, selected_rgb[15:9], 1'b0, selected_rgb[7:1]};
`ifdef GW_USB_PROBE
 // Error-only readout: stable bundled context captured after error synchronizes.
 reg [2:0] usb_fault_sync=0;
 reg [39:0] usb_fault_pixels=0;
 always @(posedge pclk) begin
  usb_fault_sync <= {usb_fault_sync[1:0],usb_error!=0};
  if(usb_fault_sync[1] && !usb_fault_sync[2])
   usb_fault_pixels <= {usb_error,usb_last_status};
 end
 // Forty bits, MSB first, eight pixels per bit; sixteen pixels tall.
 wire [9:0] usb_fault_x=px-10'd16;
 wire [5:0] usb_fault_bit=usb_fault_x[8:3];
 wire usb_fault_pixel=usb_fault_bit<40 && usb_fault_pixels[39-usb_fault_bit];
 wire usb_fault_on=usb_fault_sync[2] && px>=16 && px<336 && py>=vis-24 && py<vis-8;
 wire [23:0] final_rgb=usb_fault_on?(usb_fault_x[2:0]==7?24'h000000:usb_fault_pixel?24'hffff00:24'h303030):menu_rgb;
`else
 wire [23:0] final_rgb=menu_rgb;
`endif
	wire o_de = own ? f_de : de;
	reg        de_q = 0, hs_q = 1, vs_q = 1;
	reg [23:0] rgb_q = 0;
	always @(posedge pclk) begin
		de_q  <= o_de;
		hs_q  <= own ? f_hs : ~vga_hs;
		vs_q  <= own ? f_vs : (v_pos ? vga_vs : ~vga_vs);
		rgb_q <= !o_de ? 24'h0 : final_rgb;
	end

	gw_dvi_tx dvi (
		.pclk(pclk), .sclk(sclk), .rst(vrst),
		.de(de_q), .hs(hs_q), .vs(vs_q),
		.r(rgb_q[23:16]), .g(rgb_q[15:8]), .b(rgb_q[7:0]),
		.tmds_clk_p(tmds_clk_p), .tmds_clk_n(tmds_clk_n),
		.tmds_d_p(tmds_d_p), .tmds_d_n(tmds_d_n)
	);

	// ---------------- LEDs (active low) ----------------
	// 0 heartbeat, from clk_usb (48 MHz, video PLL). It used to count the
	//   27 MHz oscillator directly, which cost a global clock network; it now
	//   also stops if the video PLL is not running.
	// 1 PLLs locked, 2 BIOS loaded, 3 CPU out of reset
	// 4 blinks while the SoC's video timing runs (toggles every 32 vsyncs)
	// 5 SDRAM busy (SoC LED[2]; glows dimly with traffic)
	// hb[23] toggles every 2^24 clocks, as before; at 48 MHz the
	// blink is 0.7 s per period instead of 1.2 s.
	reg [23:0] hb = 0;
	always @(posedge clk_usb) hb <= hb + 1'd1;
	reg [5:0] vs_cnt = 0;
	reg       vs_q2 = 0;
	always @(posedge pclk) begin
		vs_q2 <= vga_vs;
		if (vga_vs && !vs_q2) vs_cnt <= vs_cnt + 1'd1;
	end
`ifdef GW_USB_PROBE
 // USB: LED5 ready, LED4 error, LED3 mouse buttons, LED2 keys, LED1 mouse motion.
 assign led=~{usb_success,(usb_error!=0),usb_mouse_down,usb_key_down,usb_mouse_motion,hb[23]};
`elsif GW_WBCHECK // LED4 checker mismatch in checker builds only
	assign led = ~{soc_led[2], wbc_mis, st_p[0], st_p[1], st_p[2], hb[23]};
`else
	assign led = ~{soc_led[2], vs_cnt[5], st_p[0], st_p[1], st_p[2], hb[23]};	// st_p = {locked, loaded, running}
`endif
endmodule

// ---------------------------------------------------------------------------
// BIOS loader: streams bios.hex (8192 x 16, BIOS_Next186.com) into SDRAM
// through the SoC's BIOS_WR port in 32-word blocks, with the same
// handshake as mist/Next186_MiST.sv: hold BIOS_WR until the write burst
// starts; on each BIOS_REQ cycle present the next word (it's registered
// once more inside the SoC) and advance the address; drop BIOS_WR when
// BIOS_REQ falls.
// ---------------------------------------------------------------------------
// GW_DEBUG builds first write zeros over the low CLR_WORDS words of RAM
// (conventional memory and video RAM), through the same BIOS_WR bursts,
// so every run starts from the same memory as the simulation: the SDRAM
// keeps its contents across bitstream reloads. (The simulation's SDRAM
// model starts at zero, so its testbench sets CLR_WORDS = 0.)
module bios_loader #(
	parameter CLR_WORDS = 0		// multiple of 32
) (
	input             clk,
	input             rst,
	output reg [13:0] bios_addr = 0,
	output reg [15:0] bios_din = 0,
	output reg        bios_wr = 0,
	input             bios_req,
	output reg        loaded = 0,
	output reg        clr = (CLR_WORDS != 0),	// clearing phase: bios_addr_x:bios_addr is the word
	output reg  [4:0] bios_addr_x = 0
);
	reg [15:0] rom [0:8191];
`ifndef GW_HEX_BIOS
`define GW_HEX_BIOS "bios.hex"
`endif
	initial $readmemh(`GW_HEX_BIOS, rom);

	// ROM addressed one word ahead on REQ cycles, so rom_q is always the
	// word at bios_addr when it's needed
	reg [15:0] rom_q;
	wire [12:0] raddr = bios_req ? bios_addr[12:0] + 1'd1 : bios_addr[12:0];
	always @(posedge clk) rom_q <= rom[raddr];

	reg       req_d = 0;
	reg [5:0] gap = 0;
	always @(posedge clk) begin
		req_d <= bios_req;
		if (rst) begin
			bios_addr <= 0; bios_addr_x <= 0; bios_wr <= 0; loaded <= 0; gap <= 0;
			clr <= CLR_WORDS != 0;
		end else if (!loaded) begin
			if (bios_req) begin
				bios_din  <= clr ? 16'h0000 : rom_q;
				{bios_addr_x, bios_addr} <= {bios_addr_x, bios_addr} + 1'd1;
			end
			if (req_d && !bios_req) begin
				bios_wr <= 0;
				gap <= 6'd63;
				if (clr) begin
					if ({bios_addr_x, bios_addr} == CLR_WORDS) begin
						clr <= 0; bios_addr_x <= 0; bios_addr <= 0;
					end
				end else if (bios_addr == 14'd8192) loaded <= 1;
			end else if (!bios_wr && gap != 0)
				gap <= gap - 1'd1;
			else if (!bios_wr && !bios_req && !req_d)
				bios_wr <= 1;
		end
	end
endmodule
