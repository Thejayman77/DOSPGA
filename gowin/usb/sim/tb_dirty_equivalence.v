`timescale 1ns/1ps
`define WAYS 2
`define SETS 5
module tb_dirty_equivalence;
reg clk=0;always #5 clk=~clk;
reg st0=0,mmreq=0,r_flush=0;reg [3:0] fit=0,free=0,mwmask=0;
wire hit=|fit;reg [4:0] index=0;reg [1:0] csblk=0;
reg [127:0] old_dirty=0,new_dirty=0;
reg [255:0] old_lru=0,new_lru=0;
	integer ow;
	always @(posedge clk)
		for (ow = 0; ow < (1<<`WAYS); ow = ow + 1)
			if(st0 && mmreq) begin
				if(hit) begin
					old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] <= fit[ow] ? {`WAYS{1'b1}} : old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] - (old_lru[((ow)*(1<<`SETS) + (index))*`WAYS +: `WAYS] > csblk);
					if(fit[ow]) old_dirty[(index)*(1<<`WAYS) + (ow)] <= old_dirty[(index)*(1<<`WAYS) + (ow)] || (|mwmask);
				end
				else if(free[ow]) old_dirty[(index)*(1<<`WAYS) + (ow)] <= 1'b0;
			end
			else if(st0 && r_flush && free[ow]) old_dirty[(index)*(1<<`WAYS) + (ow)] <= 1'b0;

	// Static dirty-bit enables: a read hit need not rewrite the old bit.
	// One writer process for the whole vector (Gowin multi-writer limitation).
	wire [3:0] dirty_set = {4{st0 && mmreq && (|mwmask)}} & fit;
	wire [3:0] dirty_clear = {4{st0 && (r_flush || (mmreq && !hit))}} & free;
	integer w, ds, dw;
	always @(posedge clk) begin
		for (w=0; w<(1<<`WAYS); w=w+1)
			if(st0 && mmreq && hit)
				new_lru[((w)*(1<<`SETS) + (index))*`WAYS +: `WAYS] <= fit[w] ? {`WAYS{1'b1}} : new_lru[((w)*(1<<`SETS) + (index))*`WAYS +: `WAYS] - (new_lru[((w)*(1<<`SETS) + (index))*`WAYS +: `WAYS] > csblk);
		for(ds=0;ds<(1<<`SETS);ds=ds+1)
			for(dw=0;dw<(1<<`WAYS);dw=dw+1)
				if(index==ds && (dirty_set[dw] || dirty_clear[dw]))
					new_dirty[ds*(1<<`WAYS)+dw] <= dirty_set[dw];
	end

integer s,t,f,v,k,checks=0;
initial begin
for(s=0;s<32;s=s+1) for(t=0;t<16;t=t+1)
 for(f=0;f<16;f=f+1) for(v=0;v<16;v=v+1) for(k=0;k<2;k=k+1) begin
  @(negedge clk);index=s;{st0,mmreq,r_flush,mwmask[0]}=t;
  mwmask[3:1]=0;fit=f;free=v;
  if(r_flush)fit=0;
  // Every bit alternates, including the selected and untouched sets.
  old_dirty=k?128'h55555555555555555555555555555555:128'haaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;
  new_dirty=old_dirty;
  old_lru={8{32'h93c62d78}};new_lru=old_lru;
  @(posedge clk);#1;
  if(old_dirty!==new_dirty || old_lru!==new_lru)$fatal(1,"mismatch set=%d ctrl=%x fit=%x free=%x",s,t,f,v);
  checks=checks+1;
 end
$display("PASS actual dirty update blocks, %d combinations including all sets",checks);$finish;
end
endmodule
