# Legacy BIOS font compatibility

The normal Next186 BIOS left F000:FA6E–FE6D zero-filled. Legacy software
can read the first 128 CGA 8×8 glyphs directly at that address, rather than
querying INT 10h. BIOS_JSJ.asm now reserves that location for these glyphs.
The font now uses native Unscii regular plus original CC0 symbol supplements;
see `186Code/BIOS/fonts/README.txt` for source, licenses and regeneration.
The legacy copy remains at FA6E; the graphics font has a separate full
256-glyph table inside the loaded BIOS.
MEMTEST diagnostic images omit this addition because they use the space for
instrumentation and are not game-running BIOS images.

FONTFIX.COM installs the same 1024 bytes into the running RAM-backed BIOS,
without changing the FPGA image or remaining resident. Run it before the
game; rebooting loses this temporary installation. It refuses an unfamiliar
BIOS signature or nonblank destination, and verifies the bytes after writing.
An already-installed identical font succeeds without writing.

From the repository root:

    nasm -f bin -o /tmp/FONTFIX.COM 186Code/dos/fontfix/FONTFIX.asm

Board result: FONTFIX reported installed and verified, but LSL1 still showed
blank text boxes. The missing legacy font is a compatibility gap; installing
it is not an established fix for that game. The permanent FA6E-only addition was also tested on board and did not fix it.

Reference for the legacy address:
https://dosbox-x.com/doxygen/html/int10__memory_8cpp_source.html

## Graphics text candidate (2026-11-17)

The BIOS previously pointed INT 43h/1Fh and the AX=1130h 8x8 queries at
unloaded F000:B800/BC00. AH=09h/0Ah always wrote B800 text memory, even in
EGA graphics modes. Fixing the legacy FA6E address alone could not fix AGI.

The normal BIOS now includes all 256 8x8 glyphs contiguously and points the
font vectors/queries at them. AH=09h/0Ah draw four-plane pixels in modes
0Dh, 0Eh, 10h and 12h, using the current INT43/INT1F pointer on each call.
This honors AGI's inverted RAM font. Non-XOR text writes foreground color
and zero background; XOR changes only foreground bits. The routine preserves
CPU registers, cursor position and the application's GC/sequencer settings.
Repetition wraps and clips at the page's last complete character cell.

Graphics font selection updates character height/rows correctly (the existing
mode-set choice is an 8x8 graphics font); mode 10h uses a 32 KiB page stride.
TTY preserves the caller's foreground color and shares the graphics writer.
The 8x14/8x16 ROM-table services, CGA/mode13 graphics character rendering,
and read-character support remain separate unfinished
BIOS work. This change does not claim those services are implemented.

Validation: `tools/asm/tests/test_graphics_text.py` runs the actual assembled
BIOS against an independent four-plane VGA model. It checks 56 cases across
all four planar modes, live/inverted/extended/custom-height RAM fonts, colors,
XOR, page stride, wrapping/clipping, register restoration, TTY and text-mode
regression. Boot DMA/DSP/PIC cleanup still passes its machine-code test, and
the MEMTEST BIOS still assembles to 16 KiB. Board validation confirmed readable
LSL1 startup dialogs; the exit after Enter was the age prompt response.

AH=06h/07h now clear and scroll rectangles in the four planar modes, using
the active page, character geometry and BH fill color. Overlapping copies
use VGA write mode 1; clears use full-byte set/reset. CPU registers, cursor
and GC/sequencer state are preserved. TTY bottom scrolling fills black.
The same assembled-BIOS test adds 56 clear/scroll cases, including menu bars,
input lines, single cells, both copy directions, clipping and active pages.
Board verification of this follow-up is pending. Board testing showed residual menu
characters and uncleared input text on the first graphics-text candidate.
Apparent menu skipping and sound failing to return after F2 remain unconfirmed
separate issues: ordinary typing does not double, and the sound indicator
does return to on. No keyboard or audio changes are included.

Recovered AGI source uses BIOS AH=06h for ClearLine/ClearRect:
https://github.com/lanceewing/agi/blob/master/src/SCROUT.ASM

AGI behavior reference (WinAGI author):
https://sciprogramming.com/community/index.php?topic=1789.0
