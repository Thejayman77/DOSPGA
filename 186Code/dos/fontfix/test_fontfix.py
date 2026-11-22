"""Run the installer as 16-bit machine code; verify exact memory changes."""
from pathlib import Path
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR
from unicorn.x86_const import *
root = Path(__file__).resolve().parents[3]
old = (root/'186Code/BIOS/BIOS_JSJ.com').read_bytes()
font = (root/'186Code/BIOS/fonts/cga8x8.bin').read_bytes()
new = Path(sys.argv[2]).read_bytes()
assert len(new) == len(old) == 16384
assert new[0x3a6e:0x3e6e] == font, 'BIOS legacy font missing or misplaced'
binary = Path(sys.argv[1]).read_bytes()
for case in ('blank', 'installed', 'occupied', 'wrong_bios'):
    u = Uc(UC_ARCH_X86, UC_MODE_16)
    u.mem_map(0, 0x200000)
    bios = bytearray(old)
    if case == 'installed': bios[0x3a6e:0x3e6e] = font
    if case == 'occupied': bios[0x3a6e+777] = 0x42
    if case == 'wrong_bios': bios[0] ^= 1
    u.mem_write(0xfc000, bytes(bios))
    u.mem_write(0x10100, binary)
    for r in (UC_X86_REG_CS,UC_X86_REG_DS,UC_X86_REG_ES,UC_X86_REG_SS): u.reg_write(r,0x1000)
    u.reg_write(UC_X86_REG_SP,0xfffe)
    result=[]
    def intr(u,n,_):
        assert n==0x21
        ax=u.reg_read(UC_X86_REG_AX)
        if ax>>8==0x4c:
            result.append(ax&255);u.emu_stop()
        else: assert ax>>8==9
    u.hook_add(UC_HOOK_INTR,intr)
    u.emu_start(0x10100,0x20000,count=10000)
    expected=bytearray(bios)
    if case in ('blank','installed'): expected[0x3a6e:0x3e6e]=font
    assert bytes(u.mem_read(0xfc000,16384))==expected,case
    assert result==[0 if case in ('blank','installed') else 1],(case,result)
    print(case,'PASS')
print('BIOS: legacy font occupies the intended 1024-byte slot PASS')
