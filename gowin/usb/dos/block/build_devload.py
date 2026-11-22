#!/usr/bin/env python3
"""Build DEVLOAD 3.25 for 8086/80186, instead of its 386-dependent release COM.
Usage: python3 build_devload.py devload.zip output-directory
The output retains the modified source and upstream license for distribution.
"""
import hashlib
from pathlib import Path
import subprocess
import sys
import zipfile
archive, output = Path(sys.argv[1]), Path(sys.argv[2])
assert hashlib.sha256(archive.read_bytes()).hexdigest() == '12ede62f3dbf2c6e2e02a66838102d72d9b00d13f077951d0f184d96c9f76b0c', 'Unexpected upstream archive'
output.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(archive) as z:
    source = z.read('source/devload/devload.asm').decode('ascii').replace('\r\n', '\n')
    (output/'DEVLIC.TXT').write_bytes(z.read('source/devload/licence.txt'))
# NASM expands long conditional branches into inverted short Jcc + near JMP.
# Without CPU 8086 the upstream source emits 386-only 0F 8x branches.
(output/'DEVLD86.ASM').write_text('; Modified 2026-11-17 for DOSPGA: restrict generated instructions to 8086.\nCPU 8086\n' + source)
subprocess.run(['nasm', '-O5', '-f', 'bin', '-l', str(output/'DEVLD86.LST'),
                '-o', str(output/'DEVLD86.COM'), str(output/'DEVLD86.ASM')], check=True)
print(hashlib.sha256((output/'DEVLD86.COM').read_bytes()).hexdigest(), 'DEVLD86.COM')
