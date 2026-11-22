#!/usr/bin/env python3
"""Rewrite a Gowin .vg netlist so every LUT1-LUT4 instance becomes an
equivalent continuous assignment, F = INIT[{I3,I2,I1,I0}] (Gowin's LUT
semantics, IDE/simlib/gw2a/prim_sim.v), with INIT taken from its defparam.
Other primitives are left for Gowin's own models. This keeps Verilator from
building one C++ class per distinct LUT INIT value.

Instance names repeat across modules, so each module is rewritten on its own,
with only that module's defparams. Afterwards the result is verified: for
every module, the multiset of (output, inputs, INIT) of its original LUT
instances must equal that of the generated assignments, and no LUT defparam
may be left over or missing. Any mismatch aborts.
  inline_luts.py IN.vg OUT.vg
"""
import re
import sys
from collections import Counter

MOD = re.compile(r"^module (\S+) \((.*?)^endmodule", re.S | re.M)
INST = re.compile(r"^(\s*)(LUT[1-4])\s+(\\\S+\s|\S+)\s*\((.*?)\);", re.S | re.M)
PIN = re.compile(r"\.(\w+)\(\s*([^()]*?)\s*\)")
DEF = re.compile(r"^\s*defparam\s+(\\\S+\s|\S+)\.INIT\s*=\s*([0-9]+'h[0-9A-Fa-f]+);\n", re.M)
ASSIGN = re.compile(r"^\s*assign (.+?) = \(([0-9]+'h[0-9A-Fa-f]+) >> \{(.*?)\}\) & 1'b1; // LUT\d (\S+)$", re.M)


def lut_tuples(body):
    """(F, I_{k-1}..I0, INIT value) for each LUT instance in a module body."""
    inits = {k.strip(): v for k, v in DEF.findall(body)}
    out = []
    for m in INST.finditer(body):
        ind, typ, name, conns = m.groups()
        name = name.strip()
        pins = {p: v.strip() for p, v in PIN.findall(conns)}
        k = int(typ[3])
        out.append((name, typ, pins.get("F"), tuple(pins.get("I%d" % i, "1'b0") for i in reversed(range(k))),
                    inits.get(name)))
    return out


def rewrite(body):
    inits = {k.strip(): v for k, v in DEF.findall(body)}
    used = set()

    def repl(m):
        ind, typ, name, conns = m.groups()
        name = name.strip()
        pins = {p: v.strip() for p, v in PIN.findall(conns)}
        k = int(typ[3])
        if name not in inits or "F" not in pins:
            return m.group(0)
        used.add(name)
        # escaped identifiers (\name) must end in whitespace before , } or =
        sel = ",".join(pins.get("I%d" % i, "1'b0") + " " for i in reversed(range(k)))
        return "%sassign %s = (%s >> {%s}) & 1'b1; // %s %s" % (ind, pins["F"] + " ", inits[name], sel, typ, name)

    body = INST.sub(repl, body)
    body = DEF.sub(lambda m: "" if m.group(1).strip() in used else m.group(0), body)
    return body, used


def main():
    src = open(sys.argv[1]).read()
    out, n, pos = [], 0, 0
    for m in MOD.finditer(src):
        out.append(src[pos:m.start()])
        orig = m.group(0)
        new, used = rewrite(orig)
        # ---- verify this module ----
        want = Counter((t[2], t[3], int(t[4].split("'h")[1], 16)) for t in lut_tuples(orig) if t[4] and t[2])
        got = Counter()
        for a in ASSIGN.finditer(new):
            f = a.group(1).strip()
            ins = tuple(x.strip() for x in a.group(3).split(","))
            got[(f, ins, int(a.group(2).split("'h")[1], 16))] += 1
        left = [t for t in lut_tuples(new)]
        if want != got or left:
            sys.exit("VERIFY FAILED in module %s: %d expected LUTs, %d assignments, %d LUT instances left"
                     % (m.group(1), sum(want.values()), sum(got.values()), len(left)))
        n += len(used)
        out.append(new)
        pos = m.end()
    out.append(src[pos:])
    open(sys.argv[2], "w").write("".join(out))
    print("inlined %d LUTs; every module verified against its original truth tables" % n)


if __name__ == "__main__":
    main()
