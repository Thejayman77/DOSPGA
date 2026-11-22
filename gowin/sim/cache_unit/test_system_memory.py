"""Run diagnostic BIOS phase3/4 through Next186, real cache and SDRAM model.
Usage: python test_system_memory.py /path/to/frozen-full-build-run
The run must contain source/ (including rtl/jtopl) and build/nano20k.tcl,
gw_init.v and ROM images. Requires Verilator, a C++ toolchain and built JWasm.

Simulation-only adaptations: existing behavioral peripheral/primitive models,
CLKDIV3.5 support, zero-initialized SDRAM, no-device USB wrapper with storage
access assertion, and skipping keyboard/mouse POST waits in a diagnostic BIOS
copy. Production source/BIOS/bitstream are never modified. This validates the
CPU memory path, not USB or physical-board startup. All16 memory iterations
and clean SDRAM protocol are required. This can take tens of minutes.
"""
from pathlib import Path
import subprocess,os,re,shutil,sys
repo=Path(__file__).resolve().parents[3]
r=Path(sys.argv[1]).resolve();root=r/'source';out=r/'memtest';out.mkdir(exist_ok=True)
if (out/'run.log').exists(): raise SystemExit('Preserve existing memtest evidence before rerunning')
# Diagnostic-only boot shortcut: skip keyboard/mouse POST waiting loops.
# Memory test routines, interrupt setup, CPU/cache/SDRAM and clocks unchanged.
bios_src=out/'bios-src'
shutil.copytree(root/'186Code/BIOS',bios_src,dirs_exist_ok=True)
p=bios_src/'BIOS_JSJ.asm';b=p.read_bytes()
a=b.index(b' ; ------------------- KB init')
z=b.index(b'\t\tmov     ax, 0\t\t; 1000-1',a)
b=b[:a]+b'; Memory harness skips keyboard/mouse POST delays only.\r\n'+b[z:]
p.write_bytes(b)
subprocess.run(['zsh',str(repo/'tools/asm/build_bios.sh'),str(bios_src/'BIOS_JSJ.asm'),str(out/'bios.com')],env=dict(os.environ,ASMDEFS='-DMEMTEST -DMTP3'),check=True)
b=(out/'bios.com').read_bytes();(out/'bios.hex').write_text(''.join(f'{int.from_bytes(b[i:i+2],"little"):04x}\n' for i in range(0,len(b),2)))
s=(r/'build/gw_init.v').read_text();s=re.sub(r'`define GW_HEX_BIOS .*',f'`define GW_HEX_BIOS "{out}/bios.hex"',s);(out/'gw_init.v').write_text(s)
# Existing behavioral primitive model lacks /3.5; model seven input half-edges
# per USB clock period. This is simulation-only, not an FPGA source change.
s=(root/'gowin/sim/gowin_prims_sim.v').read_text().replace('if (RISES == 0 && HALVES == 0)', 'if (RISES == 0 && HALVES == 0 && DIV_MODE != "3.5")')
s=s.replace('end else begin : halves','''end else if(DIV_MODE == "3.5")begin: fractional
 always @(HCLKIN or negedge RESETN)
 if(!RESETN)begin n=0;q=0;end
 else begin n=(n==6)?0:n+1;q=(n<4);end
 end else begin : halves''');(out/'prims.v').write_text(s)
(out/'tb.v').write_text('''`timescale 1ns/1ps
module tb;
 reg clk_27=0;always #18.5185 clk_27=~clk_27;
 wire sclk,cke,cs,ras,cas,we;wire[31:0]dq;wire[10:0]a;wire[1:0]ba;wire[3:0]dqm;
 tri dp,dn;pulldown(dp);pulldown(dn);
 nano20k_top dut(.clk_27(clk_27),.key_s1(1'b0),.key_s2(1'b0),.uart_rx(1'b1),.sd_dat0(1'b1),.usb_dp(dp),.usb_dn(dn),
 .O_sdram_clk(sclk),.O_sdram_cke(cke),.O_sdram_cs_n(cs),.O_sdram_cas_n(cas),.O_sdram_ras_n(ras),.O_sdram_wen_n(we),
 .IO_sdram_dq(dq),.O_sdram_addr(a),.O_sdram_ba(ba),.O_sdram_dqm(dqm));
 sdram_model m(.clk(sclk),.nCS(cs),.nRAS(ras),.nCAS(cas),.nWE(we),.BA(ba),.A(a),.DQ(dq),.DQM(dqm));
 integer phases=0,verifies=0,executes=0;
 always #50000000 begin $display("%t progress phase3=%0d verify=%0d phase4=%0d ADDR=%h",$time,phases,verifies,executes,dut.sys_inst.ADDR);$fflush();end
 always @(posedge dut.clk_cpu)if(dut.sys_inst.IORQ && dut.sys_inst.CPU_CE && dut.sys_inst.WR && dut.sys_inst.PORT_ADDR==16'he0)begin
 $display("%t MEMTEST E0 %04x",$time,dut.sys_inst.CPU_DOUT);$fflush();
 case(dut.sys_inst.CPU_DOUT)
 16'h30:phases=phases+1;
 16'h31:verifies=verifies+1;
 16'h40:executes=executes+1;
 16'hbad:$fatal(1,"BIOS MEMTEST failure");
 16'h600d:begin
 if(phases!=16||verifies!=16||executes!=16||m.errors!=0)$fatal(1,"incomplete memory test or SDRAM protocol errors");
 $display("PASS Next186/cache/SDRAM MEMTEST (idle external USB model): 16 phase3 64KiB fill/evict/verify iterations plus16 generated-code phase4 iterations; SDRAM protocol clean");$finish;
 end
 endcase
 end
 initial begin #8000000000;$fatal(1,"MEMTEST timeout phase3=%0d verify=%0d phase4=%0d",phases,verifies,executes);end
endmodule
''')
files=[]
for line in (r/'build/nano20k.tcl').read_text().splitlines():
 m=re.match(r'add_file -type verilog ([^\s]+)',line)
 if m:
  p=m[1].replace('$root',str(root))
  files.append(str(out/'gw_init.v') if p.endswith('/gw_init.v') else p)
