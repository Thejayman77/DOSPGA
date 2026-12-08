#!/bin/zsh
# Whole-OPL2 equivalence (gowin/sim/tb_jtopl_eq.v): upstream jtopl, every
# module renamed ref_* in a temporary copy (rtl/jtopl is not modified), vs the
# experiment file set: rtl/jtopl/hdl/jtopl*.v without jtopl_sh.v and
# jtopl_sh_rst.v (and without jtopll*), plus gowin/rtl/gw_jtopl_sh.v, exactly
# as the rejected OPL block-RAM build selected them (f827a2f; not in the
# production build since, see ROADMAP RESOURCE PASS step 2).
set -e
ROOT=${0:A:h:h:h}
H=$ROOT/rtl/jtopl/hdl
T=$(mktemp -d)
mkdir $T/ref
for f in $H/jtopl*.v; do
	[[ ${f:t} == jtopll* ]] && continue
	perl -pe 's/\bjtopl(\w*)\b/ref_jtopl$1/g' $f > $T/ref/${f:t}
done
grep -q "^module ref_jtopl2" $T/ref/jtopl2.v
DUT=()
for f in $H/jtopl*.v; do
	case ${f:t} in jtopll*|jtopl_sh.v|jtopl_sh_rst.v) continue;; esac
	DUT+=($f)
done
DUT+=($ROOT/gowin/rtl/gw_jtopl_sh.v)
# zero every no-reset shift register (upstream jtopl_sh instances) in both chips, as the FPGA powers up
python3 - $T/tb_jtopl_eq_init.vh <<'PY'
import sys
inst=[('u_base.u_eg.u_cntsh',1),('u_base.u_eg.u_fnumsh',4),('u_base.u_eg.u_blocksh',3),('u_base.u_op.u_delay',9),('u_base.u_op.u_condly',2)]
out=['initial begin : zero_sh','\tinteger i;']
for p,w in inst:
    out.append(f'\tfor (i = 0; i < {w}; i = i + 1) begin r.{p}.bits[i] = 0; d.{p}.sh.bits[i] = 0; end')
for n in ('u_csr0','u_csr1','u_csr2'):
    out.append(f'\tfor (i = 0; i < 26; i = i + 1) r.u_base.u_op.{n}.bits[i] = 0;')
out.append('end')
open(sys.argv[1],'w').write('\n'.join(out)+'\n')
PY
# SIMULATION: jtopl's own start values for its slot counter and divider (both chips)
iverilog -g2012 -DSIMULATION -DJTOPL2 -I $T -I $H -s tb_jtopl_eq -o $T/tb $ROOT/gowin/sim/tb_jtopl_eq.v $DUT $T/ref/*.v
cd $H && vvp -n $T/tb | tee $T/out.txt
grep -q '^PASS' $T/out.txt
