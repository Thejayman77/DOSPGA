"""Differential cache metadata check against the accepted pre-optimization RTL.
Runs real cache data RAM, refill/writeback traffic, all sets, byte masks, CPU
stalls and VGA flushes; compares every metadata entry and external interface.
Usage: python test_metadata.py /path/to/accepted/build/gw_init.v [output-dir]
"""
from pathlib import Path
import re,sys,subprocess,tempfile
root=Path(__file__).resolve().parents[3]
init=Path(sys.argv[1]).resolve()
out=Path(sys.argv[2]).resolve() if len(sys.argv)>2 else Path(tempfile.mkdtemp(prefix='cache-metadata-'))
out.mkdir(exist_ok=True,parents=True)
old=subprocess.check_output(['git','show','ad762ad:rtl/cache_controller.sv'],cwd=root).decode()
old=old.replace('module cache_controller(','module cache_controller_ref(').replace('module seg_map(','module seg_map_ref(')
(out/'reference.sv').write_text(old)
s=(root/'gowin/sim/cache_unit/tb_cache.v').read_text()
s=s.replace(".vga_addr(25'h1ffffc0)",'.vga_addr(vga_addr)')
start=s.index('\tcache_controller dut (');end=s.index('\n\t);',start)+len('\n\t);')
inst=s[start:end].replace('cache_controller dut','cache_controller_ref reference')
for name in ('dout','ce','vga_in_cache','ddr_rd','ddr_wr','ddr_dout','hiaddr'):
 inst=inst.replace('.'+name+'('+name+')','.'+name+'('+name+'_ref)')
extra='''
 reg[24:0]vga_addr=25'h1ffffc0;
 wire[31:0]dout_ref;wire ce_ref,vga_in_cache_ref,ddr_rd_ref,ddr_wr_ref;
 wire[15:0]ddr_dout_ref;wire[18:0]hiaddr_ref;
 integer checks=0,si,wi,flush_cycles=0;
 always @(negedge clk)begin
 if($time>100)begin
 if({dout,ce,vga_in_cache,ddr_rd,ddr_wr,ddr_dout,hiaddr} !==
    {dout_ref,ce_ref,vga_in_cache_ref,ddr_rd_ref,ddr_wr_ref,ddr_dout_ref,hiaddr_ref})
 $fatal(1,"cache external interface divergence at cycle %0d",checks);
 for(si=0;si<32;si=si+1)begin
 if(dut.cache_dirty_mem[si]!==reference.cache_dirty_v[si*4+:4])
 $fatal(1,"dirty divergence set%0d cycle%0d",si,checks);
 for(wi=0;wi<4;wi=wi+1)
 if(dut.cache_lru_mem[si][wi*2+:2]!==reference.cache_lru_v[(wi*32+si)*2+:2])
 $fatal(1,"LRU divergence set%0d way%0d cycle%0d",si,wi,checks);
 end
 checks=checks+1;if(dut.r_flush)flush_cycles=flush_cycles+1;
 end end
 integer setnum,waynum,op,lane;reg[31:0]expected_word;
 reg[31:0]rng=32'h87654321;
 task exercise_metadata;begin
 // Every set, all ways, all masks, replacement and independent VGA reads.
 for(setnum=0;setnum<32;setnum=setnum+1)begin
  for(waynum=0;waynum<8;waynum=waynum+1)begin
   access(25'h4000+waynum*2048+setnum*64+4,4'hf,32'habcd0000+setnum*16+waynum);
   access(25'h4000+waynum*2048+setnum*64+4,waynum[3:0],32'h76543210);
  end
  for(waynum=0;waynum<8;waynum=waynum+1)begin
   expected_word=32'habcd0000+setnum*16+waynum;
   for(lane=0;lane<4;lane=lane+1)if(waynum&(1<<lane))expected_word[lane*8+:8]=(32'h76543210>>(lane*8));
   check(25'h4000+waynum*2048+setnum*64+4,expected_word);
  end
  for(waynum=4;waynum<8;waynum=waynum+1)
   access(25'h4000+waynum*2048+setnum*64+4,4'hf,32'habcd0000+setnum*16+waynum);
  @(negedge clk);vga_addr=25'h7800+setnum*64;
  repeat(600)@(negedge clk);
  vga_addr=25'h1ffffc0;
  for(waynum=8;waynum<12;waynum=waynum+1)access(25'h4000+waynum*2048+setnum*64+4,0,0);
  for(waynum=4;waynum<8;waynum=waynum+1)check(25'h4000+waynum*2048+setnum*64+4,32'habcd0000+setnum*16+waynum);
 end
 // Deterministic mixed traffic, exercising repeated hits and LRU permutations.
 for(op=0;op<1200;op=op+1)begin
  rng={rng[30:0],rng[31]^rng[21]^rng[1]^rng[0]};
  access(25'h4000+{rng[12:2],2'b00},rng[19:16],rng);
  if(op%13==0)begin
   @(negedge clk);ext_ready=0;repeat(7)@(negedge clk);ext_ready=1;
  end
 end
 if(flush_cycles==0 || checks<30000)$fatal(1,"insufficient coverage");
 $display("PASS metadata equivalence: %0d cycles, all32 sets/all4 ways, masks, replacements, CPU stalls, %0d VGA flush cycles",checks,flush_cycles);
 end endtask
'''
s=s[:end]+extra+inst+s[end:]
s=s.replace(" reg[24:0]vga_addr=25'h1ffffc0;\n",'')
s=s.replace('\tcache_controller dut ('," reg[24:0]vga_addr=25'h1ffffc0;\n\tcache_controller dut (")
s=s.replace('\t\t$finish;','\t\texercise_metadata;\n\t\t$finish;').replace('#5_000_000','#100_000_000')
(out/'tb_cache.v').write_text(s)
# Also emit an independent memory/data test for the synthesized netlist.
behavior=s.replace(inst,'').replace('PASS metadata equivalence:', 'PASS cache netlist behavior:')
a=behavior.index(' wire[31:0]dout_ref;');b=behavior.index(' integer setnum',a)
behavior=behavior[:a]+" integer checks=0,flush_cycles=0; always @(negedge clk)begin checks=checks+1;if(vga_in_cache)flush_cycles=flush_cycles+1;end\n"+behavior[b:]
(out/'tb_cache_behavior.v').write_text(behavior)

cmd=['verilator','--binary','--timing','--x-initial','0','--x-assign','0','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-MULTIDRIVEN','-Wno-INITIALDLY','-Wno-BLKANDNBLK','-Wno-TIMESCALEMOD','-DCACHE_COMMON_CLOCK','--top-module','tb_cache','--Mdir',str(out/'obj'),'-o','tb',str(init),str(root/'gowin/rtl/gw_ram.v'),str(root/'rtl/cache_controller.sv'),str(out/'reference.sv'),str(out/'tb_cache.v')]
with (out/'compile.log').open('w') as f:subprocess.run(cmd,stdout=f,stderr=subprocess.STDOUT,check=True)
with (out/'run.log').open('w') as f:subprocess.run([str(out/'obj/tb')],stdout=f,stderr=subprocess.STDOUT,check=True,timeout=60)
print('\n'.join(l for l in (out/'run.log').read_text().splitlines() if l.startswith(('PASS','stall'))))
