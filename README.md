# DOSPGA

A DOS PC on a **Sipeed Tang Nano 20K** FPGA board, built to play classic Sierra
adventure games. It boots FreeDOS from a microSD card, shows the picture over
HDMI, plays AdLib music and Sound Blaster speech and effects, and takes a USB
keyboard, mouse and flash drive.

DOSPGA is based on the [Next186](https://opencores.org/projects/next186_soc_pc)
SoC by Nicolae Dumitrache and its
[MiST port](https://github.com/gyurco/Next186) by Gyorgy Szombathelyi. It was
extended and fixed for the Tang Nano 20K by JSJ Designs LLC. The build story
is on the [project blog](https://jsj-designs.com/blogiary/project/the-dos-box/).

Two editions:

- **[Standalone DOSPGA v0.1.0](https://github.com/Thejayman77/DOSPGA/releases/tag/v0.1.0)**:
  DOSPGA alone in the Nano's flash. The programming and card instructions in
  this document below describe it.
- **[DOSPGA with tangLoader](https://github.com/Thejayman77/tangLoader/releases)**
  (tag `tangloader-v1.0.0`): one core among NES, Atari 2600, CoCo 2 and arcade
  cores, chosen from tangLoader's TV menu, with shared USB input, volume and the
  in-game menu. Install it with tangLoader's release pack and its
  `docs/INSTALL.txt`.

It runs the games listed below daily on the developer's board. Expect rough
edges outside that set.

## DOSPGA with tangLoader

tangLoader's menu is the FPGA flash boot default. DOSPGA is uploaded to a
nonzero core slot (slot 1 in the release pack) with System `DOSPGA`, and
started from the TV menu. Do not use "Make core 0 + default" on DOSPGA.
Moving from standalone v0.1.0: keep your DOS card; DOSPGA uses the same card
layout. The standalone programming steps below do not apply to this edition;
follow tangLoader's `docs/INSTALL.txt`, `docs/UPDATE.txt` and
`docs/RECOVERY.txt`. The build uses a sibling tangLoader checkout for shared
blocks (`gowin/nano20k`).

## Features

- **CPU:** Next186, an 80186-compatible core, at 40.5 MHz with an on-chip
  write-back cache.
- **Memory:** 8 MB of the board's in-package SDRAM.
- **Video:** HDMI output (DVI signalling, 640x480 at 60 Hz). CGA, EGA and VGA
  modes, including 256-colour mode 13h with the standard default palette.
- **Sound:**
  - OPL2 / AdLib FM music ([JTOPL](https://github.com/jotego/jtopl)).
  - Sound Blaster DSP 2.01 at port 220h, IRQ 7, DMA 1: 8-bit single-cycle and
    auto-init DMA, high-speed DMA, 2/2.6/4-bit ADPCM, timed silence.
  - PC speaker, Tandy 3-voice (SN76489), Covox and Disney Sound Source on LPT1.
  - An MPU-401 port is present for software detection; its MIDI output is not
    wired to a pin.
  - Output is I2S to an external MAX98357A amplifier (mono). HDMI carries no
    audio.
- **Storage:**
  - microSD card (SPI) as drive C:.
  - USB flash drive as a read/write DOS drive through the `UREAD.SYS` driver.
  - The BIOS can also boot FreeDOS from a USB flash drive.
  - Long file names through FreeDOS's DOSLFN driver, which the SD card
    image loads into upper memory.
- **Input:** USB keyboard and mouse through a USB hub, presented to software as
  a standard 8042 PS/2 keyboard and mouse controller.

## Tested games

Board-tested with Sound Blaster digital audio and AdLib music:

| Game | Notes |
|---|---|
| Space Quest I, II (AGI) | Dialog text and keyboard fixed for AGI |
| Leisure Suit Larry 1 (AGI) | |
| Police Quest 1 (VGA remake) | Mouse and digital effects |
| Police Quest 3 | |
| Space Quest IV | Full speech |
| Space Quest V | |

Game files are not included. Copy your own copies to the SD card or a USB
drive.

## Known limitations

- **USB hot-swap:** you can swap the flash drive at the DOS prompt while it is
  mounted; the next access sees the new drive. Close files before pulling it.
- **USB memory use:** `MOUNTR` loads the USB driver (about 46 KB) into upper
  memory, so games keep their conventional memory with the drive mounted. This
  needs boot menu 1 (upper memory). In safe mode (menu 2) the driver loads low
  and large games such as Space Quest IV may report too little memory.
- **USB topology:** devices must sit behind one full-speed-capable hub. Direct
  connection, nested hubs and low-speed devices behind the hub are not
  supported in the release build. One flash drive is used at a time.
- **Sound Blaster:** no recording, no SB MIDI, no mixer chip.
- **Video:** occasional brief speckles have been seen on some builds; the cause
  is not yet found.
- **SD card:** the BIOS addresses about 8 GB with CHS. `sdcard/mkcard.sh`
  builds an 8 GB FAT32 partition, which works on larger cards.

## Hardware

- Sipeed Tang Nano 20K.
- HDMI display and cable.
- microSD card with at least 8,589,934,592 bytes (the card image's size;
  some cards sold as "8 GB" are smaller, so use 16 GB or larger).
- **Audio:** MAX98357A I2S amplifier module and a speaker.

  | Board pin | MAX98357A |
  |---|---|
  | 56 | BCLK |
  | 55 | LRC |
  | 54 | DIN |
  | 5V, GND | VIN, GND |

  Leave GAIN and SD unconnected. Connect the speaker across the amplifier's
  two outputs, never from an output to ground.

- **USB:** a USB-A socket wired to the FPGA and a USB hub plugged into it.
  - D+ to pin 27 and D- to pin 28, each through a 22-33 ohm series resistor.
  - A 22 kOhm pull-down to GND on each data line, on the socket side of the
    resistor.
  - 5 V to the socket's VBUS and GND to GND.
  - Pins 25/26 are not usable for USB: they connect to the HDMI CEC and HPD
    lines.
  - Tested with an Anker hub and Logitech and Microsoft wireless receivers.

All pin assignments are in `gowin/nano20k/nano20k.cst`.

## Quick start with the release files

1. **Flash the bitstream.** Write `nano20k.fs` from the release to the board's
   flash with the Gowin Programmer (GUI), or from the command line:

       programmer_cli --device GW2AR-18C --run 9 --fsFile nano20k.fs

   `--run 9` erases, programs and verifies the external flash. `--run 2`
   loads into SRAM only, for a trial that a power cycle undoes.

2. **Prepare the SD card.** In a clone of this repository, build the card
   image with `sdcard/mkcard.sh` (see `sdcard/README.md`) and write it to the
   card. It needs QEMU, mtools, NASM and JWasm (built once, as in
   `tools/asm/README.md`). The script downloads FreeDOS and the other parts it
   needs. The card
   holds FreeDOS, the `C:\DOSPGA` files and the memory setup described below.

   With your own FreeDOS install instead, unzip the release's
   `DOSPGA-dos-v0.1.0.zip` and copy its `DOSPGA` folder to the root of the
   card. The zip leaves out USE!UMBS on purpose (see Credits), so download
   [USE!UMBS v2.5](https://github.com/skiselev/use_umbs/tree/v2.5) into
   `C:\DOSPGA\USEUMBS`, and set up `CONFIG.SYS` and `BLASTER` as in
   [Memory and sound setup](#memory-and-sound-setup). The kernel and shell
   must be 8086 builds.

3. **Boot.** Pick menu 1 (the default). FreeDOS starts from C:. Run `MOUNTR`
   to mount the USB flash drive as the next free drive letter.

4. **Mouse in games.** Sierra SCI games use the INT 33h mouse driver. The SD
   card image loads [CuteMouse](https://github.com/FDOS/ctmouse) at boot; on
   your own FreeDOS install, load `CTMOUSE` in `AUTOEXEC.BAT`.

## Memory and sound setup

Sierra's VGA games need nearly all of the 640 KB conventional memory; Space
Quest IV refuses to start without about 7 KB more than plain FreeDOS leaves.
The FPGA has ordinary RAM at C000-EFFF, which the
[USE!UMBS](https://github.com/skiselev/use_umbs) driver turns into upper
memory so DOS and the shell can load there. The card's `CONFIG.SYS`:

    MENU 1 - DOSPGA (upper memory at C000-EFFF)
    MENU 2 - Safe mode (no upper memory)
    MENUDEFAULT=1,3
    FILES=40
    BUFFERS=6
    LASTDRIVE=Z
    1?DOS=UMB
    1?DOSDATA=UMB
    1?DEVICE=C:\DOSPGA\USEUMBS\USE!UMBS.SYS C000-F000
    1?SHELLHIGH=C:\COMMAND.COM C:\ /E:1024 /P
    2?SHELL=C:\COMMAND.COM C:\ /E:1024 /P

`C000-F000` is specific to DOSPGA's memory map (the end is exclusive); do not
use it on a PC. `BUFFERS=6` matters: FreeDOS keeps buffers in conventional
memory. No EMS or XMS manager is needed for the tested games.

`AUTOEXEC.BAT` loads DOSLFN (about 11.5 KB) and CuteMouse high and sets
`BLASTER=A220 I7 D1 H5 P330`. DOSLFN warns that `CP437UNI.TBL` is missing
because FreeDOS Lite does not include it; it then uses its built-in table,
which covers plain English names. The card's FreeCOM lists short names in
`DIR`, but long names work for `CD`, copying and programs that use them. Sierra's Sound Blaster
drivers trust this variable, so the IRQ must be 7.

Next186's upstream repository also carries EMM286 (expanded memory) and
EMU386 (runs some 386 programs). They are optional, are not needed for the
tested games, and are not included here because their licenses do not state
that they may be redistributed.

## Building from source

The scripts were developed on macOS (Apple silicon). They are zsh and Python 3
scripts and should port to Linux with path changes.

| Tool | Used for | Tested version |
|---|---|---|
| Gowin EDA (licensed edition) | Bitstream | V1.9.12.04 |
| Python 3 | Build helpers, tests | 3.14 |
| JWasm | BIOS and DOS driver | 2.20 (see `tools/asm/README.md`) |
| NASM | DOS tools, DEVLOAD | 3.02 |
| mtools, QEMU | SD card image | Homebrew |
| Verilator, Icarus Verilog | Simulation tests | 5.054 |
| Python `unicorn` | BIOS tests | from pip |

Steps:

1. Clone with submodules:

       git clone --recursive https://github.com/Thejayman77/DOSPGA.git

2. Build JWasm once, as described in `tools/asm/README.md`.
3. Build the BIOS:

       tools/asm/build_bios.sh

   This writes `186Code/BIOS/BIOS_JSJ.com`. The bitstream embeds it.

4. Build the bitstream:

       gowin/nano20k/release.sh

   The result is `gowin/nano20k/build/impl/pnr/nano20k.fs`. Set `GOWIN_EDA`
   if Gowin is not in `/Applications/GowinIDE.app`. `release.sh load` also
   loads the result into SRAM. `gowin/nano20k/run.sh` lists the development
   and diagnostic options.

   Gowin's output is not byte-reproducible: two builds of the same source
   give different `.fs` files with the same resource use and timing. The
   release `.fs` is the exact image tested on the board. Check that your own
   build reports zero setup and hold violations, and test it from SRAM before
   writing it to flash.

5. Build the DOS files and the SD card image:

       gowin/usb/dos/make_bundle.sh
       sdcard/mkcard.sh

   The local bundle (`gowin/usb/dos/bundle/`) holds `UREAD.SYS`,
   `DEVLD86.COM` (with its source and license), `MOUNTR.BAT`, `USTAT.COM`,
   `VIDTEST.COM` and, in `USEUMBS\`, the complete USE!UMBS v2.5 archive
   downloaded from its GitHub mirror. The release's `DOSPGA-dos-v0.1.0.zip`
   is the same bundle without `USEUMBS\`. `mkcard.sh` builds the bundle
   itself and copies it to `C:\DOSPGA`.

### Tests

The tests check the BIOS, DOS drivers and RTL in emulation and simulation. A
few take a game driver or interpreter as an argument; game files are never
stored in the repository. Examples:

    python3 tools/asm/tests/test_mode13.py 186Code/BIOS/BIOS_JSJ.com
    python3 tools/asm/tests/test_sb_dsp_features.py
    python3 tools/asm/tests/test_port378_audio.py
    python3 gowin/usb/dos/block/test_writes.py gowin/usb/dos/bundle/UREAD.SYS
    gowin/usb/sim/run.sh

## Repository layout

| Path | Contents |
|---|---|
| `rtl/` | Next186 SoC: CPU, memory, video, sound, 8042, PIC/PIT/DMA |
| `gowin/nano20k/` | Tang Nano 20K top level, pins, timing, build scripts |
| `gowin/rtl/` | Board-specific RTL: SDRAM, cache, HDMI, I2S |
| `gowin/usb/` | USB host (hub, HID, mass storage) and DOS drivers |
| `gowin/sim/`, `tools/asm/tests/` | Simulation and emulator tests |
| `186Code/BIOS/` | BIOS (`BIOS_JSJ.asm`) and the original Next186 BIOS |
| `sdcard/` | FreeDOS SD card image builder |
| `gowin/audio/dos/`, `gowin/video/dos/` | DOS audio and video test programs |
| `mist/` | Upstream MiST/SiDi targets, kept but not maintained here |

## Credits

- **Next186 SoC, CPU and BIOS:** Nicolae Dumitrache.
- **MiST port, CGA/VGA, PIT and PIC improvements:** Gyorgy Szombathelyi.
- **JTOPL:** Jose Tejada.
- **16550 UART core:** H. LeFevre.
- **SN76489 core:** Arnim Laeuger.
- **USB host and PHY:** [ultraembedded](https://github.com/ultraembedded)
  core_usb_host (GPL-2.0-or-later) and core_usb_fs_phy (LGPL-2.1-or-later),
  in `gowin/usb/vendor/` with their licenses.
- **ADPCM decoding tables:** from DOSBox-X `src/hardware/sblaster.cpp`
  (GPL-2.0-or-later).
- **USE!UMBS:** Marco van Zwetselaar (v2.0, public domain), rewritten by
  Krister Nordvall (v2.1 and later). It is not included in this repository or
  the release files: `make_bundle.sh` downloads v2.5 when it builds the card
  files.
- **FreeDOS:** kernel, FreeCOM and DEVLOAD (GPL); `gowin/usb/boot/` carries
  modified FreeDOS boot-sector sources with their license.
- **Pin references:** Sipeed's TangNano-20K examples.

## License

GPL-3.0; see [LICENSE](LICENSE). Third-party components keep their own
licenses, as noted in their source files and directories.
