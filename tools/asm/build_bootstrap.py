#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 JSJ Designs LLC
"""Regenerate cache_bootload.mif from the LGPL Next186 bootstrap assembly."""
import argparse
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def generate(assembler):
    source = ROOT / '186Code/BIOS/bootload_BIOS_SD/bootstrap.asm'
    with tempfile.TemporaryDirectory() as directory:
        output = Path(directory) / 'bootstrap.com'
        subprocess.run([str(assembler), '-q', '-bin', '-Fo', str(output), str(source)],
                       cwd=source.parent, check=True)
        image = output.read_bytes()
    # COM origin is 0x100; the deployment prefix precedes the cache image at
    # assembly origin 0x200. The last 1 KiB includes the CPU reset vector.
    if len(image) != 0x500 or image[-16:-11] != bytes.fromhex('EA00FC00F0'):
        raise ValueError('Unexpected bootstrap layout/reset vector')
    image = image[0x100:]
    header = ('-- SPDX-License-Identifier: LGPL-2.1-or-later\n'
              '-- Copyright (C) 2013 Nicolae Dumitrache\n'
              '-- Regeneration tooling/encoding clarification: JSJ Designs LLC, 2026.\n'
              '-- Generated from 186Code/BIOS/bootload_BIOS_SD/bootstrap.asm\n'
              '-- by tools/asm/build_bootstrap.py; no vendor-generated IP used.\n'
              '-- See docs/licenses/LGPL-2.1.txt and the assembly source notice.\n'
              'WIDTH=32;\nDEPTH=4096;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n')
    rows = ''.join(f'{i // 4:04X} : {int.from_bytes(image[i:i+4], "little"):08X};\n'
                   for i in range(0, len(image), 4))
    return header + rows + '[0100..0FFF] : 00000000;\nEND;\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assembler', type=Path, default=ROOT / 'tools/asm/bin/jwasm')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    text = generate(args.assembler.resolve())
    destination = ROOT / 'rtl/cache_bootload.mif'
    if args.check:
        if destination.read_text() != text:
            raise SystemExit('cache_bootload.mif differs from regenerated output')
    else:
        destination.write_text(text)
    print('Bootstrap MIF verified' if args.check else 'Bootstrap MIF regenerated')
