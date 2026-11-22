// Passive, one-shot failure packet and frozen P/W table reader.
// No CPU, BIOS video calls or UART is needed after the E0 packet arrives.
module gw_fail_report(
 input clk, input e0, input [15:0] data,
 input [15:0] cap_q,
 output reg own = 0, output reg [15:0] cap_sel = 16'h8000,
 output reg ready = 0, output reg [191:0] report = 0
);
 reg started=0;
 reg [3:0] pos=0, state=0, field=0;
 reg [2:0] settle=0;
 reg [19:0] timeout=0;
 reg [15:0] seg=0, off=0;
 // Words, left to right: phase iter ES DI / expected actual W P /
 // flags status CRC-mismatches anomalies. DEAD status = incomplete packet;
 // BAD0 = out of covered region/lane; BAD1 = table did not drain.
 always @(posedge clk) begin
  if (!ready && started) begin
   timeout <= timeout + 1'b1;
   if (&timeout) begin
    report[47:32] <= state==0 ? 16'hdead : 16'hbad1;
    ready <= 1; own <= 0;
   end
  end
  if (!started && e0 && data==16'h0bf0) begin
   started<=1; pos<=0;
  end else if (started && state==0 && !ready && e0) begin
   case(pos)
    0: report[191:176]<=data;
    1: begin seg<=data; report[159:144]<=data; end
    2: begin off<=data; report[143:128]<=data; end
    3: report[127:112]<=data;
    4: report[111:96]<=data;
    5: report[175:160]<=data;
    6: begin
     if (data!=16'h0bad) begin report[47:32]<=16'hdead; ready<=1; end
     else if(seg!=16'h2000 || off[1:0]!=2) begin report[47:32]<=16'hbad0; ready<=1; end
     else begin own<=1; cap_sel<=16'h8000; state<=1; settle<=0; end
    end
   endcase
   pos<=pos+1'b1;
  end
  if (own && !ready) begin
   if(settle!=5) settle<=settle+1'b1;
   else if(state==1) begin
    // Status may be polled until all accepted transactions/table writes drain.
    if(cap_q[15:14]==2'b11) begin
     report[47:32]<=cap_q;
     cap_sel<={4'b0,off[15:6],2'b00}; state<=2; field<=0; settle<=0;
    end
   end else if(state==2) begin
    case(field)
     0: begin report[95:80]<=cap_q; cap_sel<={4'b0,off[15:6],2'b01}; end
     1: begin report[79:64]<=cap_q; cap_sel<={4'b0,off[15:6],2'b10}; end
     2: begin report[63:48]<=cap_q; cap_sel<=16'h8004; end
     3: begin report[31:16]<=cap_q; cap_sel<=16'h8005; end
     4: begin report[15:0]<=cap_q; own<=0; ready<=1; end
    endcase
    field<=field+1'b1; settle<=0;
   end
  end
 end
endmodule

// Three rows of four 16-bit hex words. 2x scaled 4x7 hex glyphs.
module gw_fail_hex #(parameter ROWS=3)(input [9:0] x,y, input [ROWS*64-1:0] data, output reg pixel);
 reg [27:0] glyph;
 reg [3:0] digit;
 integer row, col, idx;
 always @* begin
  row=y/16; col=x/10; digit=0; glyph=0; pixel=0;
  if(row<ROWS && col<20 && col%5<4) begin
   idx=row*16+(col/5)*4+(col%5);
   digit=data[ROWS*64-1-idx*4 -: 4];
   case(digit)
    0:glyph=28'h6999996; 1:glyph=28'h2622227;
    2:glyph=28'h691248f; 3:glyph=28'he161196;
    4:glyph=28'h226af22; 5:glyph=28'hf8e1196;
    6:glyph=28'h688e996; 7:glyph=28'hf112244;
    8:glyph=28'h6996996; 9:glyph=28'h6997116;
    10:glyph=28'h699f999; 11:glyph=28'he99e99e;
    12:glyph=28'h6988896; 13:glyph=28'he99999e;
    14:glyph=28'hf88e88f; 15:glyph=28'hf88e888;
   endcase
   if(x%10<8 && y%16<14) pixel=glyph[27-(y%16/2)*4-(x%10/2)];
  end
 end
endmodule
