// Passive, single-clock cache write-back boundary checker.
// Generic comparisons always run. Pattern comparisons require observed fill coverage.
// P1/P2 must be registered at the cache source, with valid/index/half together.
// All cache write-backs are covered, not just the memtest region. No RAM controls.
module gw_wbpath(
 input clk, input acc, input [1:0] cmd, input src, input [16:0] line,
 input pv, input half, input [3:0] pi, input [31:0] pd, input unsafe,
 input wv, input [31:0] wd, input freeze,input [34:0] pattern,
 output reg closed=0, output drained,
 output reg pair_bad=0, delivery_bad=0, anomaly=0,
 output reg [31:0] pairs=0, compared=0, pair_errors=0, delivery_errors=0,
 output reg first=0, output reg [2:0] first_kind=0,
 output reg [16:0] first_line=0, output reg [3:0] first_beat=0,
 output reg [31:0] first_p1=0, first_p2=0, first_w=0,
 output reg [3:0] highwater=0,
 output reg report_ready=0,output reg [255:0] report=0
);
 reg active=0;
 reg pattern_ok=0, pattern_bad=0, poison=0;
 reg [15:0] iteration_q=0,poison_iter=0;
 reg [1:0] sentinel_q=0;
 reg [31:0] pattern_compared=0,pattern_errors=0,uncovered=0,first_expected=0;
 reg [16:0] line_q=0;
 reg [5:0] pn=0;reg [4:0] wn=0;
 reg have1=0, dirty1=0;reg [3:0] i1=0;reg [31:0] d1=0;
 // Packed vector deliberately used for a small register FIFO (not BSRAM).
 // Each entry {unsafe, beat[3:0], P1[31:0], P2[31:0]}.
 reg [551:0] fifo=0;
 reg [2:0] wp=0,rp=0;reg [3:0] used=0;
 wire p2=pv && half && active;
 wire pop=wv && active && used!=0;
 wire push=p2 && (used<8 || pop);
 wire [68:0] head=fifo[rp*69 +: 69];
 wire pair_ok=have1 && i1==pi && !dirty1 && !unsafe;
 wire [31:0] expected_w={head[31:16],head[47:32]};
 wire pend_pair_error=p2 && pair_ok && d1!=pd;
 wire pend_w_error=pop && !head[68] && head[67:64]==wn[3:0] && wd!=expected_w;
 wire end_w=wv && active && wn==15;
 wire region=line[16:10]==7'h02;
 function [15:0] expected_word(input [15:0] offset,input [15:0] iteration,input [1:0] sentinel);
 reg [15:0] v;begin
  v={offset[12:0],offset[15:13]} ^ iteration ^ 16'h7a3c;
