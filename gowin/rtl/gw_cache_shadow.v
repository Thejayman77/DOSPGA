`ifdef GW_CACHE_SHADOW
// Passive cache replica. Only supported with a common clock on both ports.
// Requests are delayed one clock, address bit10 inverted, data complemented.
// No output drives the functional cache. Compare RAW read results only.
module gw_cache_shadow(
 input clk,ea,eb,wa,wb,input[3:0]ma,mb,
 input[10:0]aa,ab,input[31:0]da,db,raw_a,raw_b,input freeze,
 output reg ready=0,output reg[255:0]report=0
);
 reg ae=0,be=0,aw=0,bw=0;reg[3:0]am=0,bm=0;
 reg[10:0]a=0,b=0;reg[31:0]ad=0,bd=0;
 wire[31:0]sa,sb;
 genvar k;
 generate for(k=0;k<4;k=k+1)begin: copy
  gw_tdp_ram #(.AW(11),.DW(8),.INIT(k==0?`GW_HEX_SHADOW0:k==1?`GW_HEX_SHADOW1:k==2?`GW_HEX_SHADOW2:`GW_HEX_SHADOW3)) ram(
   .clk_a(clk),.ce_a(ae),.we_a(aw&&am[k]),.addr_a(a^11'h400),.din_a(~ad[8*k+:8]),
   .clk_b(clk),.ce_b(be),.we_b(bw&&bm[k]),.addr_b(b^11'h400),.din_b(~bd[8*k+:8]),
   .q_a(),.q_b(),.dbg_ram_qa(sa[8*k+:8]),.dbg_ram_qb(sb[8*k+:8]),.dbg_wr_b());
 end endgenerate
 reg observe=0;
 reg[3:0]va2=0,vb2=0;
 reg[31:0]oa=0,ob=0,ad2=0,bd2=0;
 reg[10:0]a2=0,b2=0;
 reg collision=0,col2=0,closed=0;
 reg[2:0]drain=0;reg[31:0]cycles=0,reads=0;
 // Decode only registered requests. observe keeps the freeze-edge request valid.
 wire coll=observe&&ae&&be&&a==b&&((aw&&|am)||(bw&&|bm));
 function[31:0]mask32(input[3:0]m);begin mask32={{8{m[3]}},{8{m[2]}},{8{m[1]}},{8{m[0]}}};end endfunction
 wire bad_a=|((oa^~sa)&mask32(va2));
 wire bad_b=|((ob^~sb)&mask32(vb2));
 // First event snapshot: status, selected physical address, other address,
 // read masks, actual32, replica32, port-A write bus32, port-B write bus32,
 // checked-read count32, cycle32. Status bit11 denotes a data mismatch. A has priority for simultaneous mismatches.
 always @(posedge clk)begin
  cycles<=cycles+1'b1;
  ae<=ea;be<=eb;aw<=wa;bw<=wb;am<=ma;bm<=mb;a<=aa;b<=ab;ad<=da;bd<=db;
  observe<=!closed;
  va2<=observe&&ae?~(aw?am:4'b0):4'b0;
  vb2<=observe&&be?~(bw?bm:4'b0):4'b0;oa<=raw_a;ob<=raw_b;a2<=a;b2<=b;ad2<=ad;bd2<=bd;
  col2<=coll;
  if(coll)collision<=1;
  if(freeze && !closed)begin closed<=1;drain<=3;end
  else if(drain!=0)drain<=drain-1'b1;
  if(|va2 || |vb2)reads<=reads+1'b1;
  if(!ready)begin
   if(col2)begin
    ready<=1;report<={16'hc000,{5'b0,a2},{5'b0,b2},{8'b0,vb2,va2},oa,~sa,ad2,bd2,reads,cycles};
   end else if(!collision && (bad_a||bad_b))begin
    ready<=1;
    report<={{1'b1,1'b0,!bad_a,closed,1'b1,11'b0},
     {5'b0,bad_a?a2:b2},{5'b0,bad_a?b2:a2},{8'b0,vb2,va2},
     bad_a?oa:ob,bad_a?~sa:~sb,ad2,bd2,reads,cycles};
   end else if(closed && drain==0)begin
    ready<=1;report<={16'h9000,48'b0,128'b0,reads,cycles};
   end
  end
 end
endmodule

`endif
