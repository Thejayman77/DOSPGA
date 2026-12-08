#!/bin/zsh
# Unit lockstep of gowin/rtl/gw_jtopl_sh.v against the upstream jtopl shift
# registers (renamed ref_* here; rtl/jtopl is not modified).
set -e
ROOT=${0:A:h:h:h}
T=$(mktemp -d)
sed 's/^module jtopl_sh /module ref_jtopl_sh /' $ROOT/rtl/jtopl/hdl/jtopl_sh.v > $T/ref_sh.v
sed 's/^module jtopl_sh_rst /module ref_jtopl_sh_rst /' $ROOT/rtl/jtopl/hdl/jtopl_sh_rst.v > $T/ref_sh_rst.v
grep -q "module ref_jtopl_sh " $T/ref_sh.v && grep -q "module ref_jtopl_sh_rst " $T/ref_sh_rst.v
iverilog -g2012 -s tb_jtopl_sh -o $T/tb $ROOT/gowin/sim/tb_jtopl_sh.v $ROOT/gowin/rtl/gw_jtopl_sh.v $T/ref_sh.v $T/ref_sh_rst.v
vvp -n $T/tb | tee $T/out.txt
grep -q '^PASS' $T/out.txt
