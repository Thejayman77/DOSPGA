// Passive observer for the MTP3 BIOS's writes to physical 20000-2ffff.
// Samples the same port-B write qualification/address/data as cache_mem.
// Comparison is AFTER the sampling registers; it never controls the memory path.
// Pattern: rol16(offset,3) XOR iteration XOR 2000 XOR 5a3c.
// GW_MTADDRMIX additionally XORs (offset & ffdf), matching MTADDRMIX BIOS.
// All four byte lanes are checked. RAM write edges (including repeats)
// are counted, not distinct CPU instructions or distinct addresses.
module gw_memtest_writecheck(
 input clk, input e0, input [15:0] e0_data,
 input en, input [3:0] mask, input [24:0] addr,
 input [10:0] ram_addr, input [31:0] data,
 output [127:0] report
);
 reg seen=0,active=0,closed=0,bad=0;
 reg [7:0] starts=0;
 reg [15:0] iter=0;
 reg [31:0] count=0;
 reg valid=0;
 reg [15:0] off_q=0, iter_q=0;
 reg [31:0] data_q=0;
 reg [3:0] mask_q=0;
 reg [10:0] ram_q=0;
 reg [15:0] bad_off=0,bad_data=0,bad_expected=0,bad_iter=0;
 reg [10:0] bad_ram=0;
 wire [15:0] hi_off=off_q | 16'h0002;
`ifdef GW_MTADDRMIX
`ifdef GW_MTALTERNATE
 wire [15:0] mix_mask=iter_q[0] ? 16'h0000 : 16'hffdf;
`else
 wire [15:0] mix_mask=16'hffdf;
`endif
 wire [15:0] mix_lo=off_q & mix_mask, mix_hi=hi_off & mix_mask;
`else
 wire [15:0] mix_lo=0, mix_hi=0;
`endif
 wire [15:0] expected_lo={off_q[12:0],off_q[15:13]} ^ mix_lo ^ iter_q ^ 16'h2000 ^ 16'h5a3c;
 wire [15:0] expected_hi={hi_off[12:0],hi_off[15:13]} ^ mix_hi ^ iter_q ^ 16'h2000 ^ 16'h5a3c;
 wire [15:0] mask_lo={{8{mask_q[1]}},{8{mask_q[0]}}};
 wire [15:0] mask_hi={{8{mask_q[3]}},{8{mask_q[2]}}};
 // Normal fill followed by BIOS's iteration0 sentinel overwrite: both legal.
 wire sentinel_lo=iter_q==0 && off_q==16'h8888 && !((data_q[15:0]^16'hc0de)&mask_lo);
 wire sentinel_hi=iter_q==0 && hi_off==16'h888a && !((data_q[31:16]^16'h5eed)&mask_hi);
 wire bad_lo=|((data_q[15:0]^expected_lo)&mask_lo) && !sentinel_lo;
 wire bad_hi=|((data_q[31:16]^expected_hi)&mask_hi) && !sentinel_hi;
 wire mismatch=bad_lo || bad_hi;
 assign report={{seen,closed,bad,valid,4'b0,starts},bad_off,bad_data,bad_expected,
                count,{5'b0,bad_ram},bad_iter};
 always @(posedge clk) begin
  if(e0 && !closed) begin
   if(e0_data==16'h0030) begin
    seen<=1;active<=1;iter<=seen ? iter+1'b1 : 16'd0;
    if(starts!=8'hff) starts<=starts+1'b1;
   end
   if(e0_data==16'h0031 || e0_data==16'h0040) active<=0;
   if(e0_data==16'h0bf0 || e0_data==16'h0bad || e0_data==16'h0e6e || e0_data==16'h0e7e) begin closed<=1;active<=0;end
  end
  valid<=!closed && active && en && |mask && addr[24:16]==9'h002;
  off_q<={addr[15:2],2'b00};data_q<=data;mask_q<=mask;ram_q<=ram_addr;iter_q<=iter;
  // Process even after close: a write sampled on/before freeze must not vanish.
  if(valid) begin
   if(count!=32'hffffffff) count<=count+1'b1;
   if(mismatch && !bad) begin
    bad<=1;bad_off<=bad_lo ? off_q : hi_off;
    bad_data<=bad_lo ? data_q[15:0] : data_q[31:16];
    bad_expected<=bad_lo ? expected_lo : expected_hi;bad_ram<=ram_q;bad_iter<=iter_q;
   end
  end
 end
endmodule

// Coverage for the diagnostic BIOS's ascending phase-3 fill. This observes
// writes, never drives the cache. Unexpected ordering disables pattern checks
// for the generation. Generic P1/P2/W checks remain enabled.
module gw_pattern_coverage(
 input clk,e0,input [15:0] e0_data,input en,input [3:0] mask,
 input [24:0] addr,input [31:0] data,output [34:0] metadata
);
 reg seen=0,bad=0;reg [15:0] iteration=0,next_word=0;
 reg [1:0] partial=0,sentinel=0;
 wire write_region=en && |mask && addr[24:16]==9'h002;
 wire upper=|mask[3:2];
 wire [14:0] word_index={addr[15:2],upper};
 wire [1:0] bytes_written=upper?mask[3:2]:mask[1:0];
 wire [15:0] value=upper?data[31:16]:data[15:0];
 wire [15:0] byte_mask={{8{bytes_written[1]}},{8{bytes_written[0]}}};
 wire [15:0] sent_value=word_index==15'h4444 ? 16'hc0de : 16'h5eed;
 assign metadata={seen&&!bad,sentinel,iteration,next_word};
 always @(posedge clk)begin
  if(write_region && seen)begin
   if((|mask[3:2]) && (|mask[1:0]))bad<=1;
   else if({1'b0,word_index}==next_word && next_word<16'h8000)begin
    if((partial|bytes_written)==2'b11)begin next_word<=next_word+1'b1;partial<=0;end
    else partial<=partial|bytes_written;
   end else if(next_word!=0 && {1'b0,word_index}==next_word-1'b1)begin
    // Repeated RAM enables for the last accepted word do not add coverage.
   end else if(next_word==16'h8000 && iteration==0 &&
               (word_index==15'h4444 || word_index==15'h4445) && bytes_written==3 &&
               ((value^sent_value)&byte_mask)==0)begin
    sentinel[word_index[0]]<=1;
   end else bad<=1;
  end
  if(e0 && e0_data==16'h0030)begin
   seen<=1;bad<=0;iteration<=seen?iteration+1'b1:0;
   next_word<=0;partial<=0;sentinel<=0;
  end
 end
endmodule
