DOSPGA FreeDOS upper-memory trial (2026-11-18)

Requires the Nano20K DOSPGA memory map: C0000-EFFFF is ordinary RAM,
physical banks 12h-14h. A0000-BFFFF remains video, F0000-FFFFF remains BIOS.
USE!UMBS v2.5 uses an EXCLUSIVE upper bound: C000-F000 exposes 192 KiB.
This range is specific to this FPGA; do not use it on an arbitrary PC.

UMSETUP appends menu 3 to the existing FDCONFIG.SYS, saving the original
as C:\FDCONFIG.PQ0. Options 1 and 2 and the current default remain unchanged.
The trial uses DOS=UMB, DOSDATA=UMB and SHELLHIGH; no XMS/EMS manager is added.
This first step moves the shell/DOS data into existing upper RAM. It does not
add HMA support or claim full PQ1 VGA/286 compatibility.

Copy package files to the USB root. From its root run UMSETUP once.
Remove USB, Ctrl-Alt-Delete, choose menu 3. Report MEM /C /P and try PQ1 VGA
from C: before loading USB. Reinsert USB later and run C:\PQMEM\UCONTH once
to ask DEVLD86 /H to load UCONT high; inspect output and MEM for actual placement.
DEVLD86 can fall back to conventional RAM, so a successful mount alone is not
proof of high placement. Never install a second USB storage driver instance.

Recovery: select original menu 1 or 2. C:\PQMEM\UMREST restores FDCONFIG.PQ0.
No changes to FDAUTO.BAT, game files, or flash are required.

External driver source: https://github.com/skiselev/use_umbs
Read its accompanying upstream documentation. Build with NASM, CPU 8086.
tools/asm/tests/test_umb_provider.py tests initialization, exact 192 KiB range,
BIOS/video boundary guards, allocation exhaustion, and invalid parameters.
DOS boot and board memory/placement validation remain required.
