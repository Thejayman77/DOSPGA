"""Mode 13h BIOS services on the assembled BIOS (unicorn, flat A000 memory).
Usage: python test_mode13.py BIOS.com
Checks: INT 10h AX=0013h loads all 256 IBM VGA default DAC colours; AH=09h/0Ah
draw 8x8 INT43 glyphs (foreground BL, background 0) with wrap and bottom clip,
never touching B800 text memory; AH=06h/07h scroll/clear windows against a
reference model, with clipping; AH=0Eh TTY prints and scrolls in colour 0;
registers preserved."""
from pathlib import Path
import random, struct, sys
from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR, UC_HOOK_INSN, UC_HOOK_MEM_WRITE
from unicorn.x86_const import *
image = Path(sys.argv[1]).read_bytes()
assert len(image) == 16384
pattern = bytes.fromhex('fbfc1e566a401f80fc4f')
assert image.count(pattern) == 1
entry = 0xc000 + image.index(pattern)

# IBM VGA default palette, entries 0-255, 6-bit (written out per the IBM
# table, independently of the BIOS generator).
EGA16 = [(0,0,0),(0,0,42),(0,42,0),(0,42,42),(42,0,0),(42,0,42),(42,21,0),(42,42,42),
         (21,21,21),(21,21,63),(21,63,21),(21,63,63),(63,21,21),(63,21,63),(63,63,21),(63,63,63)]
GREYS = [0,5,8,11,14,17,20,24,28,32,36,40,45,50,56,63]
def wheel(lo, a, b, c, hi):
    seq = [lo, a, b, c, hi]
    ramp_up = [seq[i] for i in range(5)]          # lo..hi
    ramp_dn = ramp_up[::-1]
    out = []
    for v in ramp_up: out.append((v, lo, hi))      # blue -> magenta: red rises
    for v in ramp_dn[1:]: out.append((hi, lo, v))  # magenta -> red: blue falls
    for v in ramp_up[1:]: out.append((hi, v, lo))  # red -> yellow: green rises
    for v in ramp_dn[1:]: out.append((v, hi, lo))  # yellow -> green: red falls
    for v in ramp_up[1:]: out.append((lo, hi, v))  # green -> cyan: blue rises
    for v in ramp_dn[1:-1]: out.append((lo, v, hi))  # cyan -> blue: green falls
    assert len(out) == 24
    return out
GROUPS = [(0,16,31,47,63),(31,39,47,55,63),(45,49,54,58,63),
          (0,7,14,21,28),(14,17,21,24,28),(20,22,24,26,28),
          (0,4,8,12,16),(8,10,12,14,16),(11,12,13,15,16)]
VGA256 = EGA16 + [(g,g,g) for g in GREYS] + [c for grp in GROUPS for c in wheel(*grp)] + [(0,0,0)] * 8
assert len(VGA256) == 256

