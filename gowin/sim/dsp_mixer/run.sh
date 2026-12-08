#!/bin/zsh
# DSP mixer check (gowin/sim/dsp_mixer/tb_dsp_mixer.v):
#  1. GowinSynthesis of sw_ctx.v (soundwave with the Nano 20K build's constant
#     inputs) with the experiment's attribute (syn_dspstyle=dsp on the mixer);
#  2. structural: its 18 ALU54D configurations must equal the candidate
#     build's (CAND=impl/gwsynthesis/nano20k.vg of the build under test);
#  3. that netlist on Gowin's primitive models vs the RTL, every clock.
#   CAND=gowin/runs/<run>/build/impl/gwsynthesis/nano20k.vg gowin/sim/dsp_mixer/run.sh
#   NEGCTL=1 ...: negative control, must report FAIL
set -e
ROOT=${0:A:h:h:h:h}
H=${0:A:h}
CAND=${CAND:?set CAND to the candidate netlist}
G=${GOWIN_EDA:-/Applications/GowinIDE.app/Contents/Resources/Gowin_EDA}/IDE
T=$(mktemp -d)
echo 'INS "sw" syn_dspstyle=dsp;' > $T/dsp.gsc
cat > $T/sw.tcl <<EOF
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18 -device_version C
add_file -type verilog $ROOT/gowin/rtl/gw_defines.v
add_file -type verilog $ROOT/rtl/soundwave.v
add_file -type verilog $ROOT/gowin/rtl/gw_fifo.v
add_file -type verilog $H/sw_ctx.v
add_file -type gsc $T/dsp.gsc
set_option -top_module sw_ctx
set_option -verilog_std sysv2017
set_option -output_base_name sw
run syn
EOF
(cd $T && DYLD_LIBRARY_PATH=$G/lib DYLD_FRAMEWORK_PATH=$G/lib $G/bin/gw_sh sw.tcl > syn.log 2>&1) || { tail -20 $T/syn.log; exit 1; }
NL=$T/impl/gwsynthesis/sw.vg
python3 - $CAND $NL <<'PY'
import re, sys, collections
def cfg(path, mods=None):
    t = open(path).read()
    if mods:
        t = '\n'.join(re.search(r'^module ' + m + r' [\s\S]*?^endmodule', t, re.M).group() for m in mods)
    out = collections.Counter()
    for n in re.findall(r'^  ALU54D (\S+) \(', t, re.M):
        out[tuple(sorted(re.sub(r'^defparam \S+?\.', '', l) for l in re.findall(r'^defparam ' + re.escape(n) + r'\.\S+=.*;', t, re.M)))] += 1
    return out
a, b = cfg(sys.argv[1], ['soundwave', 'sndfifo']), cfg(sys.argv[2])
print(f'structural: candidate {sum(a.values())} ALU54D, standalone {sum(b.values())}, configurations identical: {a == b}')
sys.exit(0 if a == b and sum(a.values()) == 18 else 1)
PY
perl -pe 's/\b(sw_ctx|soundwave|sndfifo)\b/g_$1/g' $NL > $T/net.v
grep -q '^module g_sw_ctx' $T/net.v
# the netlist's own GSR cell (GSRI tied high) is the one its primitives see:
# drive it from the testbench's configuration pulse
perl -0pi -e 's/(\n  GSR \S+ \(\n\s*\.GSRI\()VCC(\))/$1tb_dsp_mixer.gsr_n$2/' $T/net.v
grep -q 'GSRI(tb_dsp_mixer.gsr_n)' $T/net.v
# NEGCTL=1: negative control, the registered OPL left input (B register of
# lmix_base_0_s) bypassed: OPL one cycle early, no feedback; must FAIL
if [[ $NEGCTL == 1 ]]; then perl -pi -e "s/^(defparam lmix_base_0_s\.BREG=)1'b1;/\${1}1'b0;/" $T/net.v; grep -q "lmix_base_0_s.BREG=1'b0" $T/net.v; echo 'NEGATIVE CONTROL: lmix_base_0_s B register (registered OPL left input) bypassed'; fi
iverilog -g2012 -s tb_dsp_mixer -o $T/tb -I $ROOT/rtl $ROOT/gowin/rtl/gw_defines.v $H/tb_dsp_mixer.v $H/sw_ctx.v $ROOT/rtl/soundwave.v \
	$ROOT/gowin/rtl/gw_fifo.v $T/net.v $G/simlib/gw2a/prim_sim.v 2>&1 | grep -v -i "warning\|^\s*$" || true
vvp -n $T/tb | tee $T/out.txt
grep -q '^PASS' $T/out.txt
