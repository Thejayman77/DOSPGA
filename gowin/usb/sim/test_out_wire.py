"""Exact board WRITE bytes, wire CRC checks, NAK retry, and a bad-CRC control."""
from pathlib import Path
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[3]
usb = repo / 'gowin/usb'
with tempfile.TemporaryDirectory() as tmp:
    binary = str(Path(tmp) / 'out-wire')
    sources = [usb / 'sim/tb_hub.v']
    for directory in ('rtl', 'vendor/host', 'vendor/phy'):
        sources.extend(sorted((usb / directory).glob('*.v')))
    subprocess.run(['iverilog', '-g2012', '-DGW_USB_STORAGE', '-I', str(usb / 'vendor/host'),
                    '-s', 'tb_hub', '-Ptb_hub.STORAGE=1', '-Ptb_hub.MOUSE_ENABLE=1',
                    '-o', binary, *map(str, sources)], check=True)
    for name, flags, negative in (
        ('exact board bytes', [], False),
        ('NAK each packet before ACK', ['+OUT_NAK_ONCE'], False),
        ('malformed ACK captured as two bytes', ['+BAD_OUT_HANDSHAKE'], False),
        *[(f'no peer response packet {i}', [f'+OUT_SILENCE_ROUND={i}'], False) for i in (0,1,2,8)],
        ('bad transmitted CRC rejected', ['+BAD_HOST_CRC'], True),
    ):
        result = subprocess.run(['vvp', binary, '+MODE=17',
                                 '+OUT_FIXTURE=' + str(usb / 'sim/fixtures/uout5-write.hex'),
                                 *flags], capture_output=True, text=True, timeout=60)
        if negative:
            assert result.returncode != 0 and 'host DATA wire CRC invalid' in result.stdout, result.stdout
        else:
            assert result.returncode == 0 and 'PASS' in result.stdout, result.stdout + result.stderr
        print('PASS:', name)