`ifdef GW_MTADDRMIX
`ifdef GW_MTALTERNATE
  if(!iteration[0])v=v^(offset&16'hffdf);
`else
  v=v^(offset&16'hffdf);
`endif
`endif
  if(iteration==0 && offset==16'h8888 && sentinel[0])v=16'hc0de;
  if(iteration==0 && offset==16'h888a && sentinel[1])v=16'h5eed;
  expected_word=v;
 end endfunction
 wire [15:0] word_offset={line_q[9:0],wn[3:0],2'b00};
 wire [31:0] pattern_expected={expected_word(word_offset|16'h0002,iteration_q,sentinel_q),
                              expected_word(word_offset,iteration_q,sentinel_q)};
 wire pattern_event=pop && !head[68] && head[67:64]==wn[3:0] && pattern_ok;
 wire pend_pattern_error=pattern_event &&
       (head[63:32]!=pattern_expected || head[31:0]!=pattern_expected || wd!=pattern_expected);

 assign drained=closed && !active && used==0 && !have1;
 function [31:0] inc(input [31:0] v);begin inc=&v?v:v+1'b1;end endfunction
 always @(posedge clk) begin
  // Stable independent snapshot one clock after first data error/anomaly,
  // or once an externally frozen clean checker has drained.
  if(!report_ready && (first || anomaly || drained))begin
   report_ready<=1;
   report<={{1'b1,closed,drained,anomaly,pair_bad,delivery_bad,first,first_kind,2'b0,highwater},
    {15'b0,first_line[16]},first_line[15:0],{12'b0,first_beat},
    first_p1,first_p2,first_w,first_expected,compared,pattern_compared};
  end
  if(freeze)closed<=1;
  if(poison_iter!=pattern[31:16])begin poison<=0;poison_iter<=pattern[31:16];end
  if(acc && cmd==1 && !src && region && pattern[34])begin
   poison<=1;poison_iter<=pattern[31:16];
  end
  if(pattern_event)begin
   pattern_compared<=inc(pattern_compared);
   if(pend_pattern_error)begin pattern_bad<=1;pattern_errors<=inc(pattern_errors);end
  end
  if(active && unsafe && have1)dirty1<=1;
  case({push,pop})
   2'b10:used<=used+1'b1;
   2'b01:used<=used-1'b1;
  endcase
  if(push && !pop && used+1>highwater)highwater<=used+1'b1;
  if(pv && active)begin
   pn<=pn+1'b1;
   if(pn>=32 || {pi,half}!=pn[4:0])anomaly<=1;
   if(!half)begin
    if(have1)anomaly<=1;
    have1<=1;i1<=pi;d1<=pd;dirty1<=unsafe;
   end else begin
    have1<=0;
    if(!pair_ok || !push)anomaly<=1;
    if(pair_ok)begin
     pairs<=inc(pairs);
     if(d1!=pd)begin pair_bad<=1;pair_errors<=inc(pair_errors);end
    end
    if(push)begin fifo[wp*69 +: 69]<={!pair_ok,pi,d1,pd};wp<=wp+1'b1;end
   end
  end
  if(wv && active)begin
   wn<=wn+1'b1;
   if(!pop)anomaly<=1;
   else begin
    rp<=rp+1'b1;
    if(head[68] || head[67:64]!=wn[3:0])anomaly<=1;
    else begin
     compared<=inc(compared);
     if(wd!=expected_w)begin delivery_bad<=1;delivery_errors<=inc(delivery_errors);end
    end
   end
   if(end_w)begin
    active<=0;
    if(pn!=32 || have1 || used!=1 || push)anomaly<=1;
   end
  end
  // First data discrepancy: pair has priority if both occur on this edge.
  // Pair record has no W value yet; first_kind1 means W is deliberately invalid.
  if(!first && (pend_pair_error || pend_w_error || pend_pattern_error))begin
   first<=1;first_line<=line_q;first_expected<=(pattern_ok && !pend_pair_error)?pattern_expected:0;
   if(pend_pair_error)begin first_kind<=1;first_beat<=pi;first_p1<=d1;first_p2<=pd;first_w<=0;end
   else begin first_kind<=pend_w_error?2:3;first_beat<=wn[3:0];first_p1<=head[63:32];first_p2<=head[31:0];first_w<=wd;end
  end
  if(acc)begin
   if(active && !end_w)anomaly<=1;
   if((used!=0 && !(end_w && pop && used==1)) || have1)anomaly<=1;
   active<=cmd==1 && src && !closed;
   pattern_ok<=region && pattern[34] && {1'b0,line[9:0]}<pattern[15:5] &&
               !(poison && poison_iter==pattern[31:16]);
   iteration_q<=pattern[31:16];sentinel_q<=pattern[33:32];
   if(cmd==1 && src && !closed && region &&
      !(pattern[34] && {1'b0,line[9:0]}<pattern[15:5] && !(poison && poison_iter==pattern[31:16])))
    uncovered<=inc(uncovered);
   line_q<=line;pn<=0;wn<=0;have1<=0;dirty1<=0;wp<=0;rp<=0;used<=0;
  end
 end
endmodule
