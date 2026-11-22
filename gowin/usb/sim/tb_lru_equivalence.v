`timescale 1ns/1ps
`define WAYS 2
`define SETS 5
module tb_lru_equivalence;
reg clk=0;always #5 clk=~clk;
reg st0=0,mmreq=0;reg [3:0] fit=0;wire hit=|fit;
reg [4:0] index=0;reg [1:0] csblk=0;
reg [255:0] old_lru,new_lru;integer ow,w,ls;
always @(posedge clk)begin
		for (ow=0; ow<(1<<`WAYS); ow=ow+1)
			if(st0 && mmreq && hit)
				old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] <= fit[ow] ? {`WAYS{1'b1}} : old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] - (old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] > csblk);
end
always @(posedge clk)begin
		// Static per-set feedback avoids multiplexing the old LRU value through
		// the live request index before writing it back to the same entry.
		for (w=0; w<(1<<`WAYS); w=w+1)
			for(ls=0;ls<(1<<`SETS);ls=ls+1)
				if(index==ls && st0 && mmreq && hit)
					new_lru[((w)*(1<<`SETS) + ls)*`WAYS +: `WAYS] <= fit[w] ? {`WAYS{1'b1}} : new_lru[((w)*(1<<`SETS) + ls)*`WAYS +: `WAYS] - (new_lru[((w)*(1<<`SETS) + ls)*`WAYS +: `WAYS] > csblk);
end
integer s,v,f,c,ctrl,k,checks=0;
initial begin
for(s=0;s<32;s=s+1) for(v=0;v<256;v=v+1) for(f=0;f<16;f=f+1) for(c=0;c<4;c=c+1) for(ctrl=0;ctrl<4;ctrl=ctrl+1)begin
 @(negedge clk);index=s;fit=f;csblk=c;{st0,mmreq}=ctrl;
 old_lru={8{32'h93c62d78}};
 for(k=0;k<4;k=k+1)old_lru[(k*32+s)*2+:2]=(v>>(k*2));
 new_lru=old_lru;
 @(posedge clk);#1;if(old_lru!==new_lru)$fatal(1,"LRU difference set=%d ranks=%x fit=%x c=%d control=%x",s,v,f,c,ctrl);
 checks=checks+1;
end
$display("PASS LRU actual old/new blocks: %0d combinations, all sets, ranks, fit masks, thresholds, enables",checks);$finish;
end
endmodule
