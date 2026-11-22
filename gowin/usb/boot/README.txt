USBBOOT FreeDOS startup for stable SD numbering (2026-11-18)

BIOS keeps SD at80h, USB at81h with SD present (80h without SD).
FreeDOS ke2046 default DOS-order assignment gives the first recognized primary
volume on SD C: and the USB primary D:. This prepared test image assumes one
recognized DOS primary volume on each disk; an unformatted SD does not reserve
C:, and this loader must not be used unchanged for that installation stage.

ke2046 kernel/main.c maps every BIOS hard-disk boot number to logical C:.
Consequently merely passing DL=81h boots the USB kernel but reads SD CONFIG.SYS
and loads SD COMMAND.COM. Our boot32.asm passes a logical FreeDOS unit in BL:
80h -> 2 (C:), 81h -> 3 (D:), leaving BIOS DL untouched. This is media-specific,
not a BIOS alteration of the normal bootloader ABI. Other installers/kernels
need their own boot-drive handling checked before use.

boot32.asm and magic.mac are from FDOS/kernel tag ke2046, boot/:
https://github.com/FDOS/kernel/tree/ke2046/boot
The only executable source change is 'sub bl, 7eh' at boot_success.
Distributed under the upstream COPYING license alongside these sources.

Build: nasm -I gowin/usb/boot/ -f bin gowin/usb/boot/boot32.asm -o boot32.bin
Preserve original volume bytes3..89 (OEM/BPB), including disabled FSInfoFFFF,
when installing the loader. Update both primary and backup FAT32 boot sectors.
The test image has partition LBA63 and backup VBR LBA69, 255/63 geometry.
Do not copy an entire generated sector over another volume's BPB.

Convert the tracked startup files to DOS CRLF when copying to media.
CONFIG.SYS uses a root-relative shell path on the kernel-selected boot drive.
AUTOEXEC.BAT expands FreeCOM's _CWD into an absolute PATH at startup; COMSPEC
is set by the shell to the actual boot drive. No resident USB driver is used.

Validation: actual assembled BIOS + packet model boots the real MBR/VBR and
loads the exact kernel with SD present and absent. Separate QEMU full-startup
tests deny INT13 writes and boot disk81 without swapping BIOS numbering:
D:PATH=D:\ and COMSPEC=D:\COMMAND.COM. USB alone produces C: equivalents.
Physical board confirmed USB D:, SD C:, reads on both, and the same result
after Ctrl-Alt-Delete on 2026-11-18. USB removal followed by S1 also passed
normal SD startup at C: with sound and mouse.
