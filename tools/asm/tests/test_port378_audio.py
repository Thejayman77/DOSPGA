"""Port 0378h audio (rtl/soundwave.v with GW_COVOX_DIRECT, GW_SNDFIFO_512 queue).
Usage: python test_port378_audio.py
Covox: a byte write is heard within two clocks and holds (no drop to the
midpoint). DSS: after a 0379h read the queue is heard, 6 periods (7.35 kHz) per
byte in order, holding the last byte when empty; 0379h bit6 (dss_full) rises
once more than 90 entries wait. One second without 0379h reads returns to
Covox. 16-bit stereo word writes are heard through the queue, left and right.
The 44.1 kHz enable is one clock in 8 here to keep the run short."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[3]
tb = r'''
`timescale 1ns/1ps
`define GW_SNDFIFO_512
`define GW_COVOX_DIRECT
module tb;
 reg clk=0; always #5 clk=~clk;
 reg [2:0] div=0; wire clk_en = div==0; always @(posedge clk) div<=div+1;
 reg [15:0] data=0; reg we=0, word=0, stat_rd=0;
 wire full, dss_full, AL, AR; wire [15:0] laudio, raudio;
 soundwave sw(.CLK(clk),.clk_en(clk_en),.data(data),.we(we),.word(word),.speaker(1'b0),.cdda_l(16'd0),.cdda_r(16'd0),
  .sb_pcm(16'sd0),.opl3left(16'd0),.opl3right(16'd0),.tandy_snd(8'd0),.full(full),.dss_full(dss_full),.stat_rd(stat_rd),
  .laudio(laudio),.raudio(raudio),.AUDIO_L(AL),.AUDIO_R(AR));
 // Mixer output for a byte d with everything else silent: d << 7 (offset binary).
 task wbyte(input [7:0] d); begin @(negedge clk); data={8'h00,d}; word=0; we=1; @(negedge clk); we=0; repeat(10) @(negedge clk); end endtask
 task wword(input [15:0] d); begin @(negedge clk); data=d; word=1; we=1; @(negedge clk); we=0; end endtask
 task status; begin @(negedge clk); stat_rd=1; @(negedge clk); stat_rd=0; end endtask
 task check_out(input [15:0] l, input [15:0] r, input integer id); begin
  if(laudio!==l || raudio!==r) begin $display("FAIL %0d: got L=%h R=%h want L=%h R=%h",id,laudio,raudio,l,r); $fatal(1); end end endtask
 integer i, k, n, periods, nlog=0, now=0, logging=0;
 reg [15:0] logv [0:63]; integer logt [0:63]; reg [15:0] lastl=0;
 always @(negedge clk) begin now=now+1; if(logging && laudio!==lastl && nlog<64) begin logv[nlog]=laudio; logt[nlog]=now; nlog=nlog+1; end lastl=laudio; end
 always @(negedge clk) if(dss_full !== (sw.sndfifo_inst.used > 90)) begin $display("FAIL dss_full=%0d used=%0d",dss_full,sw.sndfifo_inst.used); $fatal(1); end
 reg [7:0] seq [0:23];
 initial begin
  repeat(20) @(negedge clk);
  // dss_full tracks the queue fill throughout (checked every clock below)
  // 1. Covox: immediate, holds while the queue drains in the background
  wbyte(8'h20); repeat(2) @(negedge clk); check_out(16'h1000,16'h1000,1);
  repeat(2000) @(negedge clk); check_out(16'h1000,16'h1000,2);
  wbyte(8'hf0); repeat(2) @(negedge clk); check_out(16'h7800,16'h7800,3);
  repeat(2000) @(negedge clk);
  // 2. DSS: status read selects the queue; write until full like a DSS driver
  status; logging=1;
  for(i=0;i<24;i=i+1) begin seq[i]=8'h10+i*8'h09; end
  n=0; while(!dss_full && n<24) begin wbyte(seq[n]); status; n=n+1; end	// like a DSS driver
  // The enable here is ~100x real time, so the queue drains while writing;
  // check the flag's meaning: set exactly when more than 90 entries wait.
  if(!dss_full || sw.sndfifo_inst.used <= 90 || n<15) begin $display("FAIL 4: dss_full=%0d with %0d entries after %0d bytes",dss_full,sw.sndfifo_inst.used,n); $fatal(1); end
  // each byte heard for 6 enable periods (48 clocks), in order (from the log)
  repeat(3000) @(negedge clk); logging=0;
  if(nlog!=n) begin $display("FAIL 5: %0d output changes logged, want %0d",nlog,n); $fatal(1); end
  for(i=0;i<n;i=i+1) begin
   if(logv[i]!=={1'b0,seq[i],7'b0}) begin $display("FAIL 6: change %0d is %h, want byte %h",i,logv[i],seq[i]); $fatal(1); end
   if(i>0 && i<n && (logt[i]-logt[i-1]<46 || logt[i]-logt[i-1]>50)) begin $display("FAIL 7: byte %0d heard %0d clocks, want 48",i-1,logt[i]-logt[i-1]); $fatal(1); end
  end
  check_out({1'b0,seq[n-1],7'b0},{1'b0,seq[n-1],7'b0},8);	// empty: holds the last byte
  if(dss_full) begin $display("FAIL 9: dss_full after drain"); $fatal(1); end
  // 3. one second (44100 enables) without status reads: back to Covox
  repeat(44100*8+40) @(negedge clk);
  wbyte(8'h44); repeat(2) @(negedge clk); check_out(16'h2200,16'h2200,10);
  // 4. native stereo: left then right word; heard through the queue
  wword(16'h1234); wword(16'h5678);
  k=0; while(laudio!==16'h9234 && k<200) begin @(negedge clk); k=k+1; end
  check_out(16'h9234,16'hd678,11);
  repeat(200) @(negedge clk); check_out(16'h9234,16'hd678,12);	// held when empty
  $display("PASS port 0378h: Covox immediate and held, DSS queue order/7.35 kHz/hold/full flag, timeout back to Covox, stereo words");
  $finish;
 end
 initial begin #20000000; $display("FAIL timeout"); $fatal(1); end
endmodule
'''
with tempfile.TemporaryDirectory() as td:
    p = Path(td); (p / 'tb.v').write_text(tb)
    r = subprocess.run(['/opt/homebrew/bin/verilator', '--binary', '--timing', '-Wno-fatal', '--top-module', 'tb', '--Mdir', str(p / 'obj'),
                        str(p / 'tb.v'), str(root / 'rtl/soundwave.v'), str(root / 'gowin/rtl/gw_fifo.v')], capture_output=True, text=True)
    if r.returncode: raise SystemExit(r.stdout + r.stderr)
    r = subprocess.run([str(p / 'obj/Vtb')], cwd=p, capture_output=True, text=True)
    out = [l for l in r.stdout.splitlines() if 'PASS' in l or 'FAIL' in l]
    print(out[-1] if out else r.stdout + r.stderr)
    raise SystemExit(0 if r.returncode == 0 and out and 'PASS' in out[-1] else 1)
