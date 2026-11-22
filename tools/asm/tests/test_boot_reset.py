"""Execute the assembled BIOS entry and check audio and interrupt cleanup precede POST."""
from pathlib import Path
import sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN
from unicorn.x86_const import UC_X86_REG_CS, UC_X86_REG_IP, UC_X86_INS_OUT
image = Path(sys.argv[1]).read_bytes()
assert len(image) == 16384
u = Uc(UC_ARCH_X86, UC_MODE_16)
u.mem_map(0, 0x200000)
u.mem_write(0xfc000, image)
u.reg_write(UC_X86_REG_CS, 0xf000)
u.reg_write(UC_X86_REG_IP, 0xc05b)
writes = []
def out(cpu, port, size, value, _):
    writes.append((port, size, value))
    if port == 0x43:
        cpu.emu_stop()
u.hook_add(UC_HOOK_INSN, out, None, 1, 0, UC_X86_INS_OUT)
u.emu_start(0xfc05b, 0x100000, count=2000)
assert writes == ([(0x0d, 1, 0), (0x226, 1, 1), (0x226, 1, 0),
                   (0x21, 1, 255), (0xa1, 1, 255)]
                  + [(0xa0, 1, 0x20), (0x20, 1, 0x20)] * 8
                  + [(0x43, 1, 0x36)]), writes
print('PASS assembled BIOS: DMA masked, DSP reset, both PICs masked and ISR drained before POST')
