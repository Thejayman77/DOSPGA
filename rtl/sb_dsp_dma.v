// Sound Blaster 2.0 DSP (version 2.01) playback subset: 8-bit mono single-cycle,
// auto-init and high-speed DMA, ADPCM 4/2.6/2-bit (with and without reference
// byte, single-cycle and auto-init), timed silence, test register.
// No ADC (direct ADC 20h returns silence), MIDI, or mixer.
// ADPCM tables and decode follow DOSBox-X src/hardware/sblaster.cpp.
module sb_dsp_dma #(parameter CPU_HZ=40500000)(
 input clk,reset,io_wr,io_rd,input[3:0]port_offset,input[7:0]din,
 output reg[7:0]dout,output wire signed[15:0]pcm,output reg unsupported,
 output reg drq, input dma_ack,input[7:0]dma_data,output reg irq
);
 localparam CMD=0,DIRECT=1,TCONST=2,LEN_LO=3,LEN_HI=4,BLOCK_LO=5,BLOCK_HI=6,IDENTIFY=7,TESTREG=8;
 localparam PCM8=2'd0,ADPCM4=2'd1,ADPCM3=2'd2,ADPCM2=2'd3;
 reg[3:0]parser;reg[1:0]skip_bytes;reg reset_held,speaker,active,paused;
 reg[7:0]sample_u,response,tc,len_lo,test_reg;
 reg response_valid,version_tail;
 reg[15:0]left,block_size,pending_size;
 reg auto_mode,exit_auto,pending_single;
 // Playback format, the format/reference/silence chosen by the command whose
 // length bytes are being parsed, and ADPCM decoder state.
 reg[1:0]fmt,cmd_fmt;reg cmd_ref,cmd_silence,silence,hs,haveref;
 reg drain;	// ADPCM block done: play the codes left in the last byte, then stop
 reg[7:0]adpcm_ref,adpcm_scale,shreg;reg[1:0]codes_left;
 // High-speed mode (90h/91h) ignores DSP commands until the block ends (91h)
 // or the DSP is reset (90h), as on a real DSP 2.01.
 wire accept_cmd=io_wr && port_offset==12 && !reset_held && !(hs && active);
 wire command_write=accept_cmd && skip_bytes==0;
 wire single_ready=command_write && parser==LEN_HI && !cmd_silence && cmd_fmt==PCM8;
 wire exit_now=command_write && parser==CMD && din==8'hda;
 wire terminal=dma_ack && drq && left==0;
 reg[25:0]us_phase;
 reg[8:0]sample_wait;
 wire us_tick=us_phase>=CPU_HZ-1000000;
 assign pcm=speaker ? {~sample_u[7],sample_u[6:0],8'b0} : 16'b0;
 // adpcm4_rom: index -> {signed step, scale adjust} (DOSBox-X tables)
 function [15:0] adpcm4_rom(input [5:0] i);
  case(i)
   6'd0:adpcm4_rom={8'h00,8'd0};  // +0
   6'd1:adpcm4_rom={8'h01,8'd0};  // +1
   6'd2:adpcm4_rom={8'h02,8'd0};  // +2
   6'd3:adpcm4_rom={8'h03,8'd0};  // +3
   6'd4:adpcm4_rom={8'h04,8'd0};  // +4
   6'd5:adpcm4_rom={8'h05,8'd16};  // +5
   6'd6:adpcm4_rom={8'h06,8'd16};  // +6
   6'd7:adpcm4_rom={8'h07,8'd16};  // +7
   6'd8:adpcm4_rom={8'h00,8'd0};  // +0
   6'd9:adpcm4_rom={8'hff,8'd0};  // -1
   6'd10:adpcm4_rom={8'hfe,8'd0};  // -2
   6'd11:adpcm4_rom={8'hfd,8'd0};  // -3
   6'd12:adpcm4_rom={8'hfc,8'd0};  // -4
   6'd13:adpcm4_rom={8'hfb,8'd16};  // -5
   6'd14:adpcm4_rom={8'hfa,8'd16};  // -6
   6'd15:adpcm4_rom={8'hf9,8'd16};  // -7
   6'd16:adpcm4_rom={8'h01,8'd240};  // +1
   6'd17:adpcm4_rom={8'h03,8'd0};  // +3
   6'd18:adpcm4_rom={8'h05,8'd0};  // +5
   6'd19:adpcm4_rom={8'h07,8'd0};  // +7
   6'd20:adpcm4_rom={8'h09,8'd0};  // +9
   6'd21:adpcm4_rom={8'h0b,8'd16};  // +11
   6'd22:adpcm4_rom={8'h0d,8'd16};  // +13
   6'd23:adpcm4_rom={8'h0f,8'd16};  // +15
   6'd24:adpcm4_rom={8'hff,8'd240};  // -1
   6'd25:adpcm4_rom={8'hfd,8'd0};  // -3
   6'd26:adpcm4_rom={8'hfb,8'd0};  // -5
   6'd27:adpcm4_rom={8'hf9,8'd0};  // -7
   6'd28:adpcm4_rom={8'hf7,8'd0};  // -9
   6'd29:adpcm4_rom={8'hf5,8'd16};  // -11
   6'd30:adpcm4_rom={8'hf3,8'd16};  // -13
   6'd31:adpcm4_rom={8'hf1,8'd16};  // -15
   6'd32:adpcm4_rom={8'h02,8'd240};  // +2
   6'd33:adpcm4_rom={8'h06,8'd0};  // +6
   6'd34:adpcm4_rom={8'h0a,8'd0};  // +10
   6'd35:adpcm4_rom={8'h0e,8'd0};  // +14
   6'd36:adpcm4_rom={8'h12,8'd0};  // +18
   6'd37:adpcm4_rom={8'h16,8'd16};  // +22
   6'd38:adpcm4_rom={8'h1a,8'd16};  // +26
   6'd39:adpcm4_rom={8'h1e,8'd16};  // +30
   6'd40:adpcm4_rom={8'hfe,8'd240};  // -2
   6'd41:adpcm4_rom={8'hfa,8'd0};  // -6
   6'd42:adpcm4_rom={8'hf6,8'd0};  // -10
   6'd43:adpcm4_rom={8'hf2,8'd0};  // -14
   6'd44:adpcm4_rom={8'hee,8'd0};  // -18
   6'd45:adpcm4_rom={8'hea,8'd16};  // -22
   6'd46:adpcm4_rom={8'he6,8'd16};  // -26
   6'd47:adpcm4_rom={8'he2,8'd16};  // -30
   6'd48:adpcm4_rom={8'h04,8'd240};  // +4
   6'd49:adpcm4_rom={8'h0c,8'd0};  // +12
   6'd50:adpcm4_rom={8'h14,8'd0};  // +20
   6'd51:adpcm4_rom={8'h1c,8'd0};  // +28
   6'd52:adpcm4_rom={8'h24,8'd0};  // +36
   6'd53:adpcm4_rom={8'h2c,8'd0};  // +44
   6'd54:adpcm4_rom={8'h34,8'd0};  // +52
   6'd55:adpcm4_rom={8'h3c,8'd0};  // +60
   6'd56:adpcm4_rom={8'hfc,8'd240};  // -4
   6'd57:adpcm4_rom={8'hf4,8'd0};  // -12
   6'd58:adpcm4_rom={8'hec,8'd0};  // -20
   6'd59:adpcm4_rom={8'he4,8'd0};  // -28
   6'd60:adpcm4_rom={8'hdc,8'd0};  // -36
   6'd61:adpcm4_rom={8'hd4,8'd0};  // -44
   6'd62:adpcm4_rom={8'hcc,8'd0};  // -52
   6'd63:adpcm4_rom={8'hc4,8'd0};  // -60
   default:adpcm4_rom={8'h00,8'd0};
  endcase
 endfunction
 // adpcm3_rom: index -> {signed step, scale adjust} (DOSBox-X tables)
 function [15:0] adpcm3_rom(input [5:0] i);
  case(i)
   6'd0:adpcm3_rom={8'h00,8'd0};  // +0
   6'd1:adpcm3_rom={8'h01,8'd0};  // +1
   6'd2:adpcm3_rom={8'h02,8'd0};  // +2
   6'd3:adpcm3_rom={8'h03,8'd8};  // +3
   6'd4:adpcm3_rom={8'h00,8'd0};  // +0
   6'd5:adpcm3_rom={8'hff,8'd0};  // -1
   6'd6:adpcm3_rom={8'hfe,8'd0};  // -2
   6'd7:adpcm3_rom={8'hfd,8'd8};  // -3
   6'd8:adpcm3_rom={8'h01,8'd248};  // +1
   6'd9:adpcm3_rom={8'h03,8'd0};  // +3
   6'd10:adpcm3_rom={8'h05,8'd0};  // +5
   6'd11:adpcm3_rom={8'h07,8'd8};  // +7
   6'd12:adpcm3_rom={8'hff,8'd248};  // -1
   6'd13:adpcm3_rom={8'hfd,8'd0};  // -3
   6'd14:adpcm3_rom={8'hfb,8'd0};  // -5
   6'd15:adpcm3_rom={8'hf9,8'd8};  // -7
   6'd16:adpcm3_rom={8'h02,8'd248};  // +2
   6'd17:adpcm3_rom={8'h06,8'd0};  // +6
   6'd18:adpcm3_rom={8'h0a,8'd0};  // +10
   6'd19:adpcm3_rom={8'h0e,8'd8};  // +14
   6'd20:adpcm3_rom={8'hfe,8'd248};  // -2
   6'd21:adpcm3_rom={8'hfa,8'd0};  // -6
   6'd22:adpcm3_rom={8'hf6,8'd0};  // -10
   6'd23:adpcm3_rom={8'hf2,8'd8};  // -14
   6'd24:adpcm3_rom={8'h04,8'd248};  // +4
   6'd25:adpcm3_rom={8'h0c,8'd0};  // +12
   6'd26:adpcm3_rom={8'h14,8'd0};  // +20
   6'd27:adpcm3_rom={8'h1c,8'd8};  // +28
   6'd28:adpcm3_rom={8'hfc,8'd248};  // -4
   6'd29:adpcm3_rom={8'hf4,8'd0};  // -12
   6'd30:adpcm3_rom={8'hec,8'd0};  // -20
   6'd31:adpcm3_rom={8'he4,8'd8};  // -28
   6'd32:adpcm3_rom={8'h05,8'd248};  // +5
   6'd33:adpcm3_rom={8'h0f,8'd0};  // +15
   6'd34:adpcm3_rom={8'h19,8'd0};  // +25
   6'd35:adpcm3_rom={8'h23,8'd0};  // +35
   6'd36:adpcm3_rom={8'hfb,8'd248};  // -5
   6'd37:adpcm3_rom={8'hf1,8'd0};  // -15
   6'd38:adpcm3_rom={8'he7,8'd0};  // -25
   6'd39:adpcm3_rom={8'hdd,8'd0};  // -35
   default:adpcm3_rom={8'h00,8'd0};
  endcase
 endfunction
 // adpcm2_rom: index -> {signed step, scale adjust} (DOSBox-X tables)
 function [15:0] adpcm2_rom(input [5:0] i);
  case(i)
   6'd0:adpcm2_rom={8'h00,8'd0};  // +0
   6'd1:adpcm2_rom={8'h01,8'd4};  // +1
   6'd2:adpcm2_rom={8'h00,8'd0};  // +0
   6'd3:adpcm2_rom={8'hff,8'd4};  // -1
   6'd4:adpcm2_rom={8'h01,8'd252};  // +1
   6'd5:adpcm2_rom={8'h03,8'd4};  // +3
   6'd6:adpcm2_rom={8'hff,8'd252};  // -1
   6'd7:adpcm2_rom={8'hfd,8'd4};  // -3
   6'd8:adpcm2_rom={8'h02,8'd252};  // +2
   6'd9:adpcm2_rom={8'h06,8'd4};  // +6
   6'd10:adpcm2_rom={8'hfe,8'd252};  // -2
   6'd11:adpcm2_rom={8'hfa,8'd4};  // -6
   6'd12:adpcm2_rom={8'h04,8'd252};  // +4
   6'd13:adpcm2_rom={8'h0c,8'd4};  // +12
   6'd14:adpcm2_rom={8'hfc,8'd252};  // -4
   6'd15:adpcm2_rom={8'hf4,8'd4};  // -12
   6'd16:adpcm2_rom={8'h08,8'd252};  // +8
   6'd17:adpcm2_rom={8'h18,8'd4};  // +24
   6'd18:adpcm2_rom={8'hf8,8'd252};  // -8
   6'd19:adpcm2_rom={8'he8,8'd4};  // -24
   6'd20:adpcm2_rom={8'h10,8'd252};  // +16
   6'd21:adpcm2_rom={8'h30,8'd0};  // +48
   6'd22:adpcm2_rom={8'hf0,8'd252};  // -16
   6'd23:adpcm2_rom={8'hd0,8'd0};  // -48
   default:adpcm2_rom={8'h00,8'd0};
  endcase
 endfunction

 // ADPCM decode of one code: from the arriving DMA byte, or from the rest of
 // the current byte (shreg). The two never happen in the same clock.
 wire dec_ack=dma_ack && drq && fmt!=PCM8 && !haveref;
 wire[7:0]code_src=dec_ack ? dma_data : shreg;
 wire[3:0]code=fmt==ADPCM4 ? code_src[7:4] : fmt==ADPCM3 ? {1'b0,code_src[7:5]} : {2'b0,code_src[7:6]};
 wire[8:0]idx_raw={5'b0,code}+{1'b0,adpcm_scale};
 wire[5:0]idx=fmt==ADPCM4 ? (idx_raw>9'd63 ? 6'd63 : idx_raw[5:0]) :
              fmt==ADPCM3 ? (idx_raw>9'd39 ? 6'd39 : idx_raw[5:0]) :
                            (idx_raw>9'd23 ? 6'd23 : idx_raw[5:0]);
 wire[15:0]rom=fmt==ADPCM4 ? adpcm4_rom(idx) : fmt==ADPCM3 ? adpcm3_rom(idx) : adpcm2_rom(idx);
 wire signed[9:0]ref_sum=$signed({2'b0,adpcm_ref})+$signed({{2{rom[15]}},rom[15:8]});
 wire[7:0]ref_next=ref_sum<0 ? 8'd0 : ref_sum>10'sd255 ? 8'd255 : ref_sum[7:0];
 wire[7:0]scale_next=adpcm_scale+rom[7:0];
 wire[7:0]shift_next=fmt==ADPCM4 ? {code_src[3:0],4'b0} : fmt==ADPCM3 ? {code_src[4:0],3'b0} : {code_src[5:0],2'b0};
 wire[1:0]codes_per_byte=fmt==ADPCM4 ? 2'd1 : fmt==ADPCM3 ? 2'd2 : 2'd3;	// after the first
 always @* case(port_offset)
  10:dout=response_valid ? response : 8'hff;
  12:dout=reset_held ? 8'h80 : 0;
  14:dout={response_valid,7'b0};
  default:dout=0;
 endcase
 always @(posedge clk) begin
  if(reset)begin
   parser<=CMD;skip_bytes<=0;reset_held<=0;speaker<=0;active<=0;paused<=0;sample_u<=128;
   response<=0;response_valid<=0;version_tail<=0;tc<=131;len_lo<=0;left<=0;us_phase<=0;sample_wait<=125;
   unsupported<=0;drq<=0;irq<=0;auto_mode<=0;exit_auto<=0;pending_single<=0;block_size<=0;pending_size<=0;
   fmt<=PCM8;cmd_fmt<=PCM8;cmd_ref<=0;cmd_silence<=0;silence<=0;hs<=0;haveref<=0;drain<=0;
   adpcm_ref<=128;adpcm_scale<=0;shreg<=0;codes_left<=0;test_reg<=0;
  end else begin
   us_phase<=us_tick ? us_phase-(CPU_HZ-1000000) : us_phase+1000000;
   if(active && !paused && us_tick)begin
    if(sample_wait==1)begin
     sample_wait<=9'd256-{1'b0,tc};
     if(silence)begin
      // 80h: length+1 silent sample periods, then the 8-bit IRQ.
      if(left==0)begin irq<=1;active<=0;silence<=0;end
      else left<=left-1'b1;
     end else if(fmt!=PCM8 && codes_left!=0)begin
      sample_u<=ref_next;adpcm_ref<=ref_next;adpcm_scale<=scale_next;
      shreg<=shift_next;codes_left<=codes_left-1'b1;
     end else if(drain)begin active<=0;drain<=0;end
     else drq<=1;
    end else sample_wait<=sample_wait-1'b1;
   end
   if(dma_ack && drq)begin
    drq<=0;
    if(fmt==PCM8)sample_u<=dma_data;
    else if(haveref)begin
     // Reference byte: starting value, step size reset, no sample output;
     // fetch the first data byte at once.
     adpcm_ref<=dma_data;adpcm_scale<=0;haveref<=0;codes_left<=0;
     if(left!=0)drq<=1;
    end else begin
     sample_u<=ref_next;adpcm_ref<=ref_next;adpcm_scale<=scale_next;
     shreg<=shift_next;codes_left<=codes_per_byte;
    end
    if(left==0)begin
     irq<=1;
     if(auto_mode && (pending_single || single_ready))begin
      left<=single_ready ? {din,len_lo} : pending_size;
      auto_mode<=0;pending_single<=0;exit_auto<=0;fmt<=PCM8;hs<=0;
     end else if(auto_mode && !exit_auto && !exit_now)left<=block_size;
     else begin
      if(fmt!=PCM8 && !haveref)drain<=1;	// last byte's remaining codes still play
      else active<=0;
      auto_mode<=0;exit_auto<=0;hs<=0;
     end
    end else left<=left-1'b1;
   end
   if(io_rd && port_offset==10 && response_valid)begin
    if(version_tail)begin response<=8'd1;version_tail<=0;end	// DSP 2.01
    else response_valid<=0;
   end
   if(io_rd && port_offset==14 && !terminal)irq<=0;
   if(io_wr && port_offset==6)begin
    reset_held<=din[0];
    if(din[0])begin
     parser<=CMD;skip_bytes<=0;speaker<=0;sample_u<=128;response_valid<=0;version_tail<=0;
     active<=0;paused<=0;drq<=0;irq<=0;unsupported<=0;auto_mode<=0;exit_auto<=0;pending_single<=0;block_size<=0;
     fmt<=PCM8;silence<=0;hs<=0;haveref<=0;codes_left<=0;drain<=0;
    end else if(reset_held)begin response<=8'haa;response_valid<=1;end
   end else if(accept_cmd)begin
    // Known unsupported commands still own their argument bytes. In
    // particular F2/D0/D3/DA appearing as data must never execute as commands.
    if(skip_bytes!=0)skip_bytes<=skip_bytes-1'b1;
    else case(parser)
     IDENTIFY:begin
      response<=~din;response_valid<=1;version_tail<=0;parser<=CMD;
     end
     TESTREG:begin test_reg<=din;parser<=CMD;end
     DIRECT:begin sample_u<=din;parser<=CMD;end
     TCONST:begin tc<=din;parser<=CMD;end
     LEN_LO:begin len_lo<=din;parser<=LEN_HI;end
     LEN_HI:begin
      if(cmd_silence)begin
       left<={din,len_lo};silence<=1;active<=1;paused<=0;drq<=0;auto_mode<=0;
       pending_single<=0;exit_auto<=0;hs<=0;sample_u<=128;drain<=0;
       sample_wait<=9'd256-{1'b0,tc};us_phase<=0;
      end else if(active && auto_mode && cmd_fmt==PCM8)begin
       pending_size<={din,len_lo};pending_single<=!terminal;
      end else begin
       left<={din,len_lo};active<=1;paused<=0;drq<=0;auto_mode<=0;
       pending_single<=0;exit_auto<=0;silence<=0;hs<=0;drain<=0;
       fmt<=cmd_fmt;haveref<=cmd_ref;codes_left<=0;
       sample_wait<=9'd256-{1'b0,tc};us_phase<=0;
      end
      parser<=CMD;
     end
     BLOCK_LO:begin len_lo<=din;parser<=BLOCK_HI;end
     BLOCK_HI:begin block_size<={din,len_lo};parser<=CMD;end
     default:case(din)
      8'h10:parser<=DIRECT;
      // Single-cycle DMA with two length bytes: 8-bit PCM, ADPCM (odd = with
      // reference byte), and 80h silence.
      8'h14:begin cmd_fmt<=PCM8;cmd_ref<=0;cmd_silence<=0;parser<=LEN_LO;end
      8'h74:begin cmd_fmt<=ADPCM4;cmd_ref<=0;cmd_silence<=0;parser<=LEN_LO;end
      8'h75:begin cmd_fmt<=ADPCM4;cmd_ref<=1;cmd_silence<=0;parser<=LEN_LO;end
      8'h76:begin cmd_fmt<=ADPCM3;cmd_ref<=0;cmd_silence<=0;parser<=LEN_LO;end
      8'h77:begin cmd_fmt<=ADPCM3;cmd_ref<=1;cmd_silence<=0;parser<=LEN_LO;end
      8'h16:begin cmd_fmt<=ADPCM2;cmd_ref<=0;cmd_silence<=0;parser<=LEN_LO;end
      8'h17:begin cmd_fmt<=ADPCM2;cmd_ref<=1;cmd_silence<=0;parser<=LEN_LO;end
      8'h80:begin cmd_silence<=1;parser<=LEN_LO;end
      8'h40:parser<=TCONST;
      8'h48:parser<=BLOCK_LO;
      // Auto-init (block size from 48h): 8-bit, high-speed 8-bit, ADPCM with
      // reference byte at the start.
      8'h1c,8'h90,8'h7d,8'h7f,8'h1f:begin
       left<=block_size;auto_mode<=1;exit_auto<=0;pending_single<=0;
       active<=1;paused<=0;drq<=0;silence<=0;codes_left<=0;drain<=0;
       fmt<=din==8'h7d ? ADPCM4 : din==8'h7f ? ADPCM3 : din==8'h1f ? ADPCM2 : PCM8;
       haveref<=din==8'h7d || din==8'h7f || din==8'h1f;
       hs<=din==8'h90;
       sample_wait<=9'd256-{1'b0,tc};us_phase<=0;
      end
      // High-speed single-cycle: one block of 48h size.
      8'h91:begin
       left<=block_size;auto_mode<=0;exit_auto<=0;pending_single<=0;
       active<=1;paused<=0;drq<=0;silence<=0;codes_left<=0;fmt<=PCM8;haveref<=0;hs<=1;drain<=0;
       sample_wait<=9'd256-{1'b0,tc};us_phase<=0;
      end
      8'hda:if(active && auto_mode)exit_auto<=!terminal;
      8'hd0:begin paused<=1;drq<=0;end
      8'hd4:paused<=0;
      8'hd1:speaker<=1;
      8'hd3:speaker<=0;
      8'hd8:begin response<=speaker ? 255 : 0;response_valid<=1;version_tail<=0;end
      // Direct ADC: no input source, read as silence.
      8'h20:begin response<=8'h80;response_valid<=1;version_tail<=0;end
      // DSP identification consumes one data byte, even when it is an opcode.
      8'he0:parser<=IDENTIFY;
      8'he1:begin response<=8'd2;response_valid<=1;version_tail<=1;end
      8'he4:parser<=TESTREG;
      8'he8:begin response<=test_reg;response_valid<=1;version_tail<=0;end
      8'hf2:irq<=1;
      // Framing only: ADC, MIDI and diagnostic commands remain unsupported.
      // Never guess lengths for other unknown opcodes.
      8'h38,8'he2:begin unsupported<=1;skip_bytes<=1;end
      8'h24,8'h41,8'h42:begin unsupported<=1;skip_bytes<=2;end
      default:unsupported<=1;
     endcase
    endcase
   end
  end
 end
endmodule