skip=set('DE2-115Main.v sdram.v cache.v sr_font.v DAC_SRAM.v instrmem.v datamem16.v q16.v sndfifo.v fifo.v qdsp.v'.split())
for pat in ('rtl/*.v','rtl/*.sv','rtl/Next186/*.v','rtl/jtopl/hdl/jtopl*.v','gowin/usb/rtl/*.v','gowin/usb/vendor/host/*.v','gowin/usb/vendor/phy/*.v'):
 files += [str(p) for p in sorted(root.glob(pat)) if p.name not in skip and 'jtopll' not in p.name]
(out/'idle_usb_model.v').write_text('// Physical wrapper. External 22k pulldowns; D+=27, D-=28.\nmodule usb_host_probe #(parameter STORAGE=0)(\n input storage_clk,storage_read,storage_write,input [3:0] storage_addr,\n input [15:0] storage_wdata,output [15:0] storage_rdata,input mouse_ready,output mouse_valid,output [23:0] mouse_report,input [2:0] led_state,input report_ready,output report_valid,output [63:0] report,input clk,locked,inout usb_dp,usb_dn,\n output [7:0] stage,error,output [63:0] descriptor,\n output reset_active,output success,output [31:0] last_status,output key_down,output mouse_motion,output mouse_down);\n reg [3:0] reset_pipe=0;\n always @(posedge clk or negedge locked)\n if(!locked) reset_pipe<=0;else reset_pipe<={reset_pipe[2:0],1\'b1};\n assign reset_active=!reset_pipe[3];\n assign storage_rdata=0;assign mouse_valid=0;assign mouse_report=0;\n assign report_valid=0;assign report=0;assign stage=0;assign error=0;\n assign descriptor=0;assign success=0;assign last_status=0;\n assign key_down=0;assign mouse_motion=0;assign mouse_down=0;\n always @(posedge storage_clk)if(storage_read||storage_write)$fatal(1,"MEMTEST unexpectedly accessed modeled USB storage");\nendmodule\n')
files=[p for p in files if not p.endswith('/usb_host_probe.v')]+[str(out/'idle_usb_model.v')]
cmd=['verilator','--binary','--timing','-j','2','-O2','--x-initial','0','--x-assign','0','-Wno-fatal','-Wno-lint','-Wno-style','-Wno-MULTIDRIVEN','-Wno-UNOPTFLAT','-Wno-INITIALDLY','-Wno-COMBDLY','-Wno-BLKANDNBLK','-Wno-TIMESCALEMOD','-DSIM_NO_RAM_CLEAR','--top-module','tb','--Mdir',str(out/'obj'),'-o','tb','-I'+str(root/'rtl'),'-I'+str(root/'gowin/usb/vendor/host'),*files,str(out/'prims.v'),str(root/'gowin/sim/sdram_model.v'),str(out/'tb.v')]
with (out/'compile.log').open('w') as f:subprocess.run(cmd,stdout=f,stderr=subprocess.STDOUT,check=True)
print('MEMTEST system simulation compiled',flush=True)
with (out/'run.log').open('w') as f:subprocess.run([str(out/'obj/tb')],cwd=root/'rtl',stdout=f,stderr=subprocess.STDOUT,check=True,timeout=2400)
print('\n'.join((out/'run.log').read_text().splitlines()[-8:]))
