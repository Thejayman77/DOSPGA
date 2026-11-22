"""Simulate the verbatim SD sequencer from ddr_186.v at both clock rates."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[3]
s=(root/'rtl/ddr_186.v').read_text()
decl=s[s.index('`ifdef SIM_SD_FAST'):s.index('// GPIO interface')]
logic=s[s.index('\t\tsd_do_s <='):s.index('\n\t\tif(KB_RST || BTN_RESET)')]
tb=r'''
module tb;
reg clk_cpu=0; always #5 clk_cpu=~clk_cpu;
reg [18:0] rstcount=0;
reg SD_DO=1,SD_CK=0,SD_n_CS=1;
wire SD_DI;
reg IORQ=0,CPU_CE=0,INPUT_STATUS_OE=1,WR=1,WORD=0;
reg [15:0] CPU_DOUT=0;
DECL
always @(posedge clk_cpu) begin
LOGIC
end
integer half_period, i, j;
reg [7:0] rx;
task tick; begin @(posedge clk_cpu); #1; end endtask
task command(input [15:0] value); begin
 @(negedge clk_cpu);CPU_DOUT=value;WORD=1;IORQ=1;CPU_CE=1;
 tick; @(negedge clk_cpu);IORQ=0;CPU_CE=0;
 if(sd_busy || SD_CK) $fatal(1,"word command generated clock");
end endtask
task bit_transfer(input tx,input response,input integer half_n); begin
 @(negedge clk_cpu);CPU_DOUT={8'b0,tx,7'b0};WORD=0;IORQ=1;CPU_CE=1;
 tick;
 if(!sd_busy || SD_CK || SD_DI!==tx) $fatal(1,"start/setup");
 @(negedge clk_cpu);IORQ=0;CPU_CE=0;SD_DO=response;
 for(j=1;j<=2*half_n;j=j+1) begin
  tick;
  if(SD_DI!==tx) $fatal(1,"MOSI changed during bit");
  if(SD_CK !== (j>=half_n && j<2*half_n)) $fatal(1,"clock width at %d",j);
  if(sd_busy !== (j<2*half_n)) $fatal(1,"wait state length");
 end
 if(SDI[0]!==response) $fatal(1,"MISO sample");
end endtask
task byte_transfer(input [7:0] tx,input [7:0] response,input integer half_n); begin
 for(i=7;i>=0;i=i-1) bit_transfer(tx[i],response[i],half_n);
 if(SDI!==response) $fatal(1,"shifted receive byte");
end endtask
initial begin
 tick;rstcount=19'h40000;
 if(sd_fast || !SD_n_CS) $fatal(1,"reset state");
 byte_transfer(8'ha5,8'h3c,SD_INIT_HALF);
 command(16'h5241);
 if(!sd_fast || !SD_n_CS) $fatal(1,"fast command");
 command(16'h01ff);
 if(!sd_fast || SD_n_CS) $fatal(1,"select preserves speed");
 byte_transfer(8'h96,8'h69,4);
 command(16'h0000);
 if(!sd_fast || !SD_n_CS) $fatal(1,"deselect preserves speed");
 command(16'h5242);
 if(!sd_fast) $fatal(1,"unrelated word changed speed");
 command(16'h5240);
 if(sd_fast || !SD_n_CS) $fatal(1,"slow command");
 byte_transfer(8'hff,8'h00,SD_INIT_HALF);
 command(16'h5241);
 @(negedge clk_cpu);CPU_DOUT=0;WORD=0;IORQ=1;CPU_CE=1;tick;
 @(negedge clk_cpu);IORQ=0;CPU_CE=0;rstcount=0;tick;
 if(sd_busy || sd_fast || SD_CK || !SD_n_CS || SDI!==8'hff) $fatal(1,"reset during bit");
 rstcount=19'h40000;
 byte_transfer(8'h00,8'hff,SD_INIT_HALF);
 $display("PASS SD sequencer: clock widths, wait states, MOSI/MISO, CS, speed decode, reset during fast transfer");
 $finish;
end
endmodule
'''.replace('DECL',decl).replace('LOGIC',logic)
with tempfile.TemporaryDirectory() as d:
 p=Path(d);(p/'tb.v').write_text(tb)
 for flags in ([],['-DSIM_SD_FAST']):
  subprocess.run(['iverilog','-g2012',*flags,'-s','tb','-o',str(p/'sim'),str(p/'tb.v')],check=True)
  subprocess.run(['vvp',str(p/'sim')],check=True)