class Machine:
    def __init__(self):
        self.u = u = Uc(UC_ARCH_X86, UC_MODE_16)
        u.mem_map(0, 0x200000); u.mem_write(0xfc000, image)
        self.dac = [[0, 0, 0] for _ in range(256)]; self.dac_w = 0; self.dac_c = 0
        self.text_writes = 0
        u.hook_add(UC_HOOK_INTR, self.interrupt)
        u.hook_add(UC_HOOK_INSN, self.inp, None, 1, 0, UC_X86_INS_IN)
        u.hook_add(UC_HOOK_INSN, self.out, None, 1, 0, UC_X86_INS_OUT)
        u.hook_add(UC_HOOK_MEM_WRITE, self.text, None, 0xb0000, 0xbffff)
    def interrupt(self, u, num, _):
        assert num == 0x10, num
        sp = u.reg_read(UC_X86_REG_SP); ss = u.reg_read(UC_X86_REG_SS)
        for val in (u.reg_read(UC_X86_REG_EFLAGS) & 65535, u.reg_read(UC_X86_REG_CS), u.reg_read(UC_X86_REG_IP)):
            sp = (sp - 2) & 65535; u.mem_write(ss * 16 + sp, struct.pack('<H', val))
        u.reg_write(UC_X86_REG_SP, sp); u.reg_write(UC_X86_REG_CS, 0xf000); u.reg_write(UC_X86_REG_IP, entry)
    def inp(self, u, port, size, _):
        return 8 if port == 0x3da else 0
    def out(self, u, port, size, value, _):
        for i in range(size):
            p, v = port + i, (value >> (8 * i)) & 255
            if p == 0x3c8: self.dac_w, self.dac_c = v, 0
            elif p == 0x3c9:
                self.dac[self.dac_w][self.dac_c] = v & 63; self.dac_c += 1
                if self.dac_c == 3: self.dac_c = 0; self.dac_w = (self.dac_w + 1) & 255
    def text(self, *a): self.text_writes += 1
    def word(self, a): return struct.unpack('<H', self.u.mem_read(a, 2))[0]
    def vga(self): return bytearray(self.u.mem_read(0xa0000, 64000))
    def setvga(self, b): self.u.mem_write(0xa0000, bytes(b))
    def call(self, ax, bx=0, cx=0, dx=0, preserve=True):
        u = self.u
        regs = {UC_X86_REG_AX: ax, UC_X86_REG_BX: bx, UC_X86_REG_CX: cx, UC_X86_REG_DX: dx,
                UC_X86_REG_DS: 0x2222, UC_X86_REG_ES: 0x1234, UC_X86_REG_BP: 0x4567, UC_X86_REG_SI: 0x3456, UC_X86_REG_DI: 0x5678}
        for r, v in regs.items(): u.reg_write(r, v)
        u.reg_write(UC_X86_REG_CS, 0xf000); u.reg_write(UC_X86_REG_IP, entry)
        u.reg_write(UC_X86_REG_SS, 0); u.reg_write(UC_X86_REG_SP, 0x8000)
        u.mem_write(0x8000, struct.pack('<HHH', 0x7000, 0, 0x202))
        u.emu_start(0xf0000 + entry, 0x7000, count=5000000)
        assert u.reg_read(UC_X86_REG_IP) == 0x7000 and u.reg_read(UC_X86_REG_SP) == 0x8006, 'BIOS did not return'
        if preserve:
            for r, v in regs.items(): assert u.reg_read(r) == v, ('register', hex(ax), r, hex(v), hex(u.reg_read(r)))
    def cursor(self, row, col): self.u.mem_write(0x450, bytes([col, row]))
    def glyph(self, ch):
        off, seg = struct.unpack('<HH', self.u.mem_read(0x43 * 4, 4))
        return bytes(self.u.mem_read(seg * 16 + off + ch * 8, 8))

def draw(img, glyph, fg, row, col):
    for y in range(8):
        for x in range(8):
            img[(row * 8 + y) * 320 + col * 8 + x] = fg if glyph[y] & (0x80 >> x) else 0

def scroll_model(img, ah, lines, fill, top, left, bottom, right):
    bottom = min(bottom, 24); right = min(right, 39)
    if bottom < top or right < left: return img
    h = bottom - top + 1
    if lines == 0 or lines > h: lines = h
    out = bytearray(img)
    for y in range(top * 8, (bottom + 1) * 8):
        src = y + lines * 8 if ah == 6 else y - lines * 8
        inside = top * 8 <= src < (bottom + 1) * 8
        for x in range(left * 8, (right + 1) * 8):
            out[y * 320 + x] = img[src * 320 + x] if inside else fill
    return out

