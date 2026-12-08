# SD card image

`mkcard.sh` builds `work/card.img`, 8,589,934,592 bytes: the card must hold at
least that (some cards sold as "8 GB" are smaller). Tools: QEMU, mtools, NASM
and JWasm (built once, `tools/asm/README.md`), plus an internet connection the
first time. The image is an MBR disk with one active
FAT32 partition of 8 GB, with 32 KB clusters. It holds FreeDOS set up for the
Next186's 80186 CPU:

- kernel 2046, 8086 FAT32 build (`ke2046_86f32`);
- FreeCOM 0.86, the 8086 "kswap" build;
- the CHS FAT32 boot sector. `SYS /FORCE:CHS` selects it, because FreeDOS's LBA FAT32 boot sector uses 386 instructions.
- `C:\DOSPGA`: the USB driver, mount batch and tools from
  `gowin/usb/dos/make_bundle.sh`, including the USE!UMBS upper-memory driver
  (downloaded at build time, not stored in this repository);
- DOSLFN (long file names), copied from the FreeDOS 1.4 Lite download and
  loaded high by `AUTOEXEC.BAT`;
- `MEM` and the CuteMouse mouse driver (`CTMOUSE`, loaded high by
  `AUTOEXEC.BAT`), also from the FreeDOS 1.4 Lite download;
- a `CONFIG.SYS` boot menu: 1 loads DOS and the shell into the FPGA's upper
  memory (the setup the games need), 2 is a safe mode without it. QEMU has its
  VGA ROM at C000, so there USE!UMBS reports a bad UMB and menu 1 continues
  without upper memory. The main README describes the settings.

FreeDOS 1.4 Lite runs in QEMU as the tool system. It runs FDISK and SYS;
mtools does the formatting.

`mkcard.sh` downloads these once into `downloads/` (git-ignored) from the
official release pages and stops if a checksum does not match:

| File | Source | SHA-256 |
|---|---|---|
| `fd14/FD14-LiteUSB.zip` | https://download.freedos.org/1.4/FD14-LiteUSB.zip | `857dcd2e…8b` |
| `kernel/ke2046_86f32.zip` | https://github.com/FDOS/kernel/releases/tag/ke2046 | `72bc3cf6…94` |
| `freecom/English.zip` | https://github.com/FDOS/freecom/releases/tag/com086 | `42093a00…d5` |

`gowin/usb/dos/make_bundle.sh` likewise downloads DEVLOAD (ibiblio FreeDOS
repository) and USE!UMBS v2.5 (github.com/skiselev/use_umbs). Building a card
needs an internet connection the first time.

Size limits come from the BIOS (`186Code/BIOS/BIOS_Next186.asm`):

- It stores the card size as a 16-bit count of 512 KB blocks. A 64 GB card reports as 28,288 MB, and DOS partition tools trust that figure.
- Extended (LBA) reads take 32-bit sector numbers and aren't limited by that count.
- CHS addressing reaches about 8 GB. That only matters to the boot sector, which reads near the start of the partition.

Checks before writing a card:

- the MBR code and boot sector disassemble with no 286/386 instructions;
- the image boots to `C:\>` in QEMU.

QEMU's CPU is newer than a 186, so the board is the real test.
