"""Replay compiled DOS BOT traffic through RTL/PHY, using modeled SCSI responses.

This is a differential sequence replay, not live CPU/RTL co-simulation or an
independent model of a physical stick's firmware. Initialization control and
discovery queries execute in the software model; bulk packets and per-OUT CRC
queries are replayed.
"""
from pathlib import Path
import subprocess
import sys
import tempfile
from unicorn.x86_const import UC_X86_REG_AX

repo = Path(__file__).resolve().parents[3]
usb = repo / 'gowin/usb'
sys.path[:0] = [str(usb / 'dos'), str(usb / 'dos/block')]
from usbfiles_model import run
from test_usbfiles import Disk
from test_uout import config, original

with tempfile.TemporaryDirectory() as td:
    p = Path(td)
    d = Disk('mbr32')
    d.last = 60948479
    replacement = bytes(int(x, 16) for x in (usb / 'sim/fixtures/uout5-write.hex').read_text().split())[31:]
    config(p / 'UOUTCFG.inc', 35264, d.last, original, replacement)
    for n in range(3):
        d.sectors[35264+n] = original[n*512:(n+1)*512]
    writes = []
    def write(lba, data):
        writes.append(lba)
        d.sectors[lba] = data
    d.write = write
    d.writes = writes
    subprocess.run([str(repo / 'tools/asm/bin/jwasm'), '-q', '-bin', '-DUSB_PACKET_LOG=1',
                    '-I'+str(p), '-I'+str(usb / 'dos'), '-Fo'+str(p / 'UOUT.COM'),
                    str(usb / 'dos/block/UOUT.asm')], check=True)
    exits = []
    def intr(cpu, number):
        assert number == 0x21
        ax = cpu.reg_read(UC_X86_REG_AX)
        if ax >> 8 == 0x4c:
            exits.append(ax & 255)
            cpu.emu_stop()
        else:
            assert ax >> 8 in (9, 2)
    trace = []
    run((p / 'UOUT.COM').read_bytes(), disk=d, fault='sync_unsupported',
        media_state={'cache_mode':'disabled'}, bios_interrupt=intr, packet_trace=trace,
        executor=lambda cpu: cpu.emu_start(0x10100, 0, count=3000000))
    assert exits == [0] and writes == [35265]
    assert d.read(35265) == replacement
    assert d.read(35264) == original[:512] and d.read(35266) == original[1024:]
    bulk = []
    opcodes = []
    cache_short = failed_csw = False
    for command, before, result, after in trace:
        op = command & 3
        if op not in (1, 2) and not (op == 3 and ((command >> 32)&65535) == 65):
            continue
        length = (command >> 32) & 65535
        assert (length <= 64 or op == 3) and result >> 16 == 0
        payload = bytes(64) if op == 3 else before[:length] if op == 2 else after[:result & 65535]
        if op == 2 and length == 31 and payload[:4] == b'USBC':
            opcodes.append(payload[15])
        if op == 1 and result == 24 and payload[:6] == bytes([23,0,0,0,8,18]):
            cache_short = True
        if op == 1 and result == 13 and payload[:4] == b'USBS' and payload[-1] == 1:
            failed_csw = True
        # Simulated hub enumerates address4, EP4 IN/OUT instead of model5 EP1/2.
        # Keep length, toggle, operation and all payload bytes unchanged.
        if op != 3:
            command = (command & ~((127 << 2) | (15 << 9))) | (4 << 2) | (4 << 9)
        bulk.append((command, result, payload.ljust(64, b'\0')))
    assert cache_short and failed_csw
    write_index = opcodes.index(0x2a)
    assert opcodes[write_index-3:write_index] == [0x35, 3, 0x1a], opcodes
    # Residue40 on successful cache-page CSW must balance the 24-byte response.
    assert any((c&3)==1 and (r&65535)==13 and a[:4]==b'USBS' and
               int.from_bytes(a[8:12], 'little')==40 and a[12]==0 for c,b,r,a in trace)
    (p / 'commands.hex').write_text(''.join(f'{c:032x}\n' for c,r,b in bulk))
    (p / 'results.hex').write_text(''.join(f'{r:08x}\n' for c,r,b in bulk))
    (p / 'payload.hex').write_text(''.join(f'{v:02x}\n' for c,r,b in bulk for v in b))
    print('DOS model PASS; opcodes:', ' '.join(f'{v:02X}' for v in opcodes), flush=True)
    sources = [usb / 'sim/tb_hub.v']
    for directory in ('rtl', 'vendor/host', 'vendor/phy'):
        sources.extend(sorted((usb / directory).glob('*.v')))
    subprocess.run(['iverilog', '-g2012', '-DGW_USB_STORAGE', '-I', str(usb / 'vendor/host'),
                    '-s', 'tb_hub', '-Ptb_hub.STORAGE=1', '-Ptb_hub.MOUSE_ENABLE=1',
                    '-o', str(p / 'sim'), *map(str, sources)], check=True)
    result = subprocess.run(['vvp', str(p / 'sim'), '+MODE=19', '+REPLAY_COUNT='+str(len(bulk)),
                             '+REPLAY_COMMAND='+str(p / 'commands.hex'),
                             '+REPLAY_RESULT='+str(p / 'results.hex'),
                             '+REPLAY_PAYLOAD='+str(p / 'payload.hex')],
                            capture_output=True, text=True, timeout=120)
    print(result.stdout, end='')
    assert result.returncode == 0 and 'PASS complete bulk sequence' in result.stdout, result.stderr