m = Machine()
m.call(0x0013, preserve=False)
assert m.u.mem_read(0x449, 1)[0] == 0x13 and m.word(0x44a) == 40 and m.word(0x485) == 8 and m.u.mem_read(0x484, 1)[0] == 24
bad = [(i, m.dac[i], VGA256[i]) for i in range(256) if tuple(m.dac[i]) != VGA256[i]]
assert not bad, f'DAC mismatch at {len(bad)} entries, first {bad[:4]}'
assert m.vga() == bytearray(64000), 'mode set did not clear A000'
n = 1
# AH=09h / 0Ah single characters, colours incl. bit 7 (no XOR in 256-colour mode)
img = m.vga()
for ah, ch, fg, row, col in [(9, ord('A'), 15, 0, 0), (0xa, ord('g'), 0x2c, 3, 5), (9, 0xdb, 0x9f, 24, 39), (9, ord('A'), 3, 0, 0)]:
    m.cursor(row, col); draw(img, m.glyph(ch), fg, row, col)
    m.call((ah << 8) | ch, fg, 1)
    assert m.vga() == img, ('char', ah, ch, fg, row, col)
    assert bytes(m.u.mem_read(0x450, 2)) == bytes([col, row]), 'AH09/0A moved the cursor'
    n += 1
# repeat count wraps to the next row and clips at the bottom-right corner
m.cursor(0, 38); m.call(0x0a00 | ord('W'), 0x41, 4)
for cell in range(4): draw(img, m.glyph(ord('W')), 0x41, *divmod(38 + cell, 40))
assert m.vga() == img, 'wrap'
m.cursor(24, 37); m.call(0x0900 | ord('Z'), 0x22, 9)
for cell in range(3): draw(img, m.glyph(ord('Z')), 0x22, 24, 37 + cell)
assert m.vga() == img, 'bottom clip'
assert m.u.mem_read(0xa0000 + 64000, 1536) == bytes(1536), 'wrote past the visible screen'
n += 2
# scroll up/down: random picture, windows incl. clipped and clear-all
random.seed(13)
cases = [(6, 1, 0x11, 0, 0, 24, 39), (7, 2, 0x22, 3, 4, 10, 20), (6, 0, 0x33, 5, 5, 6, 6), (7, 30, 0x44, 0, 0, 24, 39),
         (6, 3, 0x55, 20, 30, 40, 60), (7, 1, 0x66, 12, 0, 12, 39), (6, 5, 0x77, 8, 8, 9, 9), (7, 0, 0x88, 2, 2, 1, 1)]
for ah, lines, fill, top, left, bottom, right in cases:
    pic = bytearray(random.getrandbits(8) for _ in range(64000)); m.setvga(pic)
    exp = scroll_model(pic, ah, lines, fill, top, left, bottom, right)
    m.call((ah << 8) | lines, fill << 8, (top << 8) | left, (bottom << 8) | right)
    assert m.vga() == exp, ('scroll', ah, lines, fill, top, left, bottom, right)
    n += 1
# TTY: print, CR/LF at the bottom row scrolls the screen in colour 0
pic = bytearray(random.getrandbits(8) for _ in range(64000)); m.setvga(pic)
m.cursor(24, 0)
for c in b'Hi':
    m.call(0x0e00 | c, 0x0f, preserve=False)
draw(pic, m.glyph(ord('H')), 0x0f, 24, 0); draw(pic, m.glyph(ord('i')), 0x0f, 24, 1)
assert m.vga() == pic, 'TTY characters'
m.call(0x0e0d, 0x0f, preserve=False); m.call(0x0e0a, 0x0f, preserve=False)
exp = scroll_model(pic, 6, 1, 0, 0, 0, 24, 39)
assert m.vga() == exp, 'TTY scroll'
assert bytes(m.u.mem_read(0x450, 2)) == bytes([0, 24]), 'TTY cursor'
n += 2
assert m.text_writes == 0, f'{m.text_writes} writes to B800 text memory in mode 13h'
print(f'PASS mode 13h: 256-colour default DAC, {n} character/scroll/TTY cases, no text-memory writes')
